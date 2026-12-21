import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'booking_history.dart';
import 'booking_recovery.dart';
import 'quoted_booking.dart';
import 'engine.dart';
import 'gateway.dart';
import 'native_session_owner.dart';
import 'native_session_rotation.dart';
import 'words.dart';
import 'visibility_session.dart';

enum QuotedRecoveryAction { check, retry, abandon }

typedef NativeLogin = Future<NativeSessionRecord> Function({
  required String email,
  required String password,
  required bool register,
});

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
    this.visibility,
    this.quotedBookingFactory,
    this.bookingHistoryTransportFactory,
    NativeSessionOwner? nativeSessionOwner,
    NativeLogin? nativeLogin,
  }) : storage = storage ?? const FlutterSecureStorage(),
       _owner = nativeSessionOwner,
       _nativeLogin = nativeLogin {
    // Never deliver a v2 credential to a legacy or demo endpoint.
    if ((nativeSessionOwner == null) != (nativeLogin == null) ||
        (nativeSessionOwner != null &&
            (gateway is DemoGateway || gateway is ApiGateway))) {
      throw ArgumentError('Invalid native session configuration');
    }
  }

  final Gateway gateway;
  final SharedPreferencesAsync prefs;
  final FlutterSecureStorage storage;
  final VisibilitySession? visibility;
  final NativeSessionOwner? _owner;
  final NativeLogin? _nativeLogin;
  NativeSessionRecord? _nativeHandle;
  Timer? _expiryTimer;
  bool _disposed = false;

  bool get _sessionValid {
    if (_disposed) return false;
    final handle = _nativeHandle;
    return handle == null || _owner!.isCurrent(handle);
  }

  // Trusted composition root only. No production session adapter is configured.
  final BookingRecoveryJournal Function(String accountId, String token)?
      quotedBookingFactory;
  ({Object epoch, String accountId, String token, BookingRecoveryJournal journal})?
      _quotedSession;

  // Explicit injection only; main.dart does not configure the service.
  final BookingTransport Function(String accountId, String token)?
      bookingHistoryTransportFactory;
  ({Object epoch, String accountId, String token})? _historySession;

  Object? get bookingHistorySession {
    final session = _historySession;
    if (demo || bookingHistoryTransportFactory == null || session == null ||
        session.token != _token || session.accountId != user?['id'] ||
        user?['role'] != 'client') {
      return null;
    }
    return session.epoch;
  }

  void _bindBookingHistory() {
    final id = user?['id'];
    final token = _token;
    _historySession = !demo && bookingHistoryTransportFactory != null &&
        id is String && id.isNotEmpty && token != null && token.isNotEmpty &&
        user?['role'] == 'client'
        ? (epoch: Object(), accountId: id, token: token)
        : null;
  }

  /// The original session handle is required for each read. No persistent history.
  Future<BookingJson> loadBookingHistory(
    Object session, {BookingJson? cursor}
  ) async {
    final bound = _historySession;
    final factory = bookingHistoryTransportFactory;
    bool current() => identical(bookingHistorySession, session);
    if (bound == null || factory == null || !current()) {
      throw StateError('stale_booking_session');
    }
    final client = BookingHistoryClient(
      factory(bound.accountId, bound.token), isCurrent: current,
    );
    final page = await client.listReservations(cursor: cursor);
    if (!current()) {
      throw StateError('stale_booking_session');
    }
    return page;
  }

  /// A controller is tied to both the login and the selected UI lifetime.
  BookingHistoryCancellation historyCancellation(
    Object session, BookingJson selected, {required bool Function() isActive}
  ) {
    final bound = _historySession;
    final factory = bookingHistoryTransportFactory;
    bool current() => identical(bookingHistorySession, session) && isActive();
    if (bound == null || factory == null || !current()) {
      throw StateError('stale_booking_session');
    }
    return BookingHistoryCancellation(
      factory(bound.accountId, bound.token), selected: selected, isCurrent: current,
    );
  }

  bool get quotedBookingAvailable => !demo && quotedBookingFactory != null;

  BookingRecoveryJournal _currentQuotedJournal() {
    final id = user?['id'];
    final token = _token;
    final factory = quotedBookingFactory;
    if (!quotedBookingAvailable || factory == null || token == null ||
        id is! String || id.isEmpty || user?['role'] != 'client') {
      throw const TrailError('quoteUnavailable');
    }
    final existing = _quotedSession;
    if (existing != null && existing.accountId == id && existing.token == token) {
      return existing.journal;
    }
    final journal = factory(id, token);
    final handle = _nativeHandle;
    if (handle != null) {
      journal.client.bindSession(() =>
          identical(_nativeHandle, handle) && _owner!.isCurrent(handle));
    }
    _quotedSession = (epoch: Object(), accountId: id, token: token, journal: journal);
    return journal;
  }

  static String _newRentalId() {
    final random = Random.secure();
    final hex = List.generate(16, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'rental-$hex';
  }

  /// A calendar dialog belongs to one verified session. No token leaves
  /// the store; a logout, rotation, account change or disposal invalidates it.
  Object? beginQuotedCalendar({String? routeId}) {
    if (!_sessionValid || !quotedRecoveryAvailable ||
        (routeId != null && !canOpenRoute(routeId))) {
      return null;
    }
    _currentQuotedJournal();
    return _quotedSession!.epoch;
  }

  bool isCurrentQuotedCalendar(Object? epoch, {String? routeId}) {
    final session = _quotedSession;
    return epoch != null && _sessionValid && quotedRecoveryAvailable &&
        session != null && identical(session.epoch, epoch) &&
        session.token == _token && session.accountId == user?['id'] &&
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
        carId: carId, startDay: startDay, endDay: endDay,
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
    if (!_sessionValid || !identical(_quotedSession?.journal, journal) ||
        _token != session.token || user?['id'] != session.accountId ||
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
        if (!_sessionValid || !identical(_quotedSession?.journal, journal) ||
            _token != session.token || user?['id'] != session.accountId ||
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
        id: _newRentalId(), carId: carId, startDay: startDay,
        endDay: endDay, routeId: routeId,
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
      result = await journal.submit(quote,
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
    if (session == null || session.token != _token ||
        session.accountId != user?['id'] || user?['role'] != 'client') {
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
        QuotedRecoveryAction.abandon =>
          await journal.abandonUnresolved(expected: intent),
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

  Timer? _visibilityTimer;
  Object? _visibilityRequest;
  List<String> _publishedRouteIds = const [];
  bool _publishedRoutesSection = false;
  String language = 'ru';
  String currency = 'KGS';
  String? _token;
  String? _expectedAccountId;
  Json? _state;
  Json? get state => _sessionValid ? _state : null;
  set state(Json? value) => _state = value;
  bool busy = false;
  String? error;

  bool get demo => gateway is DemoGateway;
  Json? get user => state?['user'];
  bool get admin => user?['role'] == 'admin';
  Json get settings => state?['settings'] ?? {};
  List<Json> get cars => list('cars');
  List<Json> get orders => list('orders');
  List<Json> list(String key) => (state?[key] as List? ?? []).cast<Json>();
  String t(String key) => word(language, key);

  // Never fall back to unfiltered routes in a real gateway. Historical orders
  // and the independent safety information are not filtered by this projection.
  bool get canShowRoutes => visibility?.visible('routes') ?? demo;

  bool _routeAllowed(Json route) {
    final id = route['id'];
    return canShowRoutes &&
        route['active'] == true &&
        id is String &&
        (visibility?.visible(id) ?? demo);
  }

  List<Json> get visibleRoutes =>
      list('routes').where(_routeAllowed).toList(growable: false);

  bool canOpenRoute(String id) =>
      list('routes').any((route) => route['id'] == id && _routeAllowed(route));

  void _publishVisibility() {
    final ids = visibleRoutes.map((route) => route['id'] as String).toList();
    final section = canShowRoutes;
    if (section == _publishedRoutesSection &&
        listEquals(ids, _publishedRouteIds)) {
      return;
    }
    _publishedRoutesSection = section;
    _publishedRouteIds = ids;
    notifyListeners();
  }

  Future<void> resumeVisibility() async {
    final session = visibility;
    if (_disposed || session == null || _visibilityTimer != null) return;
    session.setOnline(true);
    _visibilityTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // Remove expired projections even when no user action occurs.
      _publishVisibility();
      if (timer.tick % 20 == 0) unawaited(refreshVisibility());
    });
    await refreshVisibility();
  }

  Future<void> refreshVisibility() async {
    final session = visibility;
    if (_disposed || session == null || _visibilityTimer == null ||
        _visibilityRequest != null) {
      return;
    }
    final ticket = Object();
    _visibilityRequest = ticket;
    await session.refresh();
    // A suspended or disposed store must ignore late responses.
    if (!identical(_visibilityRequest, ticket)) return;
    _visibilityRequest = null;
    _publishVisibility();
  }

  void suspendVisibility({bool notify = true}) {
    _visibilityTimer?.cancel();
    _visibilityTimer = null;
    _visibilityRequest = null;
    visibility?.setOnline(false);
    _publishedRouteIds = const [];
    _publishedRoutesSection = false;
    if (!_disposed && notify && visibility != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    _nativeHandle = null;
    _token = null;
    _state = null;
    _quotedSession = null;
    _historySession = null;
    suspendVisibility(notify: false);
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
    final converted = currency == 'USD'
        ? (amount / (rate ?? settings['usdRate'] ?? 87.5)).toStringAsFixed(2)
        : amount.round().toString();
    final parts = converted.split('.');
    final whole = parts[0].replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ' ',
    );
    return currency == 'USD' ? '\$$whole.${parts[1]}' : '$whole сом';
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
      // Gateway snapshots may arrive after the visibility projection. Track
      // what the next frame will actually render, including this new catalog.
      if (visibility != null) {
        _publishedRoutesSection = canShowRoutes;
        _publishedRouteIds =
            visibleRoutes.map((route) => route['id'] as String).toList();
      }
      if (!_disposed && !_sessionValid) {
        // A session may have expired during a dialog or an asynchronous
        // write. Finish that operation before clearing secure storage.
        unawaited(logout());
      } else if (!_disposed) {
        notifyListeners();
      }
    }
  }

  String get _sessionKey => demo ? 'bear_demo_token' : 'bear_api_token_$apiUrl';

  // Non-secret logout intent, independent of the secure token store. Keep it
  // until an explicit, verified login succeeds. Missing means legacy install.
  String get _logoutIntentKey => '${_sessionKey}_logout_intent';

  // A server-confirmed invalid session must not become restorable simply
  // because secure storage cannot delete the cached token.
  Future<void> _blockCachedSession() async {
    try {
      await prefs.setString(_logoutIntentKey, 'blocked');
    } finally {
      await storage.delete(key: _sessionKey);
    }
  }

  // A client identity must have a stable, nonblank account ID. Never
  // treat a guest response or a different account as the current session.
  static bool _validClientAccount(Object? account) =>
      account is Map &&
      account['role'] == 'client' &&
      account['id'] is String &&
      (account['id'] as String).trim().isNotEmpty;

  static ({String token, String accountId})? _decodeSession(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map ||
          decoded['version'] is! int ||
          decoded['version'] != 1 ||
          decoded['token'] is! String ||
          (decoded['token'] as String).trim().isEmpty ||
          decoded['accountId'] is! String ||
          (decoded['accountId'] as String).trim().isEmpty) {
        return null;
      }
      return (
        token: decoded['token'] as String,
        accountId: decoded['accountId'] as String,
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _endNative(NativeSessionOwner owner) async {
    final hadSession = _nativeHandle != null || owner.current != null;
    _expiryTimer?.cancel();
    _nativeHandle = null;
    _token = null;
    _historySession = null;
    _quotedSession = null;
    state = null;
    final cleanup = owner.logout();
    if (!_disposed) notifyListeners();
    final result = await cleanup;
    if (!result.restoreBlocked || !result.recordDeleted ||
        (hadSession && !result.logoutCompleted)) {
      throw const TrailError('networkError');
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
    } on SnapshotSessionRejected {
      if (handle != null) await _endNative(owner);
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

  Future<void> _refresh() async {
    final owner = _owner;
    if (owner != null) {
      await _nativeSnapshot(owner, _nativeHandle);
      return;
    }
    late final Json next;
    try {
      next = await gateway.call('snapshot', {}, _token);
    } on SnapshotSessionRejected {
      final hadToken = _token != null;
      _token = null;
      _expectedAccountId = null;
      _quotedSession = null;
      _historySession = null;
      state = null;
      if (hadToken) await _blockCachedSession();
      rethrow;
    }
    final account = next['user'];
    final previousId = _expectedAccountId;
    if (account != null &&
        (!_validClientAccount(account) ||
            _token == null ||
            previousId == null || account['id'] != previousId)) {
      final hadToken = _token != null;
      _token = null;
      _expectedAccountId = null;
      _quotedSession = null;
      _historySession = null;
      state = null;
      if (hadToken) await _blockCachedSession();
      throw const TrailError('forbidden');
    }
    state = next;
    if (bookingHistorySession == null) _historySession = null;
    if (user == null && _token != null) {
      _token = null;
      _expectedAccountId = null;
      _quotedSession = null;
      _historySession = null;
      await _blockCachedSession();
    }
  }

  /// Explicit rotation through the store, so a verified successor replaces
  /// all old UI/booking handles only after the matching server snapshot.
  /// No automatic retry, and no legacy/demo fallback.
  Future<bool> rotateNativeSession() => _run(() async {
    final owner = _owner;
    final handle = _nativeHandle;
    if (owner == null || handle == null || !owner.isCurrent(handle)) {
      throw const TrailError('forbidden');
    }
    _expiryTimer?.cancel();
    _historySession = null;
    _quotedSession = null;
    _nativeHandle = null;
    _token = null;
    state = null;
    final rotation = owner.rotate(handle);
    if (!_disposed) notifyListeners();
    final successor = await rotation;
    await _nativeSnapshot(owner, successor);
  });

  Future<bool> refresh() => _run(_refresh);

  // Debug CI evidence contains only a stage, exception type/code and car count.
  // Never records tokens, request data, credentials or customer information.
  static void _startupEvidence(
    String status, {
    String filename = 'beartrail-ci-startup.txt',
  }) {
    if (!kDebugMode || !const bool.fromEnvironment('BEAR_CI_SMOKE')) return;
    try {
      final file = File(
        '${Directory.systemTemp.path}/$filename',
      );
      file.writeAsStringSync(status, flush: true);
    } on FileSystemException {
      debugPrint('BearTrail CI startup evidence unavailable');
    }
  }

  // This is separate from catalog initialization: the fleet must actually
  // finish a Flutter frame before simulator CI captures its screenshot.
  void recordFleetFrame(int visibleCars) {
    if (!demo || busy || state == null) return;
    _startupEvidence(
      'fleet-frame:$visibleCars',
      filename: 'beartrail-ci-fleet-frame.txt',
    );
  }

  Future<bool> initialize() => _run(() async {
    var stage = 'preferences';
    _startupEvidence(stage);
    try {
      final saved = await prefs.getString('language');
      if (languages.contains(saved)) language = saved!;
      currency = await prefs.getString('currency') == 'USD' ? 'USD' : 'KGS';
      stage = 'secure-storage';
      _startupEvidence(stage);
      final owner = _owner;
      if (owner != null) {
        if (!_sessionValid) await _endNative(owner);
        final handle = _nativeHandle ?? await owner.restore();
        await _nativeSnapshot(owner, handle);
        return;
      }
      _token = null;
      _expectedAccountId = null;
      _quotedSession = null;
      _historySession = null;
      state = null;
      final intent = await prefs.getString(_logoutIntentKey);
      if (intent == null || intent == 'active') {
        final cached = await storage.read(key: _sessionKey);
        if (cached != null) {
          final session = _decodeSession(cached);
          // Raw legacy tokens have no trusted account binding. Require a
          // fresh login rather than accepting whichever identity is returned.
          if (intent != 'active' || session == null) {
            await _blockCachedSession();
          } else {
            _token = session.token;
            _expectedAccountId = session.accountId;
          }
        }
      }
      stage = 'snapshot';
      _startupEvidence(stage);
      await _refresh();
      _bindBookingHistory();
      _startupEvidence('catalog-ready:${cars.length}');
    } on PlatformException catch (e) {
      final code = RegExp(r'^[A-Za-z0-9_. -]{1,64}$').hasMatch(e.code)
          ? e.code
          : 'redacted';
      final detail = e.details is int ? ':${e.details}' : '';
      _startupEvidence('failed:$stage:PlatformException:$code$detail');
      rethrow;
    } catch (e) {
      _startupEvidence('failed:$stage:${e.runtimeType}');
      rethrow;
    }
  });

  Future<void> preferences({String? language, String? currency}) async {
    if (language != null) {
      this.language = language;
      await prefs.setString('language', language);
    }
    if (currency != null) {
      this.currency = currency;
      await prefs.setString('currency', currency);
    }
    notifyListeners();
  }

  /// Explicit composition entry for a trusted, one-time provider exchange.
  /// No default provider or public endpoint is selected. The callback must
  /// perform the verified server exchange, not accept arbitrary UI input.
  Future<bool> authenticateIssued(
    Future<Object?> Function() issue,
  ) => _run(() async {
    final owner = _owner;
    if (owner == null) throw const TrailError('forbidden');
    if (!_sessionValid) await _endNative(owner);
    if (_nativeHandle != null) throw const TrailError('forbidden');
    final issued = await issue();
    final handle = await owner.acceptIssued(
      issued,
      isActive: () => !_disposed,
    );
    await _nativeSnapshot(owner, handle);
  });

  Future<bool> authenticate(
    String email,
    String password, {
    bool register = false,
  }) => _run(() async {
    final owner = _owner;
    if (owner != null) {
      if (!_sessionValid) await _endNative(owner);
      if (_nativeHandle != null) throw const TrailError('forbidden');
      final record = await _nativeLogin!(
        email: email,
        password: password,
        register: register,
      );
      final handle = await owner.acceptVerified(record);
      await _nativeSnapshot(owner, handle);
      return;
    }
    final input = {'email': email, 'password': password};
    if (register) await gateway.call('register', input);
    final token = (await gateway.call('login', input))['token'];
    if (token is! String || token.isEmpty) {
      throw const TrailError('invalidCredentials');
    }
    final next = await gateway.call('snapshot', {}, token);
    final account = next['user'];
    if (!_validClientAccount(account)) {
      throw const TrailError('forbidden');
    }
    final accountId = account['id'] as String;
    // Store identity and token in one secure record. A partially completed
    // login must not expose the new session or leave it restorable.
    _token = null;
    _expectedAccountId = null;
    _quotedSession = null;
    _historySession = null;
    state = null;
    await prefs.setString(_logoutIntentKey, 'blocked');
    await storage.write(
      key: _sessionKey,
      value: jsonEncode({
        'version': 1,
        'token': token,
        'accountId': accountId,
      }),
    );
    await prefs.setString(_logoutIntentKey, 'active');
    _token = token;
    _expectedAccountId = accountId;
    state = next;
    _bindBookingHistory();
  });

  Future<bool> logout() => _run(() async {
    final owner = _owner;
    if (owner != null) {
      await _endNative(owner);
      await _refresh();
      return;
    }
    final token = _token;
    // Local logout must not depend on a successful network response.
    _historySession = null;
    _quotedSession = null;
    _token = null;
    _expectedAccountId = null;
    state = null;
    notifyListeners();
    // Failure of any one operation must not skip the other two. The intent
    // prevents accidental restoration if deletion and remote logout fail.
    var failed = false;
    try {
      await prefs.setString(_logoutIntentKey, 'blocked');
    } catch (_) {
      failed = true;
    }
    try {
      await storage.delete(key: _sessionKey);
    } catch (_) {
      failed = true;
    }
    try {
      await gateway.call('logout', {}, token);
    } catch (_) {
      failed = true;
    }
    if (failed) throw const TrailError('networkError');
    await _refresh();
  });

  Future<bool> mutate(String action, Json input, {String? routeId}) => _run(() async {
    if (!_sessionValid) throw const TrailError('forbidden');
    // No live write may fall back to the unquoted legacy booking API.
    // Preserve access to historical orders and their cancellation.
    if (action == 'book' && routeId != null && !canOpenRoute(routeId)) {
      throw const TrailError('forbidden');
    }
    if (!demo && (action == 'book' || action == 'bookRoute')) {
      throw const TrailError('quoteUnavailable');
    }
    await gateway.call(action, input, _token);
    await _refresh();
  });
}
