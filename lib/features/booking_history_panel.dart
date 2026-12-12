import 'package:flutter/material.dart';

import '../core/booking_history.dart';
import '../core/quoted_booking.dart';
import '../core/store.dart';
import 'style.dart';

/// One history page in memory; a new login always creates a new widget.
class BookingHistoryPanel extends StatelessWidget {
  const BookingHistoryPanel({super.key, required this.store});
  final TrailStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final session = store.bookingHistorySession;
      if (session == null) return const SizedBox.shrink();
      return _HistoryPage(key: ValueKey(session), store: store, session: session);
    },
  );
}

class _HistoryPage extends StatefulWidget {
  const _HistoryPage({super.key, required this.store, required this.session});
  final TrailStore store;
  final Object session;
  @override
  State<_HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryPage> {
  BookingJson? page;
  bool loading = false;
  bool failed = false;
  BookingHistoryCancellation? cancellation;
  String? selectedId;
  bool operationBusy = false;
  bool operationFailed = false;

  void select(BookingJson row) {
    if (!current || loading || operationBusy || cancellation != null) return;
    final id = row['id'] as String;
    final lifetime = Object();
    selectionLifetime = lifetime;
    try {
      final controller = widget.store.historyCancellation(
        widget.session, row,
        isActive: () => mounted && current && identical(selectionLifetime, lifetime),
      );
      setState(() {
        cancellation = controller;
        selectedId = id;
        operationFailed = false;
      });
    } catch (_) {
      selectionLifetime = null;
      setState(() { failed = true; });
    }
  }

  Object? selectionLifetime;

  void closeSelection() {
    if (operationBusy) return;
    setState(() {
      selectionLifetime = null;
      cancellation = null;
      selectedId = null;
      operationFailed = false;
    });
  }

  Future<void> operate({required bool confirm}) async {
    final controller = cancellation;
    if (!current || operationBusy || controller == null ||
        (confirm && !controller.canCancel)) {
      return;
    }
    setState(() {
      operationBusy = true;
      operationFailed = false;
    });
    try {
      final row = confirm
          ? await controller.cancelConfirmed()
          : await controller.inspect();
      if (!mounted || !current || !identical(cancellation, controller)) return;
      setState(() {
        final oldPage = page!;
        final oldRows = oldPage['rows'] as List<BookingJson>;
        page = {
          ...oldPage,
          'rows': <BookingJson>[
            for (final old in oldRows)
              if (old['id'] == row['id']) row else old,
          ],
        };
      });
    } catch (_) {
      if (!mounted || !current) return;
      setState(() { operationFailed = true; });
    } finally {
      if (mounted && current) {
        setState(() { operationBusy = false; });
      }
    }
  }
  bool get current =>
      identical(widget.store.bookingHistorySession, widget.session);

  Future<void> load({BookingJson? cursor}) async {
    if (loading || !current || cancellation != null) return;
    setState(() {
      loading = true;
      failed = false;
      page = null;
    });
    try {
      final result = await widget.store.loadBookingHistory(
        widget.session, cursor: cursor,
      );
      if (!mounted || !current) return;
      setState(() { page = result; });
    } catch (_) {
      if (!mounted || !current) return;
      setState(() { failed = true; });
    } finally {
      if (mounted && current) {
        setState(() {
          loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!current) return const SizedBox.shrink();
    final t = widget.store.t;
    final rows = page?['rows'] as List<BookingJson>?;
    final next = page?['nextCursor'] as BookingJson?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        SectionTitle(t('historyTitle')),
        OutlinedButton(
          key: const Key('history-load'),
          onPressed: loading || cancellation != null ? null : () => load(),
          child: Text(t(page == null ? 'historyLoad' : 'historyReload')),
        ),
        if (loading) const LinearProgressIndicator(),
        if (failed) Text(t('networkError')),
        if (rows != null && rows.isEmpty) Text(t('empty')),
        for (final row in rows ?? const <BookingJson>[])
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [ListTile(
              title: Text(row['carId'] as String),
              subtitle: Text(
                "${row['startDay']} → ${row['endDay']}\n"
                "${(row['totalMinor'] as int) ~/ 100}."
                "${((row['totalMinor'] as int) % 100).toString().padLeft(2, '0')} KGS"
                " · ${t(row['status'] as String)}",
              ),
              isThreeLine: true,
            ),
            if (selectedId == row['id']) ...[
              if (operationBusy) const LinearProgressIndicator(),
              if (operationFailed) Text(t('historyCheckAgain')),
              OutlinedButton(
                key: const Key('history-inspect'),
                onPressed: operationBusy ? null : () => operate(confirm: false),
                child: Text(t('historyInspect')),
              ),
              if (cancellation?.canCancel == true && !operationBusy) ...[
                Text(t('cancelPrompt')),
                OutlinedButton(
                  key: const Key('history-confirm-cancel'),
                  onPressed: () => operate(confirm: true),
                  child: Text(t('historyConfirmCancel')),
                ),
              ],
              TextButton(
                key: const Key('history-close-selection'),
                onPressed: operationBusy ? null : closeSelection,
                child: Text(t('close')),
              ),
            ] else if (row['status'] == 'pending' && cancellation == null)
              TextButton(
                key: ValueKey('history-select-${row['id']}'),
                onPressed: () => select(row),
                child: Text(t('historyManage')),
              ),
              ],
            ),
          ),
        if (next != null)
          OutlinedButton(
            key: const Key('history-next'),
            onPressed: loading || cancellation != null ? null : () => load(cursor: next),
            child: Text(t('historyNext')),
          ),
      ],
    );
  }
}
