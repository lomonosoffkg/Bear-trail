import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:flutter_test/flutter_test.dart';

// Use the real Dart TLS client even if a test binding installs HTTP mocks.
class _SocketClientFactory extends HttpOverrides {}

void main() {
  late Directory fixture;
  late String certificate;
  late String key;

  setUpAll(() async {
    fixture = await Directory.systemTemp.createTemp('bt-gateway-tls-');
    certificate = '${fixture.path}/cert.pem';
    key = '${fixture.path}/key.pem';
    final result = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
      '-subj', '/CN=127.0.0.1',
      '-addext', 'subjectAltName=IP:127.0.0.1',
      '-keyout', key, '-out', certificate,
    ]);
    expect(result.exitCode, 0, reason: 'Generate disposable loopback TLS fixture');
  });

  tearDownAll(() async {
    await fixture.delete(recursive: true);
  });

  Future<void> verify({
    required String action,
    required String? token,
    required int status,
    required String body,
    required Matcher outcome,
  }) async {
    final serverContext = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(key);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      serverContext,
    );
    final trust = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificates(certificate);
    final client = _SocketClientFactory().createHttpClient(trust)
      ..findProxy = (_) => 'DIRECT';
    final requests = <Map<String, Object?>>[];
    try {
      server.listen((request) async {
        requests.add({
          'method': request.method,
          'path': request.uri.path,
          'authorization': request.headers.value(HttpHeaders.authorizationHeader),
          'body': jsonDecode(await utf8.decoder.bind(request).join()),
        });
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.text;
        request.response.write(body);
        await request.response.close();
      });
      // A per-test trust store trusts only the freshly generated certificate.
      // No production trust changes, global overrides or certificate bypass.
      final result = HttpOverrides.runZoned(
        () => ApiGateway('https://127.0.0.1:${server.port}/api')
            .call(action, const {}, token),
        createHttpClient: (_) => client,
      );
      await expectLater(result, outcome);
      expect(requests, [
        {
          'method': 'POST',
          'path': '/api',
          'authorization': token == null ? null : 'Bearer $token',
          'body': {'action': action, 'input': {}},
        },
      ]);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  }

  const session = 'synthetic-tls-session';
  for (final body in ['', '<html>Unauthorized</html>', '{"error":"forbidden"}']) {
    test('TLS authenticated snapshot 401: ${body.length} response bytes', () async {
      await verify(
        action: 'snapshot', token: session, status: 401, body: body,
        outcome: throwsA(isA<SnapshotSessionRejected>()),
      );
    });
  }

  final ordinaryError = throwsA(allOf(
    isA<TrailError>(),
    isNot(isA<SnapshotSessionRejected>()),
  ));
  test('TLS anonymous snapshot 401 is not a revoked session', () async {
    await verify(
      action: 'snapshot', token: null, status: 401,
      body: '{"error":"forbidden"}', outcome: ordinaryError,
    );
  });

  test('TLS other authenticated action 401 is not snapshot rejection', () async {
    await verify(
      action: 'availability', token: session, status: 401,
      body: '{"error":"forbidden"}', outcome: ordinaryError,
    );
  });

  for (final status in [403, 503]) {
    test('TLS authenticated snapshot $status is not session rejection', () async {
      await verify(
        action: 'snapshot', token: session, status: status,
        body: '{"error":"networkError"}', outcome: ordinaryError,
      );
    });
  }

  test('TLS authenticated snapshot 200 preserves the response', () async {
    await verify(
      action: 'snapshot', token: session, status: 200,
      body: '{"user":{"id":"fixture","role":"client"}}',
      outcome: completion(equals({
        'user': {'id': 'fixture', 'role': 'client'},
      })),
    );
  });
}
