import 'dart:async';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/booking_history_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Gateway implements Gateway {
  _Gateway({this.logoutResponse});

  final Future<void>? logoutResponse;

  @override
  Future<Json> call(String action, [Json input = const {}, String? token]) async {
    if (action == 'login') return {'token': 'synthetic-session'};
    if (action == 'logout') {
      await logoutResponse;
      return {};
    }
    if (action == 'snapshot') {
      return {'user': token == null ? null : {'id': 'fixture', 'role': 'client'}};
    }
    throw StateError('unexpected_fixture_call');
  }
}

class _Preferences implements SharedPreferencesAsync {
  final values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookingJson row(int index) => {
  'id': 'fixture-${index.toString().padLeft(2, '0')}',
  'carId': 'car-$index', 'routeId': null, 'platform': 'ios',
  'startDay': '2027-02-20', 'endDay': '2027-02-21',
  'status': 'pending', 'dailyRateMinor': 1050025, 'totalMinor': 1050025,
  'currency': 'KGS', 'cancelledAt': null,
};

TrailStore fixture(BookingTransport send, {Gateway? gateway}) {
  FlutterSecureStorage.setMockInitialValues({});
  return TrailStore(gateway: gateway ?? _Gateway(), prefs: _Preferences(),
    bookingHistoryTransportFactory: (account, token) {
      expect(account, 'fixture');
      expect(token, 'synthetic-session');
      return send;
    },
  );
}

Future<void> login(TrailStore store) async {
  expect(await store.authenticate('fixture@example.invalid', 'synthetic'), isTrue);
}

void main() {
  testWidgets('loaded history follows web changes only while foregrounded',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final actions = <String>[];
    final stale = Completer<BookingJson>();
    final store = fixture((action, input) async {
      actions.add(action);
      if (actions.length == 1) return {'rows': [], 'nextCursor': null};
      if (actions.length == 3) return stale.future;
      final cancelled = actions.length > 3;
      return {
        'rows': [
          {
            ...row(0), 'platform': 'web',
            if (cancelled) ...{'status': 'cancelled', 'cancelledAt': 1800000000000},
          },
        ],
        'nextCursor': null,
      };
    });
    addTearDown(store.dispose);
    await login(store);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: BookingHistoryPanel(store: store),
    )));
    const interval = Duration(seconds: 30);
    await tester.pump(interval);
    expect(actions, isEmpty);
    await tester.tap(find.byKey(const Key('history-load')));
    await tester.pumpAndSettle();
    expect(actions, ['listReservations']);
    await tester.pump(interval);
    await tester.pumpAndSettle();
    expect(find.text('car-0'), findsOneWidget);
    expect(find.textContaining(store.t('pending')), findsOneWidget);

    // A slow read from before the pause cannot replace the resumed view.
    await tester.pump(interval);
    await tester.pump(interval);
    expect(actions, hasLength(3));
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    stale.complete({'rows': [row(1)], 'nextCursor': null});
    await tester.pump(const Duration(minutes: 2));
    expect(actions, hasLength(3));
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(actions, List.filled(4, 'listReservations'));
    expect(find.text('car-1'), findsNothing);
    expect(find.textContaining(store.t('cancelled')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
    expect(actions, hasLength(4));
  });

  testWidgets('history cancellation requires explicit confirmation and reconciles lost reply',
      (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final actions = <String>[];
    var cancelled = false;
    final store = fixture((action, input) async {
      actions.add(action);
      final record = {...row(0), if (cancelled) ...{
        'status': 'cancelled', 'cancelledAt': 1800000000000,
      }};
      if (action == 'listReservations') {
        return {'rows': [record], 'nextCursor': null};
      }
      expect(input, {'id': 'fixture-00'});
      if (action == 'getReservation') return record;
      if (action == 'cancelReservation') {
        cancelled = true;
        throw StateError('synthetic_lost_reply');
      }
      throw StateError('unexpected_fixture_call');
    });
    addTearDown(store.dispose);
    await login(store);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: BookingHistoryPanel(store: store),
    ))));
    Future<void> tap(String key) async {
      final control = find.byKey(Key(key));
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    await tap('history-load');
    await tap('history-select-fixture-00');
    await tester.pump(const Duration(minutes: 1));
    expect(actions, ['listReservations']);
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    await tap('history-inspect');
    expect(actions, ['listReservations', 'getReservation']);
    await tap('history-confirm-cancel');
    expect(actions, ['listReservations', 'getReservation', 'getReservation',
      'cancelReservation']);
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    await tap('history-inspect');
    expect(actions.last, 'getReservation');
    expect(actions.where((action) => action == 'cancelReservation').length, 1);
    expect(find.byKey(const Key('history-confirm-cancel')), findsNothing);
    await tap('history-close-selection');
    expect(find.byKey(const Key('history-select-fixture-00')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed remote logout does not restore local session',
      (tester) async {
    final remote = Completer<void>();
    final store = fixture(
      (action, input) async => {'rows': [row(0)], 'nextCursor': null},
      gateway: _Gateway(logoutResponse: remote.future),
    );
    addTearDown(store.dispose);
    await login(store);
    final previous = store.bookingHistorySession!;
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: BookingHistoryPanel(store: store),
    )));
    await tester.tap(find.byKey(const Key('history-load')));
    await tester.pumpAndSettle();
    expect(find.text('car-0'), findsOneWidget);

    final logout = store.logout();
    await tester.pump();
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    expect(find.text('car-0'), findsNothing);
    expect(await store.storage.readAll(), isEmpty);
    remote.completeError(StateError('synthetic_network_failure'));
    expect(await logout, isFalse);
    await tester.pumpAndSettle();
    expect(store.error, 'networkError');
    expect(store.user, isNull);
    expect(store.bookingHistorySession, isNull);
    await expectLater(store.loadBookingHistory(previous), throwsStateError);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('read-only paging and logout clear history', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final actions = <String>[];
    final store = fixture((action, input) async {
      actions.add(action);
      if (input['cursor'] == null) {
        return {'rows': List.generate(20, row),
          'nextCursor': {'id': 'fixture-19', 'startDay': '2027-02-20'}};
      }
      expect(input['cursor'], {'id': 'fixture-19', 'startDay': '2027-02-20'});
      return {'rows': [row(20)], 'nextCursor': null};
    });
    addTearDown(store.dispose);
    await login(store);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: BookingHistoryPanel(store: store),
    ))));
    expect(actions, isEmpty);
    await tester.tap(find.byKey(const Key('history-load')));
    await tester.pumpAndSettle();
    expect(find.text('car-0'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('history-next')));
    await tester.tap(find.byKey(const Key('history-next')));
    await tester.pumpAndSettle();
    expect(find.text('car-0'), findsNothing);
    expect(find.text('car-20'), findsOneWidget);
    expect(actions, ['listReservations', 'listReservations']);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(actions, List.filled(3, 'listReservations'));
    expect(find.text('car-20'), findsOneWidget);
    expect(find.text('car-0'), findsNothing);
    expect(await store.logout(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('car-20'), findsNothing);
    expect(find.byKey(const Key('history-load')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old login response cannot appear after same-token relogin',
      (tester) async {
    final response = Completer<BookingJson>();
    final store = fixture((action, input) => response.future);
    addTearDown(store.dispose);
    await login(store);
    final previous = store.bookingHistorySession!;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: BookingHistoryPanel(store: store))));
    await tester.tap(find.byKey(const Key('history-load')));
    await tester.pump();
    expect(await store.logout(), isTrue);
    await login(store);
    await tester.pump();
    expect(identical(previous, store.bookingHistorySession), isFalse);
    response.complete({'rows': [row(0)], 'nextCursor': null});
    await tester.pumpAndSettle();
    expect(find.text('car-0'), findsNothing);
    expect(find.byKey(const Key('history-load')), findsOneWidget);
    await expectLater(store.loadBookingHistory(previous), throwsStateError);
    await tester.pumpWidget(const SizedBox());
  });
}
