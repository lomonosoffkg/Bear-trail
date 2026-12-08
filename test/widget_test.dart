import 'package:flutter/material.dart';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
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

class TestPreferences implements SharedPreferencesAsync {
  @override
  Future<void> setString(String key, String value) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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
    final store = TrailStore(gateway: gateway, prefs: TestPreferences())
      ..state = await gateway.call('snapshot');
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
    await tester.tap(find.byType(SimpleDialogOption).first);
    await tester.pumpAndSettle();
    expect(find.byType(VehicleView), findsOneWidget);
    expect(find.text('Выбрать даты'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(RoutesView), findsOneWidget);
    await tester.tap(find.text('Бронирования'));
    await tester.pumpAndSettle();
    expect(find.byType(OrdersView), findsOneWidget);
    expect(store.orders, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
