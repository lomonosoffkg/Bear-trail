import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/engine.dart';

Future<void> main() async {
  final env = Platform.environment;
  final directory = Directory(env['BEAR_DATA_DIR'] ?? 'server-data');
  await directory.create(recursive: true);
  final file = File('${directory.path}/state.json');
  void save(Json data) {
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(jsonEncode(data), flush: true);
    temp.renameSync(file.path);
  }

  if (!file.existsSync()) {
    final email = env['BEAR_ADMIN_EMAIL'];
    final password = env['BEAR_ADMIN_PASSWORD'];
    if (email == null || password == null || password.length < 16) {
      throw StateError(
        'Set BEAR_ADMIN_EMAIL and BEAR_ADMIN_PASSWORD (16+ characters) for first start.',
      );
    }
    final engine = TrailEngine(TrailEngine.seed());
    engine.addAccount(email, password, admin: true);
    save(engine.data);
  }

  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    int.parse(env['PORT'] ?? '8787'),
  );
  stdout.writeln(
    'Bear Trail API listening on ${server.address.address}:${server.port}',
  );
  final attempts = <String, List<DateTime>>{};
  await for (final request in server) {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    try {
      if (request.uri.path != '/rpc' || request.method != 'POST') {
        response.statusCode = 404;
        response.write('{"error":"notFound"}');
        continue;
      }
      final bytes = <int>[];
      await for (final chunk in request.timeout(const Duration(seconds: 5))) {
        if (bytes.length + chunk.length > 8192) {
          throw const TrailError('invalidInput');
        }
        bytes.addAll(chunk);
      }
      final json = jsonDecode(utf8.decode(bytes)) as Json;
      final action = json['action'] as String;
      final input = json['input'] as Json;
      if (action == 'login' || action == 'register') {
        // The trusted HTTPS proxy must also enforce request limits.
        final now = DateTime.now();
        attempts.removeWhere(
          (_, values) =>
              values.last.isBefore(now.subtract(const Duration(minutes: 1))),
        );
        final bucket = attempts.putIfAbsent(action, () => []);
        bucket.removeWhere(
          (time) => time.isBefore(now.subtract(const Duration(minutes: 1))),
        );
        if (bucket.length >= 20) throw const TrailError('tooManyAttempts');
        bucket.add(now);
      }
      final authorization = request.headers.value('Authorization');
      final token = authorization?.startsWith('Bearer ') == true
          ? authorization!.substring(7)
          : null;
      // One process, one writer. Persist before acknowledging the request.
      final engine = TrailEngine(jsonDecode(file.readAsStringSync()) as Json);
      final result = engine.executeClient(action, input, token);
      if (!['snapshot', 'availability'].contains(action)) save(engine.data);
      response.write(jsonEncode(result));
    } on TrailError catch (error) {
      response.statusCode = switch (error.code) {
        'invalidCredentials' || 'signInRequired' => 401,
        'forbidden' => 403,
        'notFound' => 404,
        'datesTaken' || 'accountExists' => 409,
        'tooManyAttempts' => 429,
        _ => 400,
      };
      response.write(jsonEncode({'error': error.code}));
    } on FormatException {
      response.statusCode = 400;
      response.write('{"error":"invalidInput"}');
    } on TypeError {
      response.statusCode = 400;
      response.write('{"error":"invalidInput"}');
    } catch (error) {
      stderr.writeln(error.runtimeType);
      response.statusCode = 500;
      response.write('{"error":"networkError"}');
    } finally {
      await response.close();
    }
  }
}
