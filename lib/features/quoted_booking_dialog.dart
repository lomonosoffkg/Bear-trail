import 'package:flutter/material.dart';

import '../core/quoted_booking.dart';

/// Presents the authoritative integer minor-unit amount without conversion
/// or rounding. Only the explicit confirm button returns true.
Future<bool> showQuotedBookingConfirmation(
  BuildContext context, {
  required RentalQuote quote,
  required String Function(String key) translate,
}) async {
  final whole = quote.totalMinor ~/ 100;
  final fraction = (quote.totalMinor % 100).toString().padLeft(2, '0');
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(translate('quoteConfirmTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${quote.terms.startDay} → ${quote.terms.endDay}'),
          const SizedBox(height: 8),
          Text(
            '$whole.$fraction ${quote.currency}',
            key: const Key('quoted-server-total'),
          ),
          const SizedBox(height: 8),
          Text(translate('quoteNotHold')),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(translate('close')),
        ),
        FilledButton(
          key: const Key('quoted-server-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(translate('quoteConfirm')),
        ),
      ],
    ),
  );
  return accepted == true;
}
