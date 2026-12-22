import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_http.dart';
import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/quoted_booking_http.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/profile.dart';
import 'package:bear_trail/main.dart' as app;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'booking_flow_test.dart' as helpers;

// Identity and booking use real TLS on the device loopback with a disposable
// certificate. Booking state is synthetic and remains in this test process.
class _SocketClientFactory extends HttpOverrides {}

// Server callbacks can run during a guarded widget pump. Keep the same
// matchers without checking the unrelated widget-test async scope.
class Fixture implements Gateway {
  static const account = 'quoted-ci-account';
  static final token = List.filled(64, 'a').join();
  static final successorToken = List.filled(64, 'b').join();
  String currentToken = token;
  int rotations = 0;
  int legacyAvailabilityCalls = 0;
  static const daily = 1050025;
  static const total = daily * 3;
  final actions = <String>[];
  final catalog = TrailEngine.seed();
  BookingJson? quote;
  BookingJson? reservation;
  bool active = false;
  int verifications = 0;
  int revocations = 0;
  final expiry = DateTime.now().millisecondsSinceEpoch + 3600000;

  Future<NativeSessionRecord> login({
    required String email,
    required String password,
    required bool register,
  }) async {
    expectSync(email, 'quoted@example.invalid');
    expectSync(password, 'synthetic-fixture');
    expectSync(register, isFalse);
    currentToken = token;
    active = true;
    return NativeSessionRecord(
      token: token,
      accountId: account,
      expiresAt: expiry,
    );
  }

  Future<String?> verify(String session) async {
    verifications++;
    return active && session == currentToken ? account : null;
  }

  Future<void> revoke(String session) async {
    expectSync(active, isTrue);
    expectSync(session, currentToken);
    revocations++;
    active = false;
  }

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? session,
  ]) async {
    switch (action) {
      case 'snapshot':
        return {
          'cars': catalog['cars'],
          'settings': catalog['settings'],
          'orders': <Json>[],
          'user': active && session == currentToken
              ? {'id': account, 'role': 'client'}
              : null,
        };
      case 'availability':
        legacyAvailabilityCalls++;
        return {'ranges': <Json>[]};
      default:
        fail('Unexpected legacy gateway action: $action');
    }
  }

  Future<BookingJson> send(String action, BookingJson input) async {
    expectSync(active, isTrue);
    actions.add(action);
    switch (action) {
      case 'getRentalCalendar':
        expectSync(
          input.keys,
          unorderedEquals(['carId', 'startDay', 'endDay']),
        );
        expectSync(input['carId'], '1');
        final first = TrailEngine.parseDay(input['startDay'] as String);
        final last = TrailEngine.parseDay(input['endDay'] as String);
        expectSync(first.day, 1);
        expectSync(last, DateTime.utc(first.year, first.month + 1));
        final days = <BookingJson>[];
        var day = first;
        while (day.isBefore(last)) {
          final dateKey = TrailEngine.dateKey(day);
          days.add({'day': dateKey, 'available': day.day != 8});
          day = day.add(const Duration(days: 1));
        }
        return {'days': days};
      case 'getRentalAvailability':
        expectSync(
          input.keys,
          unorderedEquals(['carId', 'startDay', 'endDay']),
        );
        expectSync(input['carId'], '1');
        return {'available': reservation == null};
      case 'quoteRental':
        expectSync(input['carId'], '1');
        expectSync(input.containsKey('routeId'), isFalse);
        expectSync(reservation, isNull);
        quote = Map<String, dynamic>.of(input);
        return {
          'id': input['id'],
          'dailyRateMinor': daily,
          'totalMinor': total,
          'currency': 'KGS',
          'policyRevision': 1,
          'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
        };
      case 'reserveRental':
        expectSync(input, {
          ...quote!,
          'acceptedTotalMinor': total,
          'acceptedCurrency': 'KGS',
        });
        expectSync(reservation, isNull);
        reservation = {
          ...quote!,
          'routeId': null,
          'platform': Platform.isIOS ? 'ios' : 'android',
          'status': 'pending',
          'dailyRateMinor': daily,
          'totalMinor': total,
          'currency': 'KGS',
          'cancelledAt': null,
        };
        return {'accepted': true};
      case 'listReservations':
        expectSync(input, {'cursor': null});
        return {
          'rows': [Map<String, dynamic>.of(reservation!)],
          'nextCursor': null,
        };
      case 'getReservation':
        expectSync(input, {'id': reservation!['id']});
        return Map<String, dynamic>.of(reservation!);
      case 'cancelReservation':
        expectSync(input, {'id': reservation!['id']});
        expectSync(reservation!['status'], 'pending');
        reservation!['status'] = 'cancelled';
        reservation!['cancelledAt'] = DateTime.now().millisecondsSinceEpoch;
        throw StateError('synthetic_lost_cancel_reply');
      default:
        fail('Unexpected booking transport action: $action');
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;

  testWidgets('quoted rental and history share the authenticated booking', (
    tester,
  ) async {
    expect(kDebugMode, isTrue);
    expect(const bool.fromEnvironment('BEAR_CI_INTEGRATION'), isTrue);
    expect(apiUrl, isEmpty);
    expect(Platform.isAndroid || Platform.isIOS, isTrue);
    final fixture = Fixture();
    final prefs = SharedPreferencesAsync();
    const storage = FlutterSecureStorage();
    final authority = base64Decode(
      const String.fromEnvironment('BEAR_CI_TLS_CA'),
    );
    final certificate = base64Decode(
      const String.fromEnvironment('BEAR_CI_TLS_CERT'),
    );
    final privateKey = base64Decode(
      const String.fromEnvironment('BEAR_CI_TLS_KEY'),
    );
    expect(authority, isNotEmpty);
    expect(certificate, isNotEmpty);
    expect(privateKey, isNotEmpty);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChainBytes(certificate)
        ..usePrivateKeyBytes(privateKey),
    );
    addTearDown(() async {
      await server.close(force: true);
    });
    final platform = Platform.isIOS ? 'ios' : 'android';
    final sessionCalls = <String>[];
    var wrongIdentityPlatform = false;
    var identityUnavailable = false;
    final bookingErrors = <Object>[];
    var lostCancelReplies = 0;
    server.listen((request) async {
      if (request.uri.path == '/api/booking') {
        final response = request.response;
        response.headers.set('cache-control', 'no-store, private');
        response.headers.contentType = ContentType.json;
        final body = await utf8.decoder.bind(request).join();
        if (request.method != 'POST' ||
            request.headers.contentType?.mimeType != 'application/json' ||
            request.headers.value(HttpHeaders.authorizationHeader) !=
                'Bearer ${fixture.currentToken}' ||
            !fixture.active) {
          response.statusCode = HttpStatus.unauthorized;
          response.write('{"error":"unauthenticated"}');
          await response.close();
          return;
        }
        try {
          final envelope = jsonDecode(body) as Map<String, dynamic>;
          expectSync(envelope.keys, unorderedEquals(['action', 'input']));
          final result = await fixture.send(
            envelope['action'] as String,
            envelope['input'] as BookingJson,
          );
          response.write(jsonEncode(result));
        } catch (error) {
          if (error is StateError &&
              error.message == 'synthetic_lost_cancel_reply') {
            lostCancelReplies++;
            final socket = await response.detachSocket(writeHeaders: false);
            socket.destroy();
            return;
          }
          bookingErrors.add(error);
          final guardConflict =
              error is FlutterError &&
              error.toString().contains('Guarded function conflict');
          debugPrint(
            'BT_NATIVE_BOOKING_FIXTURE_ERROR: ${error.runtimeType}; '
            'guardConflict=$guardConflict',
          );
          response.statusCode = HttpStatus.internalServerError;
          response.write('{"error":"fixture_failure"}');
        }
        await response.close();
        return;
      }
      await request.drain<void>();
      final response = request.response;
      response.headers.set('cache-control', 'no-store, private');
      response.headers.contentType = ContentType.json;
      final action = request.uri.pathSegments.last;
      sessionCalls.add(action);
      final authorized =
          request.method == 'POST' &&
          request.uri.path == '/api/client/session/$action' &&
          request.headers.value(HttpHeaders.authorizationHeader) ==
              'Bearer ${fixture.currentToken}' &&
          fixture.active;
      if (!authorized) {
        response.statusCode = HttpStatus.unauthorized;
        response.write('{"error":"unauthenticated"}');
      } else if (action == 'identity' && identityUnavailable) {
        response.statusCode = HttpStatus.serviceUnavailable;
        response.write('{"error":"unavailable"}');
      } else if (action == 'identity') {
        final id = await fixture.verify(fixture.currentToken);
        response.write(
          jsonEncode({
            'accountId': id,
            'platform': wrongIdentityPlatform
                ? (platform == 'ios' ? 'android' : 'ios')
                : platform,
            'expiresAt': fixture.expiry,
          }),
        );
      } else if (action == 'rotate' && fixture.rotations == 0) {
        fixture.rotations++;
        fixture.currentToken = Fixture.successorToken;
        response.write(
          jsonEncode({
            'token': fixture.currentToken,
            'expiresAt': fixture.expiry,
          }),
        );
      } else if (action == 'logout') {
        await fixture.revoke(fixture.currentToken);
        response.statusCode = HttpStatus.noContent;
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
    final origin = Uri.parse('https://127.0.0.1:${server.port}');
    final key = 'bear_native_session_v2_${origin.origin}';
    const legacy = 'bear_api_token_';
    final trust = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(authority);
    HttpClient createClient() {
      final client = _SocketClientFactory().createHttpClient(trust);
      client.findProxy = (_) => 'DIRECT';
      return client;
    }

    // A direct unauthenticated request isolates TLS/platform failures from
    // session adoption and secure-storage errors. It must not issue a token.
    final probe = createClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await probe.postUrl(
        origin.replace(path: '/api/client/session/identity'),
      );
      request.followRedirects = false;
      request.contentLength = 0;
      final response = await request.close();
      expect(response.statusCode, HttpStatus.unauthorized);
      await response.drain<void>();
    } finally {
      probe.close(force: true);
    }
    expect(sessionCalls, ['identity']);
    sessionCalls.clear();
    debugPrint('BT_NATIVE_TLS_PREFLIGHT_PASS: $platform');

    NativeSessionOwner makeOwner() => NativeSessionOwner.withHttp(
      origin: origin,
      platform: platform,
      storage: storage,
      prefs: prefs,
      createClient: createClient,
    );
    BookingTransport bindBooking(String id, String token) {
      expectSync(id, Fixture.account);
      expectSync(token, fixture.currentToken);
      return QuotedBookingHttp(
        origin.replace(path: '/api/booking'),
        token,
        createClient: createClient,
      ).call;
    }

    TrailStore makeStore(NativeSessionOwner sessionOwner) => TrailStore(
      gateway: fixture,
      prefs: prefs,
      storage: storage,
      nativeSessionOwner: sessionOwner,
      nativeLogin: fixture.login,
      quotedBookingFactory: (id, token) => BookingRecoveryJournal.secure(
        client: QuotedBookingClient(bindBooking(id, token)),
        accountId: id,
        environment: 'isolated-native-ci',
        storage: storage,
      ),
      bookingHistoryTransportFactory: bindBooking,
    );
    var owner = makeOwner();
    var store = makeStore(owner);
    addTearDown(() => store.dispose());
    expect(await storage.containsKey(key: legacy), isFalse);
    expect(await storage.containsKey(key: key), isFalse);
    expect(await store.initialize(), isTrue);
    expect(store.user, isNull);
    expect(store.demo, isFalse);

    // The HTTPS server must independently confirm both the platform and
    // exact deadline before the issued token can activate secure storage.
    // Each negative case has a distinct synthetic server session.
    final http = NativeSessionHttp(origin, createClient: createClient);
    for (final mismatch in ['platform', 'deadline']) {
      final rejectedToken = List.filled(
        64,
        mismatch == 'platform' ? 'c' : 'd',
      ).join();
      fixture.currentToken = rejectedToken;
      fixture.active = true;
      wrongIdentityPlatform = mismatch == 'platform';
      expect(
        await store.authenticateIssued(() async {
          return {
            'token': rejectedToken,
            'expiresAt': fixture.expiry + (mismatch == 'deadline' ? 1 : 0),
          };
        }),
        isFalse,
      );
      wrongIdentityPlatform = false;
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(owner.current, isNull);
      expect(fixture.active, isFalse);
      expect(await storage.containsKey(key: key), isFalse);
      expect(await storage.containsKey(key: legacy), isFalse);
      expect(await prefs.getString('${key}_restore'), 'blocked');
      expect(sessionCalls, ['identity', 'logout']);
      expect(await http.identity(rejectedToken, platform: platform), isNull);
      expect(sessionCalls, ['identity', 'logout', 'identity']);
      expect(fixture.actions, isEmpty);
      sessionCalls.clear();
    }
    expect(fixture.verifications, 2);
    expect(fixture.revocations, 2);
    debugPrint('BT_NATIVE_IDENTITY_REJECTION_TLS_PASS: $platform');

    expect(
      await store.authenticateIssued(() async {
        final record = await fixture.login(
          email: 'quoted@example.invalid',
          password: 'synthetic-fixture',
          register: false,
        );
        return {'token': record.token, 'expiresAt': record.expiresAt};
      }),
      isTrue,
      reason: 'Session error: ${store.error}; requests: $sessionCalls',
    );
    expect(store.bookingHistorySession, isNotNull);
    expect(fixture.verifications, 3);
    expect(sessionCalls, ['identity']);
    debugPrint('BT_NATIVE_IDENTITY_TLS_PASS: $platform');
    expect(owner.current?.accountId, Fixture.account);
    expect(await storage.containsKey(key: legacy), isFalse);
    expect(await storage.containsKey(key: key), isTrue);
    expect(await prefs.getString('${key}_restore'), 'active');
    debugPrint('BT_QUOTED_FLOW: verified native session persisted');

    // Rotate through the real TLS owner, preserving the verified deadline
    // and invalidating the original UI handle before binding the successor.
    final original = owner.current!;
    final originalHistory = store.bookingHistorySession!;
    expect(await store.rotateNativeSession(), isTrue);
    expect(owner.isCurrent(original), isFalse);
    expect(owner.current?.accountId, Fixture.account);
    expect(owner.current?.expiresAt, fixture.expiry);
    expect(owner.current?.token == Fixture.successorToken, isTrue);
    expect(fixture.rotations, 1);
    expect(fixture.verifications, 4);
    expect(store.bookingHistorySession, isNotNull);
    expect(identical(store.bookingHistorySession, originalHistory), isFalse);
    await expectLater(
      store.loadBookingHistory(originalHistory),
      throwsStateError,
    );
    expect(fixture.actions, isEmpty);
    final saved =
        jsonDecode((await storage.read(key: key))!) as Map<String, dynamic>;
    expect(saved['token'] == Fixture.successorToken, isTrue);
    expect(saved['expiresAt'], fixture.expiry);
    expect(await prefs.getString('${key}_restore'), 'active');
    expect(await http.identity(Fixture.token, platform: platform), isNull);
    expect(sessionCalls, ['identity', 'rotate', 'identity', 'identity']);
    debugPrint('BT_NATIVE_ROTATE_TLS_PASS: $platform');

    // Recreate the store and its sole owner before mounting the UI. The
    // successor must be read back from real platform storage and independently
    // verified over TLS; neither the retired bearer nor old UI handle is reused.
    final rotatedHistory = store.bookingHistorySession!;
    final previousStore = store;
    previousStore.dispose();
    owner = makeOwner();
    store = makeStore(owner);
    expect(owner.current, isNull);
    expect(store.user, isNull);
    expect(await store.initialize(), isTrue);
    expect(owner.current?.token == Fixture.successorToken, isTrue);
    expect(owner.current?.accountId, Fixture.account);
    expect(owner.current?.expiresAt, fixture.expiry);
    expect(fixture.verifications, 5);
    expect(sessionCalls, [
      'identity',
      'rotate',
      'identity',
      'identity',
      'identity',
    ]);
    expect(store.bookingHistorySession, isNotNull);
    expect(identical(store.bookingHistorySession, rotatedHistory), isFalse);
    await expectLater(
      store.loadBookingHistory(rotatedHistory),
      throwsStateError,
    );
    expect(fixture.actions, isEmpty);
    debugPrint('BT_NATIVE_RESTORE_TLS_PASS: $platform');
    final retiredBooking = QuotedBookingHttp(
      origin.replace(path: '/api/booking'),
      Fixture.token,
      createClient: createClient,
    );
    await expectLater(
      retiredBooking.call('getRentalCalendar', {
        'carId': '1',
        'startDay': '2027-04-01',
        'endDay': '2027-05-01',
      }),
      throwsStateError,
    );
    expect(fixture.actions, isEmpty);
    // Verify the successor bearer can read a complete calendar over the
    // same HTTPS transport before testing asynchronous calendar rendering.
    final probeToday = DateTime.now().toUtc().add(const Duration(hours: 6));
    final probeMonth = DateTime.utc(probeToday.year, probeToday.month + 1);
    final probeEnd = DateTime.utc(probeMonth.year, probeMonth.month + 1);
    final calendarProbe = QuotedBookingClient(
      bindBooking(Fixture.account, Fixture.successorToken),
    );
    final probeDays = await calendarProbe.getRentalCalendar(
      carId: '1',
      startDay: TrailEngine.dateKey(probeMonth),
      endDay: TrailEngine.dateKey(probeEnd),
    );
    expect(probeDays.length, probeEnd.difference(probeMonth).inDays);
    expect(probeDays[TrailEngine.dateKey(probeMonth)], isTrue);
    expect(
      probeDays[TrailEngine.dateKey(probeMonth.add(const Duration(days: 7)))],
      isFalse,
    );
    expect(bookingErrors, isEmpty);
    expect(fixture.actions, ['getRentalCalendar']);
    fixture.actions.clear();
    debugPrint('BT_NATIVE_BOOKING_CALENDAR_PREFLIGHT_PASS: $platform');
    await tester.pumpWidget(app.BearTrail(store: store));
    await tester.pumpAndSettle();

    final today = DateTime.now().toUtc().add(const Duration(hours: 6));
    final start = TrailEngine.dateKey(
      DateTime.utc(today.year, today.month + 1, 10),
    );
    final end = TrailEngine.dateKey(
      DateTime.utc(today.year, today.month + 1, 13),
    );
    await helpers.openFirstCar(tester, store);
    expect(fixture.legacyAvailabilityCalls, 0);
    final blockedDay = TrailEngine.dateKey(
      DateTime.utc(today.year, today.month + 1, 8),
    );
    await helpers.chooseDates(
      tester,
      store,
      start,
      end,
      blockedDay: blockedDay,
    );
    await helpers.waitUntil(tester, () => !store.busy);
    final calendarActions = fixture.actions
        .takeWhile((a) => a == 'getRentalCalendar')
        .toList();
    expect(calendarActions, isNotEmpty);
    expect(fixture.actions, [...calendarActions, 'getRentalAvailability']);
    debugPrint('BT_NATIVE_SHARED_CALENDAR_PASS: $platform');
    expect(fixture.quote, isNull);
    expect(fixture.reservation, isNull);
    final book = find.widgetWithText(FilledButton, store.t('book'));
    await helpers.scrollToVehicleControl(tester, book);
    await tester.tap(book);
    // Network I/O may be pending even when no Flutter frame is scheduled.
    final serverConfirm = find.byKey(const Key('quoted-server-confirm'));
    await helpers.waitUntil(tester, () => serverConfirm.evaluate().isNotEmpty);
    expect(fixture.actions, [
      ...calendarActions,
      'getRentalAvailability', // Date selection, read-only.
      'getRentalAvailability', // Fresh preflight before quote.
      'quoteRental',
    ]);
    expect(fixture.quote!['startDay'], start);
    expect(fixture.quote!['endDay'], end);
    expect(fixture.reservation, isNull);
    expect(find.text('31500.75 KGS'), findsOneWidget);
    await tester.tap(find.byKey(const Key('quoted-server-confirm')));
    await helpers.waitUntil(
      tester,
      () => find.text(store.t('booked')).evaluate().isNotEmpty,
    );
    expect(fixture.actions, [
      ...calendarActions,
      'getRentalAvailability',
      'getRentalAvailability',
      'quoteRental',
      'reserveRental',
      'getReservation',
    ]);
    expect(fixture.reservation!['status'], 'pending');
    expect(find.text(store.t('booked')), findsOneWidget);
    await tester.tap(find.text(store.t('quoteResultSeen')));
    await helpers.waitUntil(tester, () => !store.busy);
    expect(fixture.legacyAvailabilityCalls, 0);
    debugPrint('BT_QUOTED_FLOW: exact server quote accepted and reserved');

    // The production screen uses a Material AppBar on both platforms.
    // pageBack() searched for a Cupertino widget in native CI.
    final back = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(BackButton),
    );
    final visibleBack = back.hitTestable();
    expect(visibleBack, findsOneWidget);
    await tester.tap(visibleBack);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar).hitTestable(), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(store.t('orders')),
      ),
    );
    await helpers.waitUntil(tester, () => !store.busy);
    Future<void> tapHistory(String key) async {
      final control = find.byKey(Key(key));
      await helpers.scrollToControl(tester, control, find.byType(OrdersView));
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tapHistory('history-load');
    final id = fixture.reservation!['id'];
    await helpers.waitUntil(
      tester,
      () => find.byKey(Key('history-select-$id')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('31500.75 KGS'), findsOneWidget);
    await tapHistory('history-select-$id');
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    await tapHistory('history-inspect');
    final cancelConfirm = find.byKey(const Key('history-confirm-cancel'));
    await helpers.waitUntil(tester, () => cancelConfirm.evaluate().isNotEmpty);
    expect(fixture.actions.last, 'getReservation');
    await tapHistory('history-confirm-cancel');
    await helpers.waitUntil(
      tester,
      () => find.text(store.t('historyCheckAgain')).evaluate().isNotEmpty,
    );
    expect(fixture.reservation!['status'], 'cancelled');
    expect(find.text(store.t('historyCheckAgain')), findsOneWidget);
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    await tapHistory('history-inspect');
    await helpers.waitUntil(
      tester,
      () => find.textContaining(store.t('cancelled')).evaluate().isNotEmpty,
    );
    expect(fixture.actions.last, 'getReservation');
    expect(
      fixture.actions.where((a) => a == 'cancelReservation'),
      hasLength(1),
    );
    expect(find.textContaining(store.t('cancelled')), findsOneWidget);
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    expect(lostCancelReplies, 1);
    expect(bookingErrors, isEmpty);
    debugPrint('BT_NATIVE_BOOKING_WIRE_PASS: $platform');
    debugPrint('BT_QUOTED_FLOW: lost cancellation reply reconciled read-only');

    final priorSession = store.bookingHistorySession!;
    expect(await store.logout(), isTrue);
    await tester.pumpAndSettle();
    expect(store.bookingHistorySession, isNull);
    expect(find.byKey(const Key('history-load')), findsNothing);
    expect(find.textContaining('31500.75 KGS'), findsNothing);
    await expectLater(store.loadBookingHistory(priorSession), throwsStateError);
    expect(owner.current, isNull);
    expect(fixture.revocations, 3);
    expect(
      await http.identity(Fixture.successorToken, platform: platform),
      isNull,
    );
    expect(sessionCalls, [
      'identity',
      'rotate',
      'identity',
      'identity',
      'identity',
      'logout',
      'identity',
    ]);
    debugPrint('BT_NATIVE_LOGOUT_TLS_PASS: $platform');
    expect(fixture.active, isFalse);
    expect(await storage.containsKey(key: legacy), isFalse);
    expect(await storage.containsKey(key: key), isFalse);
    expect(await prefs.getString('${key}_restore'), 'blocked');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    debugPrint('BT_QUOTED_FLOW: logout invalidated open history');

    // Simulate a stale active marker and cached record after server revocation.
    // Only this disposable synthetic storage namespace is touched. A fresh
    // owner must reject the cached bearer via TLS and clean up before use.
    store.dispose();
    owner = makeOwner();
    store = makeStore(owner);
    await storage.write(key: key, value: jsonEncode(saved));
    await prefs.setString('${key}_restore', 'active');
    expect(await store.initialize(), isTrue);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(owner.current, isNull);
    expect(fixture.verifications, 5);
    expect(fixture.revocations, 3);
    expect(sessionCalls, [
      'identity',
      'rotate',
      'identity',
      'identity',
      'identity',
      'logout',
      'identity',
      'identity',
    ]);
    expect(await storage.containsKey(key: key), isFalse);
    expect(await storage.containsKey(key: legacy), isFalse);
    expect(await prefs.getString('${key}_restore'), 'blocked');
    debugPrint('BT_NATIVE_REVOKED_RESTORE_TLS_PASS: $platform');

    // A valid server session is not enough to restore a cached record
    // belonging to a different account. Do not revoke another account's
    // still-valid credential merely because this cached identity mismatches.
    final actionsBeforeMismatch = List<String>.of(fixture.actions);
    final callsBeforeMismatch = List<String>.of(sessionCalls);
    final mismatchedToken = List.filled(64, 'e').join();
    fixture.currentToken = mismatchedToken;
    fixture.active = true;
    store.dispose();
    owner = makeOwner();
    store = makeStore(owner);
    await storage.write(
      key: key,
      value: jsonEncode({
        ...saved,
        'token': mismatchedToken,
        'accountId': 'different-ci-account',
      }),
    );
    await prefs.setString('${key}_restore', 'active');
    expect(await store.initialize(), isTrue);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(owner.current, isNull);
    expect(await storage.containsKey(key: key), isFalse);
    expect(await storage.containsKey(key: legacy), isFalse);
    expect(await prefs.getString('${key}_restore'), 'blocked');
    expect(sessionCalls, [...callsBeforeMismatch, 'identity']);
    expect(fixture.verifications, 6);
    expect(fixture.revocations, 3);
    expect(fixture.actions, actionsBeforeMismatch);
    final stillValid = await http.identity(mismatchedToken, platform: platform);
    expect(stillValid?.accountId, Fixture.account);
    // Explicitly clean up the disposable fixture credential, not the cache.
    await http.logout(mismatchedToken);
    expect(fixture.active, isFalse);
    expect(fixture.revocations, 4);
    expect(fixture.actions, actionsBeforeMismatch);
    expect(sessionCalls, [
      ...callsBeforeMismatch,
      'identity',
      'identity',
      'logout',
    ]);
    debugPrint('BT_NATIVE_ACCOUNT_MISMATCH_RESTORE_TLS_PASS: $platform');

    // A rejected cached deadline or a transient identity outage must also
    // fail closed without revoking the unverified cached bearer.
    for (final failure in ['deadline', 'unavailable']) {
      final cachedToken = List.filled(
        64,
        failure == 'deadline' ? 'f' : '1',
      ).join();
      final callsBefore = List<String>.of(sessionCalls);
      final revocationsBefore = fixture.revocations;
      fixture.currentToken = cachedToken;
      fixture.active = true;
      identityUnavailable = failure == 'unavailable';
      store.dispose();
      owner = makeOwner();
      store = makeStore(owner);
      await storage.write(
        key: key,
        value: jsonEncode({
          ...saved,
          'token': cachedToken,
          'expiresAt': fixture.expiry + (failure == 'deadline' ? 1 : 0),
        }),
      );
      await prefs.setString('${key}_restore', 'active');
      expect(await store.initialize(), isFalse);
      expect(store.error, 'networkError');
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(owner.current, isNull);
      expect(await storage.containsKey(key: key), isFalse);
      expect(await storage.containsKey(key: legacy), isFalse);
      expect(await prefs.getString('${key}_restore'), 'blocked');
      expect(sessionCalls, [...callsBefore, 'identity']);
      expect(fixture.revocations, revocationsBefore);
      expect(fixture.actions, actionsBeforeMismatch);

      identityUnavailable = false;
      // A retry loads only the guest catalog; the rejected cache is gone.
      expect(await store.initialize(), isTrue);
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(sessionCalls, [...callsBefore, 'identity']);
      final verified = await http.identity(cachedToken, platform: platform);
      expect(verified?.accountId, Fixture.account);
      expect(verified?.expiresAt, fixture.expiry);
      await http.logout(cachedToken);
      expect(fixture.active, isFalse);
      expect(fixture.revocations, revocationsBefore + 1);
      expect(fixture.actions, actionsBeforeMismatch);
      expect(sessionCalls, [...callsBefore, 'identity', 'identity', 'logout']);
    }
    expect(bookingErrors, isEmpty);
    debugPrint('BT_NATIVE_UNVERIFIED_RESTORE_TLS_PASS: $platform');
  });
}
