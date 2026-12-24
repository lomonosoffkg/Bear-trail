import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/store.dart';
import 'profile.dart';
import 'quoted_booking_dialog.dart';
import 'style.dart';

class FleetView extends StatefulWidget {
  const FleetView({super.key, required this.store, required this.onBooked});
  final TrailStore store;
  final VoidCallback onBooked;

  @override
  State<FleetView> createState() => _FleetViewState();
}

class _FleetViewState extends State<FleetView> {
  final _fleet = GlobalKey();
  int filter = 0;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final t = store.t;
    final market = store.settings['market'] == true;
    final cars = store.cars
        .where(
          (car) =>
              car['active'] == true &&
              (car['owner'] == null || market) &&
              (!market ||
                  filter == 0 ||
                  (filter == 1) == (car['owner'] == null)),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 365),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CarPhoto('hero', alignment: Alignment(0.35, 0)),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, .38, .72, 1],
                        colors: [
                          Color(0x70151A16),
                          Color(0x08151A16),
                          Color(0xC2151A16),
                          Color(0xFA151A16),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: ink.withValues(alpha: .85),
                          border: Border.all(color: sand.withValues(alpha: .6)),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 7,
                          ),
                          child: Text(
                            t('tag'),
                            style: const TextStyle(
                              color: sand,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 145),
                      Text(
                        t('headline'),
                        style: const TextStyle(
                          fontFamily: 'Oswald',
                          fontSize: 50,
                          fontWeight: FontWeight.w700,
                          height: 1.04,
                          letterSpacing: -.7,
                        ),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        t('hero'),
                        style: const TextStyle(
                          color: cream,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        icon: const Icon(Icons.arrow_downward, size: 17),
                        onPressed: () => Scrollable.ensureVisible(
                          _fleet.currentContext!,
                          duration: const Duration(milliseconds: 380),
                        ),
                        label: Text(t('explore')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          key: _fleet,
          children: [
            Expanded(child: SectionTitle(t('fleet'))),
            Text(
              cars.length.toString().padLeft(2, '0'),
              style: const TextStyle(
                color: sand,
                fontFamily: 'Oswald',
                fontSize: 22,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (market)
          Wrap(
            spacing: 7,
            children: [
              for (final (index, title) in [
                'all',
                'ownFleet',
                'partners',
              ].indexed)
                ChoiceChip(
                  label: Text(t(title)),
                  selected: filter == index,
                  onSelected: (_) => setState(() => filter = index),
                ),
            ],
          ),
        if (cars.isEmpty)
          if (!store.demo && store.user != null)
            _BookingClosed(store)
          else
            Padding(padding: const EdgeInsets.all(20), child: Text(t('noCars'))),
        for (final car in cars)
          Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: _FleetCard(
              store: store,
              car: car,
              onTap: () async {
                final booked = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => VehicleView(store: store, id: car['id']),
                  ),
                );
                if (booked == true && mounted) widget.onBooked();
              },
            ),
          ),
      ],
    );
  }
}

class _BookingClosed extends StatelessWidget {
  const _BookingClosed(this.store);
  final TrailStore store;
  static const contact = 'https://wa.me/message/FWLP27IPSRIPC1';

  @override
  Widget build(BuildContext context) {
    final t = store.t;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(t('onlineClosed')),
            const SizedBox(height: 10),
            const SelectableText(contact, style: TextStyle(color: sand)),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                try {
                  await Clipboard.setData(const ClipboardData(text: contact));
                  if (context.mounted) notice(context, t('copiedContact'));
                } catch (_) {
                  if (context.mounted) notice(context, t('copyFailed'));
                }
              },
              child: Text(t('copyContact')),
            ),
          ],
        ),
      ),
    );
  }
}

class _FleetCard extends StatelessWidget {
  const _FleetCard({
    required this.store,
    required this.car,
    required this.onTap,
  });
  final TrailStore store;
  final Json car;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    color: panel,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(17),
      side: const BorderSide(color: edge),
    ),
    margin: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2.05,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CarPhoto(car['image']),
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: .9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      car['edition'],
                      style: const TextStyle(
                        color: sand,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 13),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        car['model'],
                        style: const TextStyle(
                          fontFamily: 'Oswald',
                          fontWeight: FontWeight.w600,
                          fontSize: 23,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '4×4  ·  ${car['seats']} ${store.t('seats')}',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (car['rate'] != null)
                  Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      store.money(car['rate']),
                      style: const TextStyle(
                        color: sand,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '/ ${store.t('day')}',
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(width: 5),
                const Icon(Icons.chevron_right, color: sand, size: 19),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class VehicleView extends StatefulWidget {
  const VehicleView({
    super.key,
    required this.store,
    required this.id,
    this.routeId,
  });
  final TrailStore store;
  final String id;
  final String? routeId;
  @override
  State<VehicleView> createState() => _VehicleViewState();
}

class _VehicleViewState extends State<VehicleView> {
  Future<Json>? _legacyAvailability;
  DateTimeRange? dates;
  String? mode;
  final selectedExtras = <String>{};

  // A signed-in quoted client loads inventory through getRentalCalendar.
  // Starting a second, legacy request here can fail before the next frame
  // subscribes to it, especially on the refresh after acknowledgement.
  Future<Json>? _availabilityFor(bool sharedCalendar) {
    if (sharedCalendar) {
      _legacyAvailability = null;
      return null;
    }
    return _legacyAvailability ??= widget.store.availability(widget.id);
  }

  void reload() {
    setState(() {
      _legacyAvailability = null;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final s = widget.store;
      final t = s.t;
      final routeId = widget.routeId;
      if (routeId != null && !s.canOpenRoute(routeId)) {
        return Scaffold(
          appBar: AppBar(title: Text(t('fleet'))),
          body: Center(child: Text(t('notFound'))),
        );
      }
      final car = s.cars.where((c) => c['id'] == widget.id).firstOrNull;
      final modes = [
        'self',
        'driver',
      ].where((key) => s.settings[key] == true).toList();
      final option = modes.contains(mode) ? mode : modes.firstOrNull;
      final range = dates;
      final sharedCalendar = s.quotedRecoveryAvailable;
      final extras = (s.state?['extras'] as Map? ?? {}).entries
          .where((entry) => entry.value['active'] == true && TrailEngine.extraForCar(entry.value, widget.id)).toList();
      final selected = extras.where((entry) => selectedExtras.contains(entry.key)).toList();
      final extraTotal = selected.fold<int>(0, (sum, entry) => sum +
          TrailEngine.extraCost(entry.key as String, entry.value['rate'] as int, range?.duration.inDays ?? 0, TrailEngine.extraOnce(entry.key as String, entry.value)));
      final total = range == null || car == null || car['rate'] == null
          ? 0
          : extraTotal + range.duration.inDays *
                (car['rate'] +
                    (option == 'driver' ? s.settings['driverRate'] : 0));
      return Scaffold(
        appBar: AppBar(title: Text(car?['model'] ?? t('fleet'))),
        body: car == null
            ? !s.demo && s.user != null && s.cars.isEmpty
                ? ListView(padding: const EdgeInsets.all(16), children: [_BookingClosed(s)])
                : Center(child: Text(t('notFound')))
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 30),
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: AspectRatio(
                      aspectRatio: 1.55,
                      child: CarPhoto(car['image']),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    car['edition'],
                    style: const TextStyle(
                      color: sand,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),
                  SectionTitle(car['model']),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    children: [
                      for (final spec in [
                        '4×4',
                        car['engine'],
                        t('automatic'),
                        '${car['seats']} ${t('seats')}',
                      ])
                        Chip(label: Text(spec)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (car['rate'] == null) ...[
                    Text(t('signInForRates')),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: s.busy ? null : () => showAuth(context, s),
                      child: Text(t('login')),
                    ),
                  ] else ...[
                  Text(
                    '${s.money(car['rate'])} / ${t('day')}',
                    style: const TextStyle(
                      color: sand,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SectionTitle(t('av')),
                  const SizedBox(height: 10),
                  FutureBuilder<Json>(
                    future: _availabilityFor(sharedCalendar),
                    builder: (context, snapshot) {
                      if (!sharedCalendar &&
                          snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      if (!sharedCalendar && snapshot.hasError) {
                        final error = snapshot.error;
                        return OutlinedButton(
                          onPressed: reload,
                          child: Text(
                            '${t(error is TrailError ? error.code : 'networkError')} · ${t('retry')}',
                          ),
                        );
                      }
                      final ranges = sharedCalendar
                          ? <Json>[]
                          : (snapshot.data!['ranges'] as List).cast<Json>();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.calendar_month),
                            onPressed: s.busy ? null : () async {
                              Object? calendarSession;
                              if (sharedCalendar) {
                                try {
                                  calendarSession = s.beginQuotedCalendar(
                                    routeId: routeId,
                                  );
                                } catch (_) {
                                  notice(context, t('networkError'));
                                  return;
                                }
                                if (calendarSession == null) {
                                  notice(context, t('forbidden'));
                                  return;
                                }
                              }
                              final chosen = await showDialog<DateTimeRange>(
                                context: context,
                                builder: (_) => _Calendar(
                                  store: s, ranges: ranges,
                                  carId: widget.id, routeId: routeId,
                                  sharedCalendar: sharedCalendar,
                                  calendarSession: calendarSession,
                                ),
                              );
                              if (chosen == null || !mounted || !context.mounted) {
                                return;
                              }
                              // The server rechecks selected dates before quoting.
                              if (sharedCalendar || s.quotedRecoveryAvailable) {
                                setState(() => dates = null);
                                if (sharedCalendar &&
                                    !s.isCurrentQuotedCalendar(
                                      calendarSession, routeId: routeId,
                                    )) {
                                  notice(context, t('forbidden'));
                                  return;
                                }
                                final available = await s.checkQuotedAvailability(
                                  carId: widget.id,
                                  startDay: TrailEngine.dateKey(chosen.start),
                                  endDay: TrailEngine.dateKey(chosen.end),
                                  routeId: routeId,
                                );
                                if (!context.mounted) return;
                                if (sharedCalendar &&
                                    !s.isCurrentQuotedCalendar(
                                      calendarSession, routeId: routeId,
                                    )) {
                                  notice(context, t('forbidden'));
                                  return;
                                }
                                if (!available) {
                                  notice(context, t(s.error ?? 'networkError'));
                                  return;
                                }
                              }
                              setState(() => dates = chosen);
                            },
                            label: Text(
                              range == null
                                  ? t('dates')
                                  : '${TrailEngine.dateKey(range.start)}  →  ${TrailEngine.dateKey(range.end)}',
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            t('datesHint'),
                            style: const TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                  if (modes.isEmpty) Text(t('limitedModes')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final key in modes)
                        ChoiceChip(
                          label: Text(
                            key == 'driver'
                                ? '${t(key)} +${s.money(s.settings['driverRate'])}'
                                : t(key),
                          ),
                          selected: option == key,
                          onSelected: (_) => setState(() => mode = key),
                        ),
                    ],
                  ),
                  if (extras.isNotEmpty) ...[
                    const SizedBox(height: 15),
                    SectionTitle(t('extras')),
                    for (final entry in extras)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(entry.value['names']?[s.language] ?? t(entry.key as String)),
                        subtitle: Text('${s.money(entry.value['rate'])} / ${t(TrailEngine.extraOnce(entry.key as String, entry.value) ? 'once' : 'day')}\n${entry.value['descriptions']?[s.language] ?? ''}'),
                        value: selectedExtras.contains(entry.key),
                        onChanged: s.busy ? null : (value) => setState(() {
                          if (value == true) {
                            selectedExtras.add(entry.key as String);
                          } else {
                            selectedExtras.remove(entry.key);
                          }
                        }),
                      ),
                    if (range != null) Text('${t('extras')}: ${s.money(extraTotal)}'),
                  ],
                  const SizedBox(height: 15),
                  if (range != null && option != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        '${t(s.demo ? 'total' : 'quoteEstimate')}  ${s.money(total)}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  if (!s.demo && !s.quotedBookingAvailable)
                    Text(t('quoteUnavailable')),
                  if (s.quotedBookingAvailable &&
                      (option != 'self' || selected.isNotEmpty))
                    Text(t('quoteSelfOnly')),
                  FilledButton(
                    onPressed: range == null || option == null || s.busy ||
                        (!s.demo && (!s.quotedBookingAvailable ||
                          option != 'self' || selected.isNotEmpty))
                        ? null
                        : () async {
                            if (routeId != null && !s.canOpenRoute(routeId)) {
                              return;
                            }
                            if (s.user == null) {
                              if (await showAuth(context, s) != true ||
                                  !context.mounted) {
                                return;
                              }
                            }
                            if (!s.demo) {
                              final result = await s.requestQuotedRental(
                                carId: widget.id,
                                startDay: TrailEngine.dateKey(range.start),
                                endDay: TrailEngine.dateKey(range.end),
                                routeId: routeId,
                                mode: option,
                                extras: selected.map((entry) => entry.key as String).toList(),
                                confirm: (quote) async {
                                  if (!context.mounted) return false;
                                  return showQuotedBookingConfirmation(
                                    context, quote: quote, translate: t,
                                  );
                                },
                              );
                              if (!context.mounted) return;
                              if (result == null) {
                                if (s.error != null) {
                                  notice(context, t(s.error!));
                                }
                                if (s.error == 'datesTaken' || s.error == 'bookingConflict') {
                                  setState(() {
                                    dates = null;
                                    _legacyAvailability = null;
                                  });
                                }
                                return;
                              }
                              final seen = await showDialog<bool>(
                                context: context,
                                barrierDismissible: false,
                                builder: (dialogContext) => AlertDialog(
                                  title: Text(t(result['status'] == 'cancelled'
                                      ? 'quoteCancelled' : 'booked')),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.of(dialogContext).pop(true),
                                      child: Text(t('quoteResultSeen')),
                                    ),
                                  ],
                                ),
                              );
                              if (seen == true) {
                                final cleared = await s.acknowledgeQuotedBooking();
                                if (!context.mounted) return;
                                if (!cleared) {
                                  notice(context, t(s.error ?? 'error'));
                                }
                              }
                              if (context.mounted) Navigator.of(context).pop(true);
                              return;
                            }
                            final ok = await s.mutate('book', {
                              'car': widget.id,
                              'mode': option,
                              'extras': selected.map((entry) => entry.key).toList(),
                              'start': TrailEngine.dateKey(range.start),
                              'end': TrailEngine.dateKey(range.end),
                            }, routeId: routeId);
                            if (!context.mounted) return;
                            if (ok) {
                              notice(context, t('booked'));
                              Navigator.of(context).pop(true);
                            } else {
                              notice(context, t(s.error ?? 'error'));
                              reload();
                            }
                          },
                    child: Text(s.busy ? '…' : t('book')),
                  ),
                  ],
                ],
              ),
      );
    },
  );
}

class _Calendar extends StatefulWidget {
  const _Calendar({
    required this.store, required this.ranges, required this.carId,
    required this.routeId, required this.sharedCalendar,
    required this.calendarSession,
  });
  final TrailStore store;
  final List<Json> ranges;
  final String carId;
  final String? routeId;
  final bool sharedCalendar;
  final Object? calendarSession;
  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> with WidgetsBindingObserver {
  final today = TrailEngine.parseDay(
    TrailEngine.dateKey(DateTime.now().toUtc().add(const Duration(hours: 6))),
  );
  late DateTime month = DateTime.utc(today.year, today.month);
  DateTime? start;
  DateTime? end;
  final _calendarDays = <String, bool>{};
  int _calendarRequest = 0;
  bool _loading = false;
  bool _failed = false;

  bool get _current => !widget.sharedCalendar ||
      widget.store.isCurrentQuotedCalendar(
        widget.calendarSession, routeId: widget.routeId,
      );
  bool get _ready => _current && (!widget.sharedCalendar || _active) &&
      !_loading && !_failed;

  Timer? _refreshTimer;
  bool _visible = false;
  bool _resumed = false;
  bool _active = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    if (!widget.sharedCalendar) return;
    _loading = true;
    _resumed = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_syncActivity);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.sharedCalendar) return;
    _visible = TickerMode.of(context) && ModalRoute.isCurrentOf(context) == true;
    _syncActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncActivity();
  }

  void _syncActivity() {
    final active = _visible && _resumed && _current;
    if (active == _active) return;
    _active = active;
    if (_active) {
      _showMonth(month);
    } else {
      _refreshTimer?.cancel();
      _calendarRequest++;
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    if (widget.sharedCalendar) {
      WidgetsBinding.instance.removeObserver(this);
      widget.store.removeListener(_syncActivity);
    }
    super.dispose();
  }

  void _showMonth(DateTime value, {bool background = false}) {
    _refreshTimer?.cancel();
    final request = ++_calendarRequest;
    setState(() {
      month = value;
      _loading = widget.sharedCalendar && (!background || _failed);
      _failed = false;
    });
    if (_active && !_reading) unawaited(_readMonth(value, request));
  }

  bool _accept(int request) =>
      mounted && _active && _current && request == _calendarRequest;

  Future<void> _readMonth(DateTime value, int request) async {
    _reading = true;
    try {
      // A range spans at most 30 nights. Recheck its occupied months too,
      // including dates that are no longer on the visible page.
      final months = <DateTime>{value};
      if (start != null) {
        final until = end ?? start!.add(const Duration(days: 1));
        for (var first = DateTime.utc(start!.year, start!.month);
            first.isBefore(until);
            first = DateTime.utc(first.year, first.month + 1)) {
          months.add(first);
        }
      }
      final days = <String, bool>{};
      for (final first in months) {
        final next = DateTime.utc(first.year, first.month + 1);
        days.addAll(await widget.store.loadQuotedCalendar(
          widget.calendarSession,
          carId: widget.carId,
          startDay: TrailEngine.dateKey(first),
          endDay: TrailEngine.dateKey(next),
          routeId: widget.routeId,
        ));
        if (!_accept(request)) return;
      }
      setState(() {
        _calendarDays.addAll(days);
        _loading = false;
        if (start != null &&
            (end == null ? blocked(start!) : intersects(start!, end!))) {
          start = null;
          end = null;
        }
      });
    } catch (_) {
      if (!_accept(request)) return;
      setState(() {
        _calendarDays.clear();
        _loading = false;
        _failed = true;
        start = null;
        end = null;
      });
    } finally {
      _reading = false;
      if (mounted && _active && _current) {
        if (request != _calendarRequest) {
          // A resume during an outstanding read queues one new snapshot.
          unawaited(_readMonth(month, _calendarRequest));
        } else {
          _refreshTimer = Timer(const Duration(seconds: 30), () {
            if (_accept(request)) _showMonth(month, background: true);
          });
        }
      }
    }
  }

  bool blocked(DateTime day) =>
      intersects(day, day.add(const Duration(days: 1)));

  bool intersects(DateTime first, DateTime last) {
    if (widget.sharedCalendar) {
      if (!_ready) return true;
      for (var day = first; day.isBefore(last);
          day = day.add(const Duration(days: 1))) {
        if (_calendarDays[TrailEngine.dateKey(day)] != true) return true;
      }
      return false;
    }
    return widget.ranges.any(
      (r) => TrailEngine.overlaps(
        r, TrailEngine.dateKey(first), TrailEngine.dateKey(last),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => _buildCalendar(context),
  );

  Widget _buildCalendar(BuildContext context) {
    final t = widget.store.t;
    final lang = widget.store.language;
    final names = switch (lang) {
      'ky' => ['Дү', 'Ше', 'Ша', 'Бе', 'Жу', 'Иш', 'Же'],
      'en' => ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'],
      _ => ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'],
    };
    final monthLabel = lang == 'ky'
        ? '${['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'][month.month - 1]} ${month.year}'
        : MaterialLocalizations.of(context).formatMonthYear(month);
    final first = month.weekday - 1;
    final count = DateTime.utc(month.year, month.month + 1, 0).day;
    return AlertDialog(
      title: Text(t('dates')),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t(start == null || end != null ? 'start' : 'end'),
                style: const TextStyle(color: sand),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: lang == 'ky'
                        ? 'Мурунку ай'
                        : MaterialLocalizations.of(
                            context,
                          ).previousMonthTooltip,
                    onPressed:
                        !_current || _loading || _reading ||
                            (month.year == today.year && month.month == today.month)
                        ? null
                        : () => _showMonth(DateTime.utc(month.year, month.month - 1)),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Flexible(
                    child: Text(monthLabel, textAlign: TextAlign.center),
                  ),
                  IconButton(
                    tooltip: lang == 'ky'
                        ? 'Кийинки ай'
                        : MaterialLocalizations.of(context).nextMonthTooltip,
                    onPressed:
                        !_current || _loading || _reading ||
                            DateTime.utc(month.year, month.month + 1)
                                .difference(today).inDays > 395
                        ? null
                        : () => _showMonth(DateTime.utc(month.year, month.month + 1)),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              Row(
                children: [
                  for (final name in names)
                    Expanded(
                      child: Center(
                        child: Text(
                          name,
                          style: const TextStyle(color: muted, fontSize: 11),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              if (!_current)
                Text(t('forbidden'))
              else if (_loading)
                const LinearProgressIndicator()
              else if (_failed)
                OutlinedButton(
                  onPressed: () => _showMonth(month),
                  child: Text("${t('networkError')} · ${t('retry')}"),
                )
              else
                for (var row = 0; row * 7 < first + count; row++)
                  Row(
                  children: [
                    for (var column = 0; column < 7; column++)
                      Expanded(
                        child: _day(row * 7 + column - first + 1, count),
                      ),
                  ],
                ),
              const SizedBox(height: 8),
              Text(
                t('taken'),
                style: const TextStyle(
                  color: muted,
                  fontSize: 12,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('close')),
        ),
        FilledButton(
          onPressed: !_ready || _reading || start == null || end == null ||
                  intersects(start!, end!)
              ? null
              : () => Navigator.pop(
                  context,
                  DateTimeRange(start: start!, end: end!),
                ),
          child: Text(t('confirm')),
        ),
      ],
    );
  }

  Widget _day(int number, int count) {
    if (number < 1 || number > count) return const SizedBox(height: 42);
    final date = DateTime.utc(month.year, month.month, number);
    final origin = start;
    final closing = origin != null && end == null && date.isAfter(origin);
    final occupied = blocked(date);
    final allowed = closing
        ? date.difference(origin).inDays <= 30 && !intersects(origin, date)
        : !occupied &&
              date.difference(today).inDays >= 0 &&
              date.difference(today).inDays <= 365;
    final marked = date == origin || date == end;
    final inside =
        origin != null &&
        end != null &&
        date.isAfter(origin) &&
        date.isBefore(end!);
    return Padding(
      padding: const EdgeInsets.all(1),
      child: Semantics(
        label:
            '${TrailEngine.dateKey(date)}${occupied ? ' · ${widget.store.t('taken')}' : ''}',
        selected: marked,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: !allowed || _reading
              ? null
              : () => setState(() {
                  if (closing) {
                    end = date;
                  } else {
                    start = date;
                    end = null;
                  }
                }),
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: marked
                  ? sand
                  : inside
                  ? sand.withValues(alpha: .25)
                  : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$number',
              style: TextStyle(
                color: marked
                    ? ink
                    : allowed
                    ? cream
                    : muted.withValues(alpha: .55),
                decoration: occupied ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
