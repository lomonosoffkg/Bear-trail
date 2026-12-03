import 'package:bear_trail/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late TrailEngine engine;
  late String client;
  late String admin;

  setUpAll(() {
    engine = TrailEngine(TrailEngine.seed());
    engine.addAccount('client@example.com', 'TestClientPassword123');
    engine.addAccount('admin@example.com', 'TestAdminPassword123', admin: true);
    client = engine.execute('login', {
      'email': 'client@example.com', 'password': 'TestClientPassword123',
    })['token'] as String;
    admin = engine.execute('login', {
      'email': 'admin@example.com', 'password': 'TestAdminPassword123',
    })['token'] as String;
    engine.data['routes'] = [
      {'id': 'public', 'active': true, 'fields': {'gear': {'ru': 'Аптечка'}},
       'gpx': 'https://example.invalid/private.gpx', 'map': '', 'photo': '', 'video': ''},
      {'id': 'hidden', 'active': false, 'fields': {},
       'gpx': 'https://example.invalid/hidden.gpx'},
    ];
  });

  test('guest and client cannot see GPX links or inactive routes', () {
    for (final token in <String?>[null, client, 'invalid-token']) {
      final routes = engine.execute('snapshot', {}, token)['routes'] as List;
      expect(routes.length, 1);
      expect(routes.single['id'], 'public');
      expect(routes.single['gpx'], '');
      expect(routes.single['fields']['gear']['ru'], 'Аптечка');
    }
  });

  test('administrator retains access to route records', () {
    final routes = engine.execute('snapshot', {}, admin)['routes'] as List;
    expect(routes.length, 2);
    expect(routes.first['gpx'], 'https://example.invalid/private.gpx');
  });

  test('client cannot modify route records', () {
    expect(() => engine.execute('saveRoute', {}, client),
        throwsA(isA<TrailError>().having((e) => e.code, 'code', 'forbidden')));
    expect(() => engine.execute('deleteRoute', {'id': 'public'}, client),
        throwsA(isA<TrailError>().having((e) => e.code, 'code', 'forbidden')));
  });
}
