import 'dart:async';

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
      return _HistoryPage(
        key: ValueKey(session),
        store: store,
        session: session,
      );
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

class _HistoryPageState extends State<_HistoryPage>
    with WidgetsBindingObserver {
  BookingJson? page;
  bool loading = false;
  bool failed = false;
  BookingHistoryCancellation? cancellation;
  String? selectedId;
  bool operationBusy = false;
  bool operationFailed = false;

  // Keep the cursor that produced this page, not the cursor for its successor.
  BookingJson? _cursor;
  Timer? _refreshTimer;
  bool _visible = false;
  bool _resumed = false;
  bool _refreshing = false;
  bool _refreshPending = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && current && !loading && page == null) unawaited(load());
    });
    _resumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context);
    if (_visible == visible) return;
    _visible = visible;
    _scheduleRefresh(immediate: visible);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_resumed == resumed) return;
    _resumed = resumed;
    _scheduleRefresh(immediate: resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    super.dispose();
  }

  bool get _canRefresh =>
      mounted &&
      _visible &&
      _resumed &&
      current &&
      page != null &&
      !loading &&
      cancellation == null &&
      !operationBusy;

  void _scheduleRefresh({bool immediate = false}) {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (!_canRefresh) {
      // Invalidate any read started before navigation, pause or selection.
      _revision++;
      _refreshPending = false;
      return;
    }
    _refreshPending = _refreshPending || immediate;
    if (_refreshing) return;
    if (_refreshPending) {
      unawaited(_refresh());
    } else {
      _refreshTimer = Timer(const Duration(seconds: 30), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (!_canRefresh || _refreshing) return;
    _refreshPending = false;
    _refreshing = true;
    final revision = _revision;
    try {
      final result = await widget.store.loadBookingHistory(
        widget.session,
        cursor: _cursor,
      );
      if (_canRefresh && revision == _revision) {
        setState(() {
          page = result;
          failed = false;
        });
      }
    } catch (_) {
      // Keep the last verified page visible while the service is unavailable.
      if (_canRefresh && revision == _revision) {
        setState(() {
          failed = true;
        });
      }
    } finally {
      _refreshing = false;
      if (mounted) _scheduleRefresh();
    }
  }

  void select(BookingJson row) {
    if (!current || loading || operationBusy || cancellation != null) return;
    final id = row['id'] as String;
    final lifetime = Object();
    selectionLifetime = lifetime;
    try {
      final controller = widget.store.historyCancellation(
        widget.session,
        row,
        isActive: () =>
            mounted && current && identical(selectionLifetime, lifetime),
      );
      setState(() {
        cancellation = controller;
        selectedId = id;
        operationFailed = false;
      });
      _scheduleRefresh();
    } catch (_) {
      selectionLifetime = null;
      setState(() {
        failed = true;
      });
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
    _scheduleRefresh(immediate: true);
  }

  Future<void> operate({required bool confirm}) async {
    final controller = cancellation;
    if (!current ||
        operationBusy ||
        controller == null ||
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
      setState(() {
        operationFailed = true;
      });
    } finally {
      if (mounted && current) {
        setState(() {
          operationBusy = false;
        });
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
    _scheduleRefresh();
    try {
      final result = await widget.store.loadBookingHistory(
        widget.session,
        cursor: cursor,
      );
      if (!mounted || !current) return;
      setState(() {
        _cursor = cursor;
        page = result;
      });
    } catch (_) {
      if (!mounted || !current) return;
      setState(() {
        failed = true;
      });
    } finally {
      if (mounted && current) {
        setState(() {
          loading = false;
        });
        _scheduleRefresh();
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
              children: [
                ListTile(
                  title: Text(
                    widget.store.cars
                            .where((car) => car['id'] == row['carId'])
                            .firstOrNull?['model'] ??
                        row['carId'],
                  ),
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
                    onPressed: operationBusy
                        ? null
                        : () => operate(confirm: false),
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
            onPressed: loading || cancellation != null
                ? null
                : () => load(cursor: next),
            child: Text(t('historyNext')),
          ),
      ],
    );
  }
}
