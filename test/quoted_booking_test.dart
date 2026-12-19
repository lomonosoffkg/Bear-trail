import 'package:bear_trail/core/quoted_booking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 11);
  final expiry = now.millisecondsSinceEpoch ~/ 1000 + 300;
  RentalTerms terms([String? route]) => RentalTerms(
    id: 'synthetic-1',
    carId: 'synthetic-car',
    startDay: '2027-02-20',
    endDay: '2027-02-23',
    routeId: route,
  );

  BookingJson quoteResult(RentalTerms t) => {
    'id': t.id,
    'dailyRateMinor': 1000000,
    'totalMinor': 3000000,
    'currency': 'KGS',
    'expiresAt': expiry,
    'policyRevision': 1,
  };

  BookingJson reservation(RentalTerms t, [String status = 'pending']) => {
    ...t.toInput(),
    'currency': 'KGS',
    'totalMinor': 3000000,
    'status': status,
  };

  test('inventory refresh reads only vehicle dates and never caches a hold', () async {
    final t = terms('synthetic-route');
    var calls = 0;
    final client = QuotedBookingClient((action, input) async {
      expect(action, 'getRentalAvailability');
      expect(input, {
        'carId': t.carId,
        'startDay': t.startDay,
        'endDay': t.endDay,
      });
      calls++;
      if (calls == 2) throw StateError('offline');
      return {'available': calls == 1};
    });
    expect(await client.getRentalAvailability(t), isTrue);
    await expectLater(client.getRentalAvailability(t), throwsStateError);
    expect(await client.getRentalAvailability(t), isFalse);
    expect(calls, 3);
  });

  test('inventory refuses malformed and overbroad replies', () async {
    for (final result in <BookingJson>[
      {},
      {'available': 1},
      {'available': 'false'},
      {'available': true, 'owner': 'other'},
    ]) {
      final client = QuotedBookingClient((action, input) async => result);
      await expectLater(client.getRentalAvailability(terms()), throwsStateError);
    }
  });

  test('inventory ignores late results when the booking session changes', () async {
    var active = true;
    var calls = 0;
    final client = QuotedBookingClient((action, input) async {
      calls++;
      active = false;
      return {'available': true};
    });
    client.bindSession(() => active);
    await expectLater(client.getRentalAvailability(terms()), throwsStateError);
    await expectLater(client.getRentalAvailability(terms()), throwsStateError);
    expect(calls, 1);
  });

  Future<Map<String, bool>> calendar(QuotedBookingClient client) =>
      client.getRentalCalendar(
        carId: 'synthetic-car',
        startDay: '2028-02-28',
        endDay: '2028-03-02',
      );

  BookingJson calendarResult() => {
    'days': [
      {'day': '2028-02-28', 'available': true},
      {'day': '2028-02-29', 'available': false},
      {'day': '2028-03-01', 'available': true},
    ],
  };

  test('calendar refresh reads exact window and handles leap day', () async {
    var calls = 0;
    final client = QuotedBookingClient((action, input) async {
      expect(action, 'getRentalCalendar');
      expect(input, {
        'carId': 'synthetic-car',
        'startDay': '2028-02-28',
        'endDay': '2028-03-02',
      });
      calls++;
      if (calls == 2) throw StateError('offline');
      final response = calendarResult();
      if (calls == 3) response['days'][1]['available'] = true;
      return response;
    });
    final initial = await calendar(client);
    expect(initial, {
      '2028-02-28': true,
      '2028-02-29': false,
      '2028-03-01': true,
    });
    expect(() => initial['2028-02-29'] = true, throwsUnsupportedError);
    await expectLater(calendar(client), throwsStateError);
    expect((await calendar(client))['2028-02-29'], isTrue);
    expect(calls, 3);
  });

  test('calendar rejects incomplete, reordered and overbroad snapshots', () async {
    final entries = calendarResult()['days'] as List;
    for (final response in <BookingJson>[
      {},
      {'days': []},
      {'days': entries.reversed.toList()},
      {'days': [entries[0], entries[0], entries[2]]},
      {'days': [entries[0], {'day': '2028-02-29', 'available': 1}, entries[2]]},
      {'days': [entries[0], {...entries[1], 'owner': 'synthetic'}, entries[2]]},
      {...calendarResult(), 'owner': 'synthetic'},
    ]) {
      final client = QuotedBookingClient((action, input) async => response);
      await expectLater(calendar(client), throwsStateError);
    }
  });

  test('calendar accepts 31 days and rejects invalid windows before network', () async {
    var calls = 0;
    final client = QuotedBookingClient((action, input) async {
      calls++;
      return {
        'days': [
          for (var day = 1; day <= 31; day++)
            {'day': DateTime.utc(2027, 8, day).toIso8601String().substring(0, 10), 'available': true},
        ],
      };
    });
    expect(
      (await client.getRentalCalendar(
        carId: 'synthetic-car',
        startDay: '2027-08-01',
        endDay: '2027-09-01',
      )).length,
      31,
    );
    for (final endDay in ['2027-08-01', '2027-09-02', '2027-08-32']) {
      await expectLater(client.getRentalCalendar(
        carId: 'synthetic-car',
        startDay: '2027-08-01',
        endDay: endDay,
      ), throwsArgumentError);
    }
    expect(calls, 1);
  });

  test('calendar rejects late response after session invalidation', () async {
    var current = true;
    final client = QuotedBookingClient((action, input) async {
      current = false;
      return calendarResult();
    });
    client.bindSession(() => current);
    await expectLater(calendar(client), throwsStateError);
  });

  test('ordinary and route commands use exact server terms', () async {
    for (final route in [null, 'synthetic-route']) {
      final t = terms(route);
      final actions = <String>[];
      final client = QuotedBookingClient((action, input) async {
        actions.add(action);
        if (action.startsWith('quote')) {
          expect(input, t.toInput());
          return quoteResult(t);
        }
        if (action.startsWith('reserve')) {
          expect(input, {
            ...t.toInput(),
            'acceptedTotalMinor': 3000000,
            'acceptedCurrency': 'KGS',
          });
          return {'accepted': true};
        }
        expect(input, {'id': t.id});
        return reservation(t);
      }, clock: () => now);
      final quote = await client.quote(t);
      expect(quote.totalMinor, 3000000);
      final result = await client.reserve(
        quote,
        acceptedTotalMinor: quote.totalMinor,
        acceptedCurrency: quote.currency,
      );
      expect(result['status'], 'pending');
      expect(actions, [
        route == null ? 'quoteRental' : 'quoteRouteRental',
        route == null ? 'reserveRental' : 'reserveRouteRental',
        'getReservation',
      ]);
    }
  });

  test('wrong price, currency and expired quote never send write', () async {
    var clock = now;
    var calls = 0;
    final t = terms();
    final client = QuotedBookingClient((action, input) async {
      calls++;
      expect(action, 'quoteRental');
      return quoteResult(t);
    }, clock: () => clock);
    final quote = await client.quote(t);
    await expectLater(
      client.reserve(quote, acceptedTotalMinor: 1, acceptedCurrency: 'KGS'),
      throwsStateError,
    );
    await expectLater(
      client.reserve(quote, acceptedTotalMinor: 3000000, acceptedCurrency: 'USD'),
      throwsStateError,
    );
    clock = now.add(const Duration(seconds: 300));
    await expectLater(
      client.reserve(quote, acceptedTotalMinor: 3000000, acceptedCurrency: 'KGS'),
      throwsStateError,
    );
    expect(calls, 1);
  });

  test('lost write response reconciles original key without another write', () async {
    final t = terms('synthetic-route');
    final actions = <String>[];
    final client = QuotedBookingClient((action, input) async {
      actions.add(action);
      if (action == 'quoteRouteRental') return quoteResult(t);
      if (action == 'reserveRouteRental') throw StateError('lost response');
      expect(input, {'id': t.id});
      return reservation(t, 'cancelled');
    }, clock: () => now);
    final q = await client.quote(t);
    await expectLater(
      client.reserve(q, acceptedTotalMinor: q.totalMinor, acceptedCurrency: q.currency),
      throwsStateError,
    );
    final result = await client.reconcile(t, expectedTotalMinor: q.totalMinor);
    expect(result['status'], 'cancelled');
    expect(actions, ['quoteRouteRental', 'reserveRouteRental', 'getReservation']);
  });

  test('invalid server quote and mismatched reservation fail closed', () async {
    final t = terms();
    final client = QuotedBookingClient((action, input) async {
      if (action == 'quoteRental') return {...quoteResult(t), 'totalMinor': 5};
      return {...reservation(t), 'carId': 'other-car'};
    }, clock: () => now);
    await expectLater(client.quote(t), throwsStateError);
    await expectLater(
      client.reconcile(t, expectedTotalMinor: 3000000),
      throwsStateError,
    );
  });

  test('cancel validates original reservation before and after write', () async {
    final t = terms('synthetic-route');
    final actions = <String>[];
    var cancelled = false;
    final client = QuotedBookingClient((action, input) async {
      actions.add(action);
      expect(input, {'id': t.id});
      if (action == 'cancelReservation') {
        cancelled = true;
        return {'cancelled': true};
      }
      return reservation(t, cancelled ? 'cancelled' : 'pending');
    });
    final result = await client.cancel(t, expectedTotalMinor: 3000000);
    expect(result['status'], 'cancelled');
    expect(actions, [
      'getReservation',
      'cancelReservation',
      'getReservation',
    ]);
    actions.clear();
    expect(
      (await client.cancel(t, expectedTotalMinor: 3000000))['status'],
      'cancelled',
    );
    expect(actions, ['getReservation']);
  });

  test('cancel rejects mismatched terms or invalid price before writing', () async {
    final t = terms();
    final actions = <String>[];
    final client = QuotedBookingClient((action, input) async {
      actions.add(action);
      return {...reservation(t), 'carId': 'other-car'};
    });
    await expectLater(
      client.cancel(t, expectedTotalMinor: 0),
      throwsStateError,
    );
    expect(actions, isEmpty);
    await expectLater(
      client.cancel(t, expectedTotalMinor: 3000000),
      throwsStateError,
    );
    expect(actions, ['getReservation']);
  });

  test('lost cancellation response requires read-only reconciliation', () async {
    final t = terms();
    final actions = <String>[];
    var cancelled = false;
    final client = QuotedBookingClient((action, input) async {
      actions.add(action);
      if (action == 'cancelReservation') {
        cancelled = true;
        throw StateError('lost response');
      }
      return reservation(t, cancelled ? 'cancelled' : 'pending');
    });
    await expectLater(
      client.cancel(t, expectedTotalMinor: 3000000),
      throwsStateError,
    );
    expect(actions, ['getReservation', 'cancelReservation']);
    final result = await client.reconcile(t, expectedTotalMinor: 3000000);
    expect(result['status'], 'cancelled');
    expect(actions, ['getReservation', 'cancelReservation', 'getReservation']);
  });

  test('cancel rejects malformed ack and unconfirmed cancellation', () async {
    final t = terms();
    for (final ack in <BookingJson>[
      {'cancelled': false},
      {'cancelled': true, 'extra': true},
      {'cancelled': true},
    ]) {
      final actions = <String>[];
      final client = QuotedBookingClient((action, input) async {
        actions.add(action);
        if (action == 'cancelReservation') return ack;
        return reservation(t);
      });
      await expectLater(
        client.cancel(t, expectedTotalMinor: 3000000),
        throwsStateError,
      );
      expect(actions, [
        'getReservation',
        'cancelReservation',
        if (ack.length == 1 && ack['cancelled'] == true) 'getReservation',
      ]);
    }
  });

  test('invalid calendar date rejected locally', () {
    expect(() => RentalTerms(
      id: 'synthetic-1', carId: 'synthetic-car',
      startDay: '2027-02-30', endDay: '2027-03-03',
    ), throwsArgumentError);
  });
}
