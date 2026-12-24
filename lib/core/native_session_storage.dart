import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_session_rotation.dart';

/// Storage callbacks for a single, exclusively serialized native session
/// owner. No legacy token migration or production origin is configured here.
/// Read-back detects reported/visible write failures, not OS crash durability.
class NativeSessionStorage {
  NativeSessionStorage({
    required Uri origin,
    required this.storage,
    required this.prefs,
    int Function()? nowMilliseconds,
  }) : _origin = _validatedOrigin(origin),
       _now = nowMilliseconds ?? _systemNow;

  final FlutterSecureStorage storage;
  final SharedPreferencesAsync prefs;
  final String _origin;
  final int Function() _now;
  String? _pending;

  static int _systemNow() => DateTime.now().millisecondsSinceEpoch;

  static String _validatedOrigin(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('Invalid native session origin');
    }
    return uri.origin;
  }

  String get _key => 'bear_native_session_v2_$_origin';
  String get _marker => '${_key}_restore';

  Future<void> _setMarker(String value) async {
    await prefs.setString(_marker, value);
    if (await prefs.getString(_marker) != value) {
      throw StateError('native_session_marker_not_committed');
    }
  }

  Future<void> blockRestore() async {
    _pending = null;
    await _setMarker('blocked');
  }

  String _encode(NativeSessionRecord record) =>
      jsonEncode({...record.toJson(), 'origin': _origin});

  NativeSessionRecord? _decode(String? raw) {
    if (raw == null || raw.length > 4096) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic> ||
          value.length != 5 ||
          value['version'] is! int ||
          value['version'] != 2 ||
          value['origin'] != _origin ||
          value['token'] is! String ||
          value['accountId'] is! String ||
          value['expiresAt'] is! int) {
        return null;
      }
      final record = NativeSessionRecord(
        token: value['token'] as String,
        accountId: value['accountId'] as String,
        expiresAt: value['expiresAt'] as int,
      );
      return record.expiresAt > _now() ? record : null;
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  Future<void> saveRecord(NativeSessionRecord record) async {
    _pending = null;
    if (await prefs.getString(_marker) != 'blocked' ||
        record.expiresAt <= _now()) {
      throw StateError('native_session_save_not_allowed');
    }
    final raw = _encode(record);
    await storage.write(key: _key, value: raw);
    if (await storage.read(key: _key) != raw ||
        await prefs.getString(_marker) != 'blocked') {
      throw StateError('native_session_record_not_committed');
    }
    _pending = raw;
  }

  Future<void> activateRestore() async {
    final pending = _pending;
    _pending = null;
    if (pending == null ||
        _decode(pending) == null ||
        await prefs.getString(_marker) != 'blocked' ||
        await storage.read(key: _key) != pending) {
      throw StateError('native_session_activation_not_allowed');
    }
    await _setMarker('active');
  }

  Future<void> deleteRecord() async {
    _pending = null;
    await storage.delete(key: _key);
    if (await storage.read(key: _key) != null) {
      throw StateError('native_session_record_not_deleted');
    }
  }

  /// Never expose a cached bearer as an authenticated session until the
  /// trusted server verifier confirms its client identity. Network/storage
  /// errors propagate; the owner must not fall back to a cached identity.
  /// The verifier must validate the current server session, not decode claims.
  Future<NativeSessionRecord?> restoreVerified(
    Future<String?> Function(String token) verifyAccount,
  ) => restoreVerifiedRecord((record) => verifyAccount(record.token));

  /// Record-aware verification additionally binds the cached deadline to
  /// the current server session. Never trust the local deadline alone.
  Future<NativeSessionRecord?> restoreVerifiedRecord(
    Future<String?> Function(NativeSessionRecord record) verifyRecord,
  ) async {
    if (await prefs.getString(_marker) != 'active') return null;
    final raw = await storage.read(key: _key);
    final record = _decode(raw);
    if (record == null) return null;
    if (await verifyRecord(record) != record.accountId) return null;
    if (await prefs.getString(_marker) != 'active' ||
        await storage.read(key: _key) != raw ||
        record.expiresAt <= _now()) {
      return null;
    }
    return record;
  }
}
