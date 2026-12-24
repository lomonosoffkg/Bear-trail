// This executable only targets the isolated HTTPS fixture on loopback.
// Run from a checkout with Flutter packages resolved, passing the test CA.
import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/booking_history.dart';
import 'package:bear_trail/core/engine.dart';
import 'package:bear_trail/core/gateway.dart';
import 'package:bear_trail/core/native_session_rotation.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/quoted_booking_http.dart';

void require(bool ok, String detail) {
  if (!ok) throw StateError(detail);
}

Future<void> main(List<String> args) async {
  final origin = Uri.parse('https://127.0.0.1:9443');
  final tls = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificates(args.first);
  HttpClient open() => HttpClient(context: tls);
  final email = 'flutter-${DateTime.now().microsecondsSinceEpoch}@example.test';
  Future<void> browser(String phase, [String? id, RentalTerms? rental]) async {
    if (!args.contains('--browser')) return;
    stdout.writeln(
      jsonEncode({
        'phase': phase,
        'email': email,
        'id': id,
        'rental': rental?.toInput(),
      }),
    );
    await stdout.flush();
    require(stdin.readLineSync() == 'ok', 'Browser check failed at $phase');
  }

  Future<String> code() async {
    final client = open();
    try {
      final req = await client.getUrl(
        origin.replace(path: '/test/mail', queryParameters: {'email': email}),
      );
      req.followRedirects = false;
      final response = await req.close();
      require(response.statusCode == 200, 'test mailbox');
      final output = jsonDecode(await utf8.decodeStream(response)) as Json;
      return output['code'] as String;
    } finally {
      client.close(force: true);
    }
  }

  final android = CommercialApi(
    origin: origin,
    platform: 'android',
    createClient: open,
  );
  final ios = CommercialApi(
    origin: origin,
    platform: 'ios',
    createClient: open,
  );
  Future<NativeSessionRecord> login(CommercialApi client) async {
    final challenge = await client.requestCode(email);
    final session = await client.verifyCode(challenge, await code());
    final ttl = session.expiresAt - DateTime.now().millisecondsSinceEpoch;
    require(ttl > 890000 && ttl <= 900000, 'Session should last 900 seconds');
    final who = await client.session.identity(
      session.token,
      platform: client.platform,
      expiresAt: session.expiresAt,
    );
    require(who?.accountId == session.accountId, 'verified identity');
    return session;
  }

  final a = await login(android);
  final i = await login(ios);
  require(
    a.accountId == i.accountId && a.token != i.token,
    'one account, independent sessions',
  );
  stdout.writeln(
    'PASS Flutter transport: Android + iOS OTP, independent identities, same account, 900-second lifetime',
  );
  final catalog = await android.call('snapshot', {}, a.token);
  final vehicles = catalog['cars'] as List;
  require(
    vehicles.length == 4 && vehicles.every((car) => car['rate'] == 1111),
    'live catalog',
  );
  final aBook = QuotedBookingClient(android.booking(a.token));
  final iBook = QuotedBookingClient(ios.booking(i.token));
  final now = DateTime.now().toUtc();
  String day(int n) =>
      now.add(Duration(days: n)).toIso8601String().substring(0, 10);
  final id = 'cli-${now.microsecondsSinceEpoch}';
  RentalTerms terms(String key) => RentalTerms(
    id: key,
    carId: '4runner-1',
    startDay: day(55),
    endDay: day(57),
  );
  final intent = terms(id);
  require(
    await aBook.getRentalAvailability(intent),
    'available before reservation',
  );
  final aQuote = await aBook.quote(intent);
  final iQuote = await iBook.quote(terms('$id-race'));
  require(
    aQuote.totalMinor == 222200 && iQuote.totalMinor == 222200,
    '2 days in KGS minor units',
  );
  final pending = await aBook.reserve(
    aQuote,
    acceptedTotalMinor: aQuote.totalMinor,
    acceptedCurrency: aQuote.currency,
  );
  require(
    pending['status'] == 'pending' && pending['platform'] == 'android',
    'Android creates pending reservation',
  );
  final replay = await aBook.retryAccepted(
    intent,
    acceptedTotalMinor: aQuote.totalMinor,
    acceptedCurrency: aQuote.currency,
  );
  require(
    replay['id'] == id && replay['status'] == 'pending',
    'idempotent retry',
  );
  try {
    await iBook.reserve(
      iQuote,
      acceptedTotalMinor: iQuote.totalMinor,
      acceptedCurrency: iQuote.currency,
    );
    throw StateError('overlap accepted');
  } on TrailError catch (e) {
    require(e.code == 'bookingConflict', 'conflict on overlap');
  }
  require(
    !await iBook.getRentalAvailability(intent),
    'iOS sees unavailable car',
  );
  final days = await iBook.getRentalCalendar(
    carId: intent.carId,
    startDay: intent.startDay,
    endDay: day(58),
  );
  require(
    days[day(55)] == false && days[day(56)] == false && days[day(57)] == true,
    'return-day boundary',
  );
  final history = BookingHistoryClient(
    ios.booking(i.token),
    isCurrent: () => true,
  );
  final rows = (await history.listReservations())['rows'] as List;
  require(
    rows.length == 1 && rows.single['id'] == id,
    'one shared booking after retry and conflict',
  );
  stdout.writeln(
    'PASS Flutter transport: catalog, quote, Android reservation, retry without duplicate, iOS conflict, calendar, history',
  );
  await browser('pending', id);
  final cancel = BookingHistoryCancellation(
    ios.booking(i.token),
    selected: rows.single as Json,
    isCurrent: () => true,
  );
  await cancel.inspect();
  require(cancel.canCancel, 'cancel allowed');
  require(
    (await cancel.cancelConfirmed())['status'] == 'cancelled',
    'iOS cancels',
  );
  require(
    (await aBook.reconcile(
          intent,
          expectedTotalMinor: aQuote.totalMinor,
        ))['status'] ==
        'cancelled',
    'Android sees cancellation',
  );
  require(
    await aBook.getRentalAvailability(intent),
    'Android sees released dates',
  );
  stdout.writeln(
    'PASS Flutter transport: cancellation on iOS visible on Android, inventory released',
  );
  await ios.session.logout(i.token);
  require(
    await ios.session.identity(i.token, platform: 'ios') == null,
    'signed out iOS',
  );
  require(
    await android.session.identity(a.token, platform: 'android') != null,
    'Android stays signed in',
  );
  await browser('cancelled', id, intent);
  final another = await login(ios);
  if (args.contains('--browser')) {
    // The browser rebooks the dates released by iOS. Both app transports
    // should see the new row, distinct from the cancelled Android request.
    final androidHistory = BookingHistoryClient(
      android.booking(a.token),
      isCurrent: () => true,
    );
    final webRows = (await androidHistory.listReservations())['rows'] as List;
    require(webRows.length == 2, 'one new web booking');
    final webRow =
        webRows.singleWhere((row) => row['platform'] == 'web') as Json;
    require(
      webRow['status'] == 'pending' &&
          webRow['totalMinor'] == aQuote.totalMinor,
      'web reservation in Android history',
    );
    final fromWeb = terms(webRow['id'] as String);
    final backOnIos = QuotedBookingClient(ios.booking(another.token));
    require(
      !await backOnIos.getRentalAvailability(fromWeb),
      'iOS sees the new hold',
    );
    final cancelled = await aBook.cancel(
      fromWeb,
      expectedTotalMinor: aQuote.totalMinor,
    );
    require(
      cancelled['status'] == 'cancelled',
      'Android cancels web reservation',
    );
    require(
      await backOnIos.getRentalAvailability(fromWeb),
      'dates released again',
    );
    await browser('web-cancelled', fromWeb.id);
    stdout.writeln(
      'PASS website books released dates, Android cancels, iOS confirms availability',
    );
  }
  await android.session.logoutAll(a.token);
  require(
    await ios.session.identity(another.token, platform: 'ios') == null,
    'global logout iOS',
  );
  require(
    await android.session.identity(a.token, platform: 'android') == null,
    'global logout Android',
  );
  try {
    await aBook.getRentalAvailability(intent);
    throw StateError('booking allowed after logout-all');
  } on SessionRejected {
    await browser('signed-out');
    stdout.writeln(
      'PASS Flutter transport: device logout, account-wide logout, booking rejected after revocation',
    );
  }
}
