import 'package:flutter/material.dart';

import '../core/quoted_booking.dart';
import '../core/store.dart';
import 'style.dart';

Future<void> showBookingRecovery(BuildContext context, TrailStore store) async {
  final view = await store.inspectQuotedRecovery();
  if (!context.mounted) return;
  if (view == null) {
    notice(context, store.t(store.error ?? 'quoteRecoveryEmpty'));
    return;
  }
  if (!store.isCurrentQuotedRecovery(view)) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BookingRecoveryDialog(store: store, view: view),
  );
}

class _BookingRecoveryDialog extends StatefulWidget {
  const _BookingRecoveryDialog({required this.store, required this.view});

  final TrailStore store;
  final QuotedRecoveryView view;

  @override
  State<_BookingRecoveryDialog> createState() => _BookingRecoveryDialogState();
}

class _BookingRecoveryDialogState extends State<_BookingRecoveryDialog> {
  BookingJson? result;
  bool waiting = false;
  bool failed = false;

  String get amount {
    final minor = widget.view.intent.totalMinor;
    final fraction = (minor % 100).toString().padLeft(2, '0');
    return '${minor ~/ 100}.$fraction ${widget.view.intent.currency}';
  }

  Future<void> perform(QuotedRecoveryAction action) async {
    final store = widget.store;
    final view = widget.view;
    final retry = action == QuotedRecoveryAction.retry;
    bool allowed() =>
        !waiting &&
        !store.busy &&
        (retry
            ? store.canRetryQuotedRecovery(view)
            : store.isCurrentQuotedRecovery(view));
    if (!allowed()) return;
    if (action != QuotedRecoveryAction.check) {
      String explanation() {
        if (!store.isCurrentQuotedRecovery(view)) {
          return store.t('forbidden');
        }
        if (!retry) {
          return store.t('quoteRecoveryAbandonHint');
        }
        if (!store.canRetryQuotedRecovery(view)) {
          return store.t('quoteRouteClosed');
        }
        return '${store.t('quoteRecoveryRetryHint')}\n$amount';
      }

      final agreed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => ListenableBuilder(
          listenable: store,
          builder: (_, _) => AlertDialog(
            scrollable: true,
            title: Text(
              store.t(retry ? 'quoteRecoveryRetry' : 'quoteRecoveryAbandon'),
            ),
            content: Text(explanation()),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(store.t('close')),
              ),
              FilledButton(
                key: const Key('recovery-confirm-action'),
                onPressed: allowed()
                    ? () => Navigator.of(dialogContext).pop(true)
                    : null,
                child: Text(store.t('confirm')),
              ),
            ],
          ),
        ),
      );
      if (!mounted || agreed != true || !allowed()) {
        return;
      }
    }
    setState(() {
      waiting = true;
      failed = false;
      result = null;
    });
    final value = await store.resolveQuotedRecovery(view, action);
    if (!mounted) return;
    setState(() {
      waiting = false;
      result = value;
      failed = value == null;
    });
  }

  Future<void> acknowledge() async {
    if (waiting || result == null || widget.store.busy) return;
    setState(() {
      waiting = true;
      failed = false;
    });
    final cleared = await widget.store.acknowledgeRecoveredBooking(widget.view);
    if (!mounted) return;
    setState(() {
      waiting = false;
      failed = !cleared;
    });
    if (cleared) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final t = store.t;
      final current = store.isCurrentQuotedRecovery(widget.view);
      final canRetry = store.canRetryQuotedRecovery(widget.view);
      final enabled = current && !waiting && !store.busy;
      final intent = widget.view.intent;
      final status = result?['status'];
      return AlertDialog(
        scrollable: true,
        title: Text(t('quoteRecoveryTitle')),
        content: !current
            ? Text(t('forbidden'))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${intent.terms.startDay} → ${intent.terms.endDay}'),
                  const SizedBox(height: 8),
                  Text(amount, key: const Key('recovery-original-total')),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      status == null && !canRetry
                          ? 'quoteRouteClosed'
                          : 'quoteRecoveryHint',
                    ),
                  ),
                  if (waiting) const LinearProgressIndicator(),
                  if (failed) Text(t('quoteRecoveryUnknown')),
                  if (status != null)
                    Text(
                      t(switch (status) {
                        'abandoned' => 'quoteRecoveryAbandoned',
                        'cancelled' => 'quoteCancelled',
                        _ => 'quoteRecoveryPending',
                      }),
                      key: const Key('recovery-result'),
                    )
                  else ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('recovery-check'),
                      onPressed: enabled
                          ? () => perform(QuotedRecoveryAction.check)
                          : null,
                      child: Text(t('quoteRecoveryCheck')),
                    ),
                    OutlinedButton(
                      key: const Key('recovery-retry'),
                      onPressed: enabled && canRetry
                          ? () => perform(QuotedRecoveryAction.retry)
                          : null,
                      child: Text(t('quoteRecoveryRetry')),
                    ),
                    OutlinedButton(
                      key: const Key('recovery-abandon'),
                      onPressed: enabled
                          ? () => perform(QuotedRecoveryAction.abandon)
                          : null,
                      child: Text(t('quoteRecoveryAbandon')),
                    ),
                  ],
                ],
              ),
        actions: [
          TextButton(
            onPressed: waiting ? null : () => Navigator.of(context).pop(),
            child: Text(t('close')),
          ),
          if (current && result != null)
            FilledButton(
              key: const Key('recovery-acknowledge'),
              onPressed: enabled ? acknowledge : null,
              child: Text(t('quoteResultSeen')),
            ),
        ],
      );
    },
  );
}
