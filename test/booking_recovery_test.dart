import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 11);
  final terms = RentalTerms(
    id: 'synthetic-request', carId: 'synthetic-car',
    startDay: '2027-02-20', endDay: '2027-02-23',
  );
  late Map<String, String> records;
  late List<String> actions;
  late bool loseReply;
  late bool failRead;
  late QuotedBookingClient client;

  setUp(() {
    records = {};
    actions = [];
    loseReply = false;
    failRead = false;
    client = QuotedBookingClient((action, input) async {
      actions.add(action);
      if (action == 'quoteRental') {
        return {
          'id': terms.id, 'dailyRateMinor': 1000000, 'totalMinor': 3000000,
          'currency': 'KGS', 'policyRevision': 1,
          'expiresAt': now.millisecondsSinceEpoch ~/ 1000 + 300,
        };
      }
      if (action == 'reserveRental') {
        expect(records.values.single, contains(terms.id));
        if (loseReply) throw StateError('lost_reply');
        return {'accepted': true};
      }
      expect(action, 'getReservation');
      expect(input, {'id': terms.id});
      if (failRead) throw StateError('unavailable');
      return {
        ...terms.toInput(), 'currency': 'KGS', 'totalMinor': 3000000,
        'status': 'cancelled',
      };
    }, clock: () => now);
  });

  BookingRecoveryJournal journal({
    String account = 'synthetic-account',
    String environment = 'fixture',
    bool failWrite = false,
  }) => BookingRecoveryJournal(
    client: client, accountId: account, environment: environment,
    read: (key) async => records[key],
    write: (key, value) async {
      if (failWrite) throw StateError('storage_unavailable');
      records[key] = value;
    },
    remove: (key) async { records.remove(key); },
  );

  Future<BookingJson> submit(BookingRecoveryJournal j, RentalQuote q) =>
      j.submit(q, acceptedTotalMinor: q.totalMinor, acceptedCurrency: q.currency);

  test('lost reply and restart recover original key without another write', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final restarted = journal();
    await expectLater(restarted.acknowledge(), throwsStateError);
    failRead = true;
    await expectLater(restarted.recover(), throwsStateError);
    expect(records, hasLength(1));
    await expectLater(submit(restarted, q), throwsStateError);
    failRead = false;
    final result = await restarted.recover();
    expect(result?['status'], 'cancelled');
    expect(records, hasLength(1));
    await restarted.acknowledge();
    expect(records, isEmpty);
    expect(actions, [
      'quoteRental', 'reserveRental', 'getReservation', 'getReservation',
    ]);
  });

  test('protected storage failure prevents reservation write', () async {
    final q = await client.quote(terms);
    await expectLater(submit(journal(failWrite: true), q), throwsStateError);
    expect(actions, ['quoteRental']);
    expect(records, isEmpty);
  });

  test('account and environment isolation preserve unresolved records', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    expect(await journal(account: 'other-account').recover(), isNull);
    expect(await journal(environment: 'other-environment').recover(), isNull);
    expect(records, hasLength(1));
    expect(actions, ['quoteRental', 'reserveRental']);
  });

  test('concurrent submit blocked and result retained until acknowledged', () async {
    final q = await client.quote(terms);
    final j = journal();
    final first = submit(j, q);
    await expectLater(submit(j, q), throwsStateError);
    expect((await first)['status'], 'cancelled');
    expect(records, hasLength(1));
    await j.acknowledge();
    expect(records, isEmpty);
    expect(actions, ['quoteRental', 'reserveRental', 'getReservation']);
  });

  test('corrupt record fails closed without read or overwrite at server', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    records[records.keys.single] = '{"version":99}';
    await expectLater(journal().recover(), throwsStateError);
    await expectLater(submit(journal(), q), throwsStateError);
    expect(records.values.single, '{"version":99}');
    expect(actions, ['quoteRental', 'reserveRental']);
  });
}
