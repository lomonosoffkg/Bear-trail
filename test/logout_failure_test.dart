import 'dart:convert';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Prefs implements SharedPreferencesAsync {
  final values = <String, String>{};
  final failures = <String, bool>{};

  @override
  Future<String?> getString(String key) async {
    if (failures['read'] == true && key.endsWith('_logout_intent')) {
      throw StateError('synthetic_preferences_read_failure');
    }
    return values[key];
  }

  @override
  Future<void> setString(String key, String value) async {
    if (failures['write'] == true) {
      throw StateError('synthetic_preferences_write_failure');
    }
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage implements FlutterSecureStorage {
  final values = <String, String>{};
  bool failDelete = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    if (invocation.memberName == #read) {
      return Future<String?>.value(values[key]);
    }
    if (invocation.memberName == #write) {
      values[key] = invocation.namedArguments[#value] as String;
      return Future<void>.value();
    }
    if (invocation.memberName == #delete) {
      if (failDelete) {
        return Future<void>.error(StateError('synthetic_delete_failure'));
      }
      values.remove(key);
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

class _Gateway implements Gateway {
  int logouts = 0;
  int logins = 0;
  bool failLogout = false;
  String? current;
  String? snapshotRole = 'client';
  Object? snapshotId = 'fixture';
  bool guestReturnsAccount = false;
  TrailError? snapshotError;
  final snapshots = <String?>[];

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    if (action == 'login') {
      current = 'synthetic-session-${++logins}';
      return {'token': current};
    }
    if (action == 'logout') {
      logouts++;
      expect(token, current);
      if (failLogout) throw StateError('synthetic_network_failure');
      current = null;
      return {};
    }
    if (action == 'snapshot') {
      snapshots.add(token);
      final error = snapshotError;
      if (error != null && token != null) throw error;
      return {
        'user': ((token != null && token == current) ||
                    (token == null && guestReturnsAccount)) &&
                snapshotRole != null
            ? {'id': snapshotId, 'role': snapshotRole}
            : null,
      };
    }
    throw StateError('unexpected_fixture_call');
  }
}

void main() {
  for (final remoteFails in [false, true]) {
    test('failed delete, remote failure=$remoteFails', () async {
      final prefs = _Prefs();
      final storage = _Storage();
      final gateway = _Gateway()..failLogout = remoteFails;
      TrailStore fresh() => TrailStore(
        gateway: gateway,
        prefs: prefs,
        storage: storage,
        bookingHistoryTransportFactory: (_, _) => (action, input) async => {},
      );
      final store = fresh();
      addTearDown(store.dispose);
      expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
      final session = store.bookingHistorySession;
      expect(session, isNotNull);
      storage.failDelete = true;
      expect(await store.logout(), isFalse);
      expect(gateway.logouts, 1);
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(jsonDecode(storage.values.values.single), {
        'version': 1,
        'token': 'synthetic-session-1',
        'accountId': 'fixture',
      });

      final restored = fresh();
      addTearDown(restored.dispose);
      expect(await restored.initialize(), isTrue);
      expect(gateway.snapshots.last, isNull);
      expect(restored.user, isNull);
      expect(restored.bookingHistorySession, isNull);

      storage.failDelete = false;
      gateway.failLogout = false;
      expect(await restored.authenticate('fixture@example.invalid', 'test'), isTrue);
      final next = fresh();
      addTearDown(next.dispose);
      expect(await next.initialize(), isTrue);
      expect(gateway.snapshots.last, 'synthetic-session-2');
      expect(next.user?['id'], 'fixture');
    });
  }

  test('failed intent write still attempts deletion and remote logout', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    final store = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
    prefs.failures['write'] = true;
    expect(await store.logout(), isFalse);
    expect(storage.values, isEmpty);
    expect(gateway.logouts, 1);
    expect(store.user, isNull);
  });

  for (final role in <String?>[null, 'admin']) {
    test('invalid snapshot blocks cached session despite failed deletion: $role', () async {
      final prefs = _Prefs();
      final storage = _Storage();
      final gateway = _Gateway();
      TrailStore fresh() => TrailStore(
        gateway: gateway,
        prefs: prefs,
        storage: storage,
        bookingHistoryTransportFactory: (_, _) => (action, input) async => {},
      );
      final store = fresh();
      addTearDown(store.dispose);
      expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
      expect(store.bookingHistorySession, isNotNull);
      gateway.snapshotRole = role;
      storage.failDelete = true;
      expect(await store.refresh(), isFalse);
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(jsonDecode(storage.values.values.single), {
        'version': 1,
        'token': 'synthetic-session-1',
        'accountId': 'fixture',
      });

      // Even if the fixture later accepts the same token, do not resubmit it.
      gateway.snapshotRole = 'client';
      final restored = fresh();
      addTearDown(restored.dispose);
      expect(await restored.initialize(), isTrue);
      expect(gateway.snapshots.last, isNull);
      expect(restored.user, isNull);
      expect(restored.bookingHistorySession, isNull);
    });
  }

  test('invalid snapshot still attempts deletion if blocking marker fails', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    final store = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
    gateway.snapshotRole = null;
    prefs.failures['write'] = true;
    expect(await store.refresh(), isFalse);
    expect(storage.values, isEmpty);
    expect(store.user, isNull);
  });

  test('authenticated snapshot 401 blocks restoration after delete failure', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    TrailStore fresh() => TrailStore(
      gateway: gateway,
      prefs: prefs,
      storage: storage,
      bookingHistoryTransportFactory: (_, _) => (action, input) async => {},
    );
    final store = fresh();
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
    expect(store.bookingHistorySession, isNotNull);
    storage.failDelete = true;
    gateway.snapshotError = const SnapshotSessionRejected();
    expect(await store.refresh(), isFalse);
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(jsonDecode(storage.values.values.single), {
        'version': 1,
        'token': 'synthetic-session-1',
        'accountId': 'fixture',
      });

    gateway.snapshotError = null;
    final restored = fresh();
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isTrue);
    expect(gateway.snapshots.last, isNull);
    expect(restored.user, isNull);
  });

  test('transient snapshot error does not persist a logout intent', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    final store = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
    gateway.snapshotError = const TrailError('networkError');
    expect(await store.refresh(), isFalse);
    expect(jsonDecode(storage.values.values.single), {
        'version': 1,
        'token': 'synthetic-session-1',
        'accountId': 'fixture',
      });

    gateway.snapshotError = null;
    final restored = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isTrue);
    expect(gateway.snapshots.last, 'synthetic-session-1');
    expect(restored.user?['id'], 'fixture');
  });

  for (final id in <Object?>[null, '', ' ', 123, 'different-account']) {
    test('snapshot rejects invalid or changed account ID: $id', () async {
      final prefs = _Prefs();
      final storage = _Storage();
      final gateway = _Gateway();
      TrailStore fresh() => TrailStore(
        gateway: gateway,
        prefs: prefs,
        storage: storage,
        bookingHistoryTransportFactory: (_, _) => (action, input) async => {},
      );
      final store = fresh();
      addTearDown(store.dispose);
      expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
      expect(store.bookingHistorySession, isNotNull);
      gateway.snapshotId = id;
      storage.failDelete = true;
      expect(await store.refresh(), isFalse);
      expect(store.user, isNull);
      expect(store.state, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(jsonDecode(storage.values.values.single), {
        'version': 1,
        'token': 'synthetic-session-1',
        'accountId': 'fixture',
      });

      gateway.snapshotId = 'fixture';
      final restored = fresh();
      addTearDown(restored.dispose);
      expect(await restored.initialize(), isTrue);
      expect(gateway.snapshots.last, isNull);
      expect(restored.user, isNull);
    });
  }

  test('guest snapshot cannot establish a client account', () async {
    final gateway = _Gateway()..guestReturnsAccount = true;
    final storage = _Storage();
    final store = TrailStore(
      gateway: gateway,
      prefs: _Prefs(),
      storage: storage,
    );
    addTearDown(store.dispose);
    expect(await store.initialize(), isFalse);
    expect(store.error, 'forbidden');
    expect(store.state, isNull);
    expect(store.user, isNull);
    expect(storage.values, isEmpty);
  });

  test('login rejects account without a stable ID before persisting token', () async {
    final storage = _Storage();
    final store = TrailStore(
      gateway: _Gateway()..snapshotId = null,
      prefs: _Prefs(),
      storage: storage,
    );
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isFalse);
    expect(store.error, 'forbidden');
    expect(store.user, isNull);
    expect(storage.values, isEmpty);
  });

  test('unreadable logout intent never submits a cached token', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    final store = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(store.dispose);
    expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
    final count = gateway.snapshots.length;
    prefs.failures['read'] = true;
    final restored = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isFalse);
    expect(restored.user, isNull);
    expect(gateway.snapshots, hasLength(count));
  });

  test('restored account must match the secure record after restart', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    TrailStore fresh() => TrailStore(
      gateway: gateway,
      prefs: prefs,
      storage: storage,
      bookingHistoryTransportFactory: (_, _) => (action, input) async => {},
    );
    final original = fresh();
    expect(await original.authenticate('fixture@example.invalid', 'test'), isTrue);
    original.dispose();
    gateway.snapshotId = 'different-account';
    storage.failDelete = true;
    final restored = fresh();
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isFalse);
    expect(restored.user, isNull);
    expect(restored.bookingHistorySession, isNull);
    gateway.snapshotId = 'fixture';
    final next = fresh();
    addTearDown(next.dispose);
    expect(await next.initialize(), isTrue);
    expect(gateway.snapshots.last, isNull);
    expect(next.user, isNull);
  });

  for (final invalid in [
    'legacy-raw-token',
    '{"version":2,"token":"synthetic-session-1","accountId":"fixture"}',
    '{"version":1,"token":"synthetic-session-1","accountId":" "}',
    '{"version":1,"token":"","accountId":"fixture"}',
  ]) {
    test('unbound or unsupported cached record is never sent', () async {
      final prefs = _Prefs();
      final storage = _Storage();
      final gateway = _Gateway();
      final original = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
      expect(await original.authenticate('fixture@example.invalid', 'test'), isTrue);
      original.dispose();
      storage.values[storage.values.keys.single] = invalid;
      final restored = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
      addTearDown(restored.dispose);
      expect(await restored.initialize(), isTrue);
      expect(gateway.snapshots.last, isNull);
      expect(restored.user, isNull);
      expect(storage.values, isEmpty);
    });
  }

  test('secure record without committed login marker requires login', () async {
    final prefs = _Prefs();
    final storage = _Storage();
    final gateway = _Gateway();
    final original = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    expect(await original.authenticate('fixture@example.invalid', 'test'), isTrue);
    original.dispose();
    prefs.values.clear();
    final restored = TrailStore(gateway: gateway, prefs: prefs, storage: storage);
    addTearDown(restored.dispose);
    expect(await restored.initialize(), isTrue);
    expect(gateway.snapshots.last, isNull);
    expect(restored.user, isNull);
    expect(storage.values, isEmpty);
  });
}
