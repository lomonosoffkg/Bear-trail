import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 11);
  late DateTime currentTime;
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
    currentTime = now;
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
    }, clock: () => currentTime);
  });

  BookingRecoveryJournal journal({
    String account = 'synthetic-account',
    String environment = 'fixture',
    bool failWrite = false,
    bool expireDuringRead = false,
    bool expireDuringWrite = false,
    bool failRemove = false,
  }) => BookingRecoveryJournal(
    client: client, accountId: account, environment: environment,
    read: (key) async {
      if (expireDuringRead) {
        currentTime = now.add(const Duration(minutes: 5));
      }
      return records[key];
    },
    write: (key, value) async {
      if (failWrite) throw StateError('storage_unavailable');
      records[key] = value;
      if (expireDuringWrite) {
        currentTime = now.add(const Duration(minutes: 5));
      }
    },
    remove: (key) async {
      if (failRemove) throw StateError('storage_unavailable');
      records.remove(key);
    },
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

  test('expired quote does not create a recovery record', () async {
    final q = await client.quote(terms);
    currentTime = now.add(const Duration(minutes: 5));
    await expectLater(submit(journal(), q), throwsStateError);
    expect(records, isEmpty);
    expect(actions, ['quoteRental']);
  });

  test('expiry during storage read prevents persistence', () async {
    final q = await client.quote(terms);
    await expectLater(
      submit(journal(expireDuringRead: true), q),
      throwsStateError,
    );
    expect(records, isEmpty);
    expect(actions, ['quoteRental']);
  });

  test('expiry during storage write clears only unsent intent', () async {
    final q = await client.quote(terms);
    await expectLater(
      submit(journal(expireDuringWrite: true), q),
      throwsStateError,
    );
    expect(records, isEmpty);
    expect(actions, ['quoteRental']);
  });

  test('failed cleanup of unsent intent stays fail closed', () async {
    final q = await client.quote(terms);
    await expectLater(
      submit(journal(expireDuringWrite: true, failRemove: true), q),
      throwsStateError,
    );
    expect(records, hasLength(1));
    expect(actions, ['quoteRental']);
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
