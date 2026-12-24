import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'quoted_booking.dart';

/// A read-only snapshot for explicit recovery UI. It is bound to the exact
/// stored record and account/environment scope, not just the amount.
class BookingRecoveryIntent {
  const BookingRecoveryIntent._(
    this.terms,
    this.totalMinor,
    this._scopeKey,
    this._record,
  );

  final RentalTerms terms;
  final int totalMinor;
  final String _scopeKey;
  final String _record;
  String get currency => 'KGS';
}

/// One coordinator per verified account and API environment. The transport
/// must be bound to that same authenticated session, never a mutable global
/// token. No credentials or personal GPX are persisted here.
class BookingRecoveryJournal {
  BookingRecoveryJournal({
    required this.client,
    required String accountId,
    required String environment,
    required this.read,
    required this.write,
    required this.remove,
  }) : _key = _scope(accountId, environment);

  factory BookingRecoveryJournal.secure({
    required QuotedBookingClient client,
    required String accountId,
    required String environment,
    required FlutterSecureStorage storage,
  }) => BookingRecoveryJournal(
    client: client,
    accountId: accountId,
    environment: environment,
    read: (key) => storage.read(key: key),
    write: (key, value) => storage.write(key: key, value: value),
    remove: (key) => storage.delete(key: key),
  );

  final QuotedBookingClient client;
  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String value) write;
  final Future<void> Function(String key) remove;
  final String _key;
  bool _busy = false;
  String? _observed;

  static String _scope(String accountId, String environment) {
    if (accountId.trim().isEmpty ||
        environment.trim().isEmpty ||
        accountId.length > 256 ||
        environment.length > 512) {
      throw ArgumentError('invalid_recovery_scope');
    }
    final encoded = base64Url.encode(
      utf8.encode(jsonEncode([environment, accountId])),
    );
    return 'bear_booking_recovery_v1_$encoded';
  }

  Future<T> _exclusive<T>(Future<T> Function() work) async {
    if (_busy) throw StateError('recovery_busy');
    _busy = true;
    try {
      return await work();
    } finally {
      _busy = false;
    }
  }

  Future<bool> hasUnresolved() =>
      _exclusive(() async => await read(_key) != null);

  /// No network call, acknowledgement, or mutation of the saved record.
  Future<BookingRecoveryIntent?> inspect() => _exclusive(() async {
    final record = await read(_key);
    if (record == null) return null;
    final saved = _decode(record);
    return BookingRecoveryIntent._(saved.terms, saved.totalMinor, _key, record);
  });

  void _checkExpected(BookingRecoveryIntent? expected, String? record) {
    if (expected != null &&
        (expected._scopeKey != _key || expected._record != record)) {
      throw StateError('recovery_changed');
    }
  }

  Future<BookingJson> submit(
    RentalQuote quote, {
    required int acceptedTotalMinor,
    required String acceptedCurrency,
    void Function()? ensureAllowed,
  }) => _exclusive(() async {
    client.validateAcceptance(
      quote,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    // An unresolved attempt must never be replaced by a fresh request ID.
    if (await read(_key) != null) throw StateError('recovery_required');
    _observed = null;
    final record = jsonEncode({
      'version': 1,
      'terms': quote.terms.toInput(),
      'totalMinor': acceptedTotalMinor,
      'currency': acceptedCurrency,
    });
    // The storage read above may have taken long enough to expire the quote.
    // Do not persist a new unresolved intent when no write can be attempted.
    ensureAllowed?.call();
    client.validateAcceptance(
      quote,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    // If protected storage is unavailable, do not send the reservation.
    await write(_key, record);
    // A local policy or quote rejection during persistence is safe to undo.
    // Keep reserve outside the catch: any network failure can be ambiguous.
    try {
      ensureAllowed?.call();
      client.validateAcceptance(
        quote,
        acceptedTotalMinor: acceptedTotalMinor,
        acceptedCurrency: acceptedCurrency,
      );
    } catch (_) {
      if (await read(_key) == record) await remove(_key);
      rethrow;
    }
    final result = await client.reserve(
      quote,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    _observed = record;
    return result;
  });

  /// On restart, only read the original reservation. Missing/ambiguous
  /// responses preserve the record; never infer failure or retry a write.
  Future<BookingJson?> recover({BookingRecoveryIntent? expected}) =>
      _exclusive(() async {
        _observed = null;
        final record = await read(_key);
        _checkExpected(expected, record);
        if (record == null) return null;
        final saved = _decode(record);
        final result = await client.reconcile(
          saved.terms,
          expectedTotalMinor: saved.totalMinor,
        );
        _observed = record;
        return result;
      });

  /// Only on explicit user confirmation of the original stored amount.
  /// The bound session must retain the original platform for a write replay.
  /// A rejection or lost reply is not proof that the reservation is absent.
  Future<BookingJson> retryUnresolved({
    required int acceptedTotalMinor,
    required String acceptedCurrency,
    BookingRecoveryIntent? expected,
    void Function()? ensureAllowed,
  }) => _exclusive(() async {
    _observed = null;
    final record = await read(_key);
    _checkExpected(expected, record);
    if (record == null) throw StateError('recovery_not_found');
    final saved = _decode(record);
    if (saved.totalMinor != acceptedTotalMinor || acceptedCurrency != 'KGS') {
      throw StateError('quote_required');
    }
    // Policy can expire while reading protected storage. A rejected replay
    // must leave the original ambiguous intent available for reconciliation.
    ensureAllowed?.call();
    final result = await client.retryAccepted(
      saved.terms,
      acceptedTotalMinor: acceptedTotalMinor,
      acceptedCurrency: acceptedCurrency,
    );
    _observed = record;
    return result;
  });

  /// Invoke only after explicit user consent to retire this unresolved intent.
  /// A lost reply, malformed result or failed reconciliation preserves it.
  /// Even a successful retirement remains until the user acknowledges it.
  Future<BookingJson> abandonUnresolved({BookingRecoveryIntent? expected}) =>
      _exclusive(() async {
        _observed = null;
        final record = await read(_key);
        _checkExpected(expected, record);
        if (record == null) throw StateError('recovery_not_found');
        final saved = _decode(record);
        final result = await client.abandon(
          saved.terms,
          expectedTotalMinor: saved.totalMinor,
        );
        _observed = record;
        return result;
      });

  ({RentalTerms terms, int totalMinor}) _decode(String record) {
    final data = jsonDecode(record);
    if (data is! Map<String, dynamic> ||
        data['version'] != 1 ||
        data['currency'] != 'KGS' ||
        data['terms'] is! Map<String, dynamic> ||
        data['totalMinor'] is! int ||
        data['totalMinor'] < 1 ||
        data['totalMinor'] > 3000000000) {
      throw StateError('invalid_recovery_record');
    }
    final input = data['terms'] as Map<String, dynamic>;
    final terms = RentalTerms(
      id: input['id'] as String,
      carId: input['carId'] as String,
      startDay: input['startDay'] as String,
      endDay: input['endDay'] as String,
      routeId: input['routeId'] as String?,
    );
    return (terms: terms, totalMinor: data['totalMinor'] as int);
  }

  /// Call only after the user sees the reconciled or retired result.
  /// Crash before acknowledgement leaves the record available for recovery.
  Future<void> acknowledge({BookingRecoveryIntent? expected}) =>
      _exclusive(() async {
        final record = await read(_key);
        _checkExpected(expected, record);
        if (record == null || _observed == null || record != _observed) {
          throw StateError('recovery_not_observed');
        }
        await remove(_key);
        _observed = null;
      });
}
