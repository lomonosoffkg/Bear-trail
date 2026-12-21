// Test-only composition for BearTrail-CI native-ui-fixture.py.
// No manifest, credentials or fixture gateway belongs in a release build.
import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_http.dart';
import 'package:bear_trail/core/native_session_owner.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/quoted_booking_http.dart';
import 'package:bear_trail/core/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SocketClientFactory extends HttpOverrides {}

class SharedD1Fixture {
  SharedD1Fixture._(this.origin, this.platform, this._record, this._trust);

  final Uri origin;
  final String platform;
  final NativeSessionRecord _record;
  final SecurityContext _trust;
  bool _issued = false;

  static const carId = 'cookie-browser-car';
  static const email = 'shared-d1@example.invalid';
  static const password = 'synthetic-fixture';
  static const _fields = {
    'fixture',
    'origin',
    'platform',
    'accountId',
    'carId',
    'caPemBase64',
    'token',
    'expiresAt',
  };

  // Read on the device at runtime. Never put credentials into dart defines,
  // the compiled application, an artifact, or an exception message.
  static Future<SharedD1Fixture> fromDeviceFile(File file) async {
    if (!kDebugMode ||
        !const bool.fromEnvironment('BEAR_CI_INTEGRATION') ||
        apiUrl.isNotEmpty ||
        !(Platform.isAndroid || Platform.isIOS)) {
      throw StateError('shared_d1_fixture_not_allowed');
    }
    if (await file.length() > 16384) {
      throw StateError('invalid_shared_d1_manifest');
    }
    return parse(
      await file.readAsString(),
      platform: Platform.isIOS ? 'ios' : 'android',
    );
  }

  // Also exercised by host tests. Exact loopback only; no system CA fallback.
  static SharedD1Fixture parse(String raw, {required String platform}) {
    try {
      if (!kDebugMode || apiUrl.isNotEmpty || raw.length > 16384) {
        throw const FormatException();
      }
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic> ||
          data.length != _fields.length ||
          !data.keys.every(_fields.contains) ||
          data['fixture'] != 'beartrail-local-d1-ui-v1' ||
          data['platform'] != platform ||
          (platform != 'android' && platform != 'ios') ||
          data['carId'] != carId ||
          (data['accountId'] != 'synthetic-cookie-browser' &&
              !(platform == 'android' &&
                  data['accountId'] == 'synthetic-cookie-other'))) {
        throw const FormatException();
      }
      final origin = Uri.parse(data['origin'] as String);
      if (origin.scheme != 'https' ||
          origin.host != '127.0.0.1' ||
          !origin.hasPort ||
          origin.port < 1024 ||
          origin.port > 65535 ||
          origin.userInfo.isNotEmpty ||
          origin.path.isNotEmpty ||
          origin.hasQuery ||
          origin.hasFragment ||
          origin.origin != data['origin']) {
        throw const FormatException();
      }
      final record = NativeSessionRecord(
        token: data['token'] as String,
        accountId: data['accountId'] as String,
        expiresAt: data['expiresAt'] as int,
      );
      if (record.expiresAt <= DateTime.now().millisecondsSinceEpoch) {
        throw const FormatException();
      }
      final cert = base64Decode(data['caPemBase64'] as String);
      if (cert.isEmpty || cert.length > 8192) {
        throw const FormatException();
      }
      final trust = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificatesBytes(cert);
      return SharedD1Fixture._(origin, platform, record, trust);
    } catch (_) {
      // Parsing errors may otherwise include the entire input.
      throw StateError('invalid_shared_d1_manifest');
    }
  }

  HttpClient _createClient() =>
      _SocketClientFactory().createHttpClient(_trust)
        ..findProxy = (_) => 'DIRECT';

  NativeSessionHttp get _http =>
      NativeSessionHttp(origin, createClient: _createClient);

  Future<NativeSessionRecord> _login({
    required String email,
    required String password,
    required bool register,
  }) async {
    if (register ||
        email != SharedD1Fixture.email ||
        password != SharedD1Fixture.password ||
        _issued) {
      throw const TrailError('invalidCredentials');
    }
    _issued = true;
    // The owner will independently verify this pre-issued synthetic session.
    return _record;
  }

  BookingTransport _bind(String account, String token) {
    if (account != _record.accountId) {
      throw const TrailError('forbidden');
    }
    return QuotedBookingHttp(
      origin.replace(path: '/api/booking'),
      token,
      createClient: _createClient,
    ).call;
  }

  TrailStore createStore({
    required SharedPreferencesAsync prefs,
    required FlutterSecureStorage storage,
  }) {
    if (!kDebugMode || apiUrl.isNotEmpty) {
      throw StateError('shared_d1_fixture_not_allowed');
    }
    final owner = NativeSessionOwner.withHttp(
      origin: origin,
      platform: platform,
      storage: storage,
      prefs: prefs,
      createClient: _createClient,
    );
    return TrailStore(
      gateway: _FixtureGateway(this),
      prefs: prefs,
      storage: storage,
      nativeSessionOwner: owner,
      nativeLogin: _login,
      quotedBookingFactory: (id, token) => BookingRecoveryJournal.secure(
        client: QuotedBookingClient(_bind(id, token)),
        accountId: id,
        environment: 'shared-d1-${origin.origin}',
        storage: storage,
      ),
      bookingHistoryTransportFactory: _bind,
    );
  }
}

// Only a synthetic catalog projection; identity and all quoted bookings use
// the real HTTPS fixture. Do not invent inventory via a legacy fallback.
class _FixtureGateway implements Gateway {
  _FixtureGateway(this.fixture);
  final SharedD1Fixture fixture;

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    if (action != 'snapshot' || input.isNotEmpty) {
      throw const TrailError('forbidden');
    }
    NativeSessionIdentity? identity;
    if (token != null) {
      identity = await fixture._http.identity(
        token,
        platform: fixture.platform,
        expiresAt: fixture._record.expiresAt,
      );
      if (identity == null ||
          identity.accountId != fixture._record.accountId) {
        throw const SnapshotSessionRejected();
      }
    }
    final seed = TrailEngine.seed();
    final car = Map<String, dynamic>.of((seed['cars'] as List).first as Json);
    car['id'] = SharedD1Fixture.carId;
    car['rate'] = 100; // Fixed disposable D1 rate: 10000 minor KGS.
    return {
      'cars': [car],
      'settings': {...(seed['settings'] as Json), 'driver': false},
      'orders': <Json>[],
      'user': identity == null
          ? null
          : {'id': identity.accountId, 'role': 'client'},
    };
  }
}
