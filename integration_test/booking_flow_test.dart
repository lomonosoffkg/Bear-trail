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
  WidgetController.hitTestWarningShouldBeFatal = true;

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

    final cancel = find.widgetWithText(TextButton, store.t('cancel'));
    await scrollToControl(tester, cancel, find.byType(OrdersView));
    await tester.tap(cancel);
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

    // Verify the actual platform secure-storage plugin, not a mocked channel.
    // Never put token values into test expectations or diagnostic logs.
    const demoKey = 'bear_demo_token';
    final persisted = await store.storage.read(key: demoKey);
    expect(persisted?.isNotEmpty == true, isTrue);

    final restored = TrailStore(
      gateway: DemoGateway(store.prefs),
      prefs: store.prefs,
    );
    try {
      expect(await restored.initialize(), isTrue);
      expect(restored.user?['role'], 'client');
      expect(restored.user?['id'] == store.user?['id'], isTrue);
      expect(restored.orders, hasLength(2));
    } finally {
      restored.dispose();
    }
    debugPrint('BT_SECURE_STORAGE: fresh store restored demo session');

    expect(await store.logout(), isTrue);
    expect(store.user, isNull);
    expect(store.orders, isEmpty);
    expect(await store.storage.containsKey(key: demoKey), isFalse);

    final anonymous = TrailStore(
      gateway: DemoGateway(store.prefs),
      prefs: store.prefs,
    );
    try {
      expect(await anonymous.initialize(), isTrue);
      expect(anonymous.user, isNull);
      expect(anonymous.orders, isEmpty);
      expect(anonymous.cars, hasLength(4));
    } finally {
      anonymous.dispose();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    debugPrint('BT_SECURE_STORAGE: logout cleared key; no session restored');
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
  await scrollToControl(tester, car, find.byType(FleetView));
  await tester.tap(car);
  await waitUntil(tester, () => find.byType(VehicleView).evaluate().isNotEmpty);
  expect(find.byType(VehicleView), findsOneWidget);
}

Future<void> scrollToVehicleControl(WidgetTester tester, Finder control) =>
    scrollToControl(tester, control, find.byType(VehicleView));

// A lazily built ListView child can exist outside the screen (cache extent).
// On the live iPhone simulator, wait for layout and require an actual hit test
// before tapping. Do not treat a mounted but off-screen widget as visible.
Future<void> scrollToControl(
  WidgetTester tester,
  Finder control,
  Finder screen,
) async {
  final scrollable = find.descendant(
    of: screen,
    matching: find.byType(Scrollable),
  );
  await tester.pumpAndSettle();
  for (var attempt = 0; attempt < 20; attempt++) {
    if (control.hitTestable().evaluate().isNotEmpty) return;
    if (control.evaluate().isNotEmpty) {
      await Scrollable.ensureVisible(tester.element(control), alignment: 0.5);
      await tester.pumpAndSettle();
      if (control.hitTestable().evaluate().isNotEmpty) return;
    }
    final above =
        control.evaluate().isNotEmpty &&
        tester.getCenter(control).dy < tester.getCenter(scrollable).dy;
    await tester.drag(scrollable, Offset(0, above ? 180 : -180));
    await tester.pumpAndSettle();
  }
  expect(
    control.hitTestable(),
    findsOneWidget,
    reason: 'Control must be on-screen and tappable: $control',
  );
}

Future<void> chooseDates(
  WidgetTester tester,
  TrailStore store,
  String start,
  String end, {
  String? blockedDay,
}) async {
  final dates = find.text(store.t('dates'));
  await scrollToVehicleControl(tester, dates);
  await tester.tap(dates);
  await tester.pump();
  final dialog = find.byType(AlertDialog);
  final loading = find.descendant(
    of: dialog,
    matching: find.byType(LinearProgressIndicator),
  );
  final unavailable = find.descendant(
    of: dialog,
    matching: find.text("${store.t('networkError')} · ${store.t('retry')}"),
  );
  Future<void> waitForCalendar() async {
    await waitUntil(
      tester,
      () => dialog.evaluate().isNotEmpty && loading.evaluate().isEmpty,
    );
    expect(unavailable, findsNothing, reason: 'Calendar RPC failed');
  }

  await waitForCalendar();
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
    await tester.pump();
    await waitForCalendar();
  }
  if (blockedDay != null) {
    final label = '$blockedDay · ${store.t('taken')}';
    final occupied = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == label,
    );
    expect(
      occupied,
      findsOneWidget,
      reason: 'Expected occupied date $blockedDay after calendar RPC',
    );
    final tap = find.descendant(of: occupied, matching: find.byType(InkWell));
    expect(tap, findsOneWidget);
    expect(tester.widget<InkWell>(tap).onTap, isNull);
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
