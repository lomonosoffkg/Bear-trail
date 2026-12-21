import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';

const apiUrl = String.fromEnvironment('BEAR_API_URL');

// The client must never invoke administrative commands. This is a client
// boundary, not a replacement for authorization at the actual server.
void _requireClientAction(String action) {
  if (!TrailEngine.clientActions.contains(action)) {
    throw const TrailError('forbidden');
  }
}

// Only an authenticated snapshot HTTP 401 is classified as session rejection.
// Other actions, HTTP failures and application error strings do not imply it.
class SnapshotSessionRejected extends TrailError {
  const SnapshotSessionRejected() : super('forbidden');
}

abstract class Gateway {
  Future<Json> call(String action, [Json input = const {}, String? token]);
}

class DemoGateway implements Gateway {
  DemoGateway(this.preferences);

  final SharedPreferencesAsync preferences;
  static const _key = 'bear_trail_demo_v1';

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    _requireClientAction(action);
    final stored = await preferences.getString(_key);
    final (result, state) = await compute(_demo, (
      stored,
      action,
      input,
      token,
    ));
    if (stored != state) {
      await preferences.setString(_key, state);
    }
    return result;
  }

  static (Json, String) _demo((String?, String, Json, String?) task) {
    final (stored, action, input, token) = task;
    final engine = TrailEngine(
      stored == null ? TrailEngine.seed() : jsonDecode(stored),
    );
    if (stored == null) {
      engine.addAccount('client@beartrail.demo', 'TrailClient2026!');
    }
    if (action == 'login' && input['email'] is String) {
      final email = (input['email'] as String).trim().toLowerCase();
      if (engine.users.any((u) => u['email'] == email && u['role'] != 'client')) {
        throw const TrailError('invalidCredentials');
      }
    }
    if (token != null && action != 'logout') {
      final account = engine.execute('snapshot', {}, token)['user'];
      if (account != null && account['role'] != 'client') {
        if (action != 'snapshot') throw const TrailError('forbidden');
        engine.execute('logout', {}, token);
        return (engine.execute('snapshot', {}), jsonEncode(engine.data));
      }
    }
    return (engine.executeClient(action, input, token), jsonEncode(engine.data));
  }
}

class ApiGateway implements Gateway {
  ApiGateway(String url) : endpoint = Uri.parse(url) {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty) {
      throw ArgumentError('BEAR_API_URL must use HTTPS');
    }
  }

  final Uri endpoint;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    // Never send unquoted booking writes to a live legacy endpoint.
    if (action == 'book' || action == 'bookRoute') {
      throw const TrailError('quoteUnavailable');
    }
    _requireClientAction(action);
    final request = await _client
        .postUrl(endpoint)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    if (token != null) request.headers.set('Authorization', 'Bearer $token');
    request.write(jsonEncode({'action': action, 'input': input}));
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (action == 'snapshot' &&
        token != null &&
        response.statusCode == HttpStatus.unauthorized) {
      // Status is authoritative even for an empty or non-JSON error body.
      try {
        await response.drain<void>().timeout(const Duration(seconds: 20));
      } catch (_) {
        // A broken error body must not preserve an already rejected session.
      }
      throw const SnapshotSessionRejected();
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20));
    final json = jsonDecode(body) as Json;
    if (response.statusCode != 200) {
      throw TrailError(json['error'] ?? 'networkError');
    }
    return json;
  }
}
