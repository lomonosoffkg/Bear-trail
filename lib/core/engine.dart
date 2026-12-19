import 'route_catalog.dart';
import 'dart:convert';
import 'dart:math';

import 'package:pointycastle/export.dart';

typedef Json = Map<String, dynamic>;

class TrailError implements Exception {
  const TrailError(this.code);
  final String code;
  @override
  String toString() => code;
}

class TrailEngine {
  TrailEngine(this.data, {DateTime Function()? clock})
    : now = clock ?? DateTime.now;

  final Json data;
  final DateTime Function() now;
  final _random = Random.secure();
  List<Json> get cars => (data['cars'] as List).cast<Json>();
  List<Json> get orders => (data['orders'] as List).cast<Json>();
  List<Json> get users => (data['users'] as List).cast<Json>();
  List<Json> get permits => (data['permits'] ??= <Json>[]) is List
      ? (data['permits'] as List).cast<Json>()
      : throw const TrailError('invalidInput');
  Json get settings => data['settings'];
  Json get sessions => data['sessions'];

  static Json seed() => {
    'cars': <Json>[
      for (final (i, model, edition, image, rate, seats) in [
        ('1', 'Toyota 4Runner', 'TRAIL EDITION', 'trail', 10500, 5),
        ('2', 'Toyota 4Runner', 'LIMITED', 'limited', 11500, 7),
        ('3', 'Toyota 4Runner', 'TRD OFF-ROAD', 'trd', 12500, 5),
        ('4', 'Jeep Wrangler Rubicon', 'RUBICON', 'rubicon', 14500, 5),
      ])
        {
          'id': i,
          'model': model,
          'edition': edition,
          'image': image,
          'rate': rate,
          'seats': seats,
          'active': true,
          'owner': null,
          'engine': i == '4' ? '3.6 L V6' : '4.0 L V6',
        },
    ],
    'users': [],
    'sessions': <String, dynamic>{},
    'orders': [],
    'settings': <String, dynamic>{
      'self': true,
      'driver': true,
      'market': false,
      'driverRate': 4000,
      'usdRate': 87.5,
      'commission': 15,
    },
  };

  static const extraDefaults = <String, int>{
    'roofTent': 1500, 'campKit': 1000, 'fridge': 500,
    'satellite': 1000, 'childSeat': 300, 'extraDriver': 500,
    'airport': 1500,
  };
  Json get extras => data['extras'] ??= {
    for (final entry in extraDefaults.entries)
      entry.key: {'rate': entry.value, 'active': true},
  };
  static bool extraOnce(String id, dynamic extra) =>
      extra['once'] == true || (extra['once'] == null && id == 'airport');
  static int extraCost(String id, int rate, int days, [bool? once]) =>
      rate * ((once ?? (id == 'airport')) ? 1 : days);
  static bool extraForCar(dynamic extra, String car) =>
      (extra['cars'] as List? ?? []).isEmpty ||
      (extra['cars'] as List).contains(car);
  int extraRemaining(String id, String start, String end) {
    final stock = extras[id]['stock'] as int?;
    if (stock == null) return 1000000;
    var remaining = stock;
    for (var day = parseDay(start); day.isBefore(parseDay(end)); day = day.add(const Duration(days: 1))) {
      final used = orders.where((o) => overlaps(o, dateKey(day), dateKey(day.add(const Duration(days: 1)))) &&
          (o['extras'] as List? ?? []).any((x) => x['id'] == id)).length;
      remaining = min(remaining, stock - used);
    }
    return remaining;
  }

  List get routes => data['routes'] ??= jsonDecode(jsonEncode(defaultRoutes));

  String _token([int bytes = 32]) =>
      base64Url.encode(List.generate(bytes, (_) => _random.nextInt(256)));

  String _hash(String password, String salt) {
    final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(base64Url.decode(salt), 600000, 32));
    return base64Url.encode(kdf.process(utf8.encode(password)));
  }

  bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  void addAccount(String email, String password, {bool admin = false}) {
    email = email.trim().toLowerCase();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email) ||
        email.length > 254 ||
        password.length < 10 ||
        password.length > 128) {
      throw const TrailError('invalidAccount');
    }
    if (users.any((u) => u['email'] == email)) {
      throw const TrailError('accountExists');
    }
    final salt = _token(16);
    users.add({
      'id': _token(16),
      'email': email,
      'salt': salt,
      'hash': _hash(password, salt),
      'role': admin ? 'admin' : 'client',
    });
  }

  String _sessionKey(String token) =>
      base64Url.encode(SHA256Digest().process(utf8.encode(token)));

  Json? _identity(String? token) {
    if (token == null) return null;
    final session = sessions[_sessionKey(token)];
    if (session == null ||
        (session['expires'] as int) <= now().millisecondsSinceEpoch) {
      return null;
    }
    return users.firstWhere((u) => u['id'] == session['user']);
  }

  Json? _profile(Json? user) => user == null
      ? null
      : {'id': user['id'], 'email': user['email'], 'role': user['role']};

  static String dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime parseDay(String value) {
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null || dateKey(date) != value) {
      throw const TrailError('invalidDates');
    }
    return date;
  }

  static bool overlaps(Json order, String start, String end) =>
      order['status'] != 'cancelled' &&
      (order['start'] as String).compareTo(end) < 0 &&
      (order['end'] as String).compareTo(start) > 0;

  void _require(bool valid, [String code = 'invalidInput']) {
    if (!valid) throw TrailError(code);
  }

  Json _car(dynamic id) => cars.firstWhere(
    (c) => c['id'] == id,
    orElse: () => throw const TrailError('notFound'),
  );

  // Public RPC boundary. Legacy administrative engine operations are not
  // exposed by this entry point, even with a valid legacy admin session.
  static const clientActions = <String>{
    'snapshot', 'availability', 'register', 'login', 'logout',
    'book', 'status', 'saveCar', 'permitList', 'permitCreate', 'permitStatus',
  };

  Json executeClient(String action, Json input, [String? token]) =>
      _execute(action, input, token, true);

  Json execute(String action, Json input, [String? token]) =>
      _execute(action, input, token, false);

  Json _execute(String action, Json input, String? token, bool clientOnly) {
    if (clientOnly) _require(clientActions.contains(action), 'forbidden');
    final user = _identity(token);
    if (clientOnly && action != 'logout' && user != null) {
      _require(user['role'] == 'client', 'forbidden');
    }
    final admin = user?['role'] == 'admin';
    switch (action) {
      case 'snapshot':
        return {
          'user': _profile(user),
          'settings': settings,
          'extras': extras,
          'routes': routes.where((r) => admin || r['active'] == true).map((r) {
            if (admin) return r;
            return <String, dynamic>{
              'id': r['id'],
              'active': r['active'],
              'fields': r['fields'],
              'photo': r['photo'],
              'video': r['video'],
              'map': r['map'],
              'gpx': '',
            };
          }).toList(),
          'cars': cars
              .where(
                (c) =>
                    admin ||
                    (c['active'] == true &&
                        (c['owner'] == null || settings['market'] == true)),
              )
              .toList(),
          'orders': orders
              .where(
                (o) =>
                    admin ||
                    o['user'] == user?['id'] ||
                    (o['owner'] != null && o['owner'] == user?['id']),
              )
              .map((o) {
                if (admin || o['user'] == user?['id']) return o;
                return Json.of(o)
                  ..remove('email')
                  ..remove('user');
              })
              .toList(),
          'owned': user == null
              ? []
              : cars.where((c) => c['owner'] == user['id']).toList(),
        };
      case 'permitList':
        _require(user != null, 'signInRequired');
        return {
          'permits': permits.where((p) => admin || p['user'] == user?['id']).toList(),
        };
      case 'permitCreate':
        _require(user != null, 'signInRequired');
        final zones = input['zones'];
        final count = input['travelers'];
        final urgent = input['urgent'];
        final start = input['start'] as String;
        final end = input['end'] as String;
        final first = parseDay(start);
        final last = parseDay(end);
        final today = parseDay(dateKey(now().toUtc().add(const Duration(hours: 6))));
        _require(zones is List && zones.isNotEmpty && zones.length <= 5 &&
            zones.every((z) => ['naryn', 'issykKul', 'osh', 'batken', 'chuy'].contains(z)) &&
            zones.toSet().length == zones.length &&
            count is int && count >= 1 && count <= 100 && urgent is bool);
        _require(!first.isBefore(today) && !last.isBefore(first) &&
            last.difference(today).inDays <= 730, 'invalidDates');
        _require(permits.where((p) => p['user'] == user?['id'] &&
            ['pending', 'review', 'submitted'].contains(p['status'])).length < 10);
        final permit = <String, dynamic>{
          'id': _token(16),
          'user': user!['id'],
          'email': user['email'],
          'zones': zones,
          'travelers': count,
          'urgent': urgent,
          'start': start,
          'end': end,
          'status': 'pending',
          'created': now().toUtc().toIso8601String(),
          'estimate': zones.length == 1 && count < 5
              ? count * (urgent ? 5000 : 2500)
              : null,
        };
        permits.add(permit);
        return {'permit': permit};
      case 'permitStatus':
        _require(user != null, 'signInRequired');
        final permit = permits.firstWhere(
          (p) => p['id'] == input['id'] && (admin || p['user'] == user?['id']),
          orElse: () => throw const TrailError('notFound'),
        );
        final next = input['status'];
        final current = permit['status'];
        _require(
          (next == 'cancelled' && ['pending', 'review'].contains(current)) ||
          (admin && (
            (current == 'pending' && next == 'review') ||
            (current == 'review' && next == 'submitted') ||
            (current == 'submitted' && ['issued', 'rejected'].contains(next)) ||
            (current == 'issued' && next == 'expired')
          )),
        );
        permit['status'] = next;
        permit['updated'] = now().toUtc().toIso8601String();
        return {'permit': permit};
      case 'availability':
        final car = _car(input['car']);
        _require(
          admin ||
              (car['active'] == true &&
                  (car['owner'] == null || settings['market'] == true)),
          'notFound',
        );
        return {
          'ranges': [
            for (final o in orders)
              if (o['car'] == car['id'] && o['status'] != 'cancelled')
                {'start': o['start'], 'end': o['end']},
          ],
        };
      case 'register':
        addAccount(input['email'] as String, input['password'] as String);
        return {};
      case 'login':
        final email = (input['email'] as String).trim().toLowerCase();
        final password = input['password'] as String;
        _require(
          email.length <= 254 && password.length <= 128,
          'invalidCredentials',
        );
        final matches = users.where((u) => u['email'] == email);
        final account = matches.firstOrNull;
        final derived = _hash(
          password,
          account?['salt'] ?? 'AAAAAAAAAAAAAAAAAAAAAA==',
        );
        _require(
          account != null &&
              _equal(derived, account['hash']) &&
              (!clientOnly || account['role'] == 'client'),
          'invalidCredentials',
        );
        final fresh = _token();
        sessions.removeWhere(
          (_, s) => s['expires'] <= now().millisecondsSinceEpoch,
        );
        sessions[_sessionKey(fresh)] = {
          'user': account!['id'],
          'expires': now().add(const Duration(days: 7)).millisecondsSinceEpoch,
        };
        return {'token': fresh};
      case 'logout':
        if (token != null) sessions.remove(_sessionKey(token));
        return {};
      case 'book':
        // This writer has no shared D1 policy transaction. Do not silently
        // discard route context on a legacy car-only RPC.
        _require(!input.containsKey('routeId'), 'forbidden');
        _require(user != null, 'signInRequired');
        final car = _car(input['car']);
        _require(
          car['active'] == true &&
              (car['owner'] == null || settings['market'] == true),
          'notFound',
        );
        final mode = input['mode'];
        _require(
          (mode == 'driver' || mode == 'self') && settings[mode] == true,
          'modeDisabled',
        );
        final start = input['start'] as String;
        final end = input['end'] as String;
        final startDate = parseDay(start);
        final days = parseDay(end).difference(startDate).inDays;
        final today = now().toUtc().add(const Duration(hours: 6));
        _require(
          days >= 1 &&
              days <= 30 &&
              start.compareTo(dateKey(today)) >= 0 &&
              startDate.difference(parseDay(dateKey(today))).inDays <= 365,
          'invalidDates',
        );
        _require(
          !orders.any((o) => o['car'] == car['id'] && overlaps(o, start, end)),
          'datesTaken',
        );
        final requested = input['extras'] ?? [];
        _require(requested is List && requested.every((id) => id is String &&
            extras[id]?['active'] == true && extraForCar(extras[id], car['id'] as String)));
        _require((requested as List).every((id) => extraRemaining(id as String, start, end) > 0), 'extraUnavailable');
        final selected = requested.cast<String>().toSet();
        final lines = <Json>[
          for (final id in selected)
            {'id': id, 'rate': extras[id]['rate'],
             'names': extras[id]['names'],
             'total': extraCost(id, extras[id]['rate'] as int, days, extraOnce(id, extras[id]))},
        ];
        final extraTotal = lines.fold<int>(0, (sum, line) => sum + (line['total'] as int));
        final total = extraTotal +
            days *
            ((car['rate'] as int) +
                (mode == 'driver' ? settings['driverRate'] as int : 0));
        orders.add({
          'id': _token(9),
          'user': user!['id'],
          'email': user['email'],
          'car': car['id'],
          'model': car['model'],
          'edition': car['edition'],
          'start': start,
          'end': end,
          'mode': mode,
          'total': total,
          'extras': lines,
          'extraTotal': extraTotal,
          'usdRate': settings['usdRate'],
          'status': 'pending',
          'owner': car['owner'],
          'commission': car['owner'] == null
              ? 0
              : (total * settings['commission'] / 100).round(),
        });
        return {};
      case 'status':
        _require(user != null, 'signInRequired');
        final order = orders.firstWhere(
          (o) => o['id'] == input['id'] && (admin || o['user'] == user?['id']),
          orElse: () => throw const TrailError('notFound'),
        );
        final next = input['status'];
        final current = order['status'];
        _require(
          (next == 'cancelled' &&
                  (current == 'pending' ||
                      (admin && current == 'confirmed'))) ||
              (admin &&
                  ((next == 'confirmed' && current == 'pending') ||
                      (next == 'completed' && current == 'confirmed'))),
        );
        order['status'] = next;
        return {};
      case 'saveExtra':
        _require(admin, 'forbidden');
        final extraId = input['id'] ?? _token(9);
        final extraRate = input['rate'];
        final names = input['names'];
        final descriptions = input['descriptions'];
        final stock = input['stock'];
        final carIds = input['cars'];
        _require(extraId is String && (input['id'] == null || extras.containsKey(extraId)) &&
            extraRate is int && extraRate >= 0 && extraRate <= 100000 &&
            input['active'] is bool && input['once'] is bool &&
            (stock == null || (stock is int && stock >= 0 && stock <= 10000)) &&
            names is Map && descriptions is Map && carIds is List &&
            carIds.every((id) => cars.any((c) => c['id'] == id)));
        for (final lang in ['ru', 'en', 'ky']) {
          _require(names[lang] is String && (names[lang] as String).trim().isNotEmpty &&
              (names[lang] as String).length <= 100 && descriptions[lang] is String &&
              (descriptions[lang] as String).length <= 500);
        }
        extras[extraId] = {'rate': extraRate, 'active': input['active'], 'once': input['once'],
          'names': names, 'descriptions': descriptions, 'stock': stock, 'cars': carIds};
        return {};
      case 'deleteExtra':
        _require(admin, 'forbidden');
        _require(extras.containsKey(input['id']));
        extras[input['id']]['active'] = false;
        extras[input['id']]['deleted'] = true;
        return {};
      case 'saveRoute':
        _require(admin, 'forbidden');
        final routeId = input['id'];
        final fields = input['fields'];
        _require(fields is Map && input['active'] is bool);
        for (final key in ['name','duration','path','season','gear','plan','stops']) {
          final values = fields[key];
          _require(values is Map);
          for (final lang in ['ru','en','ky']) {
            _require(values[lang] is String && (values[lang] as String).length <= 4000 &&
                (key != 'name' || (values[lang] as String).trim().isNotEmpty));
          }
        }
        final links = <String,dynamic>{};
        for (final key in ['photo','video','gpx','map']) {
          final value = input[key];
          _require(value is String && value.length <= 2000);
          final uri = Uri.tryParse(value as String);
          _require(value.isEmpty || (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty));
          links[key] = value;
        }
        final existingRoute = routes.indexWhere((r) => r['id'] == routeId);
        _require(routeId == null || existingRoute >= 0);
        final record = {'id': routeId ?? _token(9), 'active': input['active'], 'fields': fields, ...links};
        if (existingRoute < 0) { routes.add(record); } else { routes[existingRoute] = record; }
        return {};
      case 'deleteRoute':
        _require(admin, 'forbidden');
        routes.removeWhere((r) => r['id'] == input['id']);
        return {};
      case 'settings':
        _require(admin, 'forbidden');
        final fee = input['driverRate'];
        final fx = input['usdRate'];
        final commission = input['commission'];
        _require(
          fee is int &&
              fee >= 0 &&
              fee <= 100000 &&
              fx is num &&
              fx.isFinite &&
              fx >= 1 &&
              fx <= 1000 &&
              commission is int &&
              commission >= 0 &&
              commission <= 100,
        );
        for (final key in ['driver', 'self', 'market']) {
          _require(input[key] is bool);
        }
        settings.addAll({for (final key in settings.keys) key: input[key]});
        return {};
      case 'saveCar':
        _require(
          admin || (user != null && settings['market'] == true),
          'forbidden',
        );
        final id = input['id'];
        final existing = id == null ? null : _car(id);
        _require(
          admin || existing == null || existing['owner'] == user?['id'],
          'forbidden',
        );
        final rate = input['rate'];
        final seats = input['seats'];
        _require(
          rate is int &&
              rate >= 1 &&
              rate <= 1000000 &&
              seats is int &&
              seats >= 1 &&
              seats <= 12 &&
              input['active'] is bool,
        );
        final fields = <String, dynamic>{};
        for (final key in ['model', 'edition', 'engine']) {
          final value = (input[key] as String).trim();
          _require(value.isNotEmpty && value.length <= 65);
          fields[key] = value;
        }
        final image = input['image'];
        _require(['trail', 'limited', 'trd', 'rubicon', ''].contains(image));
        final car =
            existing ??
            <String, dynamic>{
              'id': _token(9),
              'owner': admin ? null : user!['id'],
            };
        car.addAll({
          ...fields,
          'rate': rate,
          'seats': seats,
          'image': admin ? image : '',
          'active': admin ? input['active'] : false,
        });
        if (existing == null) cars.add(car);
        return {};
      default:
        throw const TrailError('notFound');
    }
  }
}
