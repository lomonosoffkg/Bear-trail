import 'package:bear_trail/features/booking_history_panel.dart';
import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'booking_history_panel_test.dart' show fixture, login, row;

void main() {
  testWidgets(
    'web booking appears on tab return and a web cancellation wins the race',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final visible = foundation.ValueNotifier(true);
      addTearDown(visible.dispose);
      final calls = <String>[];
      var created = false;
      var cancelled = false;
      final store = fixture((action, input) async {
        calls.add(action);
        final booking = {
          ...row(0),
          'platform': 'web',
          if (cancelled) ...{'status': 'cancelled', 'cancelledAt': 1800000000000},
        };
        if (action == 'listReservations') {
          expect(input, {'cursor': null});
          return {'rows': [if (created) booking], 'nextCursor': null};
        }
        expect(action, 'getReservation');
        expect(input, {'id': 'fixture-00'});
        return booking;
      });
      addTearDown(store.dispose);
      await login(store);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, enabled, child) =>
                  TickerMode(enabled: enabled, child: child!),
              child: SingleChildScrollView(
                child: BookingHistoryPanel(store: store),
              ),
            ),
          ),
        ),
      );

      Future<void> tap(String key) async {
        final control = find.byKey(Key(key));
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tap('history-load');
      expect(find.text(store.t('empty')), findsOneWidget);
      visible.value = false;
      await tester.pump();
      created = true;
      await tester.pump(const Duration(minutes: 2));
      expect(calls, ['listReservations']);
      visible.value = true;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('car-0'), findsOneWidget);
      expect(find.textContaining(store.t('pending')), findsOneWidget);
      await tap('history-select-fixture-00');
      await tap('history-inspect');
      expect(find.byKey(const Key('history-confirm-cancel')), findsOneWidget);

      // The website cancels after inspection but before the mobile confirmation.
      cancelled = true;
      await tap('history-confirm-cancel');
      expect(calls, [
        'listReservations',
        'listReservations',
        'getReservation',
        'getReservation',
      ]);
      expect(find.textContaining(store.t('cancelled')), findsOneWidget);
      expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
      await tap('history-close-selection');
      expect(find.byKey(const Key('history-select-fixture-00')), findsNothing);
      expect(calls, isNot(contains('cancelReservation')));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      foundation.TargetPlatform.iOS,
      foundation.TargetPlatform.android,
    }),
  );
}
