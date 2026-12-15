import 'dart:convert';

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
}
