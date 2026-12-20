import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/gateway.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/shared_d1_fixture.dart';

class _Prefs implements SharedPreferencesAsync {
  final values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Secure implements FlutterSecureStorage {
  final values = <String, String>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    switch (invocation.memberName) {
      case #read:
        return Future<String?>.value(values[key]);
      case #write:
        values[key] = invocation.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        values.remove(key);
        return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  late Directory folder;
  late String certificate;
  late String key;
  late int expiry;
  final token = List.filled(64, 'a').join();

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('bt-shared-d1-');
    certificate = '${folder.path}/cert.pem';
    key = '${folder.path}/key.pem';
    final result = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
      '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1',
      '-keyout', key, '-out', certificate,
    ]);
    expect(result.exitCode, 0);
    expiry = DateTime.now().millisecondsSinceEpoch + 3600000;
  });

  tearDownAll(() async {
    await folder.delete(recursive: true);
  });

  Map<String, dynamic> manifest(int port) => {
    'fixture': 'beartrail-local-d1-ui-v1',
    'origin': 'https://127.0.0.1:$port',
    'platform': 'android',
    'accountId': 'synthetic-cookie-browser',
    'carId': SharedD1Fixture.carId,
    'caPemBase64': base64Encode(File(certificate).readAsBytesSync()),
    'token': token,
    'expiresAt': expiry,
  };

  test('manifest rejects remote, wrong role, stale and extra fields', () {
    final invalid = <Map<String, dynamic>>[
      {'origin': 'https://beartrailkg.com'},
      {'origin': 'http://127.0.0.1:9443'},
      {'origin': 'https://127.0.0.1:9443/api'},
      {'origin': 'https://user@127.0.0.1:9443'},
      {'origin': 'https://127.0.0.1:9443?x=1'},
      {'origin': 'https://127.0.0.1'},
      {'platform': 'ios'},
      {'accountId': 'real-account'},
      {'carId': 'other-car'},
      {'token': 'invalid'},
      {'expiresAt': 1},
      {'caPemBase64': 'invalid'},
      {'extra': true},
    ];
    for (final override in invalid) {
      expect(
        () => SharedD1Fixture.parse(
          jsonEncode({...manifest(9443), ...override}),
          platform: 'android',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'redacted error',
            'invalid_shared_d1_manifest',
          ),
        ),
      );
    }
  });

  test('store uses a verified identity and the fixture vehicle over TLS',
      () async {
    final context = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(key);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4, 0, context,
    );
    var identityReads = 0;
    var bookingReads = 0;
    var active = true;
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store, private');
      final body = await utf8.decoder.bind(request).join();
      final authorized = request.headers.value(
        HttpHeaders.authorizationHeader,
      ) == 'Bearer $token';
      if (!authorized || !active) {
        response.statusCode = 401;
        response.write('{"error":"unauthenticated"}');
      } else if (request.uri.path == '/api/client/session/identity' &&
          body.isEmpty) {
        identityReads++;
        response.write(jsonEncode({
          'accountId': 'synthetic-cookie-browser',
          'platform': 'android',
          'expiresAt': expiry,
        }));
      } else if (request.uri.path == '/api/client/session/logout' &&
          body.isEmpty) {
        active = false;
        response.statusCode = 204;
      } else if (request.uri.path == '/api/booking') {
        final rpc = jsonDecode(body) as Map;
        if (rpc['action'] == 'getRentalCalendar' &&
            rpc['input']['carId'] == SharedD1Fixture.carId) {
          bookingReads++;
          response.write(jsonEncode({
            'days': [
              {'day': '2027-07-15', 'available': true},
              {'day': '2027-07-16', 'available': false},
            ],
          }));
        } else {
          response.statusCode = 400;
        }
      } else {
        response.statusCode = 400;
      }
      await response.close();
    });
    final fixture = SharedD1Fixture.parse(
      jsonEncode(manifest(server.port)),
      platform: 'android',
    );
    final prefs = _Prefs();
    final secure = _Secure();
    final store = fixture.createStore(prefs: prefs, storage: secure);
    try {
      expect(await store.initialize(), isTrue);
      expect(store.user, isNull);
      expect(store.cars.single['id'], SharedD1Fixture.carId);
      expect(await store.authenticate('wrong', 'wrong'), isFalse);
      expect(identityReads, 0);
      expect(
        await store.authenticate(SharedD1Fixture.email, SharedD1Fixture.password),
        isTrue,
      );
      expect(store.user?['id'], 'synthetic-cookie-browser');
      expect(identityReads, 2);
      final epoch = store.beginQuotedCalendar();
      expect(epoch, isNotNull);
      final days = await store.loadQuotedCalendar(
        epoch,
        carId: SharedD1Fixture.carId,
        startDay: '2027-07-15',
        endDay: '2027-07-17',
      );
      expect(days, {'2027-07-15': true, '2027-07-16': false});
      expect(bookingReads, 1);
      await expectLater(
        store.gateway.call('book', {}, token),
        throwsA(isA<Exception>()),
      );
      expect(store.gateway, isNot(isA<DemoGateway>()));
      expect(await store.logout(), isTrue);
      expect(active, isFalse);
      expect(store.user, isNull);
      expect(store.bookingHistorySession, isNull);
      expect(
        await store.authenticate(SharedD1Fixture.email, SharedD1Fixture.password),
        isFalse,
      );
    } finally {
      store.dispose();
      await server.close(force: true);
    }
  });
}
