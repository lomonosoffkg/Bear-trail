/// Internal native-session rotation transaction. The composition root must
/// serialize this with login, logout and restoration using a single owner.
/// No production identity provider, origin or storage key is configured here.
class NativeSessionRecord {
  NativeSessionRecord({
    required this.token,
    required this.accountId,
    required this.expiresAt,
  }) {
    if (!_validToken(token) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(accountId) ||
        expiresAt <= 0) {
      throw ArgumentError('Invalid verified native session');
    }
  }

  final String token;
  final String accountId;
  /// Absolute expiry from the verified server response, in epoch milliseconds.
  final int expiresAt;

  static bool _validToken(String token) =>
      token.length == 64 && !RegExp(r'[^a-f0-9]').hasMatch(token);

  Map<String, Object> toJson() => {
    'version': 2,
    'token': token,
    'accountId': accountId,
    'expiresAt': expiresAt,
  };
}

/// Cleanup results are deliberately separate: a local failure does not skip
/// remote logout, and a completed logout request is not proof of revocation.
class NativeRotationFailure implements Exception {
  const NativeRotationFailure({
    required this.restoreBlocked,
    required this.recordDeleted,
    required this.logoutCompleted,
  });

  final bool restoreBlocked;
  final bool recordDeleted;
  final bool logoutCompleted;

  @override
  String toString() => 'native_session_reauthentication_required';
}

/// One use per verified session. The owner must synchronously invalidate all
/// old authenticated UI/booking handles, await durable writes, and never
/// publish the successor before this operation returns successfully.
/// The logout callback must revoke the family using the original bearer.
class NativeSessionRotation {
  NativeSessionRotation({
    required this.current,
    required this.invalidate,
    required this.blockRestore,
    required this.rotateToken,
    required this.verifyAccount,
    required this.saveRecord,
    required this.activateRestore,
    required this.deleteRecord,
    required this.logout,
    int Function()? nowMilliseconds,
  }) : _now = nowMilliseconds ?? _systemNow;

  final NativeSessionRecord current;
  final void Function() invalidate;
  final Future<void> Function() blockRestore;
  final Future<String> Function(String token, {required int expiresAt})
      rotateToken;
  final Future<String?> Function(String token) verifyAccount;
  final Future<void> Function(NativeSessionRecord record) saveRecord;
  final Future<void> Function() activateRestore;
  final Future<void> Function() deleteRecord;
  final Future<void> Function(String token) logout;
  final int Function() _now;
  bool _used = false;

  static int _systemNow() => DateTime.now().millisecondsSinceEpoch;

  void _requireUnexpired() {
    if (_now() >= current.expiresAt) {
      throw StateError('native_session_expired');
    }
  }

  static Future<bool> _attempt(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<NativeSessionRecord> rotate() async {
    if (_used) throw StateError('native_rotation_already_attempted');
    _used = true;
    try {
      invalidate();
      // Never send a rotation request until the old record is non-restorable.
      await blockRestore();
      _requireUnexpired();
      final token = await rotateToken(
        current.token,
        expiresAt: current.expiresAt,
      );
      _requireUnexpired();
      if (token == current.token || !NativeSessionRecord._validToken(token)) {
        throw StateError('invalid_native_successor');
      }
      if (await verifyAccount(token) != current.accountId) {
        throw StateError('native_account_mismatch');
      }
      _requireUnexpired();
      final successor = NativeSessionRecord(
        token: token,
        accountId: current.accountId,
        expiresAt: current.expiresAt,
      );
      await saveRecord(successor);
      _requireUnexpired();
      await activateRestore();
      _requireUnexpired();
      return successor;
    } catch (_) {
      // The server may have committed even if the reply was lost. No automatic
      // retry of rotation, no fallback to the old token, and no successor
      // published. Re-block even if activation partly completed.
      final blocked = await _attempt(blockRestore);
      final deleted = await _attempt(deleteRecord);
      final loggedOut = await _attempt(() => logout(current.token));
      throw NativeRotationFailure(
        restoreBlocked: blocked,
        recordDeleted: deleted,
        logoutCompleted: loggedOut,
      );
    }
  }
}
