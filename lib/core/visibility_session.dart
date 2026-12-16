import 'dart:convert';
import 'dart:io';

enum VisibilityPlatform { android, ios }

typedef VisibilityLoader = Future<Object?> Function(VisibilityPlatform platform);

const _maxSafeInteger = 9007199254740991;
final _idPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');

class _Snapshot {
  _Snapshot(this.ids, this.received, this.until);
  final Set<String> ids;
  final int received;
  final int until;
}

/// Mobile counterpart of BearTrail-CI's public visibility contract.
/// In-memory only. Not yet attached to TrailStore or the application lifecycle.
/// Optional content fails closed; legal/emergency/history UI must stay separate.
class VisibilitySession {
  VisibilitySession(this.platform, this._load, {int Function()? monotonicMs})
    : _now = monotonicMs ?? _newClock();

  final VisibilityPlatform platform;
  final VisibilityLoader _load;
  final int Function() _now;
  bool _online = false;
  int _generation = 0;
  int _revision = 0;
  int _lastNow = 0;
  _Snapshot? _snapshot;

  static int Function() _newClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }

  void setOnline(bool value) {
    if (_online == value) return;
    _online = value;
    _generation++;
    _snapshot = null;
  }

  // Keep the high-water mark even after a connection change or bad reading.
  // An invalid clock must invalidate both cached policy and pending requests.
  int? _observeClock() {
    int? now;
    try {
      now = _now();
    } catch (_) {
      // A clock failure is treated like an invalid reading.
    }
    if (now == null || now < _lastNow || now > _maxSafeInteger) {
      _generation++;
      _snapshot = null;
      return null;
    }
    _lastNow = now;
    return now;
  }

  bool visible(String id) {
    if (!_online) return false;
    final now = _observeClock();
    if (now == null) return false;
    final snapshot = _snapshot;
    if (snapshot == null) return false;
    if (now >= snapshot.until) {
      _snapshot = null;
      return false;
    }
    return now >= snapshot.received && snapshot.ids.contains(id);
  }

  Future<bool> refresh() async {
    if (!_online) return false;
    final started = _observeClock();
    if (started == null) return false;
    final ticket = ++_generation;
    try {
      final payload = await _load(platform);
      if (!_online || ticket != _generation) return false;
      final received = _observeClock();
      if (received == null) return false;
      _snapshot = null;
      if (payload is! Map<String, dynamic>) return false;
      final revision = payload['revision'];
      final issued = payload['issuedAt'];
      final expires = payload['expiresAt'];
      final ids = payload['ids'];
      if (payload['platform'] != platform.name ||
          revision is! int ||
          revision < 1 ||
          revision > _maxSafeInteger ||
          revision < _revision ||
          issued is! int ||
          issued < 0 ||
          issued > _maxSafeInteger ||
          expires is! int ||
          expires > _maxSafeInteger ||
          expires <= issued ||
          expires - issued > 60000 ||
          received < started ||
          received - started >= expires - issued ||
          ids is! List) {
        return false;
      }
      final allowed = <String>{};
      for (final id in ids) {
        if (id is! String ||
            !_idPattern.hasMatch(id) ||
            !allowed.add(id)) {
          return false;
        }
      }
      _revision = revision;
      _snapshot = _Snapshot(allowed, received, started + expires - issued);
      return true;
    } catch (_) {
      if (ticket == _generation) _snapshot = null;
      return false;
    }
  }
}

/// Public GET only: no tokens, cookies, device identity, or GPX data.
/// No automatic calls at startup; caller must explicitly integrate this
/// transport with lifecycle and verified public server configuration.
class PublicVisibilityHttp {
  PublicVisibilityHttp(Uri origin) : _origin = origin {
    if (origin.scheme != 'https' ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        origin.hasQuery ||
        origin.hasFragment) {
      throw ArgumentError('Expected an HTTPS origin without path or query');
    }
  }

  final Uri _origin;
  static const _timeout = Duration(seconds: 12);
  static const _maxBytes = 256 * 1024;

  Uri endpoint(VisibilityPlatform platform) => _origin.replace(
    path: '/api/public/visibility',
    queryParameters: {'platform': platform.name},
  );

  Future<Object?> load(VisibilityPlatform platform) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await _read(client, platform).timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<Object?> _read(HttpClient client, VisibilityPlatform platform) async {
    final request = await client.getUrl(endpoint(platform));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != 'application/json' ||
        response.contentLength > _maxBytes) {
      throw const FormatException('Invalid visibility response');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxBytes) {
        throw const FormatException('Visibility response too large');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }
}
