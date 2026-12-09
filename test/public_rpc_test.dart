import 'package:bear_trail/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('public RPC rejects legacy admin authentication and commands', () {
    final engine = TrailEngine(TrailEngine.seed());
    engine.addAccount('owner@example.com', 'owner-test-password', admin: true);
    engine.addAccount('client@example.com', 'client-test-password');
    final ownerInput = {
      'email': 'owner@example.com',
      'password': 'owner-test-password',
    };
    final owner = engine.execute('login', ownerInput)['token'] as String;
    final client = engine.executeClient('login', {
      'email': 'client@example.com',
      'password': 'client-test-password',
    })['token'] as String;
    Matcher denied(String code) =>
        throwsA(isA<TrailError>().having((e) => e.code, 'code', code));

    final before = engine.sessions.length;
    expect(() => engine.executeClient('login', ownerInput),
        denied('invalidCredentials'));
    expect(engine.sessions.length, before);
    for (final action in [
      'snapshot', 'availability', 'book', 'status', 'saveCar',
      'permitList', 'permitCreate', 'permitStatus',
    ]) {
      expect(() => engine.executeClient(action, {}, owner), denied('forbidden'),
          reason: action);
    }
    for (final action in [
      'settings', 'saveRoute', 'deleteRoute', 'saveExtra', 'deleteExtra',
      'futureAdminAction',
    ]) {
      for (final token in [null, client, owner]) {
        expect(() => engine.executeClient(action, {}, token),
            denied('forbidden'), reason: action);
      }
    }
    expect(engine.executeClient('snapshot', {})['user'], isNull);
    expect(engine.executeClient('snapshot', {}, client)['user']['role'], 'client');
    expect(engine.executeClient('availability', {'car': '1'})['ranges'], isEmpty);
    // Legacy engine remains available for isolated maintenance/tests only.
    expect(engine.execute('snapshot', {}, owner)['user']['role'], 'admin');
    engine.executeClient('logout', {}, owner);
    expect(engine.sessions.length, before - 1);
    expect(engine.executeClient('snapshot', {}, owner)['user'], isNull);
    // A live client session cannot retain access after a role change.
    engine.users.firstWhere((u) => u['email'] == 'client@example.com')['role'] =
        'admin';
    expect(() => engine.executeClient('snapshot', {}, client), denied('forbidden'));
  });
}
