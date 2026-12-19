import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/core/visibility_session.dart';
import 'package:bear_trail/features/profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixtureGateway implements Gateway {
  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    if (action == 'login') return {'token': 'synthetic-session'};
    if (action == 'snapshot' && token == 'synthetic-session') {
      return {
        'user': {'id': 'synthetic-account', 'role': 'client'},
        'orders': [],
        'routes': [
          {'id': 'synthetic-route', 'active': true},
        ],
      };
    }
    throw StateError('unexpected_fixture_call');
  }
}

class _FixturePreferences implements SharedPreferencesAsync {
  final values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<({
  TrailStore store,
  Map<String, String> records,
  List<String> actions,
})> fixture({
  String? routeId,
  VisibilitySession? visibility,
  void Function()? onRead,
  void Function()? onWrite,
  void Function()? onQuote,
  bool seedUnresolved = true,
}) async {
  FlutterSecureStorage.setMockInitialValues({});
  final now = DateTime.utc(2026, 12, 11);
  final terms = RentalTerms(
    id: 'synthetic-request',
    carId: 'synthetic-car',
    routeId: routeId,
    startDay: '2027-02-20',
    endDay: '2027-02-21',
  );
  final records = <String, String>{};
  final actions = <String>[];
  final client = QuotedBookingClient((action, input) async {
    actions.add(action);
    if (action == 'getRentalAvailability') {
      expect(input, {
        'carId': terms.carId,
        'startDay': terms.startDay,
        'endDay': terms.endDay,
      });
      return {'available': true};
    }
    if (action == (routeId == null ? 'quoteRental' : 'quoteRouteRental')) {
      onQuote?.call();
      return {
        'id': input['id'],
        'dailyRateMinor': 1050025,
        'totalMinor': 1050025,
        'currency': 'KGS',
        'policyRevision': 1,
        'expiresAt': now.millisecondsSinceEpoch ~/ 1000 + 300,
      };
    }
    if (action == (routeId == null ? 'reserveRental' : 'reserveRouteRental')) {
      throw StateError('lost_reply');
    }
    expect(input, {'id': terms.id});
    if (action == 'abandonReservation') {
      return {'id': terms.id, 'status': 'abandoned'};
    }
    expect(action, 'getReservation');
    return {
      ...terms.toInput(),
      'currency': 'KGS',
      'totalMinor': 1050025,
      'status': 'pending',
    };
  }, clock: () => now);
  BookingRecoveryJournal journal() => BookingRecoveryJournal(
    client: client,
    accountId: 'synthetic-account',
    environment: 'fixture',
    read: (key) async {
      onRead?.call();
      return records[key];
    },
    write: (key, value) async {
      records[key] = value;
      onWrite?.call();
    },
    remove: (key) async { records.remove(key); },
  );
  if (seedUnresolved) {
    final quote = await client.quote(terms);
    await expectLater(journal().submit(
      quote,
      acceptedTotalMinor: quote.totalMinor,
      acceptedCurrency: quote.currency,
    ), throwsStateError);
  }
  final store = TrailStore(
    gateway: _FixtureGateway(),
    prefs: _FixturePreferences(),
    visibility: visibility,
    quotedBookingFactory: (account, token) {
      expect(account, 'synthetic-account');
      expect(token, 'synthetic-session');
      return journal();
    },
  );
  expect(await store.authenticate('fixture@example.invalid', 'synthetic'), isTrue);
  actions.clear();
  return (store: store, records: records, actions: actions);
}

Future<void> openRecovery(WidgetTester tester, TrailStore store, {bool ios = false}) async {
  await tester.pumpWidget(MaterialApp(
    theme: ios ? ThemeData(platform: TargetPlatform.iOS) : null,
    home: Scaffold(body: OrdersView(store: store)),
  ));
  await tester.tap(find.byKey(const Key('open-booking-recovery')));
  await tester.pumpAndSettle();
  expect(find.text('10500.25 KGS'), findsOneWidget);
}

void main() {
  for (final phase in ['inspection', 'quote', 'confirmation', 'read', 'write']) {
    test('iOS route expiry during $phase blocks a new reservation', () async {
      var now = 0;
      var reads = 0;
      var confirmations = 0;
      var writes = 0;
      void expire(String at) {
        if (phase == at) now = 60000;
      }

      final visibility = VisibilitySession(
        VisibilityPlatform.ios,
        (platform) async => {
          'platform': platform.name,
          'revision': 1,
          'issuedAt': 0,
          'expiresAt': 60000,
          'ids': ['routes', 'synthetic-route'],
        },
        monotonicMs: () => now,
      );
      final f = await fixture(
        routeId: 'synthetic-route',
        visibility: visibility,
        seedUnresolved: false,
        onRead: () => expire(++reads == 1 ? 'inspection' : 'read'),
        onQuote: () => expire('quote'),
        onWrite: () {
          writes++;
          expire('write');
        },
      );
      addTearDown(f.store.dispose);
      await f.store.resumeVisibility();
      final result = await f.store.requestQuotedRental(
        carId: 'synthetic-car',
        routeId: 'synthetic-route',
        startDay: '2027-02-20',
        endDay: '2027-02-21',
        mode: 'self',
        extras: const [],
        confirm: (_) async {
          confirmations++;
          expire('confirmation');
          return true;
        },
      );
      expect(result, isNull);
      expect(f.store.error, 'forbidden');
      expect(f.records, isEmpty);
      expect(f.actions, phase == 'inspection' ? <String>[] : ['getRentalAvailability', 'quoteRouteRental']);
      expect(confirmations, phase == 'inspection' || phase == 'quote' ? 0 : 1);
      expect(writes, phase == 'write' ? 1 : 0);
    });
  }

  testWidgets('closing a route disables retry but preserves recovery options', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(750, 1334);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var ids = ['routes', 'synthetic-route'];
    var revision = 1;
    final visibility = VisibilitySession(
      VisibilityPlatform.ios,
      (platform) async => {
        'platform': platform.name,
        'revision': revision,
        'issuedAt': 0,
        'expiresAt': 60000,
        'ids': ids,
      },
    );
    final f = await fixture(routeId: 'synthetic-route', visibility: visibility);
    addTearDown(f.store.dispose);
    await f.store.resumeVisibility();
    final view = (await f.store.inspectQuotedRecovery())!;
    final original = Map.of(f.records);
    await openRecovery(tester, f.store, ios: true);
    final retry = find.byKey(const Key('recovery-retry'));
    final confirm = find.byKey(const Key('recovery-confirm-action'));
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    ids = ['routes'];
    revision++;
    await f.store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    expect(find.text(f.store.t('quoteRouteClosed')), findsWidgets);
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog).last,
      matching: find.text('Закрыть'),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(retry).onPressed, isNull);
    expect(await f.store.resolveQuotedRecovery(view, QuotedRecoveryAction.retry), isNull);
    expect(f.store.error, 'forbidden');
    expect(f.actions, isEmpty);
    expect(f.records, original);
    await tester.pumpAndSettle();
    final abandon = find.byKey(const Key('recovery-abandon'));
    await tester.ensureVisible(abandon);
    await tester.pumpAndSettle();
    await tester.tap(abandon);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(f.actions, ['abandonReservation']);
    expect(f.records, original);
    await tester.tap(find.byKey(const Key('recovery-acknowledge')));
    await tester.pumpAndSettle();
    expect(f.records, isEmpty);
    f.store.suspendVisibility();
    await tester.pumpWidget(const SizedBox());
  });

  test('route expiry during secure read blocks replay but allows status check', () async {
    var now = 0;
    var expireOnRead = false;
    final visibility = VisibilitySession(
      VisibilityPlatform.ios,
      (platform) async => {
        'platform': platform.name,
        'revision': 1,
        'issuedAt': 0,
        'expiresAt': 60000,
        'ids': ['routes', 'synthetic-route'],
      },
      monotonicMs: () => now,
    );
    final f = await fixture(
      routeId: 'synthetic-route',
      visibility: visibility,
      onRead: () {
        if (expireOnRead) now = 60000;
      },
    );
    addTearDown(f.store.dispose);
    await f.store.resumeVisibility();
    final view = (await f.store.inspectQuotedRecovery())!;
    final original = Map.of(f.records);
    expect(f.store.canRetryQuotedRecovery(view), isTrue);
    // Still open: simulate a lost reply, leaving the same intent unresolved.
    await f.store.resolveQuotedRecovery(view, QuotedRecoveryAction.retry);
    expect(f.actions, ['reserveRouteRental']);
    expect(f.records, original);
    f.actions.clear();
    expireOnRead = true;
    expect(await f.store.resolveQuotedRecovery(view, QuotedRecoveryAction.retry), isNull);
    expect(f.store.error, 'forbidden');
    expect(f.actions, isEmpty);
    expect(f.records, original);
    final status = await f.store.resolveQuotedRecovery(view, QuotedRecoveryAction.check);
    expect(status?['status'], 'pending');
    expect(f.actions, ['getReservation']);
    expect(f.records, original);
    expect(await f.store.acknowledgeRecoveredBooking(view), isTrue);
    expect(f.records, isEmpty);
  });

  test('recovery without a route still permits an explicit replay', () async {
    final f = await fixture();
    addTearDown(f.store.dispose);
    final view = (await f.store.inspectQuotedRecovery())!;
    expect(f.store.canRetryQuotedRecovery(view), isTrue);
    await f.store.resolveQuotedRecovery(view, QuotedRecoveryAction.retry);
    expect(f.actions, ['reserveRental']);
    expect(f.records, hasLength(1));
  });

  testWidgets('check is read-only and result must be acknowledged', (tester) async {
    final f = await fixture();
    addTearDown(f.store.dispose);
    await openRecovery(tester, f.store);
    expect(f.actions, isEmpty);
    await tester.tap(find.byKey(const Key('recovery-check')));
    await tester.pumpAndSettle();
    expect(find.text('Заявка зарегистрирована'), findsOneWidget);
    expect(f.actions, ['getReservation']);
    expect(f.records, hasLength(1));
    await tester.tap(find.byKey(const Key('recovery-acknowledge')));
    await tester.pumpAndSettle();
    expect(f.records, isEmpty);
    expect(f.actions, ['getReservation']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing retry confirmation sends nothing; abandon needs consent', (tester) async {
    final f = await fixture();
    addTearDown(f.store.dispose);
    await openRecovery(tester, f.store);
    await tester.tap(find.byKey(const Key('recovery-retry')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog).last,
      matching: find.text('Закрыть'),
    ));
    await tester.pumpAndSettle();
    expect(f.actions, isEmpty);
    await tester.tap(find.byKey(const Key('recovery-abandon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recovery-confirm-action')));
    await tester.pumpAndSettle();
    expect(find.text('Отказ от заявки подтверждён'), findsOneWidget);
    expect(f.actions, ['abandonReservation']);
    expect(f.records, hasLength(1));
    await tester.tap(find.byKey(const Key('recovery-acknowledge')));
    await tester.pumpAndSettle();
    expect(f.records, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
