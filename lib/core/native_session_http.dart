import 'dart:convert';
import 'dart:io';

/// Native bearer lifecycle transport matching the isolated BearTrail-CI
/// client-session-http-fixture.mjs contract. Not wired into main.dart.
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
    final result = await _exchange(token, rotate: true);
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(result));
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

  /// A 204 confirms the request completed, not whether the token existed.
  /// A network failure cannot confirm server-side revocation.
  Future<void> logout(String token) async {
    await _exchange(token, rotate: false);
  }

  Future<List<int>> _exchange(String token, {required bool rotate}) async {
    if (!_validToken(token)) throw ArgumentError('Invalid session token');
    final client = _createClient()..connectionTimeout = _timeout;
    try {
      return await _request(client, token, rotate).timeout(_timeout);
    } catch (_) {
      throw StateError('session_transport_failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<List<int>> _request(
    HttpClient client,
    String token,
    bool rotate,
  ) async {
    final action = rotate ? 'rotate' : 'logout';
    final request = await client.postUrl(
      _origin.replace(path: '/api/client/session/$action'),
    );
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.contentLength = 0;
    final response = await request.close();
    if (response.statusCode !=
            (rotate ? HttpStatus.ok : HttpStatus.noContent) ||
        (rotate &&
            response.headers.contentType?.mimeType != 'application/json') ||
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
    if (!rotate && bytes.isNotEmpty) {
      throw StateError('invalid_session_response');
    }
    return bytes;
  }
}
