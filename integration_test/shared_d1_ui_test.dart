import 'dart:io';

import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/profile.dart';
import 'package:bear_trail/main.dart' as app;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/shared_d1_fixture.dart';
import 'booking_flow_test.dart' as helpers;

// Explicit external-fixture entrypoint. The existing standalone native tests
// must continue to run without this server or any cross-repository credentials.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;

  testWidgets('shared D1 native UI phase', (tester) async {
    const phase = String.fromEnvironment('BEAR_SHARED_D1_PHASE');
    expect(kDebugMode, isTrue);
    expect(const bool.fromEnvironment('BEAR_CI_INTEGRATION'), isTrue);
    expect(apiUrl, isEmpty);
    expect(
      (Platform.isAndroid && (phase == 'create' || phase == 'verify')) ||
          (Platform.isIOS && phase == 'cancel'),
      isTrue,
      reason: 'Explicit disposable Android or iOS phase required',
    );

    const nonce = String.fromEnvironment('BEAR_SHARED_D1_NONCE');
    expect(RegExp(r'^[0-9a-f]{32}
    final store = fixture.createStore(
      prefs: SharedPreferencesAsync(),
      storage: const FlutterSecureStorage(),
    );
    try {
      expect(await store.initialize(), isTrue);
      expect(store.demo, isFalse);
      expect(store.cars.single['id'], SharedD1Fixture.carId);
      await tester.pumpWidget(app.BearTrail(store: store));
      await tester.pumpAndSettle();

      if (phase == 'verify') {
        // The original Android session must survive the process restart.
        // No fresh login or test-only fallback in this phase.
        expect(store.user?['id'], 'synthetic-cookie-browser');
      } else {
        expect(store.user, isNull);
        await login(tester, store);
      }
      expect(store.bookingHistorySession, isNotNull);

      final today = DateTime.now().toUtc().add(const Duration(hours: 6));
      final start = TrailEngine.dateKey(
        DateTime.utc(today.year, today.month + 1, 10),
      );
      final end = TrailEngine.dateKey(
        DateTime.utc(today.year, today.month + 1, 13),
      );

      if (phase == 'create') {
        expect(await historyRows(store), isEmpty);
        await navigate(tester, store, 'fleet');
        await helpers.openFirstCar(tester, store);
        await helpers.chooseDates(tester, store, start, end);
        await helpers.waitUntil(tester, () => !store.busy);
        final book = find.widgetWithText(FilledButton, store.t('book'));
        await helpers.scrollToVehicleControl(tester, book);
        await tester.tap(book);
        final confirm = find.byKey(const Key('quoted-server-confirm'));
        await helpers.waitUntil(tester, () => confirm.evaluate().isNotEmpty);
        expect(find.text('300.00 KGS'), findsOneWidget);
        await tester.tap(confirm);
        final booked = find.text(store.t('booked'));
        await helpers.waitUntil(tester, () => booked.evaluate().isNotEmpty);
        await tester.tap(find.text(store.t('quoteResultSeen')));
        await helpers.waitUntil(tester, () => !store.busy);
        final back = find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(BackButton),
        );
        await tester.tap(back.hitTestable());
        await tester.pumpAndSettle();
      }

      await navigate(tester, store, 'orders');
      await tapHistory(tester, 'history-load');
      final car = find.text(SharedD1Fixture.carId);
      await helpers.waitUntil(tester, () => car.evaluate().isNotEmpty);
      final row = (await historyRows(store)).single;
      expect(row['carId'], SharedD1Fixture.carId);
      expect(row['startDay'], start);
      expect(row['endDay'], end);
      expect(row['platform'], 'android');
      expect(row['totalMinor'], 30000);
      expect(row['currency'], 'KGS');
      final expected = phase == 'verify' ? 'cancelled' : 'pending';
      expect(row['status'], expected);
      expect(
        find.textContaining('300.00 KGS · ${store.t(expected)}'),
        findsOneWidget,
      );

      if (phase == 'cancel') {
        final id = row['id'] as String;
        await tapHistory(tester, 'history-select-$id');
        expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
        await tapHistory(tester, 'history-inspect');
        final confirm = find.byKey(const Key('history-confirm-cancel'));
        await helpers.waitUntil(tester, () => confirm.evaluate().isNotEmpty);
        await tapHistory(tester, 'history-confirm-cancel');
        final cancelled = find.textContaining(
          '300.00 KGS · ${store.t('cancelled')}',
        );
        await helpers.waitUntil(tester, () => cancelled.evaluate().isNotEmpty);
        final after = (await historyRows(store)).single;
        expect(after['id'], id);
        expect(after['status'], 'cancelled');
        expect(confirm, findsNothing);
      }

      final epoch = store.beginQuotedCalendar();
      expect(epoch, isNotNull);
      final days = await store.loadQuotedCalendar(
        epoch,
        carId: SharedD1Fixture.carId,
        startDay: start,
        endDay: end,
      );
      final released = phase != 'create';
      expect(days.length, 3);
      expect(days.values.every((value) => value == released), isTrue);

      if (phase != 'create') {
        await navigate(tester, store, 'profile');
        await tester.tap(
          find.widgetWithText(OutlinedButton, store.t('logout')),
        );
        await helpers.waitUntil(
          tester,
          () => !store.busy && store.user == null,
        );
        expect(store.bookingHistorySession, isNull);
        await navigate(tester, store, 'orders');
        expect(find.byKey(const Key('history-load')), findsNothing);
      }
      expect(tester.takeException(), isNull);
      binding.reportData = {
        'nonce': nonce,
        'platform': fixture.platform,
        'phase': phase,
        'pid': pid,
      };
      debugPrint('BT_SHARED_D1_DEVICE_UI_PASS: ${fixture.platform} $phase');
    } finally {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    }
  });
}

Future<void> navigate(WidgetTester tester, TrailStore store, String tab) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(store.t(tab)),
    ),
  );
  await tester.pumpAndSettle();
  await helpers.waitUntil(tester, () => !store.busy);
}

Future<void> login(WidgetTester tester, TrailStore store) async {
  await navigate(tester, store, 'profile');
  await tester.tap(find.widgetWithText(FilledButton, store.t('login')));
  await tester.pumpAndSettle();
  final dialog = find.byType(AlertDialog);
  final fields = find.descendant(of: dialog, matching: find.byType(TextField));
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), SharedD1Fixture.email);
  await tester.enterText(fields.at(1), SharedD1Fixture.password);
  await tester.tap(
    find.descendant(
      of: dialog,
      matching: find.widgetWithText(FilledButton, store.t('login')),
    ),
  );
  await helpers.waitUntil(
    tester,
    () => !store.busy && dialog.evaluate().isEmpty,
  );
  expect(store.user?['id'], 'synthetic-cookie-browser');
}

Future<List<BookingJson>> historyRows(TrailStore store) async {
  final page = await store.loadBookingHistory(store.bookingHistorySession!);
  return page['rows'] as List<BookingJson>;
}

Future<void> tapHistory(WidgetTester tester, String key) async {
  final control = find.byKey(Key(key));
  await helpers.scrollToControl(tester, control, find.byType(OrdersView));
  await tester.tap(control);
  await tester.pumpAndSettle();
}
).hasMatch(nonce), isTrue);
    final prefix = '${Directory.systemTemp.path}/beartrail-shared-d1-$nonce';
    final manifest = File('$prefix.json');
    final ready = File('$prefix.ready');
    // The host injects after installation and process startup, not before.
    await ready.writeAsString('$pid', flush: true);
    final deadline = Stopwatch()..start();
    while (!await manifest.exists()) {
      if (deadline.elapsed > const Duration(minutes: 2)) {
        throw StateError('shared_d1_manifest_not_delivered');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final SharedD1Fixture fixture;
    try {
      fixture = await SharedD1Fixture.fromDeviceFile(manifest);
    } finally {
      await manifest.delete();
      await ready.delete();
    }
    final store = fixture.createStore(
      prefs: SharedPreferencesAsync(),
      storage: const FlutterSecureStorage(),
    );
    try {
      expect(await store.initialize(), isTrue);
      expect(store.demo, isFalse);
      expect(store.cars.single['id'], SharedD1Fixture.carId);
      await tester.pumpWidget(app.BearTrail(store: store));
      await tester.pumpAndSettle();

      if (phase == 'verify') {
        // The original Android session must survive the process restart.
        // No fresh login or test-only fallback in this phase.
        expect(store.user?['id'], 'synthetic-cookie-browser');
      } else {
        expect(store.user, isNull);
        await login(tester, store);
      }
      expect(store.bookingHistorySession, isNotNull);

      final today = DateTime.now().toUtc().add(const Duration(hours: 6));
      final start = TrailEngine.dateKey(
        DateTime.utc(today.year, today.month + 1, 10),
      );
      final end = TrailEngine.dateKey(
        DateTime.utc(today.year, today.month + 1, 13),
      );

      if (phase == 'create') {
        expect(await historyRows(store), isEmpty);
        await navigate(tester, store, 'fleet');
        await helpers.openFirstCar(tester, store);
        await helpers.chooseDates(tester, store, start, end);
        await helpers.waitUntil(tester, () => !store.busy);
        final book = find.widgetWithText(FilledButton, store.t('book'));
        await helpers.scrollToVehicleControl(tester, book);
        await tester.tap(book);
        final confirm = find.byKey(const Key('quoted-server-confirm'));
        await helpers.waitUntil(tester, () => confirm.evaluate().isNotEmpty);
        expect(find.text('300.00 KGS'), findsOneWidget);
        await tester.tap(confirm);
        final booked = find.text(store.t('booked'));
        await helpers.waitUntil(tester, () => booked.evaluate().isNotEmpty);
        await tester.tap(find.text(store.t('quoteResultSeen')));
        await helpers.waitUntil(tester, () => !store.busy);
        final back = find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(BackButton),
        );
        await tester.tap(back.hitTestable());
        await tester.pumpAndSettle();
      }

      await navigate(tester, store, 'orders');
      await tapHistory(tester, 'history-load');
      final car = find.text(SharedD1Fixture.carId);
      await helpers.waitUntil(tester, () => car.evaluate().isNotEmpty);
      final row = (await historyRows(store)).single;
      expect(row['carId'], SharedD1Fixture.carId);
      expect(row['startDay'], start);
      expect(row['endDay'], end);
      expect(row['platform'], 'android');
      expect(row['totalMinor'], 30000);
      expect(row['currency'], 'KGS');
      final expected = phase == 'verify' ? 'cancelled' : 'pending';
      expect(row['status'], expected);
      expect(
        find.textContaining('300.00 KGS · ${store.t(expected)}'),
        findsOneWidget,
      );

      if (phase == 'cancel') {
        final id = row['id'] as String;
        await tapHistory(tester, 'history-select-$id');
        expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
        await tapHistory(tester, 'history-inspect');
        final confirm = find.byKey(const Key('history-confirm-cancel'));
        await helpers.waitUntil(tester, () => confirm.evaluate().isNotEmpty);
        await tapHistory(tester, 'history-confirm-cancel');
        final cancelled = find.textContaining(
          '300.00 KGS · ${store.t('cancelled')}',
        );
        await helpers.waitUntil(tester, () => cancelled.evaluate().isNotEmpty);
        final after = (await historyRows(store)).single;
        expect(after['id'], id);
        expect(after['status'], 'cancelled');
        expect(confirm, findsNothing);
      }

      final epoch = store.beginQuotedCalendar();
      expect(epoch, isNotNull);
      final days = await store.loadQuotedCalendar(
        epoch,
        carId: SharedD1Fixture.carId,
        startDay: start,
        endDay: end,
      );
      final released = phase != 'create';
      expect(days.length, 3);
      expect(days.values.every((value) => value == released), isTrue);

      if (phase != 'create') {
        await navigate(tester, store, 'profile');
        await tester.tap(
          find.widgetWithText(OutlinedButton, store.t('logout')),
        );
        await helpers.waitUntil(
          tester,
          () => !store.busy && store.user == null,
        );
        expect(store.bookingHistorySession, isNull);
        await navigate(tester, store, 'orders');
        expect(find.byKey(const Key('history-load')), findsNothing);
      }
      expect(tester.takeException(), isNull);
      debugPrint('BT_SHARED_D1_DEVICE_UI_PASS: ${fixture.platform} $phase');
    } finally {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    }
  });
}

Future<void> navigate(WidgetTester tester, TrailStore store, String tab) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(store.t(tab)),
    ),
  );
  await tester.pumpAndSettle();
  await helpers.waitUntil(tester, () => !store.busy);
}

Future<void> login(WidgetTester tester, TrailStore store) async {
  await navigate(tester, store, 'profile');
  await tester.tap(find.widgetWithText(FilledButton, store.t('login')));
  await tester.pumpAndSettle();
  final dialog = find.byType(AlertDialog);
  final fields = find.descendant(of: dialog, matching: find.byType(TextField));
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.at(0), SharedD1Fixture.email);
  await tester.enterText(fields.at(1), SharedD1Fixture.password);
  await tester.tap(
    find.descendant(
      of: dialog,
      matching: find.widgetWithText(FilledButton, store.t('login')),
    ),
  );
  await helpers.waitUntil(
    tester,
    () => !store.busy && dialog.evaluate().isEmpty,
  );
  expect(store.user?['id'], 'synthetic-cookie-browser');
}

Future<List<BookingJson>> historyRows(TrailStore store) async {
  final page = await store.loadBookingHistory(store.bookingHistorySession!);
  return page['rows'] as List<BookingJson>;
}

Future<void> tapHistory(WidgetTester tester, String key) async {
  final control = find.byKey(Key(key));
  await helpers.scrollToControl(tester, control, find.byType(OrdersView));
  await tester.tap(control);
  await tester.pumpAndSettle();
}
