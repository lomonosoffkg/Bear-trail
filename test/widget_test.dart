import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/core/visibility_session.dart';
import 'package:bear_trail/main.dart';
import 'package:bear_trail/features/fleet.dart';
import 'package:bear_trail/features/profile.dart';
import 'package:bear_trail/features/routes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TestGateway implements Gateway {
  final engine = TrailEngine(TrailEngine.seed());

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async => engine.execute(action, input, token);
}

class RecordingBookingGateway implements Gateway {
  final actions = <String>[];
  final inputs = <Json>[];

  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? token,
  ]) async {
    actions.add(action);
    inputs.add(Map<String, dynamic>.of(input));
    throw const TrailError('forbidden');
  }
}

class TestPreferences implements SharedPreferencesAsync {
  @override
  Future<void> setString(String key, String value) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryPreferences extends TestPreferences {
  final values = <String, String>{};
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  test('legacy demo staff credentials and sessions are not client access', () async {
    final prefs = MemoryPreferences();
    final engine = TrailEngine(TrailEngine.seed());
    const email = 'staff-fixture@example.invalid';
    const password = 'Synthetic-Test-Only-2026!';
    engine.addAccount(email, password, admin: true);
    final token = engine.execute('login', {'email': email, 'password': password})['token'] as String;
    prefs.values['bear_trail_demo_v1'] = jsonEncode(engine.data);
    final gateway = DemoGateway(prefs);
    await expectLater(gateway.call('login', {'email': email, 'password': password}), throwsA(isA<TrailError>()));
    await expectLater(gateway.call('settings', {}, token), throwsA(isA<TrailError>()));
    final guest = await gateway.call('snapshot', {}, token);
    expect(guest['user'], isNull);
    expect(guest['cars'], hasLength(4));
    final stored = jsonDecode(prefs.values['bear_trail_demo_v1']!) as Map;
    expect(stored['sessions'], isEmpty);
  });

  test('fresh demo seeds only customer identities', () async {
    final prefs = MemoryPreferences();
    final gateway = DemoGateway(prefs);
    await gateway.call('snapshot');
    final stored = jsonDecode(prefs.values['bear_trail_demo_v1']!) as Map;
    expect(stored['users'], hasLength(1));
    expect((stored['users'] as List).single['role'], 'client');
  });

  test('customer store refuses a staff login before storing its token', () async {
    final gateway = TestGateway();
    const email = 'staff-fixture@example.invalid';
    const password = 'Synthetic-Test-Only-2026!';
    gateway.engine.addAccount(email, password, admin: true);
    final store = TrailStore(gateway: gateway, prefs: TestPreferences())
      ..state = await gateway.call('snapshot');
    expect(await store.authenticate(email, password), isFalse);
    expect(store.user, isNull);
    expect(store.error, 'forbidden');
    store.dispose();
  });

  testWidgets(
    'catalog, vehicle details, calendar and translated navigation fit a phone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gateway = TestGateway();
      final store = TrailStore(gateway: gateway, prefs: TestPreferences())
        ..state = await gateway.call('snapshot');
      await tester.pumpWidget(BearTrail(store: store));
      expect(find.text('BEAR TRAIL'), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(3));
      expect(find.text('Маршруты'), findsNothing);
      expect(find.text('Горы ближе.'), findsOneWidget);
      const expeditionOrange = Color(0xFFFF681F);
      final fleetButton = find.ancestor(
        of: find.text('Выбрать автомобиль'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      final theme = Theme.of(tester.element(fleetButton));
      expect(theme.colorScheme.primary, expeditionOrange);
      expect(
        IconTheme.of(tester.element(find.byIcon(Icons.explore))).color,
        expeditionOrange,
      );
      await tester.tap(find.text('Выбрать автомобиль'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Toyota 4Runner').first);
      await tester.pumpAndSettle();
      expect(find.text('4.0 L V6'), findsOneWidget);
      await tester.ensureVisible(find.text('Выбрать даты'));
      await tester.tap(find.text('Выбрать даты'));
      await tester.pumpAndSettle();
      expect(find.text('Получение'), findsOneWidget);
      await tester.tap(find.text('Закрыть'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Язык'));
      await tester.pumpAndSettle();
      expect(find.text('Кыргызча'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Кыргызча'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Брондоолор'), findsOneWidget);
    },
  );
  testWidgets('route opens a vehicle and returns to bookings', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = TestGateway();
    gateway.engine.data['routes'] = [
      {
        'id': 'synthetic-ui-route',
        'active': true,
        'fields': {
          for (final field in [
            'name', 'duration', 'path', 'season', 'gear', 'plan', 'stops',
          ])
            field: {'ru': field == 'name' ? 'Тестовый маршрут' : field},
        },
        'photo': '',
        'map': '',
        'video': '',
        'gpx': '',
      },
    ];
    var allowed = <String>['routes', 'synthetic-ui-route'];
    var revision = 1;
    final session = VisibilitySession(
      VisibilityPlatform.ios,
      (platform) async => {
        'platform': platform.name,
        'revision': revision,
        'issuedAt': 0,
        'expiresAt': 60000,
        'ids': allowed,
      },
    );
    final store = TrailStore(
      gateway: gateway,
      prefs: TestPreferences(),
      visibility: session,
    )..state = await gateway.call('snapshot');
    await store.resumeVisibility();
    addTearDown(store.dispose);
    await tester.pumpWidget(BearTrail(store: store));
    await tester.tap(find.text('Маршруты'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutesView), findsOneWidget);
    expect(find.text('Тестовый маршрут'), findsOneWidget);
    final choose = find.text('Выбрать внедорожник');
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialogOption), findsNWidgets(4));
    // A route can close while the separate modal is already displayed.
    allowed = ['routes'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    expect(find.byType(SimpleDialogOption), findsNothing);
    expect(store.canOpenRoute('synthetic-ui-route'), isFalse);
    // The modal may offer cars again only after a fresh allowed projection.
    allowed = ['routes', 'synthetic-ui-route'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialogOption), findsNWidgets(4));
    await tester.tap(find.byType(SimpleDialogOption).first);
    await tester.pumpAndSettle();
    expect(find.byType(VehicleView), findsOneWidget);
    expect(find.text('Выбрать даты'), findsOneWidget);
    // A route may close while its vehicle screen is already on the stack.
    allowed = ['routes'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.text('Выбрать даты'), findsNothing);
    expect(find.byType(VehicleView), findsOneWidget);
    // A stale callback must not send a new booking through the gateway.
    expect(
      await store.mutate('book', {}, routeId: 'synthetic-ui-route'),
      isFalse,
    );
    expect(store.error, 'forbidden');
    expect(store.orders, isEmpty);
    allowed = ['routes', 'synthetic-ui-route'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.text('Выбрать даты'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(RoutesView), findsOneWidget);
    await tester.tap(find.text('Бронирования'));
    await tester.pumpAndSettle();
    expect(find.byType(OrdersView), findsOneWidget);
    expect(store.orders, isEmpty);
    await tester.tap(find.text('Маршруты'));
    await tester.pumpAndSettle();
    // Even a child ID in an inconsistent projection cannot open its section.
    allowed = ['synthetic-ui-route'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.text('Тестовый маршрут'), findsNothing);
    expect(store.list('routes'), hasLength(1));
    expect(store.canOpenRoute('synthetic-ui-route'), isFalse);
    expect(find.text('Маршруты'), findsNothing);
    expect(find.byType(OrdersView), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    // Restore the section alone: the individually disabled route stays hidden.
    allowed = ['routes'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    // The selected stable tab can be restored; the heading and nav label
    // may have identical text. Check the destination count and page type.
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.byType(RoutesView), findsOneWidget);
    expect(find.text('Тестовый маршрут'), findsNothing);
    // Restore the individual route without replacing catalog data.
    allowed = ['routes', 'synthetic-ui-route'];
    revision++;
    await store.refreshVisibility();
    await tester.pumpAndSettle();
    expect(find.text('Тестовый маршрут'), findsOneWidget);
    await tester.tap(find.text('Бронирования'));
    await tester.pumpAndSettle();
    expect(find.byType(OrdersView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('unconfigured live rental never sends a legacy booking write', () async {
    final gateway = RecordingBookingGateway();
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (platform) async => {
        'platform': platform.name,
        'revision': 1,
        'issuedAt': 0,
        'expiresAt': 60000,
        'ids': ['routes', 'route1'],
      },
    );
    final store = TrailStore(
      gateway: gateway,
      prefs: TestPreferences(),
      visibility: session,
    )..state = {
      'routes': [{'id': 'route1', 'active': true}],
    };
    try {
      await store.resumeVisibility();
      expect(store.quotedBookingAvailable, isFalse);
      expect(await store.mutate('book', {'car': '1'}, routeId: 'route1'), isFalse);
      expect(store.error, 'quoteUnavailable');
      expect(await store.mutate('bookRoute', {'car': '1'}), isFalse);
      expect(store.error, 'quoteUnavailable');
      expect(await store.mutate('book', {'car': '1'}), isFalse);
      expect(store.error, 'quoteUnavailable');
      expect(gateway.actions, isEmpty);
      store.suspendVisibility();
      expect(await store.mutate('book', {'car': '1'}, routeId: 'route1'), isFalse);
      expect(store.error, 'forbidden');
      expect(gateway.actions, isEmpty);
      // Historical operations still reach the gateway.
      await store.mutate('status', {'id': 'old'});
      expect(gateway.actions, ['status']);
    } finally {
      store.dispose();
    }
  });

  test('live routes deny without policy and keep historical orders', () {
    final store = TrailStore(gateway: TestGateway(), prefs: TestPreferences())
      ..state = {
        'routes': [{'id': 'route1', 'active': true}],
        'orders': [{'id': 'history'}],
      };
    expect(store.visibleRoutes, isEmpty);
    expect(store.canOpenRoute('route1'), isFalse);
    expect(store.orders.single['id'], 'history');
    store.dispose();
  });

  test('route policy expires, suspends and restores without deleting data', () async {
    var now = 0;
    var ids = <String>['routes', 'route1'];
    var revision = 1;
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (platform) async => {
        'platform': platform.name,
        'revision': revision,
        'issuedAt': 0,
        'expiresAt': 1000,
        'ids': ids,
      },
      monotonicMs: () => now,
    );
    final store = TrailStore(
      gateway: TestGateway(),
      prefs: TestPreferences(),
      visibility: session,
    )..state = {
        'routes': [
          {'id': 'route1', 'active': true},
          {'id': 'route2', 'active': true},
          {'id': 'inactive', 'active': false},
        ],
        'orders': [{'id': 'history'}],
      };
    try {
      await store.resumeVisibility();
      expect(store.canOpenRoute('route1'), isTrue);
      expect(store.canOpenRoute('route2'), isFalse);
      now = 1000;
      expect(store.visibleRoutes, isEmpty);
      ids = ['routes', 'route2', 'inactive'];
      revision++;
      await store.refreshVisibility();
      expect(store.canOpenRoute('route2'), isTrue);
      expect(store.canOpenRoute('inactive'), isFalse);
      store.suspendVisibility();
      expect(store.visibleRoutes, isEmpty);
      expect(store.orders.single['id'], 'history');
      expect(store.list('routes'), hasLength(3));
      await store.resumeVisibility();
      expect(store.canOpenRoute('route2'), isTrue);
    } finally {
      store.dispose();
    }
  });

  test('disposed store cannot restart visibility or notify listeners', () async {
    var loads = 0;
    final pending = Completer<Object?>();
    final session = VisibilitySession(
      VisibilityPlatform.android,
      (_) {
        loads++;
        return pending.future;
      },
      monotonicMs: () => 0,
    );
    final store = TrailStore(
      gateway: TestGateway(),
      prefs: TestPreferences(),
      visibility: session,
    )..state = {
        'routes': [{'id': 'route1', 'active': true}],
      };
    final refresh = store.resumeVisibility();
    expect(loads, 1);
    store.dispose();
    pending.complete({
      'platform': 'android',
      'revision': 1,
      'issuedAt': 0,
      'expiresAt': 1000,
      'ids': ['routes', 'route1'],
    });
    await refresh;
    expect(session.visible('routes'), isFalse);
    await store.resumeVisibility();
    await store.refreshVisibility();
    store.suspendVisibility();
    expect(loads, 1);
    expect(store.canShowRoutes, isFalse);
  });
}
