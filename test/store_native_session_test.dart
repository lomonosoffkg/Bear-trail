import 'dart:async';

import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/native_session_storage.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Prefs implements SharedPreferencesAsync {
  final values = <String, String>{};
  final keys = <String>{};

  @override
  Future<String?> getString(String key) async {
    keys.add(key);
    return values[key];
  }

  @override
  Future<void> setString(String key, String value) async {
    keys.add(key);
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Secure implements FlutterSecureStorage {
  final values = <String, String>{};
  int writes = 0;
  final keys = <String>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    keys.add(key);
    switch (invocation.memberName) {
      case #read:
        return Future<String?>.value(values[key]);
      case #write:
        writes++;
        values[key] = invocation.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        values.remove(key);
        return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

class _Fixture implements Gateway {
  final prefs = _Prefs();
  final secure = _Secure();
  final record = NativeSessionRecord(
    token: List.filled(64, 'a').join(),
    accountId: 'fixture',
    expiresAt: 2000,
  );
  final verified = <String>[];
  final revoked = <String>[];
  final history = Completer<Json>();
  final actions = <String>[];
  BookingJson inventoryResult = {'available': true};
  BookingJson calendarResult = {
    'days': [
      {'day': '2027-02-20', 'available': true},
      {'day': '2027-02-21', 'available': false},
    ],
  };
  Completer<BookingJson>? calendarReply;
  final calendarStarted = Completer<void>();
  String? pending;
  int now = 1000;
  int reads = 0;
  String snapshotId = 'fixture';
  bool snapshotFailure = false;
  String? rotatedToken;
  Completer<String>? rotationReply;
  Completer<String?>? verificationReply;
  final verificationStarted = Completer<void>();
  final rotationStarted = Completer<void>();
  String get activeToken => rotatedToken ?? record.token;
  late NativeSessionOwner owner;

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    expect(action, 'snapshot');
    if (token != null) {
      expect(token, activeToken);
      if (snapshotFailure) throw StateError('snapshot_unavailable');
    }
    return {
      'user': token == null ? null : {'id': snapshotId, 'role': 'client'},
    };
  }

  TrailStore fresh() {
    owner = NativeSessionOwner(
      storage: NativeSessionStorage(
        origin: Uri.parse('https://fixture.invalid'),
        storage: secure,
        prefs: prefs,
        nowMilliseconds: () => now,
      ),
      nowMilliseconds: () => now,
      verifyAccount: (token) async {
        verified.add(token);
        final reply = verificationReply;
        if (reply != null) {
          verificationStarted.complete();
          return reply.future;
        }
        return record.accountId;
      },
      rotateToken: (token, {required expiresAt}) async {
        expect(token, record.token);
        expect(expiresAt, record.expiresAt);
        final reply = rotationReply;
        if (reply == null) throw StateError('unexpected_rotation');
        rotationStarted.complete();
        return rotatedToken = await reply.future;
      },
      revokeToken: (token) async => revoked.add(token),
    );
    return TrailStore(
      gateway: this,
      prefs: prefs,
      storage: secure,
      nativeSessionOwner: owner,
      nativeLogin: ({required email, required password, required register}) async =>
          record,
      quotedBookingFactory: (id, token) => BookingRecoveryJournal(
        accountId: id,
        environment: 'fixture',
        client: QuotedBookingClient((action, input) async {
          actions.add(action);
          if (action == 'getRentalCalendar') {
            expect(input, {
              'carId': '1',
              'startDay': '2027-02-20',
              'endDay': '2027-02-22',
            });
            if (!calendarStarted.isCompleted) calendarStarted.complete();
            final reply = calendarReply;
            if (reply != null) return await reply.future;
            return calendarResult;
          }
          if (action == 'getRentalAvailability') {
            expect(input, {
              'carId': '1',
              'startDay': '2027-02-20',
              'endDay': '2027-02-21',
            });
            return inventoryResult;
          }
          return {
            'id': input['id'],
            'currency': 'KGS',
            'dailyRateMinor': 100,
            'totalMinor': 100,
            'policyRevision': 1,
            'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60,
          };
        }),
        read: (_) async => pending,
        write: (_, value) async {
          pending = value;
          now = record.expiresAt;
        },
        remove: (_) async {
          pending = null;
        },
      ),
      bookingHistoryTransportFactory: (id, token) => (action, input) {
        expect(id, record.accountId);
        expect(token, activeToken);
        expect(action, 'listReservations');
        reads++;
        return history.future;
      },
    );
  }

  Future<TrailStore> login() async {
    final store = fresh();
    expect(await store.initialize(), isTrue);
    expect(store.user, isNull);
    expect(await store.authenticate('client@example.invalid', 'test'), isTrue);
    expect(store.user?['id'], record.accountId);
    expect(store.bookingHistorySession, isNotNull);
    return store;
  }
}

void main() {
  test('issued proof result binds independently verified account', () async {
    final f = _Fixture();
    final store = f.fresh();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    var exchanges = 0;
    Future<Object?> issue() async {
      exchanges++;
      return {'token': f.record.token, 'expiresAt': f.record.expiresAt};
    }
    expect(await store.authenticateIssued(issue), isTrue);
    expect(store.user?['id'], f.record.accountId);
    expect(store.bookingHistorySession, isNotNull);
    expect(f.verified, [f.record.token]);
    expect(await store.authenticateIssued(issue), isFalse);
    expect(exchanges, 1);
    expect(await store.logout(), isTrue);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
  });

  test('late issued proof after disposal is revoked without saving', () async {
    final f = _Fixture();
    final store = f.fresh();
    expect(await store.initialize(), isTrue);
    final started = Completer<void>();
    final reply = Completer<Object?>();
    final writes = f.secure.writes;
    final login = store.authenticateIssued(() {
      started.complete();
      return reply.future;
    });
    await started.future;
    store.dispose();
    reply.complete({'token': f.record.token, 'expiresAt': f.record.expiresAt});
    expect(await login, isFalse);
    expect(f.verified, isEmpty);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.writes, writes);
    expect(f.secure.values, isEmpty);
    expect(f.owner.current, isNull);
  });

  test('disposal during proof verification prevents saving', () async {
    final f = _Fixture()..verificationReply = Completer<String?>();
    final store = f.fresh();
    expect(await store.initialize(), isTrue);
    final writes = f.secure.writes;
    final login = store.authenticateIssued(() async => {
      'token': f.record.token,
      'expiresAt': f.record.expiresAt,
    });
    await f.verificationStarted.future;
    store.dispose();
    f.verificationReply!.complete(f.record.accountId);
    expect(await login, isFalse);
    expect(f.verified, [f.record.token]);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.writes, writes);
    expect(f.secure.values, isEmpty);
    expect(f.owner.current, isNull);
  });

  test('competing issued proof leaves the owned session intact', () async {
    final f = _Fixture()..verificationReply = Completer<String?>();
    final store = f.fresh();
    addTearDown(store.dispose);
    final first = f.owner.acceptIssued({
      'token': f.record.token,
      'expiresAt': f.record.expiresAt,
    });
    await f.verificationStarted.future;
    final other = List.filled(64, 'b').join();
    final competing = expectLater(
      f.owner.acceptIssued({'token': other, 'expiresAt': f.record.expiresAt}),
      throwsStateError,
    );
    final duplicate = expectLater(
      f.owner.acceptIssued({
        'token': f.record.token,
        'expiresAt': f.record.expiresAt,
      }),
      throwsStateError,
    );
    f.verificationReply!.complete(f.record.accountId);
    final handle = await first;
    await competing;
    await duplicate;
    expect(f.owner.current, same(handle));
    expect(f.verified, [f.record.token]);
    expect(f.revoked, [other]);
    expect(f.secure.writes, 1);
    expect(f.secure.values, hasLength(1));
    await f.owner.logout();
    expect(f.revoked, [other, f.record.token]);
    expect(f.secure.values, isEmpty);
  });

  test('issued proof cannot supply account identity', () async {
    final f = _Fixture();
    final store = f.fresh();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.authenticateIssued(() async => {
      'token': f.record.token,
      'expiresAt': f.record.expiresAt,
      'accountId': 'other',
    }), isFalse);
    expect(store.user, isNull);
    expect(f.verified, isEmpty);
    expect(f.secure.values, isEmpty);
  });

  test('expired issued proof never reaches identity verification', () async {
    final f = _Fixture();
    final store = f.fresh();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.authenticateIssued(() async => {
      'token': f.record.token,
      'expiresAt': f.now,
    }), isFalse);
    expect(store.user, isNull);
    expect(f.verified, isEmpty);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
  });

  test('issued proof with a mismatched snapshot is revoked', () async {
    final f = _Fixture()..snapshotId = 'different';
    final store = f.fresh();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.authenticateIssued(() async => {
      'token': f.record.token,
      'expiresAt': f.record.expiresAt,
    }), isFalse);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
  });

  test('fresh store re-verifies the v2 record without touching v1', () async {
    final f = _Fixture();
    final first = await f.login();
    first.dispose();
    expect(first.user, isNull);
    final restored = f.fresh();
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isTrue);
    expect(restored.user?['id'], f.record.accountId);
    expect(restored.bookingHistorySession, isNotNull);
    expect(f.verified, [f.record.token, f.record.token]);
    expect(await restored.logout(), isTrue);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
    expect(f.secure.keys.single, startsWith('bear_native_session_v2_'));
    expect(f.prefs.keys.where((key) => key.startsWith('bear_api_token_')), isEmpty);
  });

  test('a mismatched snapshot cannot bind or restore the login', () async {
    final f = _Fixture()..snapshotId = 'different';
    final store = f.fresh();
    addTearDown(store.dispose);
    expect(await store.initialize(), isTrue);
    expect(await store.authenticate('client@example.invalid', 'test'), isFalse);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    expect(f.secure.values, isEmpty);
  });

  test('expiry prevents history reads with an old handle', () async {
    final f = _Fixture();
    final store = await f.login();
    addTearDown(store.dispose);
    final session = store.bookingHistorySession!;
    f.now = f.record.expiresAt;
    expect(store.bookingHistorySession, isNull);
    f.history.complete({'rows': [], 'nextCursor': null});
    await expectLater(store.loadBookingHistory(session), throwsStateError);
    expect(f.reads, 0);
  });

  test('observed expiry and clock rollback discard a pending history reply', () async {
    final f = _Fixture();
    final store = await f.login();
    addTearDown(store.dispose);
    final session = store.bookingHistorySession!;
    final pending = store.loadBookingHistory(session);
    final rejected = expectLater(pending, throwsStateError);
    expect(f.reads, 1);

    f.now = f.record.expiresAt;
    expect(store.bookingHistorySession, isNull);
    f.now = 1000;
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    f.history.complete({'rows': [], 'nextCursor': null});
    await rejected;
    expect(await store.logout(), isTrue);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
  });

  for (final entry in <(BookingJson, String)>[
    ({'available': false}, 'datesTaken'),
    ({'available': 'true'}, 'networkError'),
  ]) {
    test('inventory ${entry.$2} blocks quote and reservation', () async {
      final f = _Fixture()..inventoryResult = entry.$1;
      final store = await f.login();
      addTearDown(store.dispose);
      var confirmations = 0;
      final result = await store.requestQuotedRental(
        carId: '1',
        startDay: '2027-02-20',
        endDay: '2027-02-21',
        mode: 'self',
        extras: const [],
        confirm: (_) async {
          confirmations++;
          return true;
        },
      );
      expect(result, isNull);
      expect(store.error, entry.$2);
      expect(f.actions, ['getRentalAvailability']);
      expect(f.pending, isNull);
      expect(confirmations, 0);
      expect(await store.logout(), isTrue);
    });
  }

  for (final entry in <(BookingJson, bool, String?)>[
    ({'available': true}, true, null),
    ({'available': false}, false, 'datesTaken'),
    ({'available': 'true'}, false, 'networkError'),
  ]) {
    test('selected-date preview: ${entry.$2}/${entry.$3}', () async {
      final f = _Fixture()..inventoryResult = entry.$1;
      final store = await f.login();
      addTearDown(store.dispose);
      expect(await store.checkQuotedAvailability(
        carId: '1',
        startDay: '2027-02-20',
        endDay: '2027-02-21',
      ), entry.$2);
      expect(store.error, entry.$3);
      expect(f.actions, ['getRentalAvailability']);
      expect(f.pending, isNull);
      expect(await store.logout(), isTrue);
    });
  }

  test('shared calendar reads only the current verified session', () async {
    final f = _Fixture();
    final store = await f.login();
    addTearDown(store.dispose);
    final epoch = store.beginQuotedCalendar();
    expect(epoch, isNotNull);
    expect(await store.loadQuotedCalendar(
      epoch, carId: '1', startDay: '2027-02-20', endDay: '2027-02-22',
    ), {'2027-02-20': true, '2027-02-21': false});
    expect(f.actions, ['getRentalCalendar']);
    expect(f.pending, isNull);
    expect(await store.logout(), isTrue);
    expect(store.isCurrentQuotedCalendar(epoch), isFalse);
    await expectLater(store.loadQuotedCalendar(
      epoch, carId: '1', startDay: '2027-02-20', endDay: '2027-02-22',
    ), throwsA(isA<TrailError>()));
    expect(f.actions, ['getRentalCalendar']);
  });

  test('late calendar reply cannot survive logout', () async {
    final f = _Fixture()..calendarReply = Completer<BookingJson>();
    final store = await f.login();
    addTearDown(store.dispose);
    final epoch = store.beginQuotedCalendar();
    final pending = store.loadQuotedCalendar(
      epoch, carId: '1', startDay: '2027-02-20', endDay: '2027-02-22',
    );
    final rejected = expectLater(pending, throwsA(isA<TrailError>()));
    await f.calendarStarted.future;
    expect(store.busy, isFalse);
    expect(await store.logout(), isTrue);
    f.calendarReply!.complete(f.calendarResult);
    await rejected;
    expect(store.isCurrentQuotedCalendar(epoch), isFalse);
    expect(f.actions, ['getRentalCalendar']);
    expect(f.pending, isNull);
  });

  test('malformed calendar never establishes availability', () async {
    final f = _Fixture()..calendarResult = {'days': []};
    final store = await f.login();
    addTearDown(store.dispose);
    await expectLater(store.loadQuotedCalendar(
      store.beginQuotedCalendar(), carId: '1',
      startDay: '2027-02-20', endDay: '2027-02-22',
    ), throwsStateError);
    expect(f.pending, isNull);
    expect(await store.logout(), isTrue);
  });

  test('expiry during journal persistence prevents a reservation', () async {
    final f = _Fixture();
    final store = await f.login();
    addTearDown(store.dispose);
    final result = await store.requestQuotedRental(
      carId: '1',
      startDay: '2027-02-20',
      endDay: '2027-02-21',
      mode: 'self',
      extras: const [],
      confirm: (_) async => true,
    );
    expect(result, isNull);
    expect(f.now, f.record.expiresAt);
    expect(f.actions, ['getRentalAvailability', 'quoteRental']);
    expect(f.pending, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(f.secure.values, isEmpty);
    expect(f.revoked, [f.record.token]);
  });

  for (final rollback in [false, true]) {
    test('queued rotation cleans up an expired login (rollback: $rollback)', () async {
      final f = _Fixture();
      f.rotationReply = Completer<String>()..complete(List.filled(64, 'b').join());
      final store = await f.login();
      addTearDown(store.dispose);
      final old = store.bookingHistorySession!;
      final rotation = store.rotateNativeSession();
      // The store detached its handle, but the owner runs on its future queue.
      expect(store.user, isNull);
      f.now = f.record.expiresAt;
      if (rollback) {
        expect(f.owner.current, isNull);
        f.now = 1000;
      }
      expect(await rotation, isFalse);
      expect(f.rotationStarted.isCompleted, isFalse);
      expect(f.owner.current, isNull);
      expect(f.revoked, [f.record.token]);
      expect(f.secure.values, isEmpty);
      expect(f.prefs.values.values.single, 'blocked');
      await expectLater(store.loadBookingHistory(old), throwsStateError);
      expect(f.reads, 0);

      // A rolled-back clock cannot restore the credential. The same owner
      // must be able to accept an explicit login without a process restart.
      f.now = 1000;
      expect(await store.initialize(), isTrue);
      expect(store.user, isNull);
      expect(f.verified, [f.record.token]);
      expect(await store.authenticate('client@example.invalid', 'test'), isTrue);
      expect(store.user?['id'], f.record.accountId);
      expect(store.bookingHistorySession, isNotNull);
      expect(identical(old, store.bookingHistorySession), isFalse);
    });
  }

  test('rotation rebinds history and rejects a late old-session reply', () async {
    final f = _Fixture()..rotationReply = Completer<String>();
    final store = await f.login();
    addTearDown(store.dispose);
    final old = store.bookingHistorySession!;
    final pending = store.loadBookingHistory(old);
    final rejected = expectLater(pending, throwsStateError);
    final rotation = store.rotateNativeSession();
    // Both requests saw the old record at enqueue time. Only one may rotate.
    final duplicate = expectLater(f.owner.rotate(f.record), throwsStateError);
    await f.rotationStarted.future;
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    f.history.complete({'rows': [], 'nextCursor': null});
    await rejected;
    final successor = List.filled(64, 'b').join();
    f.rotationReply!.complete(successor);
    expect(await rotation, isTrue);
    await duplicate;
    expect(store.user?['id'], f.record.accountId);
    expect(f.owner.current?.token, successor);
    expect(f.owner.current?.expiresAt, f.record.expiresAt);
    expect(f.revoked, isEmpty);
    expect(f.secure.values, hasLength(1));
    expect(f.prefs.values.values.single, 'active');
    final next = store.bookingHistorySession!;
    expect(identical(old, next), isFalse);
    await expectLater(store.loadBookingHistory(old), throwsStateError);
    await store.loadBookingHistory(next);
    expect(f.reads, 2);
    expect(await store.logout(), isTrue);
    expect(f.revoked, [successor]);
    expect(f.secure.values, isEmpty);
  });

  test('ambiguous rotation failure leaves no usable cached session', () async {
    final f = _Fixture()..rotationReply = Completer<String>();
    final store = await f.login();
    addTearDown(store.dispose);
    final old = store.bookingHistorySession!;
    final rotation = store.rotateNativeSession();
    await f.rotationStarted.future;
    f.rotationReply!.completeError(StateError('lost_response'));
    expect(await rotation, isFalse);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    expect(f.secure.values, isEmpty);
    expect(f.revoked, [f.record.token]);
    await expectLater(store.loadBookingHistory(old), throwsStateError);
    expect(f.reads, 0);
  });

  for (final failure in ['identity mismatch', 'network failure']) {
    test('rotation rejects successor after snapshot $failure', () async {
      final f = _Fixture()..rotationReply = Completer<String>();
      final store = await f.login();
      addTearDown(store.dispose);
      final old = store.bookingHistorySession!;
      final rotation = store.rotateNativeSession();
      await f.rotationStarted.future;
      if (failure == 'identity mismatch') {
        f.snapshotId = 'different';
      } else {
        f.snapshotFailure = true;
      }
      final successor = List.filled(64, 'b').join();
      f.rotationReply!.complete(successor);
      expect(await rotation, isFalse);
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(f.owner.current, isNull);
      expect(f.secure.values, isEmpty);
      expect(f.revoked, [successor]);
      await expectLater(store.loadBookingHistory(old), throwsStateError);
      expect(f.reads, 0);

      f.snapshotId = f.record.accountId;
      f.snapshotFailure = false;
      final restored = f.fresh();
      addTearDown(restored.dispose);
      expect(await restored.initialize(), isTrue);
      expect(restored.user, isNull);
      expect(restored.bookingHistorySession, isNull);
      expect(f.owner.current, isNull);
    });
  }

  test('logout discards a valid history reply already in flight', () async {
    final f = _Fixture();
    final store = await f.login();
    addTearDown(store.dispose);
    final session = store.bookingHistorySession!;
    final pending = store.loadBookingHistory(session);
    expect(f.reads, 1);
    final logout = store.logout();
    expect(store.bookingHistorySession, isNull);
    expect(f.owner.current, isNull);
    f.history.complete({'rows': [], 'nextCursor': null});
    await expectLater(pending, throwsStateError);
    expect(await logout, isTrue);
    expect(store.user, isNull);
    expect(f.revoked, [f.record.token]);
    expect(f.secure.values, isEmpty);
  });
}
