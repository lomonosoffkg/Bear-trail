import 'package:flutter/material.dart';

import '../core/quoted_booking.dart';
import '../core/store.dart';
import 'style.dart';

/// One read-only page in memory; a new login always creates a new widget.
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
  bool get current =>
      identical(widget.store.bookingHistorySession, widget.session);

  Future<void> load({BookingJson? cursor}) async {
    if (loading || !current) return;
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
          onPressed: loading ? null : () => load(),
          child: Text(t(page == null ? 'historyLoad' : 'historyReload')),
        ),
        if (loading) const LinearProgressIndicator(),
        if (failed) Text(t('networkError')),
        if (rows != null && rows.isEmpty) Text(t('empty')),
        for (final row in rows ?? const <BookingJson>[])
          Card(
            child: ListTile(
              title: Text(row['carId'] as String),
              subtitle: Text(
                "${row['startDay']} → ${row['endDay']}\n"
                "${(row['totalMinor'] as int) ~/ 100}."
                "${((row['totalMinor'] as int) % 100).toString().padLeft(2, '0')} KGS"
                " · ${t(row['status'] as String)}",
              ),
              isThreeLine: true,
            ),
          ),
        if (next != null)
          OutlinedButton(
            key: const Key('history-next'),
            onPressed: loading ? null : () => load(cursor: next),
            child: Text(t('historyNext')),
          ),
      ],
    );
  }
}
