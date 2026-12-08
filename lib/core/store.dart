import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';
import 'gateway.dart';
import 'words.dart';

class TrailStore extends ChangeNotifier {
  TrailStore({
    required this.gateway,
    required this.prefs,
    FlutterSecureStorage? storage,
  }) : storage = storage ?? const FlutterSecureStorage();

  final Gateway gateway;
  final SharedPreferencesAsync prefs;
  final FlutterSecureStorage storage;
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
      notifyListeners();
    }
  }

  String get _sessionKey => demo ? 'bear_demo_token' : 'bear_api_token_$apiUrl';

  Future<void> _refresh() async {
    state = await gateway.call('snapshot', {}, _token);
    if (user == null && _token != null) {
      _token = null;
      await storage.delete(key: _sessionKey);
    }
  }

  Future<bool> refresh() => _run(_refresh);

  // Debug CI evidence contains only a stage, exception type/code and car count.
  // Never records tokens, request data, credentials or customer information.
  static void _startupEvidence(String status) {
    if (!kDebugMode || !const bool.fromEnvironment('BEAR_CI_SMOKE')) return;
    try {
      final file = File(
        '${Directory.systemTemp.path}/beartrail-ci-startup.txt',
      );
      file.writeAsStringSync(status, flush: true);
    } on FileSystemException {
      debugPrint('BearTrail CI startup evidence unavailable');
    }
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
      final code = RegExp(r'^[A-Za-z0-9_. -]{1,64}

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
    _token = (await gateway.call('login', input))['token'];
    await storage.write(key: _sessionKey, value: _token);
    await _refresh();
  });

  Future<bool> logout() => _run(() async {
    await gateway.call('logout', {}, _token);
    _token = null;
    state = null;
    await storage.delete(key: _sessionKey);
    await _refresh();
  });

  Future<bool> mutate(String action, Json input) => _run(() async {
    await gateway.call(action, input, _token);
    await _refresh();
  });
}
).hasMatch(e.code)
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
    _token = (await gateway.call('login', input))['token'];
    await storage.write(key: _sessionKey, value: _token);
    await _refresh();
  });

  Future<bool> logout() => _run(() async {
    await gateway.call('logout', {}, _token);
    _token = null;
    state = null;
    await storage.delete(key: _sessionKey);
    await _refresh();
  });

  Future<bool> mutate(String action, Json input) => _run(() async {
    await gateway.call(action, input, _token);
    await _refresh();
  });
}
