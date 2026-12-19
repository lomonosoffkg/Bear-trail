import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bear_trail/core/quoted_booking_http.dart';
import 'package:flutter_test/flutter_test.dart';

class _Headers implements HttpHeaders {
  final values = <String, Object>{};
  @override
  ContentType? contentType = ContentType.json;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.chunks, {this.statusCode = 200, this.contentLength = -1});
  final List<List<int>> chunks;
  @override
  final int statusCode;
  @override
  final int contentLength;
  @override
  final headers = _Headers();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable(chunks).listen(
    onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.response);
  final _Response response;
  @override
  final _Headers headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  int contentLength = -1;
  final bytes = <int>[];
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async => response;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  _Client(_Response response) : request = _Request(response);
  final _Request request;
  Uri? posted;
  int calls = 0;
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    posted = url;
    calls++;
    return request;
  }
  @override
  void close({bool force = false}) {
    closed = force;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  final endpoint = Uri.parse('https://booking.test/api/booking');
  const token = 'synthetic-session';
  const input = {'id': 'rental-1'};

  QuotedBookingHttp transport(_Client client) =>
      QuotedBookingHttp(endpoint, token, createClient: () => client);

  test('inventory only sends dates and a vehicle under the bound session', () async {
    final client = _Client(_Response([utf8.encode('{"available":false}')]));
    final http = transport(client);
    const range = {
      'carId': 'sync-car',
      'startDay': '2027-08-10',
      'endDay': '2027-08-13',
    };
    const action = 'getRentalAvailability';
    for (final key in ['id', 'actorId', 'platform', 'routeId']) {
      await expectLater(http.call(action, {...range, key: 'other'}), throwsStateError);
    }
    expect(client.calls, 0);
    expect(await http.call(action, range), {'available': false});
    expect(jsonDecode(utf8.decode(client.request.bytes)), {
      'action': action,
      'input': range,
    });
    expect(client.request.headers.values[HttpHeaders.authorizationHeader],
        'Bearer synthetic-session');
    expect(client.calls, 1);
    expect(client.closed, isTrue);
  });

  test('calendar accepts only the three inventory fields', () async {
    final client = _Client(_Response([utf8.encode('{"days":[]}')]));
    final http = transport(client);
    const range = {
      'carId': 'sync-car',
      'startDay': '2027-08-01',
      'endDay': '2027-09-01',
    };
    const action = 'getRentalCalendar';
    for (final key in ['id', 'actorId', 'platform', 'routeId']) {
      await expectLater(http.call(action, {...range, key: 'other'}), throwsStateError);
    }
    expect(client.calls, 0);
    expect(await http.call(action, range), {'days': []});
    expect(jsonDecode(utf8.decode(client.request.bytes)), {
      'action': action,
      'input': range,
    });
    expect(client.request.followRedirects, isFalse);
    expect(client.calls, 1);
    expect(client.closed, isTrue);
  });

  test('exact POST envelope and immutable bearer, no redirects', () async {
    final client = _Client(_Response([utf8.encode('{"status":"pending"}')]));
    final result = await transport(client).call('getReservation', input);
    expect(result, {'status': 'pending'});
    expect(client.posted, endpoint);
    expect(client.request.headers.values[HttpHeaders.authorizationHeader],
        'Bearer synthetic-session');
    expect(client.request.headers.contentType?.mimeType, 'application/json');
    expect(client.request.followRedirects, isFalse);
    expect(jsonDecode(utf8.decode(client.request.bytes)),
        {'action': 'getReservation', 'input': input});
    expect(client.request.contentLength, client.request.bytes.length);
    expect(client.calls, 1);
    expect(client.closed, isTrue);
  });

  test('rejects insecure endpoints and header injection before networking', () {
    for (final url in [
      'http://booking.test/api/booking',
      'https://user@booking.test/api/booking',
      'https://booking.test/api/booking?x=1',
      'https://booking.test/api/booking#x',
      'https://booking.test/legacy',
    ]) {
      expect(() => QuotedBookingHttp(Uri.parse(url), token), throwsArgumentError);
    }
    expect(() => QuotedBookingHttp(endpoint, 'bad\nheader'), throwsArgumentError);
  });

  test('rejects legacy and administrative commands and actor overrides', () async {
    final client = _Client(_Response([]));
    final http = transport(client);
    for (final action in ['book', 'bookRoute', 'cancel', 'admin']) {
      await expectLater(http.call(action, input), throwsStateError);
    }
    await expectLater(http.call('getReservation', {...input, 'actorId': 'other'}),
        throwsStateError);
    await expectLater(http.call('getReservation', {'id': List.filled(4096, 'x').join()}),
        throwsStateError);
    expect(client.calls, 0);
  });

  test('cancellation sends only original ID, without actor override', () async {
    final client = _Client(_Response([utf8.encode('{"cancelled":true}')]));
    final http = transport(client);
    await expectLater(
      http.call('cancelReservation', {...input, 'actorId': 'other'}),
      throwsStateError,
    );
    expect(client.calls, 0);
    expect(await http.call('cancelReservation', input), {'cancelled': true});
    expect(jsonDecode(utf8.decode(client.request.bytes)), {
      'action': 'cancelReservation',
      'input': input,
    });
    expect(client.calls, 1);
    expect(client.closed, isTrue);
  });

  test('history permits only the cursor envelope', () async {
    final client = _Client(_Response([utf8.encode('{"rows":[],"nextCursor":null}')]));
    final http = transport(client);
    await expectLater(http.call('listReservations', {'cursor': null, 'actorId': 'other'}), throwsStateError);
    expect(client.calls, 0);
    expect(await http.call('listReservations', {'cursor': null}), {'rows': [], 'nextCursor': null});
    expect(jsonDecode(utf8.decode(client.request.bytes)), {
      'action': 'listReservations', 'input': {'cursor': null},
    });
    expect(client.calls, 1);
  });

  test('redirect and error statuses fail closed without retry or body leak', () async {
    for (final status in [302, 401, 404, 409, 503]) {
      final client = _Client(_Response([utf8.encode('{"error":"private"}')],
          statusCode: status));
      await expectLater(transport(client).call('abandonReservation', input),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              'booking_transport_failed')));
      expect(client.calls, 1);
      expect(client.closed, isTrue);
    }
  });

  test('rejects malformed, wrong-type and oversized response streams', () async {
    for (final response in [
      _Response([utf8.encode('[]')]),
      _Response([utf8.encode('{')]),
      _Response([utf8.encode('{"error":"unexpected"}')]),
      _Response([List<int>.filled(65537, 32)]),
      _Response([], contentLength: 65537),
      _Response([utf8.encode('{}')])..headers.contentType = ContentType.html,
    ]) {
      final client = _Client(response);
      await expectLater(transport(client).call('getReservation', input),
          throwsStateError);
      expect(client.calls, 1);
      expect(client.closed, isTrue);
    }
  });
}
