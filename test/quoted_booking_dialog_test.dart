import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/features/quoted_booking_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('server quote requires explicit confirmation of exact KGS amount',
      (tester) async {
    final now = DateTime.utc(2026, 12, 11);
    final client = QuotedBookingClient((action, input) async => {
      'id': input['id'], 'totalMinor': 1050025, 'dailyRateMinor': 1050025,
      'currency': 'KGS', 'policyRevision': 1,
      'expiresAt': now.millisecondsSinceEpoch ~/ 1000 + 300,
    }, clock: () => now);
    final quote = await client.quote(RentalTerms(
      id: 'fixture-id', carId: 'fixture-car',
      startDay: '2027-02-20', endDay: '2027-02-21',
    ));
    bool? accepted;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          accepted = await showQuotedBookingConfirmation(context,
            quote: quote, translate: (key) => key);
        },
        child: const Text('open'),
      ),
    ))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('10500.25 KGS'), findsOneWidget);
    expect(accepted, isNull);
    await tester.tap(find.text('close'));
    await tester.pumpAndSettle();
    expect(accepted, isFalse);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quoted-server-confirm')));
    await tester.pumpAndSettle();
    expect(accepted, isTrue);
  });
}
