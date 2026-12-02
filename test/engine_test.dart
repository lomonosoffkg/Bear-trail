import 'package:bear_trail/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late TrailEngine engine;
  late String client;
  late String admin;
  late String other;
  var time = DateTime.utc(2026, 12, 1);

  Matcher fails(String code) =>
      throwsA(isA<TrailError>().having((e) => e.code, 'code', code));

  setUpAll(() {
    engine = TrailEngine(TrailEngine.seed(), clock: () => time);
    engine.addAccount('admin@example.com', 'admin-password-1', admin: true);
    engine.addAccount('client@example.com', 'client-password-1');
    engine.execute('register', {
      'email': 'other@example.com',
      'password': 'other-password-1',
      'role': 'admin',
    });
    String login(String name) => engine.execute('login', {
      'email': '$name@example.com',
      'password': '$name-password-1',
    })['token'];
    client = login('client');
    admin = login('admin');
    other = login('other');
  });

  test('fleet, credential validation and role enforcement', () {
    final snapshot = engine.execute('snapshot', {});
    expect((snapshot['cars'] as List).map((c) => c['model']), [
      'Toyota 4Runner',
      'Toyota 4Runner',
      'Toyota 4Runner',
      'Jeep Wrangler Rubicon',
    ]);
    expect(snapshot['user'], isNull);
    expect(engine.execute('snapshot', {}, other)['user']['role'], 'client');
    expect(() => engine.execute('settings', {}, client), fails('forbidden'));
    expect(
      () => engine.execute('login', {
        'email': 'client@example.com',
        'password': 'incorrect',
      }),
      fails('invalidCredentials'),
    );
  });

  test(
    'quotes, return-day boundaries, user privacy and release on cancellation',
    () {
      final input = {
        'car': '1',
        'mode': 'driver',
        'start': '2026-12-05',
        'end': '2026-12-07',
      };
      expect(() => engine.execute('book', input), fails('signInRequired'));
      expect(
        () => engine.execute('book', {...input, 'start': '2026-11-31'}, client),
        fails('invalidDates'),
      );
      engine.execute('book', input, client);
      final order =
          (engine.execute('snapshot', {}, client)['orders'] as List).single;
      expect(order['total'], 29000);
      expect(engine.execute('snapshot', {}, other)['orders'], isEmpty);
      expect(
        () => engine.execute('status', {
          'id': order['id'],
          'status': 'cancelled',
        }, other),
        fails('notFound'),
      );
      expect(() => engine.execute('book', input, other), fails('datesTaken'));
      engine.execute('book', {
        ...input,
        'start': '2026-12-07',
        'end': '2026-12-08',
      }, other);
      expect(
        engine.execute('availability', {'car': '1'})['ranges'],
        hasLength(2),
      );
      expect(
        () => engine.execute('status', {
          'id': order['id'],
          'status': 'confirmed',
        }, client),
        fails('invalidInput'),
      );
      engine.execute('status', {
        'id': order['id'],
        'status': 'confirmed',
      }, admin);
      engine.execute('status', {
        'id': order['id'],
        'status': 'cancelled',
      }, admin);
      expect(
        engine.execute('availability', {'car': '1'})['ranges'],
        hasLength(1),
      );
      engine.execute('book', input, other);
    },
  );

  test(
    'rental settings and partner moderation gate publication and commission',
    () {
      final settings =
          engine.execute('snapshot', {}, admin)['settings'] as Json;
      final listing = {
        'model': 'Land Rover',
        'edition': 'SE',
        'engine': '3.0 L',
        'seats': 5,
        'rate': 9000,
        'image': '',
        'active': true,
      };
      expect(
        () => engine.execute('saveCar', listing, client),
        fails('forbidden'),
      );
      engine.execute('settings', {
        ...settings,
        'market': true,
        'driver': false,
      }, admin);
      engine.execute('saveCar', listing, client);
      final car =
          (engine.execute('snapshot', {}, client)['owned'] as List).single
              as Json;
      expect(car['active'], false);
      expect(
        () => engine.execute('saveCar', {...listing, 'id': car['id']}, other),
        fails('forbidden'),
      );
      engine.execute('saveCar', {...listing, 'id': car['id']}, admin);
      expect((engine.execute('snapshot', {})['cars'] as List).length, 5);
      final input = {
        'car': car['id'],
        'mode': 'driver',
        'start': '2026-12-12',
        'end': '2026-12-13',
      };
      expect(() => engine.execute('book', input, other), fails('modeDisabled'));
      engine.execute('book', {...input, 'mode': 'self'}, other);
      final partnerOrder =
          (engine.execute('snapshot', {}, client)['orders'] as List)
                  .singleWhere((o) => o['car'] == car['id'])
              as Json;
      expect(partnerOrder['commission'], 1350);
      expect(partnerOrder.containsKey('email'), false);
      engine.execute('settings', {...settings, 'market': false}, admin);
      expect((engine.execute('snapshot', {})['cars'] as List).length, 4);
      expect(
        () => engine.execute('availability', {'car': car['id']}),
        fails('notFound'),
      );
    },
  );

  test('sign-out revokes sessions and expiry caps session lifetime', () {
    engine.execute('logout', {}, client);
    expect(engine.execute('snapshot', {}, client)['user'], isNull);
    time = time.add(const Duration(days: 8));
    expect(engine.execute('snapshot', {}, admin)['user'], isNull);
  });
}
