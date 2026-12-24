import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Prefs implements SharedPreferencesAsync {
  final values = <String, String>{};
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async => values[key] = value;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Headers implements HttpHeaders {
  final values = <String, String>{};
  @override
  ContentType? contentType = ContentType.json;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => values[name.toLowerCase()];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Reply extends Stream<List<int>> implements HttpClientResponse {
  _Reply(this.statusCode, Json? body)
    : bytes = body == null ? [] : utf8.encode(jsonEncode(body));
  final List<int> bytes;
  @override
  final int statusCode;
  @override
  final headers = _Headers()..set('Cache-Control', 'private, no-store');
  @override
  int get contentLength => bytes.length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Request implements HttpClientRequest {
  _Request(this.uri, this.api);
  final _Fixture api;
  @override
  final Uri uri;
  @override
  bool followRedirects = true;
  @override
  int contentLength = 0;
  @override
  final headers = _Headers();
  final bytes = <int>[];
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async => api.handle(this);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Client implements HttpClient {
  _Client(this.api);
  final _Fixture api;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> postUrl(Uri uri) async => _Request(uri, api);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

// The UI exercises the real request encoders and response decoders, without
// any external traffic, customer information or OS credential storage.
class _Fixture {
  _Fixture(this.platform);
  final String platform;
  final origin = Uri.parse('https://fixture.invalid');
  final personalKey = 'BT${'-1234abcd' * 4}';
  bool malformedKey = false;
  bool closed = false;
  bool rateLimited = false;
  int creates = 0;
  int verifies = 0;
  final bearer = 'b' * 64;
  final expiresAt = DateTime.now().millisecondsSinceEpoch + 900000;
  final prefs = _Prefs();
  final actions = <String>[];
  Json? reservation;
  bool revoked = false;
  bool failSend = false;

  TrailStore make() => TrailStore(
    gateway: CommercialApi(
      origin: origin,
      platform: platform,
      createClient: () => _Client(this),
    ),
    prefs: prefs,
  );

  _Reply handle(_Request request) {
    expect(request.uri.origin, origin.origin);
    expect(request.followRedirects, isFalse);
    expect(request.contentLength, request.bytes.length);
    final path = request.uri.path;
    final data = request.bytes.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(request.bytes)) as Json;
    final authorization = request.headers.value('Authorization');
    final identity = {
      'platform': platform,
      'expiresAt': expiresAt,
      'accountId': 'account-1',
    };
    expect(request.uri.hasQuery, isFalse);
    expect(request.uri.path.contains(personalKey), isFalse);
    if (path.endsWith('/create-key') || path.endsWith('/verify-key')) {
      expect(authorization, isNull);
      expect(request.headers.value('X-BearTrail-Platform'), platform);
      expect(request.headers.value('Cache-Control'), 'no-store');
      if (rateLimited) return _Reply(429, {'error': 'rate_limited'});
      if (path == '/api/client/session/create-key') {
        creates++;
        expect(data, isEmpty);
        if (failSend) return _Reply(503, {'error': 'service_unavailable'});
        return _Reply(201, {'key': malformedKey ? 'broken' : personalKey});
      }
      verifies++;
      expect(path, '/api/client/session/verify-key');
      expect(data.keys, ['key']);
      if (data['key'] != personalKey) {
        return _Reply(401, {'error': 'invalid_key'});
      }
      return _Reply(200, {...identity, 'token': bearer});
    }
    expect(authorization, 'Bearer $bearer');
    if (revoked) return _Reply(401, {'error': 'unauthenticated'});
    if (path == '/api/client/session/identity') return _Reply(200, identity);
    if (path == '/api/client/session/logout-all' ||
        path == '/api/client/session/logout') {
      actions.add(path);
      revoked = true;
      return _Reply(204, null);
    }
    expect(path, '/api/booking');
    final input = data['input'] as Json;
    final action = data['action'] as String;
    actions.add(action);
    switch (action) {
      case 'listVehicles':
        expect(input, isEmpty);
        if (closed) return _Reply(200, {'vehicles': []});
        return _Reply(200, {
          'vehicles': [
            {
              'id': '4runner-1',
              'name': 'Toyota 4Runner №1',
              'dailyRateMinor': 123400,
              'currency': 'KGS',
            },
          ],
        });
      case 'getRentalCalendar':
        final start = TrailEngine.parseDay(input['startDay']);
        final end = TrailEngine.parseDay(input['endDay']);
        return _Reply(200, {
          'days': [
            for (
              var day = start;
              day.isBefore(end);
              day = day.add(const Duration(days: 1))
            )
              {'day': TrailEngine.dateKey(day), 'available': true},
          ],
        });
      case 'getRentalAvailability':
        return _Reply(200, {'available': true});
      case 'quoteRental':
        return _Reply(200, {
          'id': input['id'],
          'dailyRateMinor': 123400,
          'currency': 'KGS',
          'totalMinor': 246800,
          'policyRevision': 1,
          'expiresAt': expiresAt ~/ 1000,
        });
      case 'reserveRental':
        expect(input['acceptedTotalMinor'], 246800);
        expect(input['acceptedCurrency'], 'KGS');
        reservation = {
          'platform': platform,
          'id': input['id'],
          'carId': input['carId'],
          'routeId': null,
          'startDay': input['startDay'],
          'endDay': input['endDay'],
          'status': 'pending',
          'dailyRateMinor': 123400,
          'currency': 'KGS',
          'totalMinor': 246800,
          'cancelledAt': null,
        };
        return _Reply(200, {'accepted': true});
      case 'getReservation':
        expect(input['id'], reservation!['id']);
        return _Reply(200, reservation);
      case 'listReservations':
        return _Reply(200, {
          'rows': [?reservation],
          'nextCursor': null,
        });
      case 'cancelReservation':
        expect(input['id'], reservation!['id']);
        reservation!['status'] = 'cancelled';
        reservation!['cancelledAt'] = DateTime.now().millisecondsSinceEpoch;
        return _Reply(200, {'cancelled': true});
      default:
        fail('Unexpected action $action');
    }
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('origin, platform and legacy writes fail closed', () async {
    for (final value in [
      'http://localhost',
      'https://test.invalid/rpc',
      'https://u@test.invalid',
    ]) {
      expect(
        () => CommercialApi(origin: Uri.parse(value), platform: 'ios'),
        throwsArgumentError,
      );
    }
    final api = _Fixture('ios')..failSend = true;
    final store = api.make();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.mutate('book', {}), isFalse);
    expect(await store.createKey(), isNull);
    expect(store.user, isNull);
    expect(store.cars.every((car) => car['rate'] == null), isTrue);
    expect(api.actions, isEmpty);
  });

  test('malformed keys and rate limits never create a session', () async {
    final api = _Fixture('ios')..malformedKey = true;
    final store = api.make();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.createKey(), isNull);
    expect(store.error, 'networkError');
    for (final key in [
      'bad',
      'a' * 128,
      'BT-${'a' * 31}',
      '${api.personalKey}?x',
    ]) {
      expect(await store.verifyKey(key), isFalse);
      expect(store.error, 'badKey');
    }
    expect(api.verifies, 0);
    api.rateLimited = true;
    expect(await store.verifyKey(api.personalKey), isFalse);
    expect(store.error, 'codeRateLimit');
    expect(await store.createKey(), isNull);
    expect(store.error, 'codeRateLimit');
    expect(store.user, isNull);
  });

  testWidgets(
    'empty inventory displays closed booking and contact instead of demo prices',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 1220);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Fixture('ios')..closed = true;
      final store = api.make();
      addTearDown(store.dispose);
      expect(await store.initialize(), isTrue);
      expect(await store.verifyKey(api.personalKey), isTrue);
      expect(store.cars, isEmpty);
      expect(store.user?['id'], 'account-1');
      await tester.pumpWidget(BearTrail(store: store));
      await tester.pumpAndSettle();
      for (final language in ['ru', 'en', 'ky']) {
        await store.preferences(language: language);
        await tester.pumpAndSettle();
        expect(find.text(store.t('onlineClosed')), findsOneWidget);
        expect(find.text(store.t('copyContact')), findsOneWidget);
        expect(find.text(store.t('book')), findsNothing);
        expect(find.textContaining(RegExp(r'\d\s*(?:KGS|сом)')), findsNothing);
      }
      expect(await store.logout(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'guest routes are informational and cannot bypass the car-only contract',
    () async {
      final fixture = _Fixture('ios');
      final store = fixture.make();
      addTearDown(store.dispose);
      expect(await store.initialize(), isTrue);
      final routes = store.list('routes');
      expect(routes, isNotEmpty);
      expect(
        routes.every(
          (route) => route['gpx'] == '' && !store.canOpenRoute(route['id']),
        ),
        isTrue,
      );
      expect(
        jsonEncode(routes),
        isNot(matches(RegExp('Тосор|Tosor', caseSensitive: false))),
      );
      final api = store.gateway as CommercialApi;
      final transport = api.booking(fixture.bearer);
      await expectLater(
        transport('quoteRouteRental', {
          'carId': '4runner-1',
          'startDay': '2027-01-01',
          'endDay': '2027-01-02',
          'id': 'request',
          'routeId': 'route1',
        }),
        throwsStateError,
      );
      expect(fixture.actions, isEmpty);
    },
  );

  test('after revocation history cannot be fetched or restored', () async {
    final api = _Fixture('android');
    final store = api.make();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    final personalKey = await store.createKey();
    expect(await store.verifyKey(personalKey!), isTrue);
    final old = store.bookingHistorySession!;
    api.revoked = true;
    await expectLater(
      store.loadBookingHistory(old),
      throwsA(isA<TrailError>()),
    );
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    final reopened = api.make();
    addTearDown(reopened.dispose);
    expect(await reopened.initialize(), isTrue);
    expect(reopened.user, isNull);
    expect(api.prefs.values.values.any((v) => v.contains(api.bearer)), isFalse);
  });

  for (final platform in ['android', 'ios']) {
    testWidgets(
      '$platform client signs in, quotes, books, cancels and signs out',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 812);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = _Fixture(platform);
        final store = api.make();
        addTearDown(store.dispose);
        expect(await store.initialize(), isTrue);
        await tester.pumpWidget(BearTrail(store: store));
        await tester.pumpAndSettle();
        Future<void> tap(Finder item) async {
          await tester.ensureVisible(item);
          await tester.pumpAndSettle();
          await tester.tap(item);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Профиль'));
        await tap(find.text('Войти'));
        expect(find.text('Демо-клиент'), findsNothing);
        if (platform == 'android') {
          await tap(find.byKey(const Key('login-create')));
          expect(find.text(api.personalKey), findsOneWidget);
          expect(api.creates, 1);
          expect(api.verifies, 0);
          expect(store.user, isNull);
          expect(find.text('Я сохранил ключ. Войти'), findsOneWidget);
          expect(find.byKey(const Key('login-copy')), findsOneWidget);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pumpAndSettle();
          expect(find.text(api.personalKey), findsNothing);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(find.text(api.personalKey), findsOneWidget);
        } else {
          final input = find.byKey(const Key('login-key'));
          expect(tester.widget<TextField>(input).obscureText, isTrue);
          await tester.enterText(input, 'BT${'-00000000' * 4}');
          await tap(find.byKey(const Key('login-submit')));
          expect(store.user, isNull);
          expect(store.error, 'badKey');
          expect(api.creates, 0);
          await tester.enterText(input, '  ${api.personalKey.toUpperCase()} ');
        }
        await tap(find.byKey(const Key('login-submit')));
        expect(find.text(api.personalKey), findsNothing);
        expect(
          api.prefs.values.values.any((item) => item.contains(api.personalKey)),
          isFalse,
        );
        final stored = await store.storage.readAll();
        expect(
          stored.values.any((item) => item.contains(api.personalKey)),
          isFalse,
        );
        expect(store.user?['id'], 'account-1');
        expect(store.cars.single['rate'], 1234);
        await tap(find.text('Автопарк').last);
        await tap(find.text('Toyota 4Runner №1').first);
        await tap(find.text('Выбрать даты'));
        await tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byIcon(Icons.chevron_right),
          ),
        );
        await tap(find.text('10'));
        await tap(find.text('12'));
        await tap(find.text('Подтвердить'));
        await tester.drag(find.byType(ListView).last, const Offset(0, -490));
        await tester.pumpAndSettle();
        await tap(find.text('Забронировать'));
        expect(api.actions, contains('quoteRental'));
        expect(api.reservation, isNull);
        expect(find.text('2468.00 KGS'), findsOneWidget);
        await tap(find.byKey(const Key('quoted-server-confirm')));
        expect(
          api.actions.where((action) => action == 'reserveRental'),
          hasLength(1),
        );
        await tap(find.text('Понятно'));
        await tap(find.text('Управлять бронированием'));
        await tap(find.byKey(const Key('history-inspect')));
        await tap(find.byKey(const Key('history-confirm-cancel')));
        expect(api.reservation?['status'], 'cancelled');
        await tap(find.text('Профиль'));
        final all = platform == 'ios';
        if (all) {
          await tap(find.text('Выйти везде'));
          await tap(find.widgetWithText(FilledButton, 'Выйти везде'));
        } else {
          await tap(find.text('Выйти'));
        }
        expect(
          api.actions.last,
          all ? '/api/client/session/logout-all' : '/api/client/session/logout',
        );
        expect(store.user, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
