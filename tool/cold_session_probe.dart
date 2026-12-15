import 'dart:io';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/native_session_storage.dart';
import 'package:bear_trail/core/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Debug-only entry point, never selected by the ordinary application build.
// The host stops and starts the same installed app three times. The phase
// marker models a synthetic server fixture, not a production identity API.
const _phaseKey = 'bear_cold_session_ci_phase';
const _account = 'cold-ci-account';
final _token = List.filled(64, 'c').join();

void _require(bool condition, String code) {
  if (!condition) throw StateError(code);
}

class _Fixture implements Gateway {
  _Fixture(this.active);

  bool active;
  int verifications = 0;
  int revocations = 0;
  final catalog = TrailEngine.seed();

  Future<String?> verify(String token) async {
    verifications++;
    return active && token == _token ? _account : null;
  }

  Future<void> revoke(String token) async {
    _require(active && token == _token, 'revoke');
    revocations++;
    active = false;
  }

  Future<NativeSessionRecord> login({
    required String email,
    required String password,
    required bool register,
  }) async {
    _require(!active && !register, 'login');
    _require(email == 'cold@example.invalid', 'email');
    _require(password == 'synthetic-cold-ci', 'password');
    active = true;
    return NativeSessionRecord(
      token: _token,
      accountId: _account,
      expiresAt: DateTime.now().millisecondsSinceEpoch + 3600000,
    );
  }

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? session,
  ]) async {
    _require(action == 'snapshot', 'unexpected_gateway_action');
    if (session != null) {
      _require(active && session == _token, 'snapshot_session');
    }
    return {
      'cars': catalog['cars'],
      'settings': catalog['settings'],
      'orders': <Json>[],
      'user': session == null ? null : {'id': _account, 'role': 'client'},
    };
  }
}

// The iOS host reads a PID-specific marker from the app container's tmp dir.
// Only stage, PID and exception type are allowed in this diagnostic.
void _report(String status) {
  if (Platform.isIOS) {
    File(
      '${Directory.systemTemp.path}/beartrail-cold-session-$pid.txt',
    ).writeAsStringSync(status, flush: true);
  }
  debugPrint(status);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode ||
      !(Platform.isAndroid || Platform.isIOS) ||
      !const bool.fromEnvironment('BEAR_CI_COLD_SESSION') ||
      apiUrl.isNotEmpty) {
    throw StateError('cold_session_ci_only');
  }

  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('BearTrail cold session CI'))),
    ),
  );
  var stage = 'setup';
  TrailStore? store;
  try {
    final prefs = SharedPreferencesAsync();
    const secure = FlutterSecureStorage();
    final origin = Uri.parse('https://cold-session-ci.invalid');
    final key = 'bear_native_session_v2_${origin.origin}';
    final marker = '${key}_restore';
    final phase = await prefs.getString(_phaseKey);
    stage = phase ?? 'login';
    _require(
      phase == null || phase == 'restore' || phase == 'guest',
      'unexpected_phase',
    );
    final fixture = _Fixture(phase == 'restore');
    final owner = NativeSessionOwner(
      storage: NativeSessionStorage(
        origin: origin,
        storage: secure,
        prefs: prefs,
      ),
      verifyAccount: fixture.verify,
      rotateToken: (_, {required expiresAt}) async {
        throw StateError('unexpected_rotation');
      },
      revokeToken: fixture.revoke,
    );
    final sessionStore = TrailStore(
      gateway: fixture,
      prefs: prefs,
      storage: secure,
      nativeSessionOwner: owner,
      nativeLogin: fixture.login,
      bookingHistoryTransportFactory: (account, token) {
        _require(account == _account && token == _token, 'history_identity');
        return (action, input) async {
          _require(action == 'listReservations', 'history_action');
          return {'rows': <Json>[], 'nextCursor': null};
        };
      },
    );
    store = sessionStore;

    if (phase == null) {
      _require(!await secure.containsKey(key: key), 'fresh_secure_record');
      _require(await prefs.getString(marker) == null, 'fresh_marker');
      _require(await sessionStore.initialize(), 'initial_initialize');
      _require(sessionStore.user == null, 'initial_guest');
      _require(
        await sessionStore.authenticate(
          'cold@example.invalid',
          'synthetic-cold-ci',
        ),
        'authenticate',
      );
      _require(sessionStore.user?['id'] == _account, 'login_account');
      _require(fixture.verifications == 1, 'login_verification');
      _require(sessionStore.bookingHistorySession != null, 'login_history');
      _require(await secure.containsKey(key: key), 'persisted_record');
      _require(await prefs.getString(marker) == 'active', 'active_marker');
      await prefs.setString(_phaseKey, 'restore');
      _require(await prefs.getString(_phaseKey) == 'restore', 'phase_commit');
    } else if (phase == 'restore') {
      _require(await secure.containsKey(key: key), 'restorable_record');
      _require(await prefs.getString(marker) == 'active', 'restorable_marker');
      _require(owner.current == null, 'fresh_owner');
      _require(await sessionStore.initialize(), 'restore_initialize');
      _require(sessionStore.user?['id'] == _account, 'restored_account');
      _require(owner.current?.accountId == _account, 'restored_owner');
      _require(fixture.verifications == 1, 'restore_reverification');
      _require(sessionStore.bookingHistorySession != null, 'restored_history');
      _require(await sessionStore.logout(), 'logout');
      _require(sessionStore.user == null, 'logout_guest');
      _require(sessionStore.bookingHistorySession == null, 'logout_history');
      _require(owner.current == null, 'logout_owner');
      _require(fixture.revocations == 1 && !fixture.active, 'logout_revoke');
      _require(!await secure.containsKey(key: key), 'logout_deleted');
      _require(await prefs.getString(marker) == 'blocked', 'logout_marker');
      await prefs.setString(_phaseKey, 'guest');
      _require(await prefs.getString(_phaseKey) == 'guest', 'phase_commit');
    } else {
      _require(!await secure.containsKey(key: key), 'restart_deleted');
      _require(await prefs.getString(marker) == 'blocked', 'restart_blocked');
      _require(await sessionStore.initialize(), 'guest_initialize');
      _require(sessionStore.user == null, 'restart_guest');
      _require(sessionStore.bookingHistorySession == null, 'restart_history');
      _require(owner.current == null, 'restart_owner');
      _require(fixture.verifications == 0, 'no_stale_verification');
      await prefs.setString(_phaseKey, 'complete');
      _require(await prefs.getString(_phaseKey) == 'complete', 'phase_commit');
    }
    _report('BT_COLD_SESSION_PASS: $stage pid=$pid');
  } catch (error) {
    // No credentials, account data, or raw storage records in CI logs.
    _report('BT_COLD_SESSION_FAIL: $stage ${error.runtimeType}');
  } finally {
    store?.dispose();
  }
}
