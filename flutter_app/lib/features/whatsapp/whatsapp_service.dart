import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/phone_validation.dart';
import '../../data/database.dart';
import '../../data/providers.dart';

/// Enabled only after the messaging backend, Meta number and templates are tested.
const whatsappEnabledByDefault = bool.fromEnvironment('WHATSAPP_ENABLED');
final whatsappEnabledProvider =
    Provider<bool>((ref) => whatsappEnabledByDefault);

/// Country codes are required by WhatsApp. International studios must capture
/// the leading +, so a local number cannot silently reach another country.
String? whatsappPhone(String raw, {required bool india}) {
  if (india) {
    final phone = normalizeIndianMobile(raw);
    return phone == null ? null : '91$phone';
  }
  if (!raw.trim().startsWith('+')) return null;
  final phone = normalizeInternationalPhone(raw);
  final digits = phone?.substring(1);
  return digits != null && RegExp(r'^[1-9]\d{6,14}$').hasMatch(digits)
      ? digits
      : null;
}

/// Consent is stored with the draft ID and phone, separately from the financial
/// record. The next sync attaches it to that bill's original cloud upload.
/// There is no automatic enrollment for historical customer phone numbers.
class WhatsappConsentStore {
  WhatsappConsentStore(this.db);
  final AppDatabase db;
  static String key(String draftId) => 'whatsapp.draft.$draftId';

  Future<Map<String, dynamic>?> load(String draftId) async {
    final row = await (db.select(db.syncMetadata)
          ..where((t) => t.key.equals(key(draftId))))
        .getSingleOrNull();
    if (row == null) return null;
    try {
      return (jsonDecode(row.value) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> save({
    required String draftId,
    required String phone,
    required bool india,
    required bool receipt,
    required String offers,
    required String actor,
  }) async {
    final normalized = whatsappPhone(phone, india: india);
    if (!['unchanged', 'optIn', 'optOut'].contains(offers) ||
        (normalized == null && (receipt || offers != 'unchanged'))) {
      throw ArgumentError(
          'Enter a valid WhatsApp number with its country code.');
    }
    if (!receipt && offers == 'unchanged') {
      await (db.delete(db.syncMetadata)
            ..where((t) => t.key.equals(key(draftId))))
          .go();
      return;
    }
    final old = await load(draftId);
    // Continuing an unchanged draft must not make an old opt-in look newer
    // than an unsubscribe that happened in the meantime.
    final unchanged = old?['phone'] == normalized &&
        old?['receipt'] == receipt &&
        old?['offers'] == offers;
    final now = DateTime.now().toUtc();
    await db.into(db.syncMetadata).insertOnConflictUpdate(
          SyncMetadataCompanion.insert(
            key: key(draftId),
            value: jsonEncode({
              'phone': normalized,
              'country': india ? 'IN' : '',
              'receipt': receipt,
              'offers': offers,
              'capturedAt':
                  unchanged ? old!['capturedAt'] : now.toIso8601String(),
              'recordedBy': actor,
              'version': 1,
            }),
            updatedAt: now,
          ),
        );
  }

  Future<Map<String, dynamic>?> forBill(BillRow bill) async {
    if (bill.status != 'finalized') return null;
    final consent = await load(bill.draftId);
    if (consent == null) return null;
    final phone =
        whatsappPhone(bill.customerPhone, india: consent['country'] == 'IN');
    return phone != null && phone == consent['phone'] ? consent : null;
  }
}

final whatsappConsentProvider = Provider<WhatsappConsentStore>(
  (ref) => WhatsappConsentStore(ref.watch(appDatabaseProvider)),
);

class WhatsappException implements Exception {
  const WhatsappException(this.message);
  final String message;
  @override
  String toString() => message;
}

class WhatsappApi {
  WhatsappApi({Dio? dio}) : dio = dio ?? Dio();
  final Dio dio;

  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> fields = const {}]) async {
    const project = String.fromEnvironment('FIREBASE_PROJECT_ID');
    const custom = String.fromEnvironment('WHATSAPP_API_URL');
    if (project.isEmpty && custom.isEmpty) {
      throw const WhatsappException(
          'Connect this studio to Firebase to use WhatsApp messaging.');
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const WhatsappException('Sign in with your studio Google account.');
    }
    final endpoint = custom.isNotEmpty
        ? custom
        : 'https://asia-south1-$project.cloudfunctions.net/whatsappAdmin';
    try {
      final response = await dio.post<Map<String, dynamic>>(
        endpoint,
        data: {
          'data': {'action': action, ...fields}
        },
        options: Options(
            headers: {'Authorization': 'Bearer ${await user.getIdToken()}'},
            sendTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 120)),
      );
      final result = response.data?['result'];
      if (result is! Map) {
        throw const WhatsappException(
            'WhatsApp returned an unexpected response.');
      }
      return result.cast<String, dynamic>();
    } on DioException catch (error) {
      final data = error.response?.data;
      final detail = data is Map ? data['error'] : null;
      if (detail is Map && detail['message'] is String) {
        throw WhatsappException(detail['message'] as String);
      }
      if (error.response?.statusCode == 404) {
        throw const WhatsappException(
            'WhatsApp is not connected yet. The messaging backend needs to be deployed.');
      }
      throw const WhatsappException(
          'Could not reach WhatsApp messaging. Check the connection and try again.');
    }
  }
}

final whatsappApiProvider = Provider<WhatsappApi>((ref) => WhatsappApi());

String whatsappStateLabel(String state) => switch (state) {
      'waiting' => 'Sends when the payment is confirmed',
      'queued' => 'Queued',
      'sending' => 'Sending · delivery not yet confirmed',
      'accepted' => 'Accepted by WhatsApp',
      'sent' => 'Sent',
      'delivered' => 'Delivered',
      'read' => 'Read',
      'skipped' => 'Not sent',
      'failed' => 'Failed',
      'unknown' => 'Delivery unknown · check before sending again',
      _ => state,
    };

String? whatsappRatingLabel(Object? rating) => switch (rating) {
      'great' => 'Great',
      'okay' => 'Okay',
      'bad' => 'Not good',
      _ => null,
    };

/// Opens a page in the owner's own browser, where they may already be signed
/// in to Facebook. Meta does not allow its sign-in inside an app's web view.
final whatsappLauncherProvider = Provider<Future<bool> Function(Uri)>(
    (ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));
