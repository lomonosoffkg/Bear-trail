import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';

const apiUrl = String.fromEnvironment('BEAR_API_URL');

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
    final stored = await preferences.getString(_key);
    final (result, state) = await compute(_demo, (
      stored,
      action,
      input,
      token,
    ));
    if (stored == null || !['snapshot', 'availability'].contains(action)) {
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
      engine.addAccount('admin@beartrail.demo', 'TrailAdmin2026!', admin: true);
      engine.addAccount('client@beartrail.demo', 'TrailClient2026!');
    }
    return (engine.execute(action, input, token), jsonEncode(engine.data));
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
    final request = await _client
        .postUrl(endpoint)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    if (token != null) request.headers.set('Authorization', 'Bearer $token');
    request.write(jsonEncode({'action': action, 'input': input}));
    final response = await request.close().timeout(const Duration(seconds: 20));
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
