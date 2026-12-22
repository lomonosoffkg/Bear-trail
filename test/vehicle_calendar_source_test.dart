import 'dart:async';

import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/fleet.dart';
import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog implements Gateway {
  int guestReads = 0;
  int clientReads = 0;

  @override
  Future<Json> call(String action, [Json input = const {}, String? token]) async {
    switch (action) {
      case 'login':
        return {'token': 'synthetic-session'};
      case 'logout':
        return {};
      case 'snapshot':
        final seed = TrailEngine.seed();
        final car = (seed['cars'] as List).first as Json;
        return {
          'user': token == null ? null : {'id': 'fixture', 'role': 'client'},
          'settings': seed['settings'],
          'cars': <Json>[
            {...car, 'id': 'fixture-car', 'image': ''},
          ],
        };
      case 'availability':
        if (token == null) {
          guestReads++;
        } else {
          clientReads++;
        }
        return {'ranges': <Json>[]};
      default:
        throw StateError('unexpected_fixture_call');
    }
  }
}

class _Preferences implements SharedPreferencesAsync {
  @override
  Future<void> setString(String key, String value) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('vehicle reloads guest inventory after quoted session ends', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final gateway = _Catalog();
    final store = TrailStore(
      gateway: gateway,
      prefs: _Preferences(),
      quotedBookingFactory: (_, _) => throw StateError('no date selection'),
    );
    addTearDown(store.dispose);
    Future<void> login() async {
      expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
      expect(store.quotedRecoveryAvailable, isTrue);
    }

    await login();
    await tester.pumpWidget(
      MaterialApp(home: VehicleView(store: store, id: 'fixture-car')),
    );
    await tester.pumpAndSettle();
    expect(gateway.clientReads, 0);
    expect(gateway.guestReads, 0);
    for (var visit = 1; visit <= 2; visit++) {
      expect(await store.logout(), isTrue);
      expect(store.quotedRecoveryAvailable, isFalse);
      await tester.pumpAndSettle();
      expect(gateway.guestReads, visit);
      expect(await store.refresh(), isTrue);
      await tester.pumpAndSettle();
      expect(gateway.guestReads, visit);
      await login();
      await tester.pumpAndSettle();
      expect(gateway.clientReads, 0);
      expect(gateway.guestReads, visit);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'open calendar invalidates a conflicting range and drops pre-pause data',
    (tester) async {
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(const Size(480, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FlutterSecureStorage.setMockInitialValues({});
      final gateway = _Catalog();
      final calls = <String>[];
      final oldRead = Completer<void>();
      final resumedRead = Completer<void>();
      final now = DateTime.now().toUtc().add(const Duration(hours: 6));
      String day(int d) => TrailEngine.dateKey(DateTime.utc(now.year, now.month + 1, d));
      String? occupied;
      var fail = false;

      Future<BookingJson> request(String action, BookingJson input) async {
        calls.add(action);
        if (action != 'getRentalCalendar' || input['carId'] != 'fixture-car' || fail) {
          throw StateError('unexpected or failed calendar read');
        }
        final first = TrailEngine.parseDay(input['startDay'] as String);
        final last = TrailEngine.parseDay(input['endDay'] as String);
        final blocked = occupied;
        if (calls.length == 4) await oldRead.future;
        if (calls.length == 5) await resumedRead.future;
        return {
          'days': [
            for (var d = first; d.isBefore(last); d = d.add(const Duration(days: 1)))
              {'day': TrailEngine.dateKey(d), 'available': TrailEngine.dateKey(d) != blocked},
          ],
        };
      }

      final store = TrailStore(
        gateway: gateway,
        prefs: _Preferences(),
        quotedBookingFactory: (account, token) => BookingRecoveryJournal.secure(
          client: QuotedBookingClient(request),
          accountId: account,
          environment: 'calendar-widget',
          storage: const FlutterSecureStorage(),
        ),
      );
      addTearDown(store.dispose);
      expect(await store.authenticate('fixture@example.invalid', 'test'), isTrue);
      await tester.pumpWidget(
        MaterialApp(home: VehicleView(store: store, id: 'fixture-car')),
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      final dialog = find.byType(AlertDialog);
      Finder date(String label) => find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == label,
      );
      final confirm = find.descendant(
        of: dialog, matching: find.widgetWithText(FilledButton, store.t('confirm')),
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text(store.t('dates')));
      await tap(find.descendant(of: dialog, matching: find.byIcon(Icons.chevron_right)));
      await tap(date(day(10)));
      await tap(date(day(13)));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(calls, hasLength(2));

      const interval = Duration(seconds: 30);
      occupied = day(11);
      await tester.pump(interval);
      await tester.pumpAndSettle();
      expect(date("${day(11)} · ${store.t('taken')}"), findsOneWidget);
      expect(tester.widget<Semantics>(date(day(10))).properties.selected, isFalse);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.pump(interval);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 2));
      expect(calls, hasLength(4));
      occupied = null;
      lifecycle(AppLifecycleState.hidden);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await tester.pump();
      expect(calls, hasLength(4));
      oldRead.complete();
      await tester.pump();
      expect(calls, hasLength(5));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(date("${day(11)} · ${store.t('taken')}"), findsNothing);
      resumedRead.complete();
      await tester.pumpAndSettle();
      expect(date(day(11)), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      fail = true;
      await tester.pump(interval);
      await tester.pumpAndSettle();
      expect(find.text("${store.t('networkError')} · ${store.t('retry')}"), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(gateway.clientReads, 0);
      expect(await store.logout(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text(store.t('forbidden')), findsOneWidget);
      await tester.pump(const Duration(minutes: 2));
      await tap(find.descendant(of: dialog, matching: find.text(store.t('close'))));
      await tester.pump(const Duration(minutes: 2));
      expect(calls, List.filled(6, 'getRentalCalendar'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      foundation.TargetPlatform.android,
      foundation.TargetPlatform.iOS,
    }),
  );
}
