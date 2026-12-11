import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studioflow/app/state.dart';
import 'package:studioflow/branding/studio_branding.dart';
import 'package:studioflow/data/cloud/cloud_api.dart';
import 'package:studioflow/data/cloud/device_gate.dart';
import 'package:studioflow/data/cloud/google_accounts.dart';
import 'package:studioflow/data/cloud/sync_controller.dart';
import 'package:studioflow/data/cloud/token_store.dart';
import 'package:studioflow/data/database.dart';
import 'package:studioflow/data/providers.dart';
import 'package:studioflow/data/repositories_impl.dart';

import 'google_signin_test.dart' show FakeGoogle, GoogleServer, glow;

/// The fake server plus the device check-in, which the test can lock,
/// mark a team member removed, or take offline.
class StatusServer extends GoogleServer {
  bool locked = false;
  bool removed = false;
  bool offline = false;
  int checkIns = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (offline) {
      throw DioException.connectionError(
          requestOptions: options, reason: 'offline');
    }
    if (options.uri.path.endsWith('/device/status')) {
      checkIns++;
      return ResponseBody.fromString(
        jsonEncode({
          'serverTime': DateTime.now().toUtc().toIso8601String(),
          'locked': locked,
          'message': locked ? 'Subscription unpaid. Contact admin.' : null,
          'contact': '+91 90000 00000',
          'maxOfflineHours': 24,
          'studioName': 'Glow Studio',
          'access': removed ? 'REMOVED' : 'OK',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}

void main() {
  late AppDatabase db;
  late StatusServer server;
  late FakeGoogle google;
  late MemoryLeaseStore leases;
  late ProviderContainer container;
  late DateTime now;
  const url = 'https://api.example.com';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedSampleDataIfEmpty(db);
    server = StatusServer();
    server.inner.studio = server.inner.stamp({
      'name': 'Glow Studio',
      'profile': glow.toCloudJson(),
    });
    google = FakeGoogle();
    leases = MemoryLeaseStore();
    now = DateTime(2026, 12, 12, 10);
    final tokens = MemoryTokenStore();
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      tokenStoreProvider.overrideWithValue(tokens),
      googleAccountsProvider.overrideWithValue(google),
      leaseStoreProvider.overrideWithValue(leases),
      serverAddressProvider.overrideWithValue(url),
      clockProvider.overrideWithValue(() => now),
      cloudApiFactoryProvider.overrideWithValue(
        (u) => CloudApi(
            baseUrl: u, tokens: tokens, dio: Dio()..httpClientAdapter = server),
      ),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  DeviceGateController gate() => container.read(deviceGateProvider.notifier);
  GateState state() => container.read(deviceGateProvider);

  Future<void> signInOwner() async {
    google.next = const GoogleToken(idToken: 'id-owner', email: 'asha@gmail.com');
    await container
        .read(cloudProvider.notifier)
        .continueWithGoogle(serverUrl: url);
    await gate().checkIn();
  }

  test('does nothing until the app starts it', () async {
    expect(state(), GateState.open);
    await signInOwner();
    expect(state(), GateState.open, reason: 'widget tests never start it');
  });

  test('a studio that isn’t online yet must sign in first', () async {
    await gate().start(timers: false);
    expect(state(), GateState.goOnline);
    await signInOwner();
    expect(state(), GateState.open);
    expect(leases.lease.lastCheckIn, now);
  });

  test('more than a day without a server answer blocks until it answers',
      () async {
    await gate().start(timers: false);
    await signInOwner();

    now = now.add(const Duration(hours: 23, minutes: 50));
    gate().evaluate();
    expect(state(), GateState.open);

    now = now.add(const Duration(minutes: 20));
    gate().evaluate();
    expect(state(), GateState.needsInternet);

    // Data switched on and off before the server could answer: no reset.
    server.offline = true;
    await gate().checkIn();
    expect(state(), GateState.needsInternet);
    expect(leases.lease.lastCheckIn, isNot(now));

    // Connected long enough for an answer: open again for another day.
    server.offline = false;
    await gate().checkIn();
    expect(state(), GateState.open);
    expect(leases.lease.lastCheckIn, now);
  });

  test('the answer that resets the timer also brings the lock', () async {
    await gate().start(timers: false);
    await signInOwner();
    now = now.add(const Duration(hours: 30));
    gate().evaluate();
    expect(state(), GateState.needsInternet);

    server.locked = true;
    await gate().checkIn();
    expect(state(), GateState.locked);
    expect(gate().lease.message, 'Subscription unpaid. Contact admin.');
    expect(gate().lease.contact, '+91 90000 00000');
    // Remembered across restarts (secure storage), offline or not.
    expect(leases.lease.locked, isTrue);
    server.offline = true;
    await gate().checkIn();
    expect(state(), GateState.locked);

    // Only the server can unlock it.
    server.offline = false;
    server.locked = false;
    await gate().checkIn();
    expect(state(), GateState.open);
  });

  test('a lock reported by any request takes effect at once', () async {
    await gate().start(timers: false);
    await signInOwner();
    container.read(cloudProvider.notifier).onStudioLocked!(CloudApiException(
      'This studio is locked. Contact admin to continue using the app.',
      status: 423,
      code: 'STUDIO_LOCKED',
      contact: '+91 90000 00000',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(state(), GateState.locked);
  });

  test('setting the clock back to stretch the time is caught', () async {
    await gate().start(timers: false);
    await signInOwner();
    now = now.add(const Duration(hours: 20));
    await gate().tick(); // the phone has now seen 20 hours later
    server.offline = true;

    now = now.subtract(const Duration(hours: 19));
    gate().evaluate();
    expect(state(), GateState.needsInternet,
        reason: 'the clock went back past a time it had already shown');
  });

  test('with the app open, real elapsed time beats a frozen clock', () async {
    await gate().start(timers: false);
    await signInOwner();
    gate().debugElapse(const Duration(hours: 25));
    gate().evaluate();
    expect(state(), GateState.needsInternet);
  });

  test('a removed stylist’s phone is signed out and wiped', () async {
    await gate().start(timers: false);
    google.next = const GoogleToken(idToken: 'id-staff', email: 'arun@gmail.com');
    await container
        .read(cloudProvider.notifier)
        .joinWithCode(serverUrl: url, code: 'K7QM3XPA');
    await gate().checkIn();
    expect(state(), GateState.open);
    expect(await db.select(db.employees).get(), isNotEmpty);

    server.removed = true;
    await gate().checkIn();

    expect(state(), GateState.removed);
    expect(container.read(cloudProvider).account, isNull);
    expect(await db.select(db.employees).get(), isEmpty);
    expect(await db.select(db.services).get(), isEmpty);
    expect(container.read(setupRequiredProvider), isTrue);
    expect(container.read(activeStaffProvider), isNull);

    gate().acknowledgeRemoval();
    expect(state(), GateState.open, reason: 'back to the welcome screen');
  });
}
