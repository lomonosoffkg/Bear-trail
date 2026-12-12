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
  late BookingJson abandonReply;
  late bool loseAbandonReply;
  late List<BookingJson> writes;
  late QuotedBookingClient client;

  setUp(() {
    currentTime = now;
    records = {};
    actions = [];
    writes = [];
    loseReply = false;
    failRead = false;
    abandonReply = {'id': terms.id, 'status': 'abandoned'};
    loseAbandonReply = false;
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
        writes.add(Map<String, dynamic>.of(input));
        expect(records.values.single, contains(terms.id));
        if (loseReply) throw StateError('lost_reply');
        return {'accepted': true};
      }
      if (action == 'abandonReservation') {
        expect(input, {'id': terms.id});
        if (loseAbandonReply) throw StateError('lost_reply');
        return abandonReply;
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

  test('explicit retry after restart sends only original accepted input', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final restarted = journal();
    // A local expiry must not prevent server reconciliation of a replay.
    currentTime = now.add(const Duration(minutes: 6));
    loseReply = false;
    final result = await restarted.retryUnresolved(
      acceptedTotalMinor: q.totalMinor,
      acceptedCurrency: q.currency,
    );
    expect(result['status'], 'cancelled');
    expect(writes, hasLength(2));
    expect(writes[1], writes[0]);
    expect(records.values.single, record);
    await restarted.acknowledge();
    expect(records, isEmpty);
    expect(actions, ['quoteRental', 'reserveRental', 'reserveRental', 'getReservation']);
  });

  test('retry requires an existing record and original price and currency', () async {
    final q = await client.quote(terms);
    final j = journal();
    await expectLater(j.retryUnresolved(
      acceptedTotalMinor: q.totalMinor, acceptedCurrency: q.currency,
    ), throwsStateError);
    loseReply = true;
    await expectLater(submit(j, q), throwsStateError);
    final record = records.values.single;
    await expectLater(j.retryUnresolved(
      acceptedTotalMinor: q.totalMinor + 1, acceptedCurrency: q.currency,
    ), throwsStateError);
    await expectLater(j.retryUnresolved(
      acceptedTotalMinor: q.totalMinor, acceptedCurrency: 'USD',
    ), throwsStateError);
    expect(writes, hasLength(1));
    expect(records.values.single, record);
  });

  test('ambiguous explicit retry never clears or replaces the record', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final j = journal();
    await expectLater(j.retryUnresolved(
      acceptedTotalMinor: q.totalMinor, acceptedCurrency: q.currency,
    ), throwsStateError);
    await expectLater(j.acknowledge(), throwsStateError);
    expect(writes, hasLength(2));
    expect(writes[1], writes[0]);
    expect(records.values.single, record);
  });

  test('explicit retirement survives restart and requires acknowledgement', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final j = journal();
    expect((await j.abandonUnresolved())['status'], 'abandoned');
    expect(records.values.single, record);
    await j.acknowledge();
    expect(records, isEmpty);
    expect(actions, ['quoteRental', 'reserveRental', 'abandonReservation']);
  });

  test('retirement of an existing booking reconciles and never cancels it', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    abandonReply = {'id': terms.id, 'status': 'reservation_exists'};
    final j = journal();
    final result = await j.abandonUnresolved();
    expect(result['status'], 'cancelled');
    expect(records, hasLength(1));
    await j.acknowledge();
    expect(records, isEmpty);
    expect(actions, [
      'quoteRental', 'reserveRental', 'abandonReservation', 'getReservation',
    ]);
  });

  test('ambiguous retirement or failed reconciliation preserves the intent', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final j = journal();
    loseAbandonReply = true;
    await expectLater(j.abandonUnresolved(), throwsStateError);
    await expectLater(j.acknowledge(), throwsStateError);
    expect(records.values.single, record);
    loseAbandonReply = false;
    abandonReply = {'id': terms.id, 'status': 'reservation_exists'};
    failRead = true;
    await expectLater(j.abandonUnresolved(), throwsStateError);
    await expectLater(j.acknowledge(), throwsStateError);
    expect(records.values.single, record);
    expect(writes, hasLength(1));
  });

  test('invalid retirement response or missing intent never allows cleanup', () async {
    final j = journal();
    await expectLater(j.abandonUnresolved(), throwsStateError);
    expect(actions, isEmpty);
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(j, q), throwsStateError);
    final record = records.values.single;
    for (final reply in <BookingJson>[
      {'id': 'foreign', 'status': 'abandoned'},
      {'id': terms.id, 'status': 'unknown'},
      {'id': terms.id, 'status': 'abandoned', 'unexpected': true},
    ]) {
      abandonReply = reply;
      await expectLater(j.abandonUnresolved(), throwsStateError);
      await expectLater(j.acknowledge(), throwsStateError);
      expect(records.values.single, record);
    }
  });

  test('inspection is read-only and cannot acknowledge an unobserved result', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final restarted = journal();
    final preview = (await restarted.inspect())!;
    expect(preview.terms.toInput(), terms.toInput());
    expect(preview.totalMinor, q.totalMinor);
    expect(preview.currency, 'KGS');
    await expectLater(restarted.acknowledge(expected: preview), throwsStateError);
    expect(records.values.single, record);
    expect(actions, ['quoteRental', 'reserveRental']);
  });

  test('stale or foreign recovery preview cannot read, retry, retire or clear', () async {
    final q = await client.quote(terms);
    loseReply = true;
    await expectLater(submit(journal(), q), throwsStateError);
    final record = records.values.single;
    final j = journal();
    final preview = (await j.inspect())!;
    await expectLater(
      journal(account: 'other').recover(expected: preview),
      throwsStateError,
    );
    records[records.keys.single] = record.replaceFirst('3000000', '3000001');
    await expectLater(j.recover(expected: preview), throwsStateError);
    await expectLater(j.retryUnresolved(
      acceptedTotalMinor: preview.totalMinor,
      acceptedCurrency: preview.currency,
      expected: preview,
    ), throwsStateError);
    await expectLater(j.abandonUnresolved(expected: preview), throwsStateError);
    await expectLater(j.acknowledge(expected: preview), throwsStateError);
    expect(actions, ['quoteRental', 'reserveRental']);
    expect(records.values.single, isNot(record));
    records[records.keys.single] = record;
    expect((await j.abandonUnresolved(expected: preview))['status'], 'abandoned');
    await j.acknowledge(expected: preview);
    expect(records, isEmpty);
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
