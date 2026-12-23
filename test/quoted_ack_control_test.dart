// The shared booking gateway supplies snapshots only. An availability call
// after acknowledgement escapes the old FutureBuilder before the next frame.
import 'package:bear_trail/core/booking_recovery.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/fleet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../integration_test/quoted_booking_flow_test.dart' show Fixture;

class StrictCatalog extends Fixture {
  bool acknowledged = false;
  @override
  Future<Json> call(
    String action, [
    Json input = const {},
    String? session,
  ]) async {
    if (action == 'login') {
      active = true;
      return {'token': currentToken};
    }
    if (action == 'snapshot') return super.call(action, input, session);
    if (action == 'availability') {
      legacyAvailabilityCalls++;
      if (acknowledged && reservation?['status'] == 'pending') {
        debugPrint('BT_LEGACY_READ_AFTER_ACK');
      }
    }
    throw const TrailError('forbidden');
  }
}

class Preferences implements SharedPreferencesAsync {
  @override
  Future<void> setString(String key, String value) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'server quote accepted and acknowledged without legacy inventory',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(const Size(520, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FlutterSecureStorage.setMockInitialValues({});
      final fixture = StrictCatalog();
      (fixture.catalog['cars'] as List).first['image'] = '';
      final journal = <String, String>{};
      final store = TrailStore(
        gateway: fixture,
        prefs: Preferences(),
        quotedBookingFactory: (account, token) => BookingRecoveryJournal(
          client: QuotedBookingClient(fixture.send),
          accountId: account,
          environment: 'ack-test',
          read: (key) async => journal[key],
          write: (key, value) async {
            journal[key] = value;
          },
          remove: (key) async {
            expect(journal.remove(key), isNotNull);
            fixture.acknowledged = true;
          },
        ),
      );
      addTearDown(store.dispose);
      expect(
        await store.authenticate('client@example.invalid', 'test'),
        isTrue,
      );
      expect(store.quotedRecoveryAvailable, isTrue);
      await tester.pumpWidget(
        MaterialApp(
          home: VehicleView(store: store, id: '1'),
        ),
      );
      await tester.pumpAndSettle();
      final now = DateTime.now().toUtc().add(const Duration(hours: 6));
      Finder date(int day) {
        final key = TrailEngine.dateKey(
          DateTime.utc(now.year, now.month + 1, day),
        );
        return find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == key,
        );
      }

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final dialog = find.byType(AlertDialog);
      await tap(find.text(store.t('dates')));
      await tap(
        find.descendant(of: dialog, matching: find.byIcon(Icons.chevron_right)),
      );
      await tap(date(10));
      await tap(date(13));
      await tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(FilledButton, store.t('confirm')),
        ),
      );
      await tap(find.widgetWithText(FilledButton, store.t('book')));
      expect(find.text('31500.75 KGS'), findsOneWidget);
      await tap(find.byKey(const Key('quoted-server-confirm')));
      expect(fixture.reservation?['status'], 'pending');
      expect(find.text(store.t('booked')), findsOneWidget);
      expect(journal, isNotEmpty);
      await tap(find.text(store.t('quoteResultSeen')));
      expect(fixture.acknowledged, isTrue);
      expect(journal, isEmpty);
      expect(store.error, isNull);
      expect(tester.takeException(), isNull);
      expect(fixture.legacyAvailabilityCalls, 0);
      debugPrint('BT_ACK_ZERO_LEGACY_READS_PASS');
    },
  );
}
