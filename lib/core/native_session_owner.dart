import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_session_http.dart';

import 'native_session_rotation.dart';
import 'native_session_storage.dart';

/// Single in-process owner of the isolated native session modules.
/// The composition root must supply a trusted server identity verifier and
/// must use this owner exclusively for its storage namespace. It must not
/// expose cached credentials or retain a handle after [isCurrent] is false.
/// No production endpoint or login provider is selected here.
class NativeSessionOwner {
  NativeSessionOwner({
    required this.storage,
    required this.verifyAccount,
    required this.rotateToken,
    required this.revokeToken,
    Future<String?> Function(String token, {required int expiresAt})?
    verifyAccountAtDeadline,
    int Function()? nowMilliseconds,
  }) : _verifyAccountAtDeadline = verifyAccountAtDeadline,
       _now = nowMilliseconds ?? _systemNow;

  /// Explicit native composition for an already trusted service origin.
  /// Both secure storage and all bearer operations use the same origin.
  /// This does not configure an identity provider or select a live endpoint.
  factory NativeSessionOwner.withHttp({
    required Uri origin,
    required String platform,
    required FlutterSecureStorage storage,
    required SharedPreferencesAsync prefs,
    HttpClient Function()? createClient,
  }) {
    if (platform != 'ios' && platform != 'android') {
      throw ArgumentError('Invalid native session platform');
    }
    final http = NativeSessionHttp(origin, createClient: createClient);
    return NativeSessionOwner(
      storage: NativeSessionStorage(
        origin: origin,
        storage: storage,
        prefs: prefs,
      ),
      verifyAccount: (_) async =>
          throw StateError('native_session_deadline_required'),
      verifyAccountAtDeadline: (token, {required expiresAt}) async =>
          (await http.identity(
            token,
            platform: platform,
            expiresAt: expiresAt,
          ))?.accountId,
      rotateToken: http.rotate,
      revokeToken: http.logout,
    );
  }

  final NativeSessionStorage storage;
  final Future<String?> Function(String token) verifyAccount;
  final Future<String?> Function(String token, {required int expiresAt})?
  _verifyAccountAtDeadline;
  final Future<String> Function(String token, {required int expiresAt})
  rotateToken;
  final Future<void> Function(String token) revokeToken;
  final int Function() _now;
  Future<void> _tail = Future<void>.value();
  int _generation = 0;
  NativeSessionRecord? _record;
  String? _revocationToken;

  static int _systemNow() => DateTime.now().millisecondsSinceEpoch;

  NativeSessionRecord? get current {
    final record = _record;
    if (record == null) return null;
    if (record.expiresAt <= _now()) {
      // Once observed expired, a wall-clock rollback must not resurrect
      // this handle. Retain the revocation token for durable logout cleanup.
      _record = null;
      return null;
    }
    return record;
  }

  bool isCurrent(NativeSessionRecord handle) => identical(current, handle);

  /// A UI wake-up hint only. Each operation must still check isCurrent.
  Duration remaining(NativeSessionRecord handle) => isCurrent(handle)
      ? Duration(milliseconds: handle.expiresAt - _now())
      : Duration.zero;

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _check(int generation) {
    if (generation != _generation) {
      throw StateError('native_session_superseded');
    }
  }

  void _requireEmpty() {
    if (_record != null || _revocationToken != null) {
      throw StateError('native_session_already_owned');
    }
  }

  Future<String?> _verifiedAccount(String token, int expiresAt) {
    final verify = _verifyAccountAtDeadline;
    return verify == null
        ? verifyAccount(token)
        : verify(token, expiresAt: expiresAt);
  }

  Future<void> _verify(NativeSessionRecord record, int generation) async {
    _check(generation);
    if (record.expiresAt <= _now() ||
        await _verifiedAccount(record.token, record.expiresAt) !=
            record.accountId ||
        record.expiresAt <= _now()) {
      throw StateError('native_session_verification_failed');
    }
    _check(generation);
  }

  /// Accept a record only from an explicitly trusted login provider. The
  /// server verifier still has to confirm its identity before persistence.
  Future<NativeSessionRecord> acceptVerified(NativeSessionRecord record) {
    final generation = _generation;
    return _serialize(() async {
      _check(generation);
      _requireEmpty();
      _revocationToken = record.token;
      try {
        await storage.blockRestore();
        await _verify(record, generation);
        await storage.saveRecord(record);
        _check(generation);
        await storage.activateRestore();
        _check(generation);
        if (record.expiresAt <= _now()) {
          throw StateError('native_session_expired');
        }
        return _record = record;
      } catch (_) {
        throw await _cleanup();
      }
    });
  }

  /// Accept the exact result of the trusted server proof issuer (token and
  /// absolute epoch milliseconds). Identity is derived independently from
  /// the server verifier, never from email or a caller-supplied account ID.
  /// This is a composition boundary, not a provider or HTTP endpoint.
  Future<NativeSessionRecord> acceptIssued(
    Object? issued, {
    bool Function()? isActive,
  }) async {
    final generation = _generation;
    if (issued is! Map<String, dynamic> ||
        issued.length != 2 ||
        issued['token'] is! String ||
        issued['expiresAt'] is! int) {
      throw StateError('invalid_issued_session');
    }
    final token = issued['token'] as String;
    final expiresAt = issued['expiresAt'] as int;
    if (token.length != 64 ||
        RegExp(r'[^a-f0-9]').hasMatch(token) ||
        expiresAt <= 0) {
      throw StateError('invalid_issued_session');
    }
    return _serialize(() async {
      // A late one-time exchange must not activate a disposed login flow.
      // Do not touch storage or revoke an already-owned token in this path.
      if (generation != _generation || isActive?.call() == false) {
        if (_revocationToken != token) {
          await _attempt(() => revokeToken(token));
        }
        throw StateError('native_session_superseded');
      }
      void checkActive() {
        _check(generation);
        if (isActive?.call() == false) {
          throw StateError('native_session_superseded');
        }
      }

      if (_record != null || _revocationToken != null) {
        // A fresh proof creates an independent server session. Reject and
        // revoke a competing issuance without disturbing the owned session.
        // Never revoke the exact token already owned by this owner.
        if (_revocationToken != token) {
          await _attempt(() => revokeToken(token));
        }
        throw StateError('native_session_already_owned');
      }
      _revocationToken = token;
      try {
        await storage.blockRestore();
        checkActive();
        if (expiresAt <= _now()) {
          throw StateError('native_session_expired');
        }
        final accountId = await _verifiedAccount(token, expiresAt);
        checkActive();
        if (accountId == null || expiresAt <= _now()) {
          throw StateError('native_session_verification_failed');
        }
        final record = NativeSessionRecord(
          token: token,
          accountId: accountId,
          expiresAt: expiresAt,
        );
        await storage.saveRecord(record);
        checkActive();
        await storage.activateRestore();
        checkActive();
        if (expiresAt <= _now()) {
          throw StateError('native_session_expired');
        }
        return _record = record;
      } catch (_) {
        throw await _cleanup();
      }
    });
  }

  Future<NativeSessionRecord?> restore() {
    final generation = _generation;
    return _serialize(() async {
      _check(generation);
      _requireEmpty();
      try {
        final record = await storage.restoreVerifiedRecord((record) async {
          final account = await _verifiedAccount(
            record.token,
            record.expiresAt,
          );
          // A cached bearer is not owned until its identity is verified.
          // A transport or deadline error must not revoke an unrelated
          // valid server session merely because it was found in local storage.
          if (account == record.accountId) {
            _revocationToken = record.token;
          }
          return account;
        });
        _check(generation);
        if (record == null || record.expiresAt <= _now()) {
          // Recheck at the owner boundary after asynchronous storage and
          // verification. Never return a handle that expired during restore.
          // A rejected cached identity must not silently become usable later.
          await storage.blockRestore();
          await storage.deleteRecord();
          _revocationToken = null;
          return null;
        }
        return _record = record;
      } catch (_) {
        throw await _cleanup();
      }
    });
  }

  /// Explicit rotation only. A second request using the old handle fails;
  /// no automatic retry is attempted on an ambiguous network result.
  Future<NativeSessionRecord> rotate(NativeSessionRecord handle) {
    final generation = _generation;
    final ownedAtRequest = identical(_record, handle);
    return _serialize(() async {
      _check(generation);
      if (!isCurrent(handle)) {
        // Expiry may have cleared the handle while this request was queued.
        // Never let a stale request clean up a successor or an unrelated login.
        if (ownedAtRequest &&
            _record == null &&
            _revocationToken == handle.token) {
          throw await _cleanup();
        }
        throw StateError('stale_native_session');
      }
      final rotation = NativeSessionRotation(
        current: handle,
        invalidate: () => _record = null,
        blockRestore: storage.blockRestore,
        rotateToken: rotateToken,
        verifyAccount: (token) async {
          _check(generation);
          final id = await _verifiedAccount(token, handle.expiresAt);
          _check(generation);
          return id;
        },
        saveRecord: (record) async {
          _check(generation);
          await storage.saveRecord(record);
          _check(generation);
        },
        activateRestore: () async {
          _check(generation);
          await storage.activateRestore();
          _check(generation);
        },
        deleteRecord: storage.deleteRecord,
        logout: revokeToken,
        nowMilliseconds: _now,
      );
      try {
        final successor = await rotation.rotate();
        _check(generation);
        _revocationToken = successor.token;
        return _record = successor;
      } on NativeRotationFailure {
        // Rotation already attempted all three independent cleanup steps.
        _revocationToken = null;
        rethrow;
      } catch (_) {
        throw await _cleanup();
      }
    });
  }

  /// Synchronously invalidate handles, then serialize durable cleanup behind
  /// the in-flight operation. This is not an OS crash-durability guarantee.
  /// A completed remote request is not proof of server revocation.
  Future<NativeRotationFailure> logout({
    Future<void> Function(String)? revoke,
  }) {
    _generation++;
    _record = null;
    return _serialize(() => _cleanup(revoke: revoke));
  }

  static Future<bool> _attempt(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<NativeRotationFailure> _cleanup({
    Future<void> Function(String)? revoke,
  }) async {
    _record = null;
    final token = _revocationToken;
    _revocationToken = null;
    final blocked = await _attempt(storage.blockRestore);
    final deleted = await _attempt(storage.deleteRecord);
    final loggedOut =
        token != null && await _attempt(() => (revoke ?? revokeToken)(token));
    return NativeRotationFailure(
      restoreBlocked: blocked,
      recordDeleted: deleted,
      logoutCompleted: loggedOut,
    );
  }
}
