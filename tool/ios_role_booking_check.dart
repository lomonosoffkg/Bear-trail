// Run the app's Dart clients on a test host with a disposable iOS session.
// This checks the protocol, not the iOS simulator or the Apple Keychain.
import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/booking_history.dart';
import 'package:bear_trail/core/native_session_http.dart';
import 'package:bear_trail/core/quoted_booking.dart';
import 'package:bear_trail/core/quoted_booking_http.dart';

void require(bool condition) {
  if (!condition) throw StateError('invalid_test_state');
}

Future<void> exercise() async {
  final raw = await stdin.transform(utf8.decoder).join();
  require(raw.length <= 16384);
  final data = jsonDecode(raw) as Map<String, dynamic>;
  final origin = Uri.parse(data['origin'] as String);
  require(data['fixture'] == 'beartrail-local-d1-ui-v1' &&
      data['platform'] == 'ios' &&
      data['accountId'] == 'synthetic-cookie-browser' &&
      data['carId'] == 'cookie-browser-car' &&
      origin.toString() == 'https://127.0.0.1:${origin.port}' &&
      origin.port >= 1024 && origin.port <= 65535);
  final trust = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(base64Decode(data['caPemBase64'] as String));
  HttpClient connect() =>
      HttpClient(context: trust)..findProxy = (_) => 'DIRECT';
  final session = NativeSessionHttp(origin, createClient: connect);
  final token = data['token'] as String;
  final identity = await session.identity(
    token, platform: 'ios', expiresAt: data['expiresAt'] as int,
  );
  require(identity?.accountId == data['accountId']);
  final send = QuotedBookingHttp(
    origin.replace(path: '/api/booking'), token, createClient: connect,
  ).call;
  var loggedIn = true;
  bool current() => loggedIn &&
      DateTime.now().millisecondsSinceEpoch < identity!.expiresAt;
  final history = BookingHistoryClient(send, isCurrent: current);
  Future<BookingJson> row() async {
    final page = await history.listReservations();
    require(page['nextCursor'] == null);
    return (page['rows'] as List<BookingJson>).single;
  }
  final before = await row();
  require(before['platform'] == 'android' && before['status'] == 'pending' &&
      before['carId'] == data['carId'] && before['totalMinor'] == 30000 &&
      before['currency'] == 'KGS');
  Future<void> calendar(bool released) async {
    final snapshot = await QuotedBookingClient(send).getRentalCalendar(
      carId: before['carId'] as String,
      startDay: before['startDay'] as String,
      endDay: before['endDay'] as String,
    );
    require(snapshot.length == 3 && snapshot.values.every((v) => v == released));
  }
  await calendar(false);
  final cancellation = BookingHistoryCancellation(
    send, selected: before, isCurrent: current,
  );
  require(!cancellation.canCancel);
  require((await cancellation.inspect())['status'] == 'pending');
  require(cancellation.canCancel);
  final result = await cancellation.cancelConfirmed();
  require(!cancellation.canCancel && result['status'] == 'cancelled');
  final after = await row();
  require(before['id'] == after['id'] && after['status'] == 'cancelled');
  await calendar(true);
  await session.logout(token);
  loggedIn = false;
  require(await session.identity(token, platform: 'ios') == null);
}

Future<void> main() async {
  try {
    await exercise();
    stdout.writeln('BT_IOS_ROLE_DART_CLIENT_PASS');
  } catch (_) {
    stderr.writeln('BT_IOS_ROLE_DART_CLIENT_FAIL');
    exitCode = 1;
  }
}
