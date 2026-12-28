import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/cloud/cloud_api.dart';
import 'package:studioflow/data/cloud/google_accounts.dart';
import 'package:studioflow/data/cloud/sync_controller.dart';
import 'package:studioflow/data/cloud/token_store.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';
import 'package:studioflow/main.dart';

import 'cloud_sync_test.dart' show FakeServer;

/// Hands out whichever Google account the test picked next.
class FakeGoogle implements GoogleAccounts {
  GoogleToken? next;
  int signOuts = 0;

  @override
  bool get available => true;

  @override
  Future<GoogleToken?> pick() async => next;

  @override
  Future<void> signOut() async => signOuts++;
}

/// The fake API plus Google sign-in, studio creation and joining. ID
/// tokens decide who you are: "id-owner" owns studio-1, "id-staff" is
/// Arun (emp_1) on its team, anything else has no studio yet.
class GoogleServer implements HttpClientAdapter {
  final inner = FakeServer();
  final calls = <String, Map<String, Object?>>{};

  ResponseBody _json(Object? body, int status) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  Map<String, Object?> _session(String role) {
    inner.tokenGeneration++;
    return {
      'accessToken': inner.validToken,
      'refreshToken': 'refresh-${inner.tokenGeneration}',
      'expiresInSeconds': 900,
      'tokenType': 'Bearer',
      'user': {
        'id': role == 'STAFF' ? 'u-staff' : 'u-owner',
        'name': role == 'STAFF' ? 'Arun Kumar' : 'Asha',
        'role': role,
        'studioId': 'studio-1',
        'studioName': 'Glow Studio',
        if (role == 'STAFF') 'employeeId': 'emp_1',
      },
    };
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path.replaceFirst('/api/v1', '');
    final body = options.data is Map
        ? (options.data as Map).cast<String, Object?>()
        : <String, Object?>{};
    switch (path) {
      case '/auth/google':
        calls[path] = body;
        inner.requests.add('POST $path');
        return switch (body['idToken']) {
          'id-owner' => _json(_session('OWNER'), 200),
          'id-staff' => _json(_session('STAFF'), 200),
          _ => _json({'detail': 'No studio is linked to this account yet.'}, 404),
        };
      case '/auth/google/register':
        calls[path] = body;
        inner.requests.add('POST $path');
        return _json(_session('OWNER'), 201);
      case '/auth/join':
        calls[path] = body;
        inner.requests.add('POST $path');
        return body['code'] == 'K7QM3XPA'
            ? _json(_session('STAFF'), 200)
            : _json({'detail': 'That code isn’t valid or has expired.'}, 400);
      case '/auth/logout':
        return _json(null, 204);
    }
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

const glow = StudioBranding(
  businessName: 'Glow Studio',
  primaryColor: Color(0xFF4F46E5),
  secondaryColor: Color(0xFF14B8A6),
);

void main() {
  late AppDatabase db;
  late GoogleServer server;
  late FakeGoogle google;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = GoogleServer();
    // The studio as it is online: profile and a team member with pay.
    server.inner.studio = server.inner.stamp({
      'name': 'Glow Studio',
      'profile': glow.toCloudJson(),
    });
    server.inner.employees['emp_1'] = server.inner.stamp({
      'id': 'emp_1',
      'name': 'Arun Kumar',
      'role': 'Stylist',
      'salaryType': 'MONTHLY',
      'salaryMinor': 2800000,
      'active': true,
    });
    google = FakeGoogle();
    final tokens = MemoryTokenStore();
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      tokenStoreProvider.overrideWithValue(tokens),
      googleAccountsProvider.overrideWithValue(google),
      cloudApiFactoryProvider.overrideWithValue(
        (url) => CloudApi(
          baseUrl: url,
          tokens: tokens,
          dio: Dio()..httpClientAdapter = server,
        ),
      ),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  CloudController cloud() => container.read(cloudProvider.notifier);
  const url = 'https://api.example.com';

  test('a stylist joins on a fresh phone and works as themself', () async {
    container.read(setupRequiredProvider.notifier).state = true;
    google.next = const GoogleToken(idToken: 'id-staff', email: 'arun@gmail.com');

    final outcome = await cloud().joinWithCode(serverUrl: url, code: 'K7QM3XPA');

    expect(outcome, GoogleOutcome.signedIn);
    expect(container.read(roleProvider), AppRole.staff);
    expect(container.read(activeStaffProvider)?.employeeId, 'emp_1');
    expect(container.read(setupRequiredProvider), isFalse,
        reason: 'the studio came from the server, so no setup');
    expect(container.read(brandingProvider).businessName, 'Glow Studio');
    final account = container.read(cloudProvider).account!;
    expect(account.isStaff, isTrue);
    expect(account.email, 'arun@gmail.com');
    // A team member's phone never changes the studio, menu or team.
    expect(
      server.inner.requests.where((r) =>
          r.startsWith('PUT /studio') ||
          r.startsWith('PUT /catalog') ||
          r.startsWith('PUT /employees')),
      isEmpty,
    );
    // Their own pay is on the phone for "My pay".
    final me = (await DriftEmployeeRepository(db).listActive()).single;
    expect(me.monthlySalaryPaise, 2800000);
  });

  test('a wrong code says so and leaves the phone signed out', () async {
    google.next = const GoogleToken(idToken: 'id-new', email: 'x@gmail.com');
    await expectLater(
      cloud().joinWithCode(serverUrl: url, code: 'WRONG123'),
      throwsA(isA<CloudApiException>()
          .having((e) => e.message, 'message', contains('isn’t valid'))),
    );
    expect(container.read(cloudProvider).account, isNull);
    expect(container.read(roleProvider), AppRole.owner);
  });

  test('backing out of the Google picker does nothing', () async {
    google.next = null;
    expect(await cloud().continueWithGoogle(serverUrl: url),
        GoogleOutcome.cancelled);
    expect(server.inner.requests, isEmpty);
  });

  test('an owner with no studio online yet puts this one online', () async {
    container.read(brandingProvider.notifier).state =
        glow.copyWith(businessName: 'Sharp Cuts');
    google.next = const GoogleToken(idToken: 'id-new', email: 'asha@gmail.com');

    expect(await cloud().continueWithGoogle(serverUrl: url),
        GoogleOutcome.noAccount);
    expect(await cloud().createStudioWithGoogle(serverUrl: url),
        GoogleOutcome.signedIn);

    expect(server.calls['/auth/google/register']?['studioName'], 'Sharp Cuts');
    expect(server.calls['/auth/google/register']?['idToken'], 'id-new',
        reason: 'the account picked a moment ago is reused');
    expect(container.read(roleProvider), AppRole.owner);
    expect(server.inner.requests, contains('PUT /studio'),
        reason: 'the new studio uploads this device’s profile');
  });

  test('the owner on a fresh phone gets the real studio, never overwrites it',
      () async {
    container.read(setupRequiredProvider.notifier).state = true;
    google.next = const GoogleToken(idToken: 'id-owner', email: 'asha@gmail.com');

    expect(await cloud().continueWithGoogle(serverUrl: url),
        GoogleOutcome.signedIn);

    expect(server.inner.requests, isNot(contains('PUT /studio')));
    expect(container.read(brandingProvider).businessName, 'Glow Studio');
    expect(container.read(setupRequiredProvider), isFalse);
    expect(container.read(roleProvider), AppRole.owner);
  });

  test('the counter accepts only this studio’s owner', () async {
    google.next = const GoogleToken(idToken: 'id-owner', email: 'asha@gmail.com');
    await cloud().continueWithGoogle(serverUrl: url);

    google.next = const GoogleToken(idToken: 'id-owner', email: 'asha@gmail.com');
    expect(await cloud().confirmOwner(), isTrue);
    google.next = const GoogleToken(idToken: 'id-staff', email: 'arun@gmail.com');
    expect(await cloud().confirmOwner(), isFalse);
    google.next = const GoogleToken(idToken: 'id-new', email: 'x@gmail.com');
    expect(await cloud().confirmOwner(), isFalse);
    google.next = null;
    expect(await cloud().confirmOwner(), isNull);
    // The check never changed who this device is signed in as.
    expect(container.read(cloudProvider).account?.isStaff, isFalse);
  });

  test('a stylist signing out leaves the phone for the next person', () async {
    google.next = const GoogleToken(idToken: 'id-staff', email: 'arun@gmail.com');
    await cloud().joinWithCode(serverUrl: url, code: 'K7QM3XPA');
    await cloud().signOut();
    expect(container.read(cloudProvider).account, isNull);
    expect(container.read(activeStaffProvider), isNull);
    expect(google.signOuts, greaterThan(0));
  });

  testWidgets('counter mode: anyone starts billing, owner screens stay locked',
      (tester) async {
    final widgetDb = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(widgetDb.close);
    await seedSampleDataIfEmpty(widgetDb);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(widgetDb),
          lockEnabledProvider.overrideWith((ref) => true),
          counterModeProvider.overrideWith((ref) => true),
          googleAccountsProvider.overrideWithValue(FakeGoogle()),
        ],
        child: const StudioFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This phone is the studio counter.'), findsOneWidget);
    expect(find.text('Confirm with Google'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('counter_start_billing')));
    await tester.pumpAndSettle();
    // Counter start lands on the simple home; New Bill opens billing.
    expect(find.byKey(const ValueKey('home_new_bill_button')),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home_new_bill_button')));
    await tester.pumpAndSettle();
    expect(find.text("Who's billing?"), findsOneWidget);
    final c = ProviderScope.containerOf(
        tester.element(find.text("Who's billing?")));
    expect(c.read(roleProvider), AppRole.staff);
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
  });
}
