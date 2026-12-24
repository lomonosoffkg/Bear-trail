import 'dart:convert';
import 'dart:io';

import 'engine.dart';
import 'native_session_http.dart';
import 'native_session_rotation.dart';
import 'quoted_booking.dart';
import 'quoted_booking_http.dart';
import 'route_catalog.dart';

abstract class Gateway {
  Future<Json> call(String action, [Json input = const {}, String? token]);
}

/// The personal key is exchanged for a short-lived bearer over HTTPS only.
/// Every call uses the same origin, including the session verifier and logout.
class CommercialApi implements Gateway {
  CommercialApi({
    required this.origin,
    required this.platform,
    HttpClient Function()? createClient,
  }) : createClient = createClient ?? HttpClient.new,
       session = NativeSessionHttp(origin, createClient: createClient) {
    if (platform != 'android' && platform != 'ios') {
      throw ArgumentError('Unsupported platform');
    }
  }

  factory CommercialApi.forDevice() => CommercialApi(
    origin: Uri.parse(
      const String.fromEnvironment(
        'BEAR_API_ORIGIN',
        defaultValue: 'https://beartrailkg.com',
      ),
    ),
    platform: Platform.operatingSystem,
  );

  final Uri origin;
  final String platform;
  final HttpClient Function() createClient;
  final NativeSessionHttp session;
  static const _timeout = Duration(seconds: 20);
  static const _limit = 4096;

  Future<Json> _exchange(String action, Json body, int expected) async {
    final client = createClient()..connectionTimeout = _timeout;
    try {
      return await _send(client, action, body, expected).timeout(_timeout);
    } on TrailError {
      rethrow;
    } catch (_) {
      throw const TrailError('networkError');
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> _send(
    HttpClient client,
    String action,
    Json body,
    int expected,
  ) async {
    final request = await client.postUrl(
      origin.replace(path: '/api/client/session/$action'),
    );
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.headers.set('X-BearTrail-Platform', platform);
    final bytes = utf8.encode(jsonEncode(body));
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    if (response.statusCode == 429) throw const TrailError('codeRateLimit');
    if (action == 'verify-key' &&
        (response.statusCode == 401 || response.statusCode == 400)) {
      throw const TrailError('badKey');
    }
    if (response.statusCode != expected ||
        response.headers.contentType?.mimeType != 'application/json' ||
        response.contentLength > _limit ||
        !(response.headers.value(HttpHeaders.cacheControlHeader) ?? '')
            .toLowerCase()
            .split(',')
            .any((part) => part.trim() == 'no-store')) {
      throw const TrailError('networkError');
    }
    final data = <int>[];
    await for (final chunk in response) {
      if (data.length + chunk.length > _limit) {
        throw const TrailError('networkError');
      }
      data.addAll(chunk);
    }
    final result = jsonDecode(utf8.decode(data));
    if (result is! Json || result.containsKey('error')) {
      throw const TrailError('networkError');
    }
    return result;
  }

  static final _keyPattern = RegExp(r'^BT(?:-[a-f0-9]{8}){4}$');

  Future<String> createKey() async {
    final result = await _exchange('create-key', {}, 201);
    final key = result['key'];
    if (result.length != 1 || key is! String || !_keyPattern.hasMatch(key)) {
      throw const TrailError('networkError');
    }
    return key;
  }

  Future<NativeSessionRecord> verifyKey(String value) async {
    // Normalize case and wrapping introduced by password manager paste.
    if (value.length > 128) throw const TrailError('badKey');
    final compact = value.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^bt[a-f0-9]{32}$').hasMatch(compact)) {
      throw const TrailError('badKey');
    }
    final key = [
      'BT',
      for (var i = 2; i < compact.length; i += 8) compact.substring(i, i + 8),
    ].join('-');
    final result = await _exchange('verify-key', {'key': key}, 200);
    if (result.length != 4 ||
        result['platform'] != platform ||
        result['accountId'] is! String ||
        result['token'] is! String ||
        result['expiresAt'] is! int) {
      throw const TrailError('networkError');
    }
    return NativeSessionRecord(
      accountId: result['accountId'] as String,
      token: result['token'] as String,
      expiresAt: result['expiresAt'] as int,
    );
  }

  BookingTransport booking(String token) => QuotedBookingHttp(
    origin.replace(path: '/api/booking'),
    token,
    createClient: createClient,
  ).call;

  // Guest cards are a read-only illustration. Price, stock and bookability
  // come exclusively from the authenticated response.
  static const _models = {
    '4runner-1': ('Toyota 4Runner №1', 'trail', 5),
    '4runner-2': ('Toyota 4Runner №2', 'limited', 7),
    '4runner-3': ('Toyota 4Runner №3', 'trd', 5),
    'rubicon-1': ('Jeep Wrangler Rubicon', 'rubicon', 5),
  };

  static Json _card(String id, String name, int? dailyRateMinor) => {
    'id': id,
    'model': name,
    'image': _models[id]?.$2 ?? '',
    'edition': id.startsWith('4runner-') ? '4RUNNER' : '4×4',
    'engine': id == 'rubicon-1' ? '3.6 L V6' : '4.0 L V6',
    'seats': _models[id]?.$3,
    'active': true,
    'rate': dailyRateMinor == null ? null : dailyRateMinor / 100,
  };

  static Json _snapshot(List<Json> cars, String? accountId) => {
    'user': accountId == null ? null : {'id': accountId, 'role': 'client'},
    'cars': cars,
    'settings': {'self': true, 'driver': false, 'market': false},
    'routes': <Json>[
      for (final route in defaultRoutes)
        if (route['active'] == true) {...route, 'gpx': ''},
    ],
  };

  static Json guest() => _snapshot([
    for (final entry in _models.entries) _card(entry.key, entry.value.$1, null),
  ], null);

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    if (action != 'snapshot' || input.isNotEmpty) {
      throw const TrailError('forbidden');
    }
    if (token == null) return guest();
    final identity = await session.identity(token, platform: platform);
    if (identity == null) throw const SessionRejected();
    final data = await booking(token)('listVehicles', {});
    final vehicles = data['vehicles'];
    if (vehicles is! List) throw const TrailError('networkError');
    final cars = <Json>[];
    final seen = <String>{};
    for (final row in vehicles) {
      if (row is! Json) throw const TrailError('networkError');
      final id = row['id'];
      final name = row['name'];
      final rate = row['dailyRateMinor'];
      if (id is! String ||
          !_models.containsKey(id) ||
          !seen.add(id) ||
          name is! String ||
          name.trim().isEmpty ||
          rate is! int ||
          rate <= 0 ||
          rate > 100000000 ||
          row['currency'] != 'KGS') {
        throw const TrailError('networkError');
      }
      cars.add(_card(id, name, rate));
    }
    return _snapshot(cars, identity.accountId);
  }
}
