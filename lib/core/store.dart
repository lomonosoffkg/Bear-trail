import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'booking_history.dart';
import 'booking_recovery.dart';
import 'engine.dart';
import 'gateway.dart';
import 'native_session_owner.dart';
import 'native_session_rotation.dart';
import 'quoted_booking.dart';
import 'quoted_booking_http.dart';
import 'words.dart';

enum QuotedRecoveryAction { check, retry, abandon }

/// An inspected intent can be used only with its original authenticated
/// coordinator. A logout or new session invalidates the UI handle.
class QuotedRecoveryView {
  const QuotedRecoveryView._(this.intent, this._journal);
  final BookingRecoveryIntent intent;
  final BookingRecoveryJournal _journal;
}

class TrailStore extends ChangeNotifier {
  TrailStore({
    required this.gateway,
    required this.prefs,
    FlutterSecureStorage? storage,
  }) : storage =
           storage ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.unlocked_this_device,
             ),
           ) {
    final api = gateway;
    if (api is CommercialApi) {
      _owner = NativeSessionOwner.withHttp(
        origin: api.origin,
        platform: api.platform,
        storage: this.storage,
        prefs: prefs,
        createClient: api.createClient,
      );
      _bookingHistoryTransportFactory = (_, token) => _transport(api, token);
      _quotedBookingFactory = (id, token) => BookingRecoveryJournal.secure(
        client: QuotedBookingClient(_transport(api, token)),
        accountId: id,
        environment: api.origin.origin,
        storage: this.storage,
      );
    }
  }

  final Gateway gateway;
  final SharedPreferencesAsync prefs;
  final FlutterSecureStorage storage;
  NativeSessionOwner? _owner;

  BookingTransport _transport(CommercialApi api, String token) {
    final send = api.booking(token);
    return (action, input) async {
      if (_token != token || !_sessionValid) throw const SessionRejected();
      try {
        final result = await send(action, input);
        if (_token != token || !_sessionValid) throw const SessionRejected();
        return result;
      } on SessionRejected {
        if (!_disposed && _token == token) {
          await _endNative(_owner!, rejected: true);
        }
        rethrow;
      }
    };
  }

  NativeSessionRecord? _nativeHandle;
  Timer? _expiryTimer;
  bool _disposed = false;

  bool get _sessionValid {
    if (_disposed) return false;
    final handle = _nativeHandle;
    return handle == null || _owner!.isCurrent(handle);
  }

  BookingRecoveryJournal Function(String accountId, String token)?
  _quotedBookingFactory;
  ({
    Object epoch,
    String accountId,
    String token,
    BookingRecoveryJournal journal,
  })?
  _quotedSession;

  BookingTransport Function(String accountId, String token)?
  _bookingHistoryTransportFactory;
  ({Object epoch, String accountId, String token})? _historySession;

  Object? get bookingHistorySession {
    final session = _historySession;
    if (demo ||
        _bookingHistoryTransportFactory == null ||
        session == null ||
        session.token != _token ||
        session.accountId != user?['id'] ||
        user?['role'] != 'client') {
      return null;
    }
    return session.epoch;
  }

  void _bindBookingHistory() {
    final id = user?['id'];
    final token = _token;
    _historySession =
        !demo &&
            _bookingHistoryTransportFactory != null &&
            id is String &&
            id.isNotEmpty &&
            token != null &&
            token.isNotEmpty &&
            user?['role'] == 'client'
        ? (epoch: Object(), accountId: id, token: token)
        : null;
  }

  /// The original session handle is required for each read. No persistent history.
  Future<BookingJson> loadBookingHistory(
    Object session, {
    BookingJson? cursor,
  }) async {
    final bound = _historySession;
    final factory = _bookingHistoryTransportFactory;
    bool current() => identical(bookingHistorySession, session);
    if (bound == null || factory == null || !current()) {
      throw StateError('stale_booking_session');
    }
    final client = BookingHistoryClient(
      factory(bound.accountId, bound.token),
      isCurrent: current,
    );
    final page = await client.listReservations(cursor: cursor);
    if (!current()) {
      throw StateError('stale_booking_session');
    }
    return page;
  }

  /// A controller is tied to both the login and the selected UI lifetime.
  BookingHistoryCancellation historyCancellation(
    Object session,
    BookingJson selected, {
    required bool Function() isActive,
  }) {
    final bound = _historySession;
    final factory = _bookingHistoryTransportFactory;
    bool current() => identical(bookingHistorySession, session) && isActive();
    if (bound == null || factory == null || !current()) {
      throw StateError('stale_booking_session');
    }
    return BookingHistoryCancellation(
      factory(bound.accountId, bound.token),
      selected: selected,
      isCurrent: current,
    );
  }

  bool get quotedBookingAvailable => !demo && _quotedBookingFactory != null;

  BookingRecoveryJournal _currentQuotedJournal() {
    final id = user?['id'];
    final token = _token;
    final factory = _quotedBookingFactory;
    if (!quotedBookingAvailable ||
        factory == null ||
        token == null ||
        id is! String ||
        id.isEmpty ||
        user?['role'] != 'client') {
      throw const TrailError('quoteUnavailable');
    }
    final existing = _quotedSession;
    if (existing != null &&
        existing.accountId == id &&
        existing.token == token) {
      return existing.journal;
    }
    final journal = factory(id, token);
    final handle = _nativeHandle;
    if (handle != null) {
      journal.client.bindSession(
        () => identical(_nativeHandle, handle) && _owner!.isCurrent(handle),
      );
    }
    _quotedSession = (
      epoch: Object(),
      accountId: id,
      token: token,
      journal: journal,
    );
    return journal;
  }

  static String _newRentalId() {
    final random = Random.secure();
    final hex = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'rental-$hex';
  }

  /// A calendar dialog belongs to one verified session. No token leaves
  /// the store; a logout, rotation, account change or disposal invalidates it.
  Object? beginQuotedCalendar({String? routeId}) {
    if (!_sessionValid ||
        !quotedRecoveryAvailable ||
        (routeId != null && !canOpenRoute(routeId))) {
      return null;
    }
    _currentQuotedJournal();
    return _quotedSession!.epoch;
  }

  bool isCurrentQuotedCalendar(Object? epoch, {String? routeId}) {
    final session = _quotedSession;
    return epoch != null &&
        _sessionValid &&
        quotedRecoveryAvailable &&
        session != null &&
        identical(session.epoch, epoch) &&
        session.token == _token &&
        session.accountId == user?['id'] &&
        (routeId == null || canOpenRoute(routeId));
  }

  /// Read-only, no global busy lock: logout must be able to invalidate
  /// an in-flight calendar request. A late result is never returned.
  Future<Map<String, bool>> loadQuotedCalendar(
    Object? epoch, {
    required String carId,
    required String startDay,
    required String endDay,
    String? routeId,
  }) async {
    bool current() => isCurrentQuotedCalendar(epoch, routeId: routeId);
    if (!current()) throw const TrailError('forbidden');
    final client = _quotedSession!.journal.client;
    try {
      final days = await client.getRentalCalendar(
        carId: carId,
        startDay: startDay,
        endDay: endDay,
      );
      if (!current()) throw const TrailError('forbidden');
      return days;
    } catch (_) {
      if (!current()) throw const TrailError('forbidden');
      rethrow;
    }
  }

  /// Read-only selected-date preview. A positive answer is never a hold;
  /// requestQuotedRental must repeat the authoritative check.
  Future<bool> checkQuotedAvailability({
    required String carId,
    required String startDay,
    required String endDay,
    String? routeId,
  }) => _run(() async {
    if (!_sessionValid || (routeId != null && !canOpenRoute(routeId))) {
      throw const TrailError('forbidden');
    }
    final journal = _currentQuotedJournal();
    final session = _quotedSession!;
    final available = await journal.client.getRentalAvailability(
      RentalTerms(
        id: 'availability-preview',
        carId: carId,
        startDay: startDay,
        endDay: endDay,
        routeId: routeId,
      ),
    );
    if (!_sessionValid ||
        !identical(_quotedSession?.journal, journal) ||
        _token != session.token ||
        user?['id'] != session.accountId ||
        user?['role'] != 'client' ||
        (routeId != null && !canOpenRoute(routeId))) {
      throw const TrailError('forbidden');
    }
    if (!available) throw const TrailError('datesTaken');
  });

  /// Quote and explicit confirmation are serialized with account changes.
  /// Driver and extras are not yet in the authoritative pricing contract.
  Future<BookingJson?> requestQuotedRental({
    required String carId,
    required String startDay,
    required String endDay,
    String? routeId,
    required String mode,
    required List<String> extras,
    required Future<bool> Function(RentalQuote quote) confirm,
  }) async {
    BookingJson? result;
    final ok = await _run(() async {
      if (mode != 'self' || extras.isNotEmpty) {
        throw const TrailError('quoteSelfOnly');
      }
      if (routeId != null && !canOpenRoute(routeId)) {
        throw const TrailError('forbidden');
      }
      final journal = _currentQuotedJournal();
      final session = _quotedSession!;
      void ensureAllowed() {
        if (!_sessionValid ||
            !identical(_quotedSession?.journal, journal) ||
            _token != session.token ||
            user?['id'] != session.accountId ||
            user?['role'] != 'client' ||
            (routeId != null && !canOpenRoute(routeId))) {
          throw const TrailError('forbidden');
        }
      }

      if (await journal.hasUnresolved()) {
        throw const TrailError('quoteRecoveryRequired');
      }
      ensureAllowed();
      final terms = RentalTerms(
        id: _newRentalId(),
        carId: carId,
        startDay: startDay,
        endDay: endDay,
        routeId: routeId,
      );
      // The calendar is advisory. Read shared inventory before showing a
      // quote, but keep the server's reservation decision authoritative.
      final available = await journal.client.getRentalAvailability(terms);
      ensureAllowed();
      if (!available) throw const TrailError('datesTaken');
      final quote = await journal.client.quote(terms);
      ensureAllowed();
      if (!await confirm(quote)) return;
      ensureAllowed();
      result = await journal.submit(
        quote,
        acceptedTotalMinor: quote.totalMinor,
        acceptedCurrency: quote.currency,
        ensureAllowed: ensureAllowed,
      );
      if (!_sessionValid) throw const TrailError('forbidden');
    });
    return ok ? result : null;
  }

  Future<bool> acknowledgeQuotedBooking() => _run(() async {
    final session = _quotedSession;
    if (session == null ||
        session.token != _token ||
        session.accountId != user?['id'] ||
        user?['role'] != 'client') {
      throw const TrailError('forbidden');
    }
    await session.journal.acknowledge();
  });
  bool get quotedRecoveryAvailable =>
      quotedBookingAvailable &&
      _token != null &&
      user?['role'] == 'client' &&
      user?['id'] is String &&
      (user!['id'] as String).isNotEmpty;

  bool isCurrentQuotedRecovery(QuotedRecoveryView view) {
    final session = _quotedSession;
    return quotedRecoveryAvailable &&
        session != null &&
        identical(session.journal, view._journal) &&
        session.token == _token &&
        session.accountId == user?['id'];
  }

  bool canRetryQuotedRecovery(QuotedRecoveryView view) {
    final routeId = view.intent.terms.routeId;
    return isCurrentQuotedRecovery(view) &&
        (routeId == null || canOpenRoute(routeId));
  }

  Future<QuotedRecoveryView?> inspectQuotedRecovery() async {
    QuotedRecoveryView? result;
    final ok = await _run(() async {
      final journal = _currentQuotedJournal();
      final intent = await journal.inspect();
      if (intent != null) {
        final view = QuotedRecoveryView._(intent, journal);
        if (!isCurrentQuotedRecovery(view)) {
          throw const TrailError('forbidden');
        }
        result = view;
      }
    });
    return ok ? result : null;
  }

  /// Retry/abandon require a separate explicit confirmation from the UI.
  /// Check is read-only; none of the actions generates a replacement ID.
  Future<BookingJson?> resolveQuotedRecovery(
    QuotedRecoveryView view,
    QuotedRecoveryAction action,
  ) async {
    BookingJson? result;
    final ok = await _run(() async {
      void ensureAllowed() {
        final allowed = action == QuotedRecoveryAction.retry
            ? canRetryQuotedRecovery(view)
            : isCurrentQuotedRecovery(view);
        if (!allowed) throw const TrailError('forbidden');
      }

      ensureAllowed();
      final intent = view.intent;
      final journal = view._journal;
      result = switch (action) {
        QuotedRecoveryAction.check => await journal.recover(expected: intent),
        QuotedRecoveryAction.retry => await journal.retryUnresolved(
          acceptedTotalMinor: intent.totalMinor,
          acceptedCurrency: intent.currency,
          expected: intent,
          ensureAllowed: ensureAllowed,
        ),
        QuotedRecoveryAction.abandon => await journal.abandonUnresolved(
          expected: intent,
        ),
      };
      if (!isCurrentQuotedRecovery(view) || result == null) {
        throw const TrailError('forbidden');
      }
    });
    return ok ? result : null;
  }

  Future<bool> acknowledgeRecoveredBooking(QuotedRecoveryView view) =>
      _run(() async {
        if (!isCurrentQuotedRecovery(view)) {
          throw const TrailError('forbidden');
        }
        await view._journal.acknowledge(expected: view.intent);
      });

  String language = 'ru';
  String currency = 'KGS';
  String? _token;
  Json? _state;
  Json? get state => _sessionValid ? _state : null;
  set state(Json? value) => _state = value;
  bool busy = false;
  String? error;

  bool get demo => gateway is! CommercialApi;
  bool canOpenRoute(String id) => false;
  Json? get user => state?['user'];
  bool get admin => user?['role'] == 'admin';
  Json get settings => state?['settings'] ?? {};
  List<Json> get cars => list('cars');
  List<Json> get orders => list('orders');
  List<Json> list(String key) => (state?[key] as List? ?? []).cast<Json>();
  String t(String key) => word(language, key);
  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    _nativeHandle = null;
    _token = null;
    _state = null;
    _quotedSession = null;
    _historySession = null;
    super.dispose();
  }

  Future<Json> availability(String id) async {
    final handle = _nativeHandle;
    if (!_sessionValid) throw const TrailError('forbidden');
    final result = await gateway.call('availability', {'car': id}, _token);
    if (!identical(handle, _nativeHandle) || !_sessionValid) {
      throw const TrailError('forbidden');
    }
    return result;
  }

  String money(num amount, [num? rate]) {
    final usd = demo && currency == 'USD';
    final converted = usd
        ? (amount / (rate ?? settings['usdRate'] ?? 87.5)).toStringAsFixed(2)
        : amount.toStringAsFixed(amount == amount.round() ? 0 : 2);
    final parts = converted.split('.');
    final whole = parts[0].replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ' ',
    );
    if (usd) return '\$$whole.${parts[1]}';
    return parts.length == 1 ? '$whole сом' : '$whole.${parts[1]} сом';
  }

  Future<bool> _run(Future<void> Function() work) async {
    if (busy || _disposed) return false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await work();
      if (!_sessionValid) throw const TrailError('forbidden');
      return true;
    } on TrailError catch (e) {
      error = e.code;
      return false;
    } catch (_) {
      error = 'networkError';
      return false;
    } finally {
      busy = false;
      if (!_disposed && !_sessionValid) {
        unawaited(logout());
      } else if (!_disposed) {
        notifyListeners();
      }
    }
  }

  static bool _validClientAccount(Object? account) =>
      account is Map &&
      account['role'] == 'client' &&
      account['id'] is String &&
      (account['id'] as String).trim().isNotEmpty;

  Future<void> _endNative(
    NativeSessionOwner owner, {
    bool all = false,
    bool rejected = false,
  }) async {
    _expiryTimer?.cancel();
    _nativeHandle = null;
    _token = null;
    _historySession = null;
    _quotedSession = null;
    state = CommercialApi.guest();
    if (rejected) error = 'sessionEnded';
    final cleanup = owner.logout(
      revoke: all ? (gateway as CommercialApi).session.logoutAll : null,
    );
    if (!_disposed) notifyListeners();
    final result = await cleanup;
    if (!result.restoreBlocked ||
        !result.recordDeleted ||
        (!rejected && !result.logoutCompleted)) {
      throw const TrailError('logoutIncomplete');
    }
  }

  void _watchExpiry(NativeSessionOwner owner, NativeSessionRecord handle) {
    _expiryTimer?.cancel();
    _expiryTimer = Timer(owner.remaining(handle), () {
      if (!identical(handle, _nativeHandle)) return;
      if (owner.isCurrent(handle)) {
        _watchExpiry(owner, handle);
      } else if (busy) {
        // The current operation will also reject its stale result.
        error = 'forbidden';
        notifyListeners();
      } else {
        unawaited(logout());
      }
    });
  }

  /// A verified login and the catalog snapshot must identify the same
  /// client. Publish them together, retaining the history epoch on refresh.
  Future<void> _nativeSnapshot(
    NativeSessionOwner owner,
    NativeSessionRecord? handle,
  ) async {
    final previous = _nativeHandle;
    bool current() => !_disposed && (handle == null || owner.isCurrent(handle));
    late final Json next;
    try {
      if (!current()) throw const TrailError('forbidden');
      next = await gateway.call('snapshot', {}, handle?.token);
    } on SessionRejected {
      if (handle != null) await _endNative(owner, rejected: true);
      rethrow;
    } catch (_) {
      // An established login survives a transient catalog outage. Never
      // leave an unbound credential behind after an incomplete first load.
      if (!identical(previous, handle) || !current()) await _endNative(owner);
      rethrow;
    }
    final account = next['user'];
    final matches = handle == null
        ? account == null
        : _validClientAccount(account) && account['id'] == handle.accountId;
    if (!current() || !matches) {
      if (handle != null) await _endNative(owner);
      throw const TrailError('forbidden');
    }
    state = next;
    if (handle != null && !identical(previous, handle)) {
      _nativeHandle = handle;
      _token = handle.token;
      _bindBookingHistory();
      _watchExpiry(owner, handle);
    }
  }

  Future<bool> refresh() => _run(() async {
    final owner = _owner;
    if (owner == null) {
      state = await gateway.call('snapshot');
      return;
    }
    await _nativeSnapshot(owner, _nativeHandle);
  });

  Future<bool> initialize() => _run(() async {
    final saved = await prefs.getString('language');
    if (languages.contains(saved)) language = saved!;
    currency = demo && await prefs.getString('currency') == 'USD'
        ? 'USD'
        : 'KGS';
    final owner = _owner;
    if (owner == null) {
      state = await gateway.call('snapshot');
      return;
    }
    state = CommercialApi.guest();
    final handle = _nativeHandle ?? await owner.restore();
    if (handle != null) await _nativeSnapshot(owner, handle);
  });

  Future<void> preferences({String? language, String? currency}) async {
    if (language != null) {
      this.language = language;
      await prefs.setString('language', language);
    }
    if (demo && currency != null) {
      this.currency = currency;
      await prefs.setString('currency', currency);
    }
    notifyListeners();
  }

  Future<String?> createKey() async {
    String? key;
    final ok = await _run(() async {
      if (user != null || _nativeHandle != null) {
        throw const TrailError('forbidden');
      }
      key = await (gateway as CommercialApi).createKey();
    });
    return ok ? key : null;
  }

  Future<bool> verifyKey(String key) => _run(() async {
    final owner = _owner;
    if (owner == null || _nativeHandle != null) {
      throw const TrailError('forbidden');
    }
    final record = await (gateway as CommercialApi).verifyKey(key);
    final handle = await owner.acceptVerified(record);
    await _nativeSnapshot(owner, handle);
  });

  Future<bool> logout({bool all = false}) => _run(() async {
    if (_nativeHandle == null) throw const TrailError('sessionEnded');
    await _endNative(_owner!, all: all);
  });

  Future<bool> mutate(
    String action,
    Json input, {
    String? routeId,
  }) => _run(() async {
    // Historical offline/admin actions must never be sent to the rental service.
    if (!demo) throw const TrailError('forbidden');
    await gateway.call(action, input, _token);
    state = await gateway.call('snapshot', {}, _token);
  });
}
