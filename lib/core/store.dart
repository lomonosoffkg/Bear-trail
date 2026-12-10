import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';
import 'gateway.dart';
import 'words.dart';
import 'visibility_session.dart';

class TrailStore extends ChangeNotifier {
  TrailStore({
    required this.gateway,
    required this.prefs,
    FlutterSecureStorage? storage,
    this.visibility,
  }) : storage = storage ?? const FlutterSecureStorage();

  final Gateway gateway;
  final SharedPreferencesAsync prefs;
  final FlutterSecureStorage storage;
  final VisibilitySession? visibility;
  Timer? _visibilityTimer;
  Object? _visibilityRequest;
  List<String> _publishedRouteIds = const [];
  bool _publishedRoutesSection = false;
  String language = 'ru';
  String currency = 'KGS';
  String? _token;
  Json? state;
  bool busy = false;
  String? error;

  bool get demo => gateway is DemoGateway;
  Json? get user => state?['user'];
  bool get admin => user?['role'] == 'admin';
  Json get settings => state?['settings'] ?? {};
  List<Json> get cars => list('cars');
  List<Json> get orders => list('orders');
  List<Json> list(String key) => (state?[key] as List? ?? []).cast<Json>();
  String t(String key) => word(language, key);

  // Never fall back to unfiltered routes in a real gateway. Historical orders
  // and the independent safety information are not filtered by this projection.
  bool get canShowRoutes => visibility?.visible('routes') ?? demo;

  bool _routeAllowed(Json route) {
    final id = route['id'];
    return canShowRoutes &&
        route['active'] == true &&
        id is String &&
        (visibility?.visible(id) ?? demo);
  }

  List<Json> get visibleRoutes =>
      list('routes').where(_routeAllowed).toList(growable: false);

  bool canOpenRoute(String id) =>
      list('routes').any((route) => route['id'] == id && _routeAllowed(route));

  void _publishVisibility() {
    final ids = visibleRoutes.map((route) => route['id'] as String).toList();
    final section = canShowRoutes;
    if (section == _publishedRoutesSection &&
        listEquals(ids, _publishedRouteIds)) {
      return;
    }
    _publishedRoutesSection = section;
    _publishedRouteIds = ids;
    notifyListeners();
  }

  Future<void> resumeVisibility() async {
    final session = visibility;
    if (session == null || _visibilityTimer != null) return;
    session.setOnline(true);
    _visibilityTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // Remove expired projections even when no user action occurs.
      _publishVisibility();
      if (timer.tick % 20 == 0) unawaited(refreshVisibility());
    });
    await refreshVisibility();
  }

  Future<void> refreshVisibility() async {
    final session = visibility;
    if (session == null || _visibilityTimer == null ||
        _visibilityRequest != null) {
      return;
    }
    final ticket = Object();
    _visibilityRequest = ticket;
    await session.refresh();
    // A suspended or disposed store must ignore late responses.
    if (!identical(_visibilityRequest, ticket)) return;
    _visibilityRequest = null;
    _publishVisibility();
  }

  void suspendVisibility({bool notify = true}) {
    _visibilityTimer?.cancel();
    _visibilityTimer = null;
    _visibilityRequest = null;
    visibility?.setOnline(false);
    _publishedRouteIds = const [];
    _publishedRoutesSection = false;
    if (notify && visibility != null) notifyListeners();
  }

  @override
  void dispose() {
    suspendVisibility(notify: false);
    super.dispose();
  }
  Future<Json> availability(String id) =>
      gateway.call('availability', {'car': id}, _token);

  String money(num amount, [num? rate]) {
    final converted = currency == 'USD'
        ? (amount / (rate ?? settings['usdRate'] ?? 87.5)).toStringAsFixed(2)
        : amount.round().toString();
    final parts = converted.split('.');
    final whole = parts[0].replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ' ',
    );
    return currency == 'USD' ? '\$$whole.${parts[1]}' : '$whole сом';
  }

  Future<bool> _run(Future<void> Function() work) async {
    if (busy) return false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await work();
      return true;
    } on TrailError catch (e) {
      error = e.code;
      return false;
    } catch (_) {
      error = 'networkError';
      return false;
    } finally {
      busy = false;
      // Gateway snapshots may arrive after the visibility projection. Track
      // what the next frame will actually render, including this new catalog.
      if (visibility != null) {
        _publishedRoutesSection = canShowRoutes;
        _publishedRouteIds =
            visibleRoutes.map((route) => route['id'] as String).toList();
      }
      notifyListeners();
    }
  }

  String get _sessionKey => demo ? 'bear_demo_token' : 'bear_api_token_$apiUrl';

  Future<void> _refresh() async {
    final next = await gateway.call('snapshot', {}, _token);
    final account = next['user'];
    if (account != null && (account is! Map || account['role'] != 'client')) {
      final hadToken = _token != null;
      _token = null;
      state = null;
      if (hadToken) await storage.delete(key: _sessionKey);
      throw const TrailError('forbidden');
    }
    state = next;
    if (user == null && _token != null) {
      _token = null;
      await storage.delete(key: _sessionKey);
    }
  }

  Future<bool> refresh() => _run(_refresh);

  // Debug CI evidence contains only a stage, exception type/code and car count.
  // Never records tokens, request data, credentials or customer information.
  static void _startupEvidence(
    String status, {
    String filename = 'beartrail-ci-startup.txt',
  }) {
    if (!kDebugMode || !const bool.fromEnvironment('BEAR_CI_SMOKE')) return;
    try {
      final file = File(
        '${Directory.systemTemp.path}/$filename',
      );
      file.writeAsStringSync(status, flush: true);
    } on FileSystemException {
      debugPrint('BearTrail CI startup evidence unavailable');
    }
  }

  // This is separate from catalog initialization: the fleet must actually
  // finish a Flutter frame before simulator CI captures its screenshot.
  void recordFleetFrame(int visibleCars) {
    if (!demo || busy || state == null) return;
    _startupEvidence(
      'fleet-frame:$visibleCars',
      filename: 'beartrail-ci-fleet-frame.txt',
    );
  }

  Future<bool> initialize() => _run(() async {
    var stage = 'preferences';
    _startupEvidence(stage);
    try {
      final saved = await prefs.getString('language');
      if (languages.contains(saved)) language = saved!;
      currency = await prefs.getString('currency') == 'USD' ? 'USD' : 'KGS';
      stage = 'secure-storage';
      _startupEvidence(stage);
      _token = await storage.read(key: _sessionKey);
      stage = 'snapshot';
      _startupEvidence(stage);
      await _refresh();
      _startupEvidence('catalog-ready:${cars.length}');
    } on PlatformException catch (e) {
      final code = RegExp(r'^[A-Za-z0-9_. -]{1,64}$').hasMatch(e.code)
          ? e.code
          : 'redacted';
      final detail = e.details is int ? ':${e.details}' : '';
      _startupEvidence('failed:$stage:PlatformException:$code$detail');
      rethrow;
    } catch (e) {
      _startupEvidence('failed:$stage:${e.runtimeType}');
      rethrow;
    }
  });

  Future<void> preferences({String? language, String? currency}) async {
    if (language != null) {
      this.language = language;
      await prefs.setString('language', language);
    }
    if (currency != null) {
      this.currency = currency;
      await prefs.setString('currency', currency);
    }
    notifyListeners();
  }

  Future<bool> authenticate(
    String email,
    String password, {
    bool register = false,
  }) => _run(() async {
    final input = {'email': email, 'password': password};
    if (register) await gateway.call('register', input);
    final token = (await gateway.call('login', input))['token'];
    if (token is! String || token.isEmpty) {
      throw const TrailError('invalidCredentials');
    }
    final next = await gateway.call('snapshot', {}, token);
    final account = next['user'];
    if (account is! Map || account['role'] != 'client') {
      throw const TrailError('forbidden');
    }
    await storage.write(key: _sessionKey, value: token);
    _token = token;
    state = next;
  });

  Future<bool> logout() => _run(() async {
    await gateway.call('logout', {}, _token);
    _token = null;
    state = null;
    await storage.delete(key: _sessionKey);
    await _refresh();
  });

  Future<bool> mutate(String action, Json input, {String? routeId}) => _run(() async {
    // Recheck after any authentication dialog and immediately before sending.
    if (action == 'book' && routeId != null) {
      if (!canOpenRoute(routeId)) {
        throw const TrailError('forbidden');
      }
      if (!demo) {
        final session = visibility;
        if (session == null) {
          throw const TrailError('forbidden');
        }
        // Never downgrade a route-linked request to ordinary rental.
        // Legacy servers reject this action until the D1 guard is wired.
        await gateway.call('bookRoute', {
          ...input,
          'routeId': routeId,
          'platform': session.platform.name,
        }, _token);
        await _refresh();
        return;
      }
    }
    await gateway.call(action, input, _token);
    await _refresh();
  });
}
