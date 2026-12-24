import 'dart:convert';
import 'dart:io';

import 'quoted_booking.dart';

import 'engine.dart';

class SessionRejected extends TrailError {
  const SessionRejected() : super('sessionEnded');
}

/// One transport per authenticated session.
class QuotedBookingHttp {
  QuotedBookingHttp(
    Uri endpoint,
    String token, {
    HttpClient Function()? createClient,
  }) : _endpoint = endpoint,
       _token = token,
       _createClient = createClient ?? HttpClient.new {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.path != '/api/booking' ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw ArgumentError('Invalid booking endpoint');
    }
    if (token.isEmpty ||
        token.length > 4096 ||
        RegExp(r'[^A-Za-z0-9._~-]').hasMatch(token)) {
      throw ArgumentError('Invalid booking session');
    }
  }

  final Uri _endpoint;
  final String _token;
  final HttpClient Function() _createClient;
  static const _timeout = Duration(seconds: 20);
  static const _maxRequest = 4096;
  static const _maxResponse = 64 * 1024;

  static const _rental = {'id', 'carId', 'startDay', 'endDay'};
  static const _acceptance = {'acceptedTotalMinor', 'acceptedCurrency'};
  static const _fields = <String, Set<String>>{
    'listVehicles': <String>{},
    'getRentalAvailability': {'carId', 'startDay', 'endDay'},
    'getRentalCalendar': {'carId', 'startDay', 'endDay'},
    'quoteRental': _rental,
    'reserveRental': {..._rental, ..._acceptance},
    'getReservation': {'id'},
    'abandonReservation': {'id'},
    'cancelReservation': {'id'},
    'listReservations': {'cursor'},
  };

  /// Only the supported quoted booking and read-only history commands.
  /// Never infer absence from HTTP errors or repeat a write automatically.
  Future<BookingJson> call(String action, BookingJson input) async {
    final fields = _fields[action];
    if (fields == null ||
        input.length != fields.length ||
        !input.keys.every(fields.contains)) {
      throw StateError('invalid_booking_request');
    }
    final body = utf8.encode(jsonEncode({'action': action, 'input': input}));
    if (body.length > _maxRequest) {
      throw StateError('invalid_booking_request');
    }
    final client = _createClient()..connectionTimeout = _timeout;
    try {
      return await _exchange(client, body).timeout(_timeout);
    } on TrailError {
      rethrow;
    } catch (_) {
      // Never expose remote bodies, tokens or connection details to the UI.
      // All transport failures are ambiguous for recovery purposes.
      throw StateError('booking_transport_failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<BookingJson> _exchange(HttpClient client, List<int> body) async {
    final request = await client.postUrl(_endpoint);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    if (response.statusCode == HttpStatus.unauthorized) {
      throw const SessionRejected();
    }
    if (response.statusCode == HttpStatus.conflict) {
      throw const TrailError('bookingConflict');
    }
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != 'application/json' ||
        response.contentLength > _maxResponse) {
      throw StateError('invalid_booking_response');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > _maxResponse) {
        throw StateError('invalid_booking_response');
      }
      bytes.addAll(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic> || decoded.containsKey('error')) {
      throw StateError('invalid_booking_response');
    }
    return decoded;
  }
}
