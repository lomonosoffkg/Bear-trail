import 'dart:async';

import 'package:bear_trail/core/booking_history.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:flutter_test/flutter_test.dart';

BookingJson fixture({bool cancelled = false}) => {
  'id': 'reservation-1', 'carId': 'car-1', 'routeId': 'closed-route',
  'platform': 'web', 'startDay': '2027-02-20', 'endDay': '2027-02-21',
  'status': cancelled ? 'cancelled' : 'pending',
  'dailyRateMinor': 1050000, 'totalMinor': 1050000, 'currency': 'KGS',
  'cancelledAt': cancelled ? 1800000000 : null,
};

void main() {
  test('requires inspection and explicit confirmation for one selected ID', () async {
    var cancelled = false;
    final calls = <String>[];
    final client = BookingHistoryCancellation((action, input) async {
      calls.add(action);
      expect(input, {'id': 'reservation-1'});
      if (action == 'cancelReservation') {
        cancelled = true;
        return {'cancelled': true};
      }
      return fixture(cancelled: cancelled);
    }, selected: fixture(), isCurrent: () => true);
    await expectLater(client.cancelConfirmed(), throwsStateError);
    expect(calls, isEmpty);
    await client.inspect();
    expect(client.canCancel, isTrue);
    expect((await client.cancelConfirmed())['status'], 'cancelled');
    expect(client.canCancel, isFalse);
    expect(calls, ['getReservation', 'getReservation', 'cancelReservation', 'getReservation']);
    await expectLater(client.cancelConfirmed(), throwsStateError);
  });

  test('lost write reply requires read-only reconciliation, not replay', () async {
    var cancelled = false;
    var writes = 0;
    final client = BookingHistoryCancellation((action, input) async {
      if (action == 'cancelReservation') {
        writes++;
        cancelled = true;
        throw StateError('lost_reply');
      }
      return fixture(cancelled: cancelled);
    }, selected: fixture(), isCurrent: () => true);
    await client.inspect();
    await expectLater(client.cancelConfirmed(), throwsStateError);
    await expectLater(client.cancelConfirmed(), throwsStateError);
    expect((await client.inspect())['status'], 'cancelled');
    expect(client.canCancel, isFalse);
    expect(writes, 1);
  });

  test('logout during preflight prevents the write and concurrent actions', () async {
    var current = true;
    var reads = 0;
    var writes = 0;
    final preflight = Completer<BookingJson>();
    final client = BookingHistoryCancellation((action, input) async {
      if (action == 'cancelReservation') {
        writes++;
        return {'cancelled': true};
      }
      reads++;
      return reads == 1 ? fixture() : await preflight.future;
    }, selected: fixture(), isCurrent: () => current);
    await client.inspect();
    final operation = client.cancelConfirmed();
    final rejected = expectLater(operation, throwsStateError);
    await expectLater(client.cancelConfirmed(), throwsStateError);
    await expectLater(client.inspect(), throwsStateError);
    current = false;
    preflight.complete(fixture());
    await rejected;
    expect(client.canCancel, isFalse);
    expect(writes, 0);
  });

  test('different terms or additional fields never authorize cancellation', () async {
    for (final response in [
      {...fixture(), 'totalMinor': 1},
      {...fixture(), 'id': 'foreign-id'},
      {...fixture(), 'ownerId': 'private'},
    ]) {
      final client = BookingHistoryCancellation((action, input) async {
        expect(action, 'getReservation');
        return response;
      }, selected: fixture(), isCurrent: () => true);
      await expectLater(client.inspect(), throwsStateError);
      expect(client.canCancel, isFalse);
      await expectLater(client.cancelConfirmed(), throwsStateError);
    }
  });
}
