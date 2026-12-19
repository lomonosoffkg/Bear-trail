import 'dart:async';

import 'package:bear_trail/core/visibility_session.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> payload({
  String platform = 'android',
  int revision = 1,
  int ttl = 60000,
  List<Object> ids = const ['route1'],
}) => {
  'platform': platform,
  'revision': revision,
  'issuedAt': 100000,
  'expiresAt': 100000 + ttl,
  'ids': ids,
};

void main() {
  test('initial and offline state deny optional content', () async {
    var calls = 0;
    final session = VisibilitySession(VisibilityPlatform.android, (_) async {
      calls++;
      return payload();
    }, monotonicMs: () => 10);
    expect(session.visible('route1'), isFalse);
    expect(await session.refresh(), isFalse);
    expect(calls, 0);
    session.setOnline(true);
    expect(await session.refresh(), isTrue);
    expect(session.visible('route1'), isTrue);
    expect(session.visible('route2'), isFalse);
    session.setOnline(false);
    expect(session.visible('route1'), isFalse);
    session.setOnline(true);
    expect(session.visible('route1'), isFalse);
    expect(await session.refresh(), isTrue);
  });

  test('TTL starts at request start, not response arrival', () async {
    var now = 10;
    final session = VisibilitySession(VisibilityPlatform.android, (_) async {
      now = 40;
      return payload(ttl: 50);
    }, monotonicMs: () => now);
    session.setOnline(true);
    expect(await session.refresh(), isTrue);
    now = 59;
    expect(session.visible('route1'), isTrue);
    now = 60;
    expect(session.visible('route1'), isFalse);
  });

  test('expired response and backwards monotonic clock deny', () async {
    var now = 10;
    final session = VisibilitySession(VisibilityPlatform.android, (_) async {
      now = 60;
      return payload(ttl: 50);
    }, monotonicMs: () => now);
    session.setOnline(true);
    expect(await session.refresh(), isFalse);
    expect(session.visible('route1'), isFalse);
  });

  test('wrong platform, malformed fields and duplicates deny', () async {
    Object? next = payload();
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (_) async => next,
      monotonicMs: () => 1,
    );
    session.setOnline(true);
    for (final bad in [
      null,
      'not JSON',
      payload(platform: 'ios'),
      payload(revision: 0),
      payload(ttl: 60001),
      payload(ttl: 0),
      payload(ids: ['route1', 'route1']),
      payload(ids: ['bad/id']),
      payload(ids: [7]),
      {...payload(), 'issuedAt': -1},
      {...payload(), 'revision': 1.5},
    ]) {
      next = payload();
      expect(await session.refresh(), isTrue);
      next = bad;
      expect(await session.refresh(), isFalse, reason: '$bad');
      expect(session.visible('route1'), isFalse);
    }
  });

  test('revision rollback denied; same revision can expire a closure', () async {
    var next = payload(revision: 2, ids: []);
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (_) async => next,
      monotonicMs: () => 1,
    );
    session.setOnline(true);
    expect(await session.refresh(), isTrue);
    expect(session.visible('route1'), isFalse);
    next = payload(revision: 1);
    expect(await session.refresh(), isFalse);
    next = payload(revision: 2);
    expect(await session.refresh(), isTrue);
    expect(session.visible('route1'), isTrue);
  });

  test('latest request wins even at equal revision', () async {
    final first = Completer<Object?>();
    final second = Completer<Object?>();
    var count = 0;
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (_) => count++ == 0 ? first.future : second.future,
      monotonicMs: () => 1,
    );
    session.setOnline(true);
    final old = session.refresh();
    final fresh = session.refresh();
    second.complete(payload(ids: []));
    expect(await fresh, isTrue);
    first.complete(payload());
    expect(await old, isFalse);
    expect(session.visible('route1'), isFalse);
  });

  test('connection change invalidates an in-flight response', () async {
    final pending = Completer<Object?>();
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (_) => pending.future,
      monotonicMs: () => 1,
    );
    session.setOnline(true);
    final old = session.refresh();
    session.setOnline(false);
    session.setOnline(true);
    pending.complete(payload());
    expect(await old, isFalse);
    expect(session.visible('route1'), isFalse);
  });

  test('refresh failure clears previous state', () async {
    var fail = false;
    final session = VisibilitySession(VisibilityPlatform.ios, (_) async {
      if (fail) throw StateError('network error');
      return payload(platform: 'ios');
    }, monotonicMs: () => 1);
    session.setOnline(true);
    expect(await session.refresh(), isTrue);
    expect(session.visible('route1'), isTrue);
    fail = true;
    expect(await session.refresh(), isFalse);
    expect(session.visible('route1'), isFalse);
  });

  for (final platform in VisibilityPlatform.values) {
    test('${platform.name}: expired snapshot never revives', () async {
      var now = 10;
      var revision = 2;
      final session = VisibilitySession(
        platform,
        (_) async => payload(
          platform: platform.name,
          revision: revision,
          ttl: 50,
        ),
        monotonicMs: () => now,
      );
      session.setOnline(true);
      expect(await session.refresh(), isTrue);
      now = 60;
      expect(session.visible('route1'), isFalse);
      now = 59;
      expect(session.visible('route1'), isFalse);
      now = 60;
      expect(session.visible('route1'), isFalse);
      revision = 1;
      expect(await session.refresh(), isFalse);
      revision = 2;
      expect(await session.refresh(), isTrue);
      expect(session.visible('route1'), isTrue);
    });

    test('${platform.name}: clock regression invalidates pending response',
        () async {
      var now = 10;
      final pending = Completer<Object?>();
      var calls = 0;
      final session = VisibilitySession(
        platform,
        (_) async {
          if (calls++ == 1) return pending.future;
          return payload(platform: platform.name, revision: 2);
        },
        monotonicMs: () => now,
      );
      session.setOnline(true);
      expect(await session.refresh(), isTrue);
      now = 30;
      final request = session.refresh();
      now = 29;
      expect(session.visible('route1'), isFalse);
      now = 40;
      pending.complete(payload(platform: platform.name, revision: 2));
      expect(await request, isFalse);
      expect(session.visible('route1'), isFalse);
      expect(await session.refresh(), isTrue);
      expect(session.visible('route1'), isTrue);
    });

    test('${platform.name}: clock rollback at refresh and completion',
        () async {
      var now = 10;
      var calls = 0;
      final pending = Completer<Object?>();
      final session = VisibilitySession(
        platform,
        (_) async {
          if (calls++ == 1) return pending.future;
          return payload(platform: platform.name);
        },
        monotonicMs: () => now,
      );
      session.setOnline(true);
      expect(await session.refresh(), isTrue);
      now = 40;
      expect(session.visible('route1'), isTrue);
      now = 39;
      expect(await session.refresh(), isFalse);
      expect(calls, 1);
      now = 40;
      final request = session.refresh();
      now = 50;
      expect(session.visible('route1'), isFalse);
      now = 49;
      pending.complete(payload(platform: platform.name));
      expect(await request, isFalse);
      now = 50;
      expect(session.visible('route1'), isFalse);
      expect(await session.refresh(), isTrue);
    });
  }

  test('public endpoint only contains platform, no credentials', () {
    final http = PublicVisibilityHttp(Uri.parse('https://example.test'));
    expect(http.endpoint(VisibilityPlatform.android).toString(),
        'https://example.test/api/public/visibility?platform=android');
    expect(http.endpoint(VisibilityPlatform.ios).queryParameters,
        {'platform': 'ios'});
    for (final origin in [
      'http://example.test',
      'https://user:secret@example.test',
      'https://example.test/admin',
      'https://example.test/?token=x',
      'https://example.test/#fragment',
    ]) {
      expect(() => PublicVisibilityHttp(Uri.parse(origin)), throwsArgumentError);
    }
  });
}
