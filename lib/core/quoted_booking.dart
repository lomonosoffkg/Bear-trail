// Isolated client contract for the new quoted booking RPC. Not wired to
// ApiGateway or DemoGateway: the authenticated HTTP service is not deployed.
// The caller must keep the same request ID across timeouts and scope it to
// its authenticated account; no implicit retry or legacy booking fallback.
typedef BookingJson = Map<String, dynamic>;
typedef BookingTransport = Future<BookingJson> Function(
  String action,
  BookingJson input,
);

class RentalTerms {
  RentalTerms({
    required this.id,
    required this.carId,
    required this.startDay,
    required this.endDay,
    this.routeId,
  }) {
    final pattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');
    if (!pattern.hasMatch(id) ||
        !pattern.hasMatch(carId) ||
        (routeId != null && !pattern.hasMatch(routeId!))) {
      throw ArgumentError('invalid_intent');
    }
    final days = _day(endDay).difference(_day(startDay)).inDays;
    if (days < 1 || days > 30) throw ArgumentError('invalid_intent');
  }

  final String id, carId, startDay, endDay;
  final String? routeId;

  static DateTime _day(String text) {
    final value = DateTime.tryParse('${text}T00:00:00Z');
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) ||
        value == null ||
        value.toIso8601String().substring(0, 10) != text) {
      throw ArgumentError('invalid_intent');
    }
    return value;
  }

  int get days => _day(endDay).difference(_day(startDay)).inDays;

  BookingJson toInput() => {
    'id': id,
    'carId': carId,
    'startDay': startDay,
    'endDay': endDay,
    if (routeId != null) 'routeId': routeId,
  };
}

class RentalQuote {
  const RentalQuote._(this.terms, this.totalMinor, this.expiresAt);
  final RentalTerms terms;
  final int totalMinor;
  final int expiresAt;
  String get currency => 'KGS';
}

class QuotedBookingClient {
  QuotedBookingClient(this._transport, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final BookingTransport _transport;
  bool Function()? _sessionIsCurrent;

  /// Bind a fresh client once, before exposing it to a booking journal.
  void bindSession(bool Function() isCurrent) {
    if (_sessionIsCurrent != null) throw StateError('booking_client_reused');
    _sessionIsCurrent = isCurrent;
  }

  void _checkSession() {
    if (_sessionIsCurrent?.call() == false) {
      throw StateError('stale_booking_session');
    }
  }

  Future<BookingJson> _send(String action, BookingJson input) async {
    _checkSession();
    final response = await _transport(action, input);
    _checkSession();
    return response;
  }

  final DateTime Function() _clock;
  int get _now => _clock().millisecondsSinceEpoch ~/ 1000;

  /// Read current vehicle inventory only. This never holds dates, checks
  /// route permissions, or authorizes a write. An error means unknown.
  Future<bool> getRentalAvailability(RentalTerms terms) async {
    final result = await _send('getRentalAvailability', {
      'carId': terms.carId,
      'startDay': terms.startDay,
      'endDay': terms.endDay,
    });
    final available = result['available'];
    if (result.length != 1 || available is! bool) {
      throw StateError('invalid_availability_response');
    }
    return available;
  }

  /// Read a complete, ordered snapshot of 1–31 UTC calendar days.
  /// No partial or malformed response can establish availability.
  /// This is advisory inventory, not a reservation or price guarantee.
  Future<Map<String, bool>> getRentalCalendar({
    required String carId,
    required String startDay,
    required String endDay,
  }) async {
    final start = RentalTerms._day(startDay);
    final end = RentalTerms._day(endDay);
    final count = end.difference(start).inDays;
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}
    final result = await _send(
      terms.routeId == null ? 'quoteRental' : 'quoteRouteRental',
      terms.toInput(),
    );
    final total = result['totalMinor'];
    final daily = result['dailyRateMinor'];
    final expiry = result['expiresAt'];
    final revision = result['policyRevision'];
    if (result['id'] != terms.id ||
        result['currency'] != 'KGS' ||
        total is! int ||
        total < 1 ||
        total > 3000000000 ||
        daily is! int ||
        daily < 1 ||
        daily * terms.days != total ||
        expiry is! int ||
        expiry <= _now ||
        revision is! int ||
        revision < 0) {
      throw StateError('invalid_quote');
    }
    return RentalQuote._(terms, total, expiry);
  }

  // Local preflight only; the server still makes the authoritative decision.
  void validateAcceptance(
    RentalQuote quote, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) {
    _checkSession();
    if (acceptedTotalMinor != quote.totalMinor ||
        acceptedCurrency != quote.currency ||
        quote.expiresAt <= _now) {
      throw StateError('quote_required');
    }
  }

  // Invoke only after the user explicitly accepts the displayed KGS amount.
  // A successful write is not proof of an active reservation: a replay may
  // return cancelled. Always reconcile; propagate ambiguous failures to caller.
  Future<BookingJson> reserve(
    RentalQuote quote, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    validateAcceptance(
      quote,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    return _writeAccepted(
      quote.terms,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
  }

  /// Explicit replay of a previously accepted, durably journaled request.
  /// Only the server can decide whether an expired quote was already booked.
  /// Do not call on a fresh intent or generate a replacement ID.
  Future<BookingJson> retryAccepted(
    RentalTerms terms, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    if (acceptedTotalMinor < 1 ||
        acceptedTotalMinor > 3000000000 ||
        acceptedCurrency != 'KGS') {
      throw StateError('quote_required');
    }
    return _writeAccepted(
      terms,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
  }

  Future<BookingJson> _writeAccepted(
    RentalTerms terms, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    final result = await _send(
      terms.routeId == null ? 'reserveRental' : 'reserveRouteRental',
      {
        ...terms.toInput(),
        'acceptedTotalMinor': acceptedTotalMinor,
        'acceptedCurrency': acceptedCurrency,
      },
    );
    if (result['accepted'] != true) throw StateError('invalid_reservation');
    return reconcile(terms, expectedTotalMinor: acceptedTotalMinor);
  }

  /// Explicitly retire an unresolved quote without cancelling a reservation.
  /// Only a validated server result proves retirement; a committed booking
  /// must be reconciled against the original terms and price.
  Future<BookingJson> abandon(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    if (expectedTotalMinor < 1 || expectedTotalMinor > 3000000000) {
      throw StateError('invalid_reservation');
    }
    final result = await _send('abandonReservation', {'id': terms.id});
    if (result.length != 2 || result['id'] != terms.id) {
      throw StateError('invalid_abandonment');
    }
    if (result['status'] == 'abandoned') {
      return Map<String, dynamic>.unmodifiable(result);
    }
    if (result['status'] == 'reservation_exists') {
      return reconcile(terms, expectedTotalMinor: expectedTotalMinor);
    }
    throw StateError('invalid_abandonment');
  }

  /// Cancel an existing reservation only after explicit user confirmation.
  /// Validate the owned reservation and original accepted price before writing.
  /// A lost response is ambiguous: callers must reconcile the same ID.
  Future<BookingJson> cancel(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    if (expectedTotalMinor < 1 || expectedTotalMinor > 3000000000) {
      throw StateError('invalid_reservation');
    }
    final existing = await reconcile(
      terms,
      expectedTotalMinor: expectedTotalMinor,
    );
    if (existing['status'] == 'cancelled') return existing;
    final result = await _send('cancelReservation', {'id': terms.id});
    if (result.length != 1 || result['cancelled'] != true) {
      throw StateError('invalid_cancellation');
    }
    final confirmed = await reconcile(
      terms,
      expectedTotalMinor: expectedTotalMinor,
    );
    if (confirmed['status'] != 'cancelled') {
      throw StateError('invalid_cancellation');
    }
    return confirmed;
  }

  // Read only: after a timeout, use the original terms and accepted amount.
  // Never create a new key or silently retry a write.
  Future<BookingJson> reconcile(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    final result = await _send('getReservation', {'id': terms.id});
    if (result['id'] != terms.id ||
        result['carId'] != terms.carId ||
        result['routeId'] != terms.routeId ||
        result['startDay'] != terms.startDay ||
        result['endDay'] != terms.endDay ||
        result['currency'] != 'KGS' ||
        result['totalMinor'] != expectedTotalMinor ||
        !['pending', 'cancelled'].contains(result['status'])) {
      throw StateError('invalid_reservation');
    }
    return Map<String, dynamic>.unmodifiable(result);
  }
}
).hasMatch(carId) ||
        count < 1 ||
        count > 31) {
      throw ArgumentError('invalid_calendar_window');
    }
    final response = await _send('getRentalCalendar', {
      'carId': carId,
      'startDay': startDay,
      'endDay': endDay,
    });
    final days = response['days'];
    if (response.length != 1 || days is! List || days.length != count) {
      throw StateError('invalid_calendar_response');
    }
    final snapshot = <String, bool>{};
    for (var index = 0; index < count; index++) {
      final expected = start
          .add(Duration(days: index))
          .toIso8601String()
          .substring(0, 10);
      final entry = days[index];
      if (entry is! Map ||
          entry.length != 2 ||
          entry['day'] != expected ||
          entry['available'] is! bool) {
        throw StateError('invalid_calendar_response');
      }
      snapshot[expected] = entry['available'] as bool;
    }
    return Map<String, bool>.unmodifiable(snapshot);
  }

  Future<RentalQuote> quote(RentalTerms terms) async {
    final result = await _send(
      terms.routeId == null ? 'quoteRental' : 'quoteRouteRental',
      terms.toInput(),
    );
    final total = result['totalMinor'];
    final daily = result['dailyRateMinor'];
    final expiry = result['expiresAt'];
    final revision = result['policyRevision'];
    if (result['id'] != terms.id ||
        result['currency'] != 'KGS' ||
        total is! int ||
        total < 1 ||
        total > 3000000000 ||
        daily is! int ||
        daily < 1 ||
        daily * terms.days != total ||
        expiry is! int ||
        expiry <= _now ||
        revision is! int ||
        revision < 0) {
      throw StateError('invalid_quote');
    }
    return RentalQuote._(terms, total, expiry);
  }

  // Local preflight only; the server still makes the authoritative decision.
  void validateAcceptance(
    RentalQuote quote, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) {
    _checkSession();
    if (acceptedTotalMinor != quote.totalMinor ||
        acceptedCurrency != quote.currency ||
        quote.expiresAt <= _now) {
      throw StateError('quote_required');
    }
  }

  // Invoke only after the user explicitly accepts the displayed KGS amount.
  // A successful write is not proof of an active reservation: a replay may
  // return cancelled. Always reconcile; propagate ambiguous failures to caller.
  Future<BookingJson> reserve(
    RentalQuote quote, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    validateAcceptance(
      quote,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    return _writeAccepted(
      quote.terms,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
  }

  /// Explicit replay of a previously accepted, durably journaled request.
  /// Only the server can decide whether an expired quote was already booked.
  /// Do not call on a fresh intent or generate a replacement ID.
  Future<BookingJson> retryAccepted(
    RentalTerms terms, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    if (acceptedTotalMinor < 1 ||
        acceptedTotalMinor > 3000000000 ||
        acceptedCurrency != 'KGS') {
      throw StateError('quote_required');
    }
    return _writeAccepted(
      terms,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
  }

  Future<BookingJson> _writeAccepted(
    RentalTerms terms, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
  }) async {
    final result = await _send(
      terms.routeId == null ? 'reserveRental' : 'reserveRouteRental',
      {
        ...terms.toInput(),
        'acceptedTotalMinor': acceptedTotalMinor,
        'acceptedCurrency': acceptedCurrency,
      },
    );
    if (result['accepted'] != true) throw StateError('invalid_reservation');
    return reconcile(terms, expectedTotalMinor: acceptedTotalMinor);
  }

  /// Explicitly retire an unresolved quote without cancelling a reservation.
  /// Only a validated server result proves retirement; a committed booking
  /// must be reconciled against the original terms and price.
  Future<BookingJson> abandon(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    if (expectedTotalMinor < 1 || expectedTotalMinor > 3000000000) {
      throw StateError('invalid_reservation');
    }
    final result = await _send('abandonReservation', {'id': terms.id});
    if (result.length != 2 || result['id'] != terms.id) {
      throw StateError('invalid_abandonment');
    }
    if (result['status'] == 'abandoned') {
      return Map<String, dynamic>.unmodifiable(result);
    }
    if (result['status'] == 'reservation_exists') {
      return reconcile(terms, expectedTotalMinor: expectedTotalMinor);
    }
    throw StateError('invalid_abandonment');
  }

  /// Cancel an existing reservation only after explicit user confirmation.
  /// Validate the owned reservation and original accepted price before writing.
  /// A lost response is ambiguous: callers must reconcile the same ID.
  Future<BookingJson> cancel(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    if (expectedTotalMinor < 1 || expectedTotalMinor > 3000000000) {
      throw StateError('invalid_reservation');
    }
    final existing = await reconcile(
      terms,
      expectedTotalMinor: expectedTotalMinor,
    );
    if (existing['status'] == 'cancelled') return existing;
    final result = await _send('cancelReservation', {'id': terms.id});
    if (result.length != 1 || result['cancelled'] != true) {
      throw StateError('invalid_cancellation');
    }
    final confirmed = await reconcile(
      terms,
      expectedTotalMinor: expectedTotalMinor,
    );
    if (confirmed['status'] != 'cancelled') {
      throw StateError('invalid_cancellation');
    }
    return confirmed;
  }

  // Read only: after a timeout, use the original terms and accepted amount.
  // Never create a new key or silently retry a write.
  Future<BookingJson> reconcile(
    RentalTerms terms, {
    required int expectedTotalMinor,
  }) async {
    final result = await _send('getReservation', {'id': terms.id});
    if (result['id'] != terms.id ||
        result['carId'] != terms.carId ||
        result['routeId'] != terms.routeId ||
        result['startDay'] != terms.startDay ||
        result['endDay'] != terms.endDay ||
        result['currency'] != 'KGS' ||
        result['totalMinor'] != expectedTotalMinor ||
        !['pending', 'cancelled'].contains(result['status'])) {
      throw StateError('invalid_reservation');
    }
    return Map<String, dynamic>.unmodifiable(result);
  }
}
