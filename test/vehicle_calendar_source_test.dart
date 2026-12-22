import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/store.dart';
import 'package:bear_trail/features/fleet.dart';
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
}
