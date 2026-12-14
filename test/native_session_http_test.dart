import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/native_session_http.dart';
import 'package:flutter_test/flutter_test.dart';

class _SocketClientFactory extends HttpOverrides {}

void main() {
  final token = List.filled(64, 'a').join();
  final successor = List.filled(64, 'b').join();
  const expiry = 2000000000;
  late Directory fixture;
  late String certificate;
  late String key;

  setUpAll(() async {
    fixture = await Directory.systemTemp.createTemp('bt-session-tls-');
    certificate = '${fixture.path}/cert.pem';
    key = '${fixture.path}/key.pem';
    final result = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
      '-subj', '/CN=127.0.0.1',
      '-addext', 'subjectAltName=IP:127.0.0.1',
      '-keyout', key, '-out', certificate,
    ]);
    expect(result.exitCode, 0);
  });

  tearDownAll(() async {
    await fixture.delete(recursive: true);
  });

  Future<void> verify({
    required bool rotate,
    required int status,
    required String body,
    required Matcher outcome,
    bool trusted = true,
  }) async {
    final context = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(key);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4, 0, context,
    );
    final trust = SecurityContext(withTrustedRoots: false);
    if (trusted) trust.setTrustedCertificates(certificate);
    final requests = <Map<String, Object?>>[];
    try {
      server.listen((request) async {
        requests.add({
          'method': request.method,
          'path': request.uri.path,
          'auth': request.headers.value(HttpHeaders.authorizationHeader),
          'cookie': request.headers.value(HttpHeaders.cookieHeader),
          'body': await utf8.decoder.bind(request).join(),
        });
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        if (status == 307) {
          request.response.headers.set(
            HttpHeaders.locationHeader, '/unexpected',
          );
        }
        if (body.isNotEmpty) request.response.write(body);
        await request.response.close();
      });
      final transport = NativeSessionHttp(
        Uri.parse('https://127.0.0.1:${server.port}'),
        createClient: () => _SocketClientFactory().createHttpClient(trust)
          ..findProxy = (_) => 'DIRECT',
      );
      final future = rotate
          ? transport.rotate(token, expiresAt: expiry)
          : transport.logout(token);
      await expectLater(future, outcome);
      if (!trusted) {
        expect(requests, isEmpty);
      } else {
        expect(requests, [
          {
            'method': 'POST',
            'path': '/api/client/session/${rotate ? 'rotate' : 'logout'}',
            'auth': 'Bearer $token',
            'cookie': null,
            'body': '',
          },
        ]);
      }
    } finally {
      await server.close(force: true);
    }
  }

  final failure = throwsA(isA<StateError>());
  String response(String value, int deadline) =>
      jsonEncode({'token': value, 'expiresAt': deadline});

  test('native TLS rotation preserves absolute deadline', () async {
    await verify(
      rotate: true, status: 200, body: response(successor, expiry),
      outcome: completion(successor),
    );
  });

  test('native TLS logout requires 204', () async {
    await verify(
      rotate: false, status: 204, body: '', outcome: completes,
    );
  });

  for (final body in [
    response(successor, expiry + 1),
    response(token, expiry),
    response('bad-token', expiry),
    '<html>invalid</html>',
    List.filled(4097, 'x').join(),
  ]) {
    test('native TLS invalid successor is not accepted: ${body.length} bytes',
        () async {
      await verify(rotate: true, status: 200, body: body, outcome: failure);
    });
  }

  for (final status in [401, 503, 307]) {
    test('native TLS rotation $status is not retried or redirected', () async {
      await verify(rotate: true, status: status, body: '{}', outcome: failure);
    });
  }

  test('native TLS logout failure is not confirmation', () async {
    await verify(rotate: false, status: 503, body: '{}', outcome: failure);
  });

  test('native TLS untrusted certificate is rejected', () async {
    await verify(
      rotate: true, status: 200, body: response(successor, expiry),
      outcome: failure, trusted: false,
    );
  });

  test('invalid origin and token are rejected before network use', () async {
    expect(() => NativeSessionHttp(Uri.parse('http://example.invalid')),
        throwsArgumentError);
    expect(() => NativeSessionHttp(Uri.parse('https://example.invalid/?x=1')),
        throwsArgumentError);
    final transport = NativeSessionHttp(
      Uri.parse('https://example.invalid'),
      createClient: () => throw StateError('must not construct client'),
    );
    await expectLater(transport.rotate('bad-token', expiresAt: expiry),
        throwsArgumentError);
  });
}
