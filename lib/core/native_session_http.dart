import 'dart:convert';
import 'dart:io';

class NativeSessionIdentity {
  const NativeSessionIdentity({
    required this.accountId,
    required this.platform,
    required this.expiresAt,
  });

  final String accountId;
  final String platform;
  final int expiresAt;
}

/// Bearer lifecycle for the same service that issues email challenges.
/// A failed rotation is ambiguous: never retry automatically. The caller
/// must require fresh verified identity and may revoke the old lineage.
class NativeSessionHttp {
  NativeSessionHttp(Uri origin, {HttpClient Function()? createClient})
    : _origin = origin,
      _createClient = createClient ?? HttpClient.new {
    if (origin.scheme != 'https' ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        origin.hasQuery ||
        origin.hasFragment) {
      throw ArgumentError('Invalid session origin');
    }
  }

  final Uri _origin;
  final HttpClient Function() _createClient;
  static const _timeout = Duration(seconds: 20);
  static const _maxResponse = 4096;
  static bool _validToken(String value) =>
      value.length == 64 && !RegExp(r'[^a-f0-9]').hasMatch(value);

  /// Rotation inherits the verified absolute expiry. A different deadline,
  /// malformed response or repeated token is not an accepted successor.
  Future<String> rotate(String token, {required int expiresAt}) async {
    if (expiresAt <= 0) throw ArgumentError('Invalid session deadline');
    final result = await _exchange(token, action: 'rotate');
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(result!));
    } catch (_) {
      throw StateError('invalid_session_response');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 2 ||
        decoded['token'] is! String ||
        !_validToken(decoded['token'] as String) ||
        decoded['token'] == token ||
        decoded['expiresAt'] is! int ||
        decoded['expiresAt'] != expiresAt) {
      throw StateError('invalid_session_response');
    }
    return decoded['token'] as String;
  }

  /// Verify identity independently with the trusted HTTPS service.
  /// Only an exact unauthenticated response means no identity.
  /// Any issued or cached deadline must be checked by the caller.
  Future<NativeSessionIdentity?> identity(
    String token, {
    required String platform,
    int? expiresAt,
  }) async {
    if ((platform != 'ios' && platform != 'android') ||
        (expiresAt != null && expiresAt <= 0)) {
      throw ArgumentError('Invalid identity expectation');
    }
    final result = await _exchange(token, action: 'identity');
    if (result == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(result));
    } catch (_) {
      throw StateError('invalid_session_response');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 3 ||
        decoded['accountId'] is! String ||
        decoded['platform'] != platform ||
        decoded['expiresAt'] is! int) {
      throw StateError('invalid_session_response');
    }
    final accountId = decoded['accountId'] as String;
    final deadline = decoded['expiresAt'] as int;
    if (RegExp(
              r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$',
            ).firstMatch(accountId)?.group(0) !=
            accountId ||
        deadline <= DateTime.now().millisecondsSinceEpoch ||
        (expiresAt != null && deadline != expiresAt)) {
      throw StateError('invalid_session_response');
    }
    return NativeSessionIdentity(
      accountId: accountId,
      platform: platform,
      expiresAt: deadline,
    );
  }

  /// A 204 confirms the request completed, not whether the token existed.
  /// A network failure cannot confirm server-side revocation.
  Future<void> logout(String token) async {
    await _exchange(token, action: 'logout');
  }

  Future<void> logoutAll(String token) async {
    await _exchange(token, action: 'logout-all');
  }

  Future<List<int>?> _exchange(String token, {required String action}) async {
    if (!_validToken(token)) throw ArgumentError('Invalid session token');
    final client = _createClient()..connectionTimeout = _timeout;
    try {
      return await _request(client, token, action).timeout(_timeout);
    } catch (_) {
      throw StateError('session_transport_failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<List<int>?> _request(
    HttpClient client,
    String token,
    String action,
  ) async {
    final identity = action == 'identity';
    final logout = action == 'logout' || action == 'logout-all';
    final request = await client.postUrl(
      _origin.replace(path: '/api/client/session/$action'),
    );
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.contentLength = 0;
    final response = await request.close();
    final denied = identity && response.statusCode == HttpStatus.unauthorized;
    if ((!denied &&
            response.statusCode !=
                (logout ? HttpStatus.noContent : HttpStatus.ok)) ||
        (!logout &&
            response.headers.contentType?.mimeType != 'application/json') ||
        (identity &&
            !const {'no-store, private', 'private, no-store'}.contains(
              response.headers.value(HttpHeaders.cacheControlHeader),
            )) ||
        response.contentLength > _maxResponse) {
      throw StateError('invalid_session_response');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxResponse) {
        throw StateError('invalid_session_response');
      }
      bytes.addAll(chunk);
    }
    if (logout && bytes.isNotEmpty) {
      throw StateError('invalid_session_response');
    }
    if (denied) {
      final value = jsonDecode(utf8.decode(bytes));
      if (value is! Map<String, dynamic> ||
          value.length != 1 ||
          value['error'] != 'unauthenticated') {
        throw StateError('invalid_session_response');
      }
      return null;
    }
    return bytes;
  }
}
