import 'dart:async';
import 'dart:io';

import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/native_session_storage.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Debug-only entry point, never selected by the ordinary application build.
// The host stops and starts the same installed app ten times. The phase
// marker models a synthetic server fixture, not a production identity API.
const _phaseKey = 'bear_cold_session_ci_phase';
const _account = 'cold-ci-account';
final _token = List.filled(64, 'c').join();
final _successor = List.filled(64, 'd').join();

void _require(bool condition, String code) {
  if (!condition) throw StateError(code);
}

class _Fixture implements Gateway {
  _Fixture(this.active, {this.rotated = false});

  bool active;
  bool rotated;
  int verifications = 0;
  int revocations = 0;
  final catalog = TrailEngine.seed();

  Future<String?> verify(String token) async {
    verifications++;
    return active && token == (rotated ? _successor : _token)
        ? _account
        : null;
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

// Test-only pause at the actual persistence/activation boundary. In this
// phase the host must terminate the process while acceptVerified is pending.
class _PausedActivationStorage extends NativeSessionStorage {
  _PausedActivationStorage({
    required super.origin,
    required super.storage,
    required super.prefs,
    required this.pause,
  });

  final Future<void> Function() pause;

  @override
  Future<void> activateRestore() => pause();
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

// Independent synthetic server receipt. Only the random fixture ID goes in
// preferences. The client must recover its own intent from secure storage.
class _ColdBooking {
  _ColdBooking(this.prefs, this.phase);

  static const _receipt = 'bear_cold_ci_server_receipt';
  static const _start = '2030-05-10';
  static const _end = '2030-05-13';
  static const _daily = 1050025;
  static const _total = _daily * 3;
  final SharedPreferencesAsync prefs;
  final String? phase;
  final actions = <String>[];
  String? quotedId;

  Future<BookingJson> send(String action, BookingJson input) async {
    actions.add(action);
    if (action == 'getRentalAvailability') {
      _require(phase == 'interrupt-booking' && actions.length == 1, 'inventory');
      _require(input.length == 3 && input['carId'] == '1', 'inventory_car');
      _require(input['startDay'] == _start && input['endDay'] == _end, 'dates');
      _require(await prefs.getString(_receipt) == null, 'duplicate_booking');
      return {'available': true};
    }
    final id = input['id'];
    if (id is! String || id.isEmpty) throw StateError('missing_booking_id');
    if (phase == 'recover-booking') {
      _require(action == 'getReservation' && input.length == 1, 'read_only');
      _require(await prefs.getString(_receipt) == id, 'wrong_receipt');
      return {
        'id': id,
        'carId': '1',
        'startDay': _start,
        'endDay': _end,
        'totalMinor': _total,
        'currency': 'KGS',
        'status': 'pending',
      };
    }
    _require(phase == 'interrupt-booking', 'unexpected_booking_action');
    _require(input['carId'] == '1' && input['routeId'] == null, 'car');
    _require(input['startDay'] == _start && input['endDay'] == _end, 'dates');
    _require(await prefs.getString(_receipt) == null, 'duplicate_booking');
    if (action == 'quoteRental') {
      _require(actions.length == 2, 'duplicate_quote');
      quotedId = id;
      return {
        'id': id,
        'dailyRateMinor': _daily,
        'totalMinor': _total,
        'currency': 'KGS',
        'policyRevision': 1,
        'expiresAt': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
      };
    }
    _require(action == 'reserveRental' && actions.length == 3, 'write_once');
    _require(id == quotedId, 'changed_booking_id');
    _require(input['acceptedTotalMinor'] == _total, 'accepted_total');
    _require(input['acceptedCurrency'] == 'KGS', 'accepted_currency');
    await prefs.setString(_receipt, id);
    _require(await prefs.getString(_receipt) == id, 'receipt_commit');
    await prefs.setString(_phaseKey, 'recover-booking');
    _require(await prefs.getString(_phaseKey) == 'recover-booking', 'phase');
    _report('BT_COLD_SESSION_PASS: interrupt-booking pid=$pid');
    // The host kills the process after the synthetic commit, before a reply.
    return Completer<BookingJson>().future;
  }

  Future<BookingJson?> request(TrailStore store) => store.requestQuotedRental(
    carId: '1',
    startDay: _start,
    endDay: _end,
    mode: 'self',
    extras: const [],
    confirm: (quote) async =>
        quote.totalMinor == _total && quote.currency == 'KGS',
  );

  Future<void> recover(TrailStore store) async {
    final view = await store.inspectQuotedRecovery();
    if (view == null) throw StateError('missing_secure_intent');
    final intent = view.intent;
    _require(intent.terms.id == await prefs.getString(_receipt), 'original_id');
    _require(intent.totalMinor == _total && intent.currency == 'KGS', 'amount');
    _require(await request(store) == null, 'unresolved_block');
    _require(store.error == 'quoteRecoveryRequired', 'unresolved_reason');
    _require(actions.isEmpty, 'unexpected_automatic_request');
    final result = await store.resolveQuotedRecovery(
      view,
      QuotedRecoveryAction.check,
    );
    _require(result?['status'] == 'pending', 'recovered_status');
    _require(result?['id'] == intent.terms.id, 'recovered_id');
    _require(await store.inspectQuotedRecovery() != null, 'premature_cleanup');
    _require(await store.acknowledgeRecoveredBooking(view), 'acknowledge');
    _require(actions.length == 1 && actions.single == 'getReservation', 'replay');
    await prefs.setString(_phaseKey, 'booking-cleared');
    _require(await prefs.getString(_phaseKey) == 'booking-cleared', 'phase');
  }

  Future<void> verifyCleared(TrailStore store) async {
    _require(await prefs.getString(_receipt) != null, 'lost_server_receipt');
    _require(await store.inspectQuotedRecovery() == null, 'intent_returned');
    _require(store.error == null && actions.isEmpty, 'cleanup_read_failed');
    _require(await store.logout(), 'booking_logout');
    await prefs.remove(_receipt);
  }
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
      phase == null ||
          phase == 'restore' ||
          phase == 'guest' ||
          phase == 'interrupt-save' ||
          phase == 'recover-blocked' ||
          phase == 'interrupt-rotate' ||
          phase == 'recover-rotation' ||
          phase == 'interrupt-booking' ||
          phase == 'recover-booking' ||
          phase == 'booking-cleared',
      'unexpected_phase',
    );
    final fixture = _Fixture(
      phase == 'restore' ||
          phase == 'recover-blocked' ||
          phase == 'recover-rotation' ||
          phase == 'recover-booking' ||
          phase == 'booking-cleared',
      rotated: phase == 'recover-rotation',
    );
    final booking = _ColdBooking(prefs, phase);
    final sessionStorage = phase == 'interrupt-save'
        ? _PausedActivationStorage(
            origin: origin,
            storage: secure,
            prefs: prefs,
            pause: () async {
              _require(fixture.verifications == 1, 'interrupted_verified');
              _require(await secure.containsKey(key: key), 'staged_record');
              _require(
                await prefs.getString(marker) == 'blocked',
                'staged_marker',
              );
              await prefs.setString(_phaseKey, 'recover-blocked');
              _require(
                await prefs.getString(_phaseKey) == 'recover-blocked',
                'phase_commit',
              );
              _report('BT_COLD_SESSION_PASS: interrupt-save pid=$pid');
              // Deliberately never activate or run cleanup in this process.
              await Completer<void>().future;
            },
          )
        : NativeSessionStorage(origin: origin, storage: secure, prefs: prefs);
    late final NativeSessionOwner owner;
    owner = NativeSessionOwner(
      storage: sessionStorage,
      verifyAccount: fixture.verify,
      rotateToken: (token, {required expiresAt}) async {
        _require(phase == 'interrupt-rotate', 'unexpected_rotation');
        _require(fixture.active && !fixture.rotated, 'rotation_fixture');
        _require(token == _token, 'rotation_token');
        _require(
          expiresAt > DateTime.now().millisecondsSinceEpoch,
          'rotation_expiry',
        );
        _require(owner.current == null, 'rotation_owner_invalidated');
        final currentStore = store;
        _require(
          currentStore != null && currentStore.bookingHistorySession == null,
          'rotation_history_invalidated',
        );
        _require(
          await prefs.getString(marker) == 'blocked',
          'rotation_restore_blocked',
        );
        _require(await secure.containsKey(key: key), 'rotation_old_record');
        // Model the server committing a successor before returning a reply.
        // This fixture is not an actual remote session or D1 mutation.
        fixture.rotated = true;
        await prefs.setString(_phaseKey, 'recover-rotation');
        _require(
          await prefs.getString(_phaseKey) == 'recover-rotation',
          'phase_commit',
        );
        _report('BT_COLD_SESSION_PASS: interrupt-rotate pid=$pid');
        // Host kills this process before a successor can reach the client.
        return Completer<String>().future;
      },
      revokeToken: fixture.revoke,
    );
    final sessionStore = TrailStore(
      gateway: fixture,
      prefs: prefs,
      storage: secure,
      nativeSessionOwner: owner,
      nativeLogin: fixture.login,
      quotedBookingFactory: (account, token) {
        _require(account == _account && token == _token, 'booking_identity');
        return BookingRecoveryJournal.secure(
          client: QuotedBookingClient(booking.send),
          accountId: account,
          environment: origin.origin,
          storage: secure,
        );
      },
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
    } else if (phase == 'guest') {
      _require(!await secure.containsKey(key: key), 'restart_deleted');
      _require(await prefs.getString(marker) == 'blocked', 'restart_blocked');
      _require(await sessionStore.initialize(), 'guest_initialize');
      _require(sessionStore.user == null, 'restart_guest');
      _require(sessionStore.bookingHistorySession == null, 'restart_history');
      _require(owner.current == null, 'restart_owner');
      _require(fixture.verifications == 0, 'no_stale_verification');
      await prefs.setString(_phaseKey, 'interrupt-save');
      _require(
        await prefs.getString(_phaseKey) == 'interrupt-save',
        'phase_commit',
      );
    } else if (phase == 'interrupt-save') {
      _require(await sessionStore.initialize(), 'interrupt_initialize');
      _require(sessionStore.user == null, 'interrupt_guest');
      await sessionStore.authenticate(
        'cold@example.invalid',
        'synthetic-cold-ci',
      );
      throw StateError('unexpected_activation_return');
    } else if (phase == 'recover-blocked') {
      _require(await secure.containsKey(key: key), 'interrupted_record');
      _require(await prefs.getString(marker) == 'blocked', 'interrupted_marker');
      _require(await sessionStore.initialize(), 'recovery_initialize');
      _require(sessionStore.user == null, 'recovery_guest');
      _require(sessionStore.bookingHistorySession == null, 'recovery_history');
      _require(owner.current == null, 'recovery_owner');
      _require(fixture.verifications == 0, 'blocked_token_not_verified');
      _require(!await secure.containsKey(key: key), 'recovery_deleted');
      _require(await prefs.getString(marker) == 'blocked', 'recovery_marker');
      await prefs.setString(_phaseKey, 'interrupt-rotate');
      _require(
        await prefs.getString(_phaseKey) == 'interrupt-rotate',
        'phase_commit',
      );
    } else if (phase == 'interrupt-rotate') {
      _require(await sessionStore.initialize(), 'rotation_initialize');
      _require(sessionStore.user == null, 'rotation_initial_guest');
      _require(
        await sessionStore.authenticate(
          'cold@example.invalid',
          'synthetic-cold-ci',
        ),
        'rotation_login',
      );
      final handle = owner.current;
      _require(handle != null, 'rotation_handle');
      _require(sessionStore.bookingHistorySession != null, 'rotation_history');
      await sessionStore.rotateNativeSession();
      throw StateError('unexpected_rotation_return');
    } else if (phase == 'recover-rotation') {
      _require(fixture.rotated && fixture.active, 'rotation_server_committed');
      _require(await secure.containsKey(key: key), 'rotation_interrupted_record');
      _require(await prefs.getString(marker) == 'blocked', 'rotation_marker');
      _require(await sessionStore.initialize(), 'rotation_recovery_initialize');
      _require(sessionStore.user == null, 'rotation_recovery_guest');
      _require(
        sessionStore.bookingHistorySession == null,
        'rotation_recovery_history',
      );
      _require(owner.current == null, 'rotation_recovery_owner');
      _require(fixture.verifications == 0, 'rotation_no_stale_verification');
      _require(!await secure.containsKey(key: key), 'rotation_recovery_deleted');
      _require(
        await prefs.getString(marker) == 'blocked',
        'rotation_recovery_marker',
      );
      await prefs.setString(_phaseKey, 'interrupt-booking');
      _require(await prefs.getString(_phaseKey) == 'interrupt-booking', 'phase');
    } else if (phase == 'interrupt-booking') {
      _require(await sessionStore.initialize(), 'booking_initialize');
      _require(sessionStore.user == null, 'booking_initial_guest');
      _require(
        await sessionStore.authenticate('cold@example.invalid', 'synthetic-cold-ci'),
        'booking_login',
      );
      await booking.request(sessionStore);
      throw StateError('unexpected_booking_reply');
    } else {
      _require(await sessionStore.initialize(), 'booking_restore');
      _require(sessionStore.user?['id'] == _account, 'booking_account');
      _require(fixture.verifications == 1, 'booking_reverification');
      if (phase == 'recover-booking') {
        await booking.recover(sessionStore);
      } else {
        await booking.verifyCleared(sessionStore);
        _require(!await secure.containsKey(key: key), 'booking_logout_key');
        await prefs.setString(_phaseKey, 'complete');
        _require(await prefs.getString(_phaseKey) == 'complete', 'phase_commit');
      }
    }
    _report('BT_COLD_SESSION_PASS: $stage pid=$pid');
  } catch (error) {
    // No credentials, account data, or raw storage records in CI logs.
    _report('BT_COLD_SESSION_FAIL: $stage ${error.runtimeType}');
  } finally {
    store?.dispose();
  }
}
