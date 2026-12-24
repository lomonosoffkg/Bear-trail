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
    String? identityPlatform,
    int? identityExpiry,
    String cachePolicy = 'no-store, private',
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
        request.response.headers.set(HttpHeaders.cacheControlHeader, cachePolicy);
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
      final Future<dynamic> future = identityPlatform != null
          ? transport.identity(
              token,
              platform: identityPlatform,
              expiresAt: identityExpiry,
            )
          : rotate
              ? transport.rotate(token, expiresAt: expiry)
              : transport.logout(token);
      await expectLater(future, outcome);
      if (!trusted) {
        expect(requests, isEmpty);
      } else {
        expect(requests, [
          {
            'method': 'POST',
            'path': '/api/client/session/${identityPlatform != null ? 'identity' : rotate ? 'rotate' : 'logout'}',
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

  const identityDeadline = 4102444800000;
  String identityResponse({
    String accountId = 'fixture_account-1',
    String platform = 'ios',
    int deadline = identityDeadline,
  }) => jsonEncode({
    'accountId': accountId,
    'platform': platform,
    'expiresAt': deadline,
  });

  test('native TLS identity confirms account, platform and deadline', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', identityExpiry: identityDeadline,
      status: 200, body: identityResponse(),
      outcome: completion(
        isA<NativeSessionIdentity>()
            .having((value) => value.accountId, 'account', 'fixture_account-1')
            .having((value) => value.platform, 'platform', 'ios')
            .having((value) => value.expiresAt, 'expiry', identityDeadline),
      ),
    );
  });

  test('native TLS identity supports Android without a cached deadline', () async {
    await verify(
      rotate: false, identityPlatform: 'android', status: 200,
      body: identityResponse(platform: 'android'),
      outcome: completion(isA<NativeSessionIdentity>()
          .having((value) => value.platform, 'platform', 'android')),
    );
  });

  test('native TLS identity denies revoked bearer', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', status: 401,
      body: '{"error":"unauthenticated"}', outcome: completion(isNull),
    );
  });

  final invalidIdentities = [
    identityResponse(platform: 'android'),
    identityResponse(deadline: identityDeadline + 1),
    identityResponse(deadline: 1),
    identityResponse(accountId: 'invalid account'),
    identityResponse(accountId: 'account\n'),
    '{"accountId":"fixture","platform":"ios","expiresAt":"4102444800000"}',
    '{"accountId":"fixture","platform":"ios","expiresAt":4102444800000,"token":"extra"}',
    List.filled(4097, 'x').join(),
  ];
  for (var i = 0; i < invalidIdentities.length; i++) {
    final body = invalidIdentities[i];
    test('native TLS identity rejects invalid response $i', () async {
      await verify(
        rotate: false, identityPlatform: 'ios', identityExpiry: identityDeadline,
        status: 200, body: body, outcome: failure,
      );
    });
  }

  test('native TLS identity rejects malformed denial', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', status: 401,
      body: '{}', outcome: failure,
    );
  });

  test('native TLS identity rejects cacheable response', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', status: 200,
      body: identityResponse(), cachePolicy: 'public', outcome: failure,
    );
  });

  test('native TLS identity does not follow redirect', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', status: 307,
      body: '{}', outcome: failure,
    );
  });

  test('native TLS identity rejects untrusted certificate', () async {
    await verify(
      rotate: false, identityPlatform: 'ios', status: 200,
      body: identityResponse(), outcome: failure, trusted: false,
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
    await expectLater(transport.identity('bad-token', platform: 'ios'),
        throwsArgumentError);
    await expectLater(transport.identity(token, platform: 'web'),
        throwsArgumentError);
  });
}
