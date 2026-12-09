import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/fleet.dart';
import 'package:bear_trail/features/profile.dart';
import 'package:bear_trail/main.dart' as app;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// Run only on a fresh, disposable simulator. The real DemoGateway,
// SharedPreferences and Keychain are used; no customer API is contacted.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('demo customer books, cancels and rebooks the same dates', (
    tester,
  ) async {
    expect(kDebugMode, isTrue);
    expect(const bool.fromEnvironment('BEAR_CI_INTEGRATION'), isTrue);
    expect(
      apiUrl,
      isEmpty,
      reason: 'This test must never contact a customer API',
    );

    app.main();
    await waitUntil(tester, () => find.byType(FleetView).evaluate().isNotEmpty);
    final store = tester
        .widget<app.BearTrail>(find.byType(app.BearTrail))
        .store;
    expect(store.demo, isTrue);
    expect(store.user, isNull, reason: 'Use a fresh disposable simulator');
    expect(store.cars, hasLength(4));
    expect(store.orders, isEmpty);
    debugPrint('BT_BOOKING_FLOW: demo catalog ready, 4 vehicles');

    final today = DateTime.now().toUtc().add(const Duration(hours: 6));
    final start = DateTime.utc(today.year, today.month + 1, 10);
    final end = DateTime.utc(today.year, today.month + 1, 13);
    final startKey = TrailEngine.dateKey(start);
    final endKey = TrailEngine.dateKey(end);

    await openFirstCar(tester, store);
    await chooseDates(tester, store, startKey, endKey);
    await scrollToVehicleControl(
      tester,
      find.widgetWithText(ChoiceChip, store.t('self')),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, store.t('self')));
    await tester.pumpAndSettle();
    await scrollToVehicleControl(
      tester,
      find.widgetWithText(FilledButton, store.t('book')),
    );
    expect(
      find.text('${store.t('total')}  ${store.money(31500)}'),
      findsOneWidget,
      reason: 'Three rental days at KGS 10500; return day is not charged',
    );
    await tester.tap(find.widgetWithText(FilledButton, store.t('book')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.widgetWithText(OutlinedButton, store.t('demoClient')),
    );
    await waitUntil(
      tester,
      () => !store.busy && find.byType(OrdersView).evaluate().isNotEmpty,
    );
    expect(store.user?['role'], 'client');
    expect(store.orders, hasLength(1));
    final first = store.orders.single;
    expect(first['car'], '1');
    expect(first['start'], startKey);
    expect(first['end'], endKey);
    expect(first['total'], 31500);
    expect(first['status'], 'pending');
    expect(find.text(store.t('pending')), findsOneWidget);
    final occupied = (await store.availability('1'))['ranges'] as List;
    expect(
      occupied.any((range) => TrailEngine.overlaps(range, startKey, endKey)),
      isTrue,
    );
    debugPrint(
      'BT_BOOKING_FLOW: UI login and booking succeeded; dates reserved',
    );

    await tester.tap(find.widgetWithText(TextButton, store.t('cancel')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, store.t('confirm')),
      ),
    );
    await waitUntil(
      tester,
      () => !store.busy && store.orders.single['status'] == 'cancelled',
    );
    expect(find.text(store.t('cancelled')), findsOneWidget);
    final released = (await store.availability('1'))['ranges'] as List;
    expect(
      released.any((range) => TrailEngine.overlaps(range, startKey, endKey)),
      isFalse,
    );
    debugPrint('BT_BOOKING_FLOW: UI cancellation succeeded; dates released');

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(store.t('fleet')),
      ),
    );
    await tester.pumpAndSettle();
    await openFirstCar(tester, store);
    await chooseDates(tester, store, startKey, endKey);
    await scrollToVehicleControl(
      tester,
      find.widgetWithText(FilledButton, store.t('book')),
    );
    await tester.tap(find.widgetWithText(FilledButton, store.t('book')));
    await waitUntil(
      tester,
      () => !store.busy && find.byType(OrdersView).evaluate().isNotEmpty,
    );
    expect(store.orders, hasLength(2));
    final replacement = store.orders.singleWhere(
      (o) => o['status'] == 'pending',
    );
    expect(replacement['id'], isNot(first['id']));
    expect(replacement['start'], startKey);
    expect(replacement['end'], endKey);
    expect(replacement['total'], 31500);
    expect(tester.takeException(), isNull);
    debugPrint('BT_BOOKING_FLOW: same dates successfully rebooked through UI');
  });
}

Future<void> waitUntil(WidgetTester tester, bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(
    ready(),
    isTrue,
    reason: 'Application did not reach the expected state',
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> openFirstCar(WidgetTester tester, TrailStore store) async {
  final car = find.text('Toyota 4Runner').first;
  await tester.scrollUntilVisible(
    car,
    300,
    scrollable: find.descendant(
      of: find.byType(FleetView),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.tap(car);
  await waitUntil(
    tester,
    () => find.text(store.t('dates')).evaluate().isNotEmpty,
  );
  expect(find.byType(VehicleView), findsOneWidget);
}

Future<void> scrollToVehicleControl(WidgetTester tester, Finder control) =>
    tester.scrollUntilVisible(
      control,
      300,
      scrollable: find.descendant(
        of: find.byType(VehicleView),
        matching: find.byType(Scrollable),
      ),
    );

Future<void> chooseDates(
  WidgetTester tester,
  TrailStore store,
  String start,
  String end,
) async {
  final dates = find.text(store.t('dates'));
  await scrollToVehicleControl(tester, dates);
  await tester.tap(dates);
  await tester.pumpAndSettle();
  Finder freeDay(String day) => find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == day,
  );
  // The calendar might cross a month boundary while the native app starts.
  if (freeDay(start).evaluate().isEmpty) {
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byIcon(Icons.chevron_right),
      ),
    );
    await tester.pumpAndSettle();
  }
  for (final day in [start, end]) {
    final date = freeDay(day);
    expect(date, findsOneWidget, reason: 'Date must be free in the calendar');
    await tester.tap(date);
    await tester.pumpAndSettle();
  }
  await tester.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, store.t('confirm')),
    ),
  );
  await tester.pumpAndSettle();
}
