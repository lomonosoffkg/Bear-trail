import 'package:flutter/material.dart';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/main.dart';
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
}
