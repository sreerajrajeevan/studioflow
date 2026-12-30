import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cloud_api.dart';
import 'sync_controller.dart';
import 'cloud_store.dart';

const salaryPhonePushEnabled = bool.fromEnvironment('SALARY_PHONE_PUSH_ENABLED');

/// The studio's Firebase project, given to the build with
/// `--dart-define` (or `--dart-define-from-file=firebase.json`). Without
/// them the app is built without phone notifications and everything
/// else works the same. See docs/NOTIFICATIONS.md.
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

FirebaseOptions? firebaseOptionsFromEnvironment() {
  if (_apiKey.isEmpty ||
      _appId.isEmpty ||
      _senderId.isEmpty ||
      _projectId.isEmpty) {
    return null;
  }
  return const FirebaseOptions(
    apiKey: _apiKey,
    appId: _appId,
    messagingSenderId: _senderId,
    projectId: _projectId,
  );
}

enum PushPhase {
  /// This build has no Firebase project (or the platform can't push).
  unavailable,

  /// Notifications need the studio's cloud account on this phone.
  needsCloud,
  off,
  busy,
  on,

  /// The phone's notification permission was refused.
  denied,
  error,
}

@immutable
class PushState {
  const PushState(this.phase, {this.message});
  final PushPhase phase;
  final String? message;
}

/// A notification the owner should see now (the app is open).
@immutable
class IncomingNotice {
  const IncomingNotice({required this.title, required this.body, this.type});
  final String title;
  final String body;
  final String? type;
}

/// Phone notifications for the owner: "Arun asked for ₹500" (approval
/// on) or "Arun took ₹500" (approval off). The server sends them through
/// Firebase Cloud Messaging to the phones where the owner turned them on.
class PushController extends StateNotifier<PushState> {
  PushController(this._ref) : super(const PushState(PushPhase.unavailable));

  final Ref _ref;
  bool _started = false;
  StreamSubscription<String>? _tokenRefresh;

  /// Set by the app: show a notice while the app is open.
  void Function(IncomingNotice notice)? onForegroundNotice;

  /// Set by the app: a notification was tapped.
  void Function(String? type)? onOpened;

  FirebaseMessaging get _fcm => FirebaseMessaging.instance;

  /// Starts Firebase when this build has a project. Safe to call more
  /// than once; never throws.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final options = firebaseOptionsFromEnvironment();
    if (options == null ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      state = const PushState(PushPhase.unavailable);
      return;
    }
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
      FirebaseMessaging.onMessage.listen((m) {
        final n = m.notification;
        // A new request or advance: fetch it now.
        _ref.read(cloudProvider.notifier).syncSoon(delay: Duration.zero);
        if (n != null) {
          onForegroundNotice?.call(IncomingNotice(
            title: n.title ?? '',
            body: n.body ?? '',
            type: m.data['type'] as String?,
          ));
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen((m) {
        _ref.read(cloudProvider.notifier).syncSoon(delay: Duration.zero);
        onOpened?.call(m.data['type'] as String?);
      });
      final initial = await _fcm.getInitialMessage();
      if (initial != null) onOpened?.call(initial.data['type'] as String?);
      await refresh();
    } catch (e) {
      state = PushState(PushPhase.unavailable, message: '$e');
    }
  }

  /// Recomputes the state (after signing in or out of the cloud).
  Future<void> refresh() async {
    if ((usingFirestore && !salaryPhonePushEnabled) || firebaseOptionsFromEnvironment() == null || Firebase.apps.isEmpty || (_ref.read(cloudProvider).account?.isStaff ?? false)) {
      state = const PushState(PushPhase.unavailable);
      return;
    }
    final api = _ref.read(cloudProvider.notifier).api;
    if (api == null) {
      state = const PushState(PushPhase.needsCloud);
      return;
    }
    final on = await _ref.read(cloudStoreProvider).pushEnabled();
    state = PushState(on ? PushPhase.on : PushPhase.off);
    if (on) {
      _watchToken(api);
      // Keep the server's copy of this phone's token current.
      unawaited(() async {
        try {
          final token = await _fcm.getToken();
          if (token != null) await _register(api, token);
        } catch (_) {}
      }());
    }
  }

  /// Turns notifications on for this phone: asks for permission, then
  /// registers the phone's token with the studio's server.
  Future<void> enable() async {
    final api = _ref.read(cloudProvider.notifier).api;
    if (api == null) {
      state = const PushState(PushPhase.needsCloud);
      return;
    }
    state = const PushState(PushPhase.busy);
    try {
      final settings = await _fcm.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        state = const PushState(
          PushPhase.denied,
          message: 'Notifications are blocked for StudioFlow. Allow them '
              'in the phone settings, then try again.',
        );
        return;
      }
      final token = await _fcm.getToken();
      if (token == null) throw StateError('No notification token.');
      await _register(api, token);
      await _ref.read(cloudStoreProvider).setPushEnabled(true);
      _watchToken(api);
      state = const PushState(PushPhase.on);
    } on CloudApiException catch (e) {
      state = PushState(PushPhase.error, message: e.message);
    } catch (_) {
      state = const PushState(
        PushPhase.error,
        message: 'Could not turn on notifications. Check the internet '
            'connection and try again.',
      );
    }
  }

  Future<void> disable() async {
    final api = _ref.read(cloudProvider.notifier).api;
    state = const PushState(PushPhase.busy);
    try {
      final store = _ref.read(cloudStoreProvider);
      if (api != null) {
        await api
            .delete('/devices/${Uri.encodeComponent(await store.deviceId())}');
      }
      await store.setPushEnabled(false);
      await _tokenRefresh?.cancel();
      _tokenRefresh = null;
      state = const PushState(PushPhase.off);
    } on CloudApiException catch (e) {
      state = PushState(PushPhase.error, message: e.message);
    }
  }

  Future<void> _register(CloudApi api, String token) async {
    final id = await _ref.read(cloudStoreProvider).deviceId();
    await api.put('/devices/${Uri.encodeComponent(id)}', {
      'fcmToken': token,
      'platform': 'android',
      'notifyAdvances': true,
    });
  }

  void _watchToken(CloudApi api) {
    _tokenRefresh ??= _fcm.onTokenRefresh.listen((token) async {
      try {
        await _register(api, token);
      } catch (_) {
        // Retried on the next refresh / app start.
      }
    });
  }

  @override
  void dispose() {
    _tokenRefresh?.cancel();
    super.dispose();
  }
}

final pushProvider = StateNotifierProvider<PushController, PushState>(
  (ref) => PushController(ref),
);
