import 'quoted_booking.dart';

/// Read-only history for one authenticated session. Invalidate isCurrent
/// permanently on logout or account replacement. No history is persisted.
class BookingHistoryClient {
  BookingHistoryClient(this._send, {required bool Function() isCurrent})
    : _isCurrent = isCurrent;

  final BookingTransport _send;
  final bool Function() _isCurrent;

  static const _keys = {
    'id', 'routeId', 'platform', 'carId', 'startDay', 'endDay',
    'status', 'dailyRateMinor', 'totalMinor', 'currency', 'cancelledAt',
  };
  static bool _exact(BookingJson value, Set<String> keys) =>
      value.length == keys.length && value.keys.every(keys.contains);
  static bool _id(dynamic value) => value is String &&
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(value);
  static DateTime? _day(dynamic value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return null;
    }
    final day = DateTime.tryParse(value + 'T00:00:00Z');
    return day != null && day.toIso8601String().substring(0, 10) == value
        ? day : null;
  }
  static bool _cursor(dynamic value) => value is BookingJson &&
      _exact(value, {'id', 'startDay'}) && _id(value['id']) &&
      _day(value['startDay']) != null;
  static bool _amount(dynamic value) =>
      value is int && value >= 1 && value <= 3000000000;
  static bool _follows(BookingJson row, BookingJson last) {
    final date = (row['startDay'] as String).compareTo(last['startDay'] as String);
    return date < 0 || (date == 0 &&
        (row['id'] as String).compareTo(last['id'] as String) > 0);
  }
  Never _invalid() => throw StateError('invalid_history_response');
  void _requireCurrent() {
    if (!_isCurrent()) throw StateError('stale_booking_session');
  }

  Future<BookingJson> listReservations({BookingJson? cursor}) async {
    _requireCurrent();
    if (cursor != null && !_cursor(cursor)) {
      throw StateError('invalid_history_cursor');
    }
    final snapshot = cursor == null ? null : Map<String, dynamic>.unmodifiable(cursor);
    final page = await _send('listReservations', {'cursor': snapshot});
    _requireCurrent();
    final source = page['rows'];
    if (!_exact(page, {'rows', 'nextCursor'}) || source is! List ||
        source.length > 20) {
      _invalid();
    }
    final rows = <BookingJson>[];
    final seen = <String>{};
    BookingJson? last = snapshot;
    for (final row in source) {
      if (row is! BookingJson || !_exact(row, _keys) ||
          !_id(row['id']) || !_id(row['carId']) ||
          (row['routeId'] != null && !_id(row['routeId'])) ||
          !['web', 'android', 'ios'].contains(row['platform']) ||
          !['pending', 'cancelled'].contains(row['status']) ||
          row['currency'] != 'KGS' ||
          !_amount(row['dailyRateMinor']) || !_amount(row['totalMinor'])) {
        _invalid();
      }
      final cancelledAt = row['cancelledAt'];
      if (row['status'] == 'pending'
          ? cancelledAt != null : cancelledAt is! int || cancelledAt < 0) {
        _invalid();
      }
      final start = _day(row['startDay']);
      final end = _day(row['endDay']);
      if (start == null || end == null) _invalid();
      final days = end.difference(start).inDays;
      if (days < 1 || days > 30 ||
          (row['dailyRateMinor'] as int) * days != row['totalMinor'] ||
          !seen.add(row['id'] as String) ||
          (last != null && !_follows(row, last))) {
        _invalid();
      }
      final frozen = Map<String, dynamic>.unmodifiable(row);
      last = frozen;
      rows.add(frozen);
    }
    final next = page['nextCursor'];
    if (next != null && (!_cursor(next) || rows.length != 20 ||
        last == null || next['id'] != last['id'] ||
        next['startDay'] != last['startDay'])) {
      _invalid();
    }
    return Map<String, dynamic>.unmodifiable({
      'rows': List<BookingJson>.unmodifiable(rows),
      'nextCursor': next == null ? null : Map<String, dynamic>.unmodifiable(next as BookingJson),
    });
  }
}
