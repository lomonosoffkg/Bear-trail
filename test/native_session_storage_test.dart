import 'dart:async';
import 'dart:convert';

import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/native_session_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Prefs implements SharedPreferencesAsync {
  _Prefs(this.ignoreWrites);

  final values = <String, String>{};
  final bool Function() ignoreWrites;

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    if (!ignoreWrites()) values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Secure implements FlutterSecureStorage {
  final values = <String, String>{};
  bool ignoreWrites = false;
  bool ignoreDeletes = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    if (invocation.memberName == #read) {
      return Future<String?>.value(values[key]);
    }
    if (invocation.memberName == #write) {
      if (!ignoreWrites) {
        values[key] = invocation.namedArguments[#value] as String;
      }
      return Future<void>.value();
    }
    if (invocation.memberName == #delete) {
      if (!ignoreDeletes) values.remove(key);
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

class _Fixture {
  bool ignorePreferenceWrites = false;
  late final prefs = _Prefs(() => ignorePreferenceWrites);
  final secure = _Secure();
  int now = 1000;
  int verifies = 0;
  final initial = NativeSessionRecord(
    token: List.filled(64, 'a').join(),
    accountId: 'fixture',
    expiresAt: 2000,
  );

  NativeSessionStorage fresh([String url = 'https://fixture.invalid']) =>
      NativeSessionStorage(
        origin: Uri.parse(url),
        storage: secure,
        prefs: prefs,
        nowMilliseconds: () => now,
      );

  Future<String?> verify(String token) async {
    expect(token, initial.token);
    verifies++;
    return initial.accountId;
  }

  Future<void> commit() async {
    final owner = fresh();
    await owner.blockRestore();
    await owner.saveRecord(initial);
    await owner.activateRestore();
  }
}

void main() {
  test('fresh owner restores only after complete commit and verification', () async {
    final f = _Fixture();
    final owner = f.fresh();
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    await owner.blockRestore();
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    await owner.saveRecord(f.initial);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(f.verifies, 0);
    await owner.activateRestore();
    final restored = await f.fresh().restoreVerified(f.verify);
    expect(restored?.toJson(), f.initial.toJson());
    expect(f.verifies, 1);
  });

  test('uncommitted record cannot be activated by a restarted owner', () async {
    final f = _Fixture();
    final owner = f.fresh();
    await owner.blockRestore();
    await owner.saveRecord(f.initial);
    await expectLater(f.fresh().activateRestore(), throwsStateError);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('blocking hides old committed record before deletion', () async {
    final f = _Fixture();
    await f.commit();
    await f.fresh().blockRestore();
    expect(f.secure.values, isNotEmpty);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(f.verifies, 0);
  });

  test('origin namespace and embedded origin both enforced', () async {
    final f = _Fixture();
    await f.commit();
    final other = f.fresh('https://other.invalid');
    expect(await other.restoreVerified(f.verify), isNull);
    final key = f.secure.values.keys.single;
    final raw = jsonDecode(f.secure.values[key]!) as Map<String, dynamic>;
    raw['origin'] = 'https://other.invalid';
    f.secure.values[key] = jsonEncode(raw);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(f.verifies, 0);
    expect(() => f.fresh('http://fixture.invalid'), throwsArgumentError);
  });

  test('expired and malformed records never reach verifier', () async {
    final f = _Fixture();
    await f.commit();
    f.now = 2000;
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    f.now = 1000;
    f.secure.values[f.secure.values.keys.single] = '{"version":1}';
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(f.verifies, 0);
  });

  test('account mismatch or verifier error cannot restore', () async {
    final f = _Fixture();
    await f.commit();
    expect(await f.fresh().restoreVerified((_) async => 'other'), isNull);
    await expectLater(
      f.fresh().restoreVerified((_) async => throw StateError('offline')),
      throwsStateError,
    );
  });

  test('late verification cannot restore after blocking or expiry', () async {
    final f = _Fixture();
    await f.commit();
    expect(await f.fresh().restoreVerified((_) async {
      await f.fresh().blockRestore();
      return 'fixture';
    }), isNull);
    await f.commit();
    expect(await f.fresh().restoreVerified((_) async {
      f.now = 2000;
      return 'fixture';
    }), isNull);
  });

  test('silent marker and record write failures are detected', () async {
    final f = _Fixture();
    final owner = f.fresh();
    f.ignorePreferenceWrites = true;
    await expectLater(owner.blockRestore(), throwsStateError);
    f.ignorePreferenceWrites = false;
    await owner.blockRestore();
    f.secure.ignoreWrites = true;
    await expectLater(owner.saveRecord(f.initial), throwsStateError);
    await expectLater(owner.activateRestore(), throwsStateError);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('silent delete failure remains blocked and is reported', () async {
    final f = _Fixture();
    await f.commit();
    final owner = f.fresh();
    await owner.blockRestore();
    f.secure.ignoreDeletes = true;
    await expectLater(owner.deleteRecord(), throwsStateError);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('owner accepts, rotates once, and invalidates old handle', () async {
    final f = _Fixture();
    final revoked = <String>[];
    var rotations = 0;
    final owner = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: (_) async => 'fixture',
      rotateToken: (token, {required expiresAt}) async {
        rotations++;
        expect(token, f.initial.token);
        expect(expiresAt, f.initial.expiresAt);
        return List.filled(64, 'b').join();
      },
      revokeToken: (token) async => revoked.add(token),
      nowMilliseconds: () => f.now,
    );
    final first = await owner.acceptVerified(f.initial);
    expect(owner.isCurrent(first), isTrue);
    final successor = await owner.rotate(first);
    expect(owner.isCurrent(first), isFalse);
    expect(owner.isCurrent(successor), isTrue);
    await expectLater(owner.rotate(first), throwsStateError);
    expect(rotations, 1);
    final logout = owner.logout();
    expect(owner.isCurrent(successor), isFalse);
    final result = await logout;
    expect(result.restoreBlocked && result.recordDeleted, isTrue);
    expect(result.logoutCompleted, isTrue);
    expect(revoked, [successor.token]);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('owner logout wins over in-flight verification', () async {
    final f = _Fixture();
    final entered = Completer<void>();
    final reply = Completer<String?>();
    final revoked = <String>[];
    final owner = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: (_) {
        entered.complete();
        return reply.future;
      },
      rotateToken: (_, {required expiresAt}) async => throw StateError('unused'),
      revokeToken: (token) async => revoked.add(token),
      nowMilliseconds: () => f.now,
    );
    final login = owner.acceptVerified(f.initial);
    final rejected = expectLater(login, throwsA(isA<NativeRotationFailure>()));
    await entered.future;
    final logout = owner.logout();
    reply.complete('fixture');
    await rejected;
    await logout;
    expect(owner.current, isNull);
    expect(revoked, [f.initial.token]);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('owner logout wins over in-flight rotation', () async {
    final f = _Fixture();
    final entered = Completer<void>();
    final reply = Completer<String>();
    final revoked = <String>[];
    final owner = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: (_) async => 'fixture',
      rotateToken: (_, {required expiresAt}) {
        entered.complete();
        return reply.future;
      },
      revokeToken: (token) async => revoked.add(token),
      nowMilliseconds: () => f.now,
    );
    final first = await owner.acceptVerified(f.initial);
    final rotation = owner.rotate(first);
    final rejected = expectLater(rotation, throwsA(isA<NativeRotationFailure>()));
    await entered.future;
    final logout = owner.logout();
    expect(owner.isCurrent(first), isFalse);
    reply.complete(List.filled(64, 'b').join());
    await rejected;
    await logout;
    expect(owner.current, isNull);
    expect(revoked, [first.token]);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
  });

  test('owner rejects expiry at the end of asynchronous restore', () async {
    final f = _Fixture();
    await f.commit();
    var ownerNow = f.now;
    final owner = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: (token) async {
        final account = await f.verify(token);
        // The owner observes the deadline before publishing the result,
        // even if storage last checked the clock before the deadline.
        ownerNow = f.initial.expiresAt;
        return account;
      },
      rotateToken: (_, {required expiresAt}) async => throw StateError('unused'),
      revokeToken: (_) async {},
      nowMilliseconds: () => ownerNow,
    );
    expect(await owner.restore(), isNull);
    expect(owner.current, isNull);
    expect(f.verifies, 1);
    expect(f.secure.values, isEmpty);
    ownerNow = f.now;
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(f.verifies, 1);
  });

  test('owner rejects expired handle and blocks rejected restoration', () async {
    final f = _Fixture();
    await f.commit();
    final owner = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: (_) async => 'different',
      rotateToken: (_, {required expiresAt}) async => throw StateError('unused'),
      revokeToken: (_) async {},
      nowMilliseconds: () => f.now,
    );
    expect(await owner.restore(), isNull);
    expect(await f.fresh().restoreVerified(f.verify), isNull);
    expect(owner.current, isNull);
    final fresh = NativeSessionOwner(
      storage: f.fresh(),
      verifyAccount: f.verify,
      rotateToken: (_, {required expiresAt}) async => throw StateError('unused'),
      revokeToken: (_) async {},
      nowMilliseconds: () => f.now,
    );
    final record = await fresh.acceptVerified(f.initial);
    f.now = record.expiresAt;
    expect(fresh.isCurrent(record), isFalse);
    // A clock adjustment after observed expiry cannot revive the old handle.
    f.now = 1000;
    expect(fresh.current, isNull);
    expect(fresh.isCurrent(record), isFalse);
    await expectLater(fresh.rotate(record), throwsStateError);
    await fresh.logout();
  });
}
