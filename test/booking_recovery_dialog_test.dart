import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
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
})> fixture() async {
  FlutterSecureStorage.setMockInitialValues({});
  final now = DateTime.utc(2026, 12, 11);
  final terms = RentalTerms(
    id: 'synthetic-request',
    carId: 'synthetic-car',
    startDay: '2027-02-20',
    endDay: '2027-02-21',
  );
  final records = <String, String>{};
  final actions = <String>[];
  final client = QuotedBookingClient((action, input) async {
    actions.add(action);
    if (action == 'quoteRental') {
      return {
        'id': terms.id,
        'dailyRateMinor': 1050025,
        'totalMinor': 1050025,
        'currency': 'KGS',
        'policyRevision': 1,
        'expiresAt': now.millisecondsSinceEpoch ~/ 1000 + 300,
      };
    }
    if (action == 'reserveRental') throw StateError('lost_reply');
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
    read: (key) async => records[key],
    write: (key, value) async { records[key] = value; },
    remove: (key) async { records.remove(key); },
  );
  final quote = await client.quote(terms);
  await expectLater(journal().submit(
    quote,
    acceptedTotalMinor: quote.totalMinor,
    acceptedCurrency: quote.currency,
  ), throwsStateError);
  final store = TrailStore(
    gateway: _FixtureGateway(),
    prefs: _FixturePreferences(),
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

Future<void> openRecovery(WidgetTester tester, TrailStore store) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: OrdersView(store: store))));
  await tester.tap(find.byKey(const Key('open-booking-recovery')));
  await tester.pumpAndSettle();
  expect(find.text('10500.25 KGS'), findsOneWidget);
}

void main() {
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
