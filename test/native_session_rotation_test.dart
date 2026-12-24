import 'dart:async';

import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:flutter_test/flutter_test.dart';

final _old = List.filled(64, 'a').join();
final _next = List.filled(64, 'b').join();

class _Fixture {
  final calls = <String>[];
  final failures = <String>{};
  NativeSessionRecord? stored;
  bool active = true;
  int now = 1000;
  String? verifiedId = 'fixture';
  String? reply;
  Completer<String>? pending;

  NativeSessionRecord initial() => NativeSessionRecord(
    token: _old,
    accountId: 'fixture',
    expiresAt: 2000,
  );

  void step(String name) {
    calls.add(name);
    if (failures.contains(name)) throw StateError('synthetic_failure');
  }

  NativeSessionRotation make() {
    stored = initial();
    return NativeSessionRotation(
      current: stored!,
      invalidate: () => step('invalidate'),
      blockRestore: () async {
        step('block');
        active = false;
      },
      rotateToken: (token, {required expiresAt}) async {
        expect(token, _old);
        expect(expiresAt, 2000);
        expect(active, isFalse);
        step('rotate');
        return pending == null ? (reply ?? _next) : await pending!.future;
      },
      verifyAccount: (token) async {
        expect(token, _next);
        step('verify');
        return verifiedId;
      },
      saveRecord: (record) async {
        expect(active, isFalse);
        step('save');
        stored = record;
      },
      activateRestore: () async {
        expect(stored?.token, _next);
        active = true;
        step('activate');
      },
      deleteRecord: () async {
        step('delete');
        stored = null;
      },
      logout: (token) async {
        expect(token, _old);
        step('logout');
      },
      nowMilliseconds: () => now,
    );
  }
}

void main() {
  test('verified successor is committed before activation', () async {
    final f = _Fixture();
    final result = await f.make().rotate();
    expect(f.calls, ['invalidate', 'block', 'rotate', 'verify', 'save', 'activate']);
    expect(f.active, isTrue);
    expect(f.stored, same(result));
    expect(result.toJson(), {
      'version': 2,
      'token': _next,
      'accountId': 'fixture',
      'expiresAt': 2000,
    });
  });

  test('rotation is never sent if restore cannot be blocked', () async {
    final f = _Fixture()..failures.add('block');
    final rotation = f.make();
    await expectLater(rotation.rotate(), throwsA(
      isA<NativeRotationFailure>()
          .having((e) => e.restoreBlocked, 'blocked', false)
          .having((e) => e.recordDeleted, 'deleted', true)
          .having((e) => e.logoutCompleted, 'logout', true),
    ));
    expect(f.calls, ['invalidate', 'block', 'block', 'delete', 'logout']);
    expect(f.stored, isNull);
  });

  test('lost reply does not retry and revokes the ancestor', () async {
    final f = _Fixture()..failures.add('rotate');
    final rotation = f.make();
    await expectLater(rotation.rotate(), throwsA(isA<NativeRotationFailure>()));
    await expectLater(rotation.rotate(), throwsStateError);
    expect(f.calls, ['invalidate', 'block', 'rotate', 'block', 'delete', 'logout']);
    expect(f.stored, isNull);
    expect(f.active, isFalse);
  });

  test('different verified account is never saved', () async {
    final f = _Fixture()..verifiedId = 'other';
    await expectLater(f.make().rotate(), throwsA(isA<NativeRotationFailure>()));
    expect(f.calls, ['invalidate', 'block', 'rotate', 'verify', 'block', 'delete', 'logout']);
    expect(f.stored, isNull);
  });

  test('unchanged bearer is never accepted as successor', () async {
    final f = _Fixture()..reply = _old;
    await expectLater(f.make().rotate(), throwsA(isA<NativeRotationFailure>()));
    expect(f.calls, ['invalidate', 'block', 'rotate', 'block', 'delete', 'logout']);
  });

  for (final failure in ['save', 'activate']) {
    test('failed $failure blocks restoration and revokes family', () async {
      final f = _Fixture()..failures.add(failure);
      await expectLater(f.make().rotate(), throwsA(isA<NativeRotationFailure>()));
      expect(f.calls.sublist(f.calls.length - 3), ['block', 'delete', 'logout']);
      expect(f.active, isFalse);
      expect(f.stored, isNull);
    });
  }

  test('cleanup attempts every operation even when all fail', () async {
    final f = _Fixture()..failures.addAll(['block', 'delete', 'logout']);
    await expectLater(f.make().rotate(), throwsA(
      isA<NativeRotationFailure>()
          .having((e) => e.restoreBlocked, 'blocked', false)
          .having((e) => e.recordDeleted, 'deleted', false)
          .having((e) => e.logoutCompleted, 'logout', false),
    ));
    expect(f.calls, ['invalidate', 'block', 'block', 'delete', 'logout']);
  });

  test('expired session is not rotated', () async {
    final f = _Fixture()..now = 2000;
    await expectLater(f.make().rotate(), throwsA(isA<NativeRotationFailure>()));
    expect(f.calls, ['invalidate', 'block', 'block', 'delete', 'logout']);
  });

  test('expiry during rotation and duplicate calls fail closed', () async {
    final f = _Fixture()..pending = Completer<String>();
    final rotation = f.make();
    final first = rotation.rotate();
    final failure = expectLater(first, throwsA(isA<NativeRotationFailure>()));
    await Future<void>.delayed(Duration.zero);
    expect(f.calls, ['invalidate', 'block', 'rotate']);
    await expectLater(rotation.rotate(), throwsStateError);
    f.now = 2000;
    f.pending!.complete(_next);
    await failure;
    expect(f.calls, ['invalidate', 'block', 'rotate', 'block', 'delete', 'logout']);
    expect(f.active, isFalse);
  });
}
