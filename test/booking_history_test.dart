import 'dart:async';

import 'package:bear_trail/core/booking_history.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:flutter_test/flutter_test.dart';

BookingJson row(String id, {String platform = 'web', bool cancelled = false}) => {
  'id': id, 'routeId': cancelled ? 'closed-route' : null,
  'platform': platform, 'carId': 'car1',
  'startDay': '2027-04-01', 'endDay': '2027-04-04',
  'status': cancelled ? 'cancelled' : 'pending',
  'dailyRateMinor': 34567, 'totalMinor': 103701, 'currency': 'KGS',
  'cancelledAt': cancelled ? 1800000000 : null,
};

void main() {
  test('history reads cross-platform rows and freezes page and cursor', () async {
    final rows = List.generate(20, (i) => row('r${i.toString().padLeft(2, '0')}',
        platform: i.isEven ? 'android' : 'ios', cancelled: i == 0));
    final cursor = {'id': 'r19', 'startDay': '2027-04-01'};
    final client = BookingHistoryClient((action, input) async {
      expect(action, 'listReservations');
      if (input['cursor'] == null) {
        return {'rows': rows, 'nextCursor': cursor};
      }
      expect(input, {'cursor': cursor});
      return {'rows': [row('r20')], 'nextCursor': null};
    }, isCurrent: () => true);
    final page = await client.listReservations();
    final output = page['rows'] as List;
    expect(output.length, 20);
    expect(output.first['status'], 'cancelled');
    expect(output.first['routeId'], 'closed-route');
    expect(() => output.clear(), throwsUnsupportedError);
    expect(() => output.first['id'] = 'changed', throwsUnsupportedError);
    expect(() => page['nextCursor']['id'] = 'changed', throwsUnsupportedError);
    final next = await client.listReservations(cursor: page['nextCursor'] as BookingJson);
    expect(next['rows'].single['id'], 'r20');
    expect(next['nextCursor'], isNull);
  });

  test('malformed cursor rejected before sending', () async {
    var calls = 0;
    final client = BookingHistoryClient((_, _) async {
      calls++;
      return {};
    }, isCurrent: () => true);
    for (final cursor in [
      {'id': 'x', 'startDay': '2027-02-30'},
      {'id': 'x', 'startDay': '2027-04-01', 'ownerId': 'other'},
      {'id': '', 'startDay': '2027-04-01'},
    ]) {
      await expectLater(client.listReservations(cursor: cursor), throwsStateError);
    }
    expect(calls, 0);
  });

  test('history rejects extra fields, bad prices, dates, status and order', () async {
    for (final rows in [
      [{...row('r1'), 'ownerId': 'private'}],
      [{...row('r1'), 'totalMinor': 1}],
      [{...row('r1'), 'startDay': '2027-02-30'}],
      [{...row('r1'), 'cancelledAt': 1}],
      [{...row('r1'), 'platform': 'unknown'}],
      [row('r2'), row('r1')],
      [row('r1'), row('r1')],
      List.generate(21, (i) => row('r$i')),
    ]) {
      final client = BookingHistoryClient((_, _) async =>
          {'rows': rows, 'nextCursor': null}, isCurrent: () => true);
      await expectLater(client.listReservations(), throwsStateError);
    }
  });

  test('cursor must advance and must match a full page', () async {
    final client = BookingHistoryClient((_, _) async => {
      'rows': [row('r1')], 'nextCursor': {'id': 'r1', 'startDay': '2027-04-01'},
    }, isCurrent: () => true);
    await expectLater(client.listReservations(), throwsStateError);
    await expectLater(client.listReservations(cursor: {
      'id': 'r2', 'startDay': '2027-04-01',
    }), throwsStateError);
  });

  test('logout discards an in-flight history response and blocks new calls', () async {
    var current = true;
    var calls = 0;
    final pending = Completer<BookingJson>();
    final client = BookingHistoryClient((_, _) {
      calls++;
      return pending.future;
    }, isCurrent: () => current);
    final result = client.listReservations();
    current = false;
    pending.complete({'rows': [row('r1')], 'nextCursor': null});
    await expectLater(result, throwsStateError);
    await expectLater(client.listReservations(), throwsStateError);
    expect(calls, 1);
  });
}
