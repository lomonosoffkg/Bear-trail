"""Single-host Flutter and browser contract test with disposable loopback data.

BT_LOCAL_D1=1 runs the public contract against a single local Miniflare D1
database. Otherwise storage is in memory. No cloud resources or real accounts.
"""
import base64
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import shared_d1_device_runner as adapter

HERE = Path(__file__).resolve().parent
ACCOUNT = 'synthetic-cookie-browser'
CAR = 'cookie-browser-car'
HOST = '127.0.0.1'


def check(value):
    if not value:
        raise ValueError('contract check failed')


class Fixture:
    def __init__(self):
        now = datetime.now(timezone(timedelta(hours=6)))
        first = date(now.year + (now.month == 12), now.month % 12 + 1, 10)
        self.dates = dict(carId=CAR, startDay=first.isoformat(),
                          endDay=(first + timedelta(days=3)).isoformat())
        self.tokens = {name: secrets.token_hex(32) for name in ('android', 'ios')}
        self.expiry = int(time.time() * 1000) + 45 * 60 * 1000
        self.lock = threading.Lock()
        self.quote = self._row = None
        self.events = []
        self.errors = 0

    @property
    def row(self):
        return self._row

    def insert(self, row):
        self._row = row

    def cancel(self, booking, at):
        check(self.row['id'] == booking)
        self.row.update(status='cancelled', cancelledAt=at)

    def free(self, day):
        return not (self.row and self.row['status'] == 'pending' and
                    self.row['startDay'] <= day < self.row['endDay'])

    def calendar(self, data):
        check(set(data) == set(self.dates) and data['carId'] == CAR)
        start, end = map(date.fromisoformat, (data['startDay'], data['endDay']))
        count = (end - start).days
        check(1 <= count <= 31)
        keys = [(start + timedelta(days=i)).isoformat() for i in range(count)]
        return [{'day': day, 'available': self.free(day)} for day in keys]

    def rpc(self, platform, action, data):
        if action == 'getRentalCalendar':
            return {'days': self.calendar(data)}
        if action == 'getRentalAvailability':
            check(data == self.dates)
            return {'available': all(d['available'] for d in self.calendar(data))}
        if action == 'listReservations':
            check(data == {'cursor': None})
            return {'rows': [self.row.copy()] if self.row else [], 'nextCursor': None}
        if action == 'quoteRental':
            check(platform == 'android' and self.row is None and self.quote is None)
            check(re.fullmatch(r'[a-zA-Z0-9_-]{1,128}', data['id']))
            check(data == dict(self.dates, id=data['id']))
            self.quote = data.copy()
            self.quote_expiry = int(time.time()) + 300
            return dict(id=data['id'], totalMinor=30000, dailyRateMinor=10000,
                        currency='KGS', policyRevision=1, expiresAt=self.quote_expiry)
        if action == 'reserveRental':
            check(platform == 'android' and self.quote and self.row is None)
            check(time.time() < self.quote_expiry)
            check(data == dict(self.quote, acceptedTotalMinor=30000, acceptedCurrency='KGS'))
            self.insert(dict(self.quote, platform=platform, routeId=None, status='pending',
                            dailyRateMinor=10000, totalMinor=30000, currency='KGS',
                            cancelledAt=None))
            return {'accepted': True}
        check(self.row and data == {'id': self.row['id']})
        if action == 'getReservation':
            return self.row.copy()
        check(action == 'cancelReservation' and platform == 'ios'
              and self.row['status'] == 'pending')
        self.cancel(data['id'], int(time.time() * 1000))
        return {'cancelled': True}

    def dispatch(self, path, auth, body):
        platform = next((name for name, token in self.tokens.items()
                         if auth == 'Bearer ' + token), None)
        if not platform or time.time() * 1000 >= self.expiry:
            return 401, {'error': 'unauthenticated'}
        if path == '/api/client/session/identity' and not body:
            self.events.append((platform, 'identity'))
            return 200, dict(accountId=ACCOUNT, platform=platform, expiresAt=self.expiry)
        if path == '/api/client/session/logout' and not body:
            self.events.append((platform, 'logout'))
            del self.tokens[platform]
            return 204, None
        check(path == '/api/booking')
        request = json.loads(body)
        check(set(request) == {'action', 'input'} and isinstance(request['input'], dict))
        action = request['action']
        result = self.rpc(platform, action, request['input'])
        self.events.append((platform, action))
        return 200, result


class D1Fixture(Fixture):
    def __init__(self, process):
        super().__init__()
        self.process = process

    def query(self, op, **values):
        self.process.stdin.write(json.dumps(dict(op=op, **values)) + '\n')
        self.process.stdin.flush()
        return json.loads(self.process.stdout.readline())

    @property
    def row(self):
        return self.query('read')

    def insert(self, row):
        check(self.query('create', row=row) == row)
        print('BT_D1_INSERT_PASS pending', flush=True)

    def cancel(self, booking, at):
        before = self.row
        check(before['id'] == booking and before['status'] == 'pending')
        check(self.query('cancel', id=booking, at=at) ==
              dict(before, status='cancelled', cancelledAt=at))
        print('BT_D1_UPDATE_PASS cancelled', flush=True)


@contextmanager
def storage():
    if os.environ.get('BT_LOCAL_D1') != '1':
        yield Fixture()
        return
    with subprocess.Popen(['node', str(HERE / 'booking_d1.cjs')], text=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            state = D1Fixture(process)
            check(state.row is None)
            print('BT_MINIFLARE_D1_EMPTY_PASS', flush=True)
            yield state
        finally:
            process.stdin.close()
            try:
                check(process.wait(timeout=15) == 0)
            except subprocess.TimeoutExpired:
                process.kill()
                raise


# Independent, read-only loopback page. Only the synthetic row and calendar
# are exposed. Native test credentials are never sent to the browser.
PAGE = b"""<!doctype html><meta charset=utf-8><title>Test booking</title>
<output></output><script>
fetch('/view', {cache:'no-store'}).then(r => r.json()).then(({rows, days}) => {
  if (rows.length !== 1 || days.length !== 3) throw Error('unexpected size');
  const r = rows[0];
  document.querySelector('output').textContent =
    [r.id, r.carId, r.startDay, r.endDay, r.platform, r.totalMinor, r.currency,
     r.status, days.map(d => d.available ? '1':'0').join('')].join('|');
});
</script>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, value=None):
        html = isinstance(value, bytes)
        body = value if html else json.dumps(value).encode() if value is not None else b''
        self.send_response(status)
        self.send_header('Content-Type', 'text/html' if html else 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store, private')
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.server.web and self.path == '/':
            return self.send(200, PAGE)
        if self.server.web and self.path == '/view':
            state = self.server.state
            with state.lock:
                result = state.rpc('web', 'listReservations', {'cursor': None})
                result['days'] = state.calendar(state.dates)
            return self.send(200, result)
        self.send(404)

    def do_POST(self):
        if self.server.web:
            return self.send(405)
        state = self.server.state
        try:
            size = int(self.headers.get('Content-Length', '0'))
            check(0 <= size <= 4096)
            body = self.rfile.read(size)
            with state.lock:
                code, result = state.dispatch(self.path, self.headers.get('Authorization'), body)
        except Exception:
            state.errors += 1
            code, result = 400, {'error': 'bad_request'}
        self.send(code, result)


@contextmanager
def serve(state, context=None):
    with ThreadingHTTPServer((HOST, 0), Handler) as server:
        server.state = state
        server.web = context is None
        if context:
            server.socket = context.wrap_socket(server.socket, server_side=True)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield ('https' if context else 'http') + f'://{HOST}:{server.server_port}'
        finally:
            server.shutdown()
            worker.join()


@contextmanager
def environment():
    with tempfile.TemporaryDirectory(prefix='bt-loopback-') as tmp:
        root = Path(tmp)
        tls = root / 'tls.json'
        subprocess.run([sys.executable, str(HERE / 'generate_native_ci_tls.py'), str(tls)],
                       check=True, timeout=40, capture_output=True)
        values = json.loads(tls.read_text())
        for name in ('CA', 'KEY', 'CERT'):
            pem = root / name
            pem.touch(mode=0o600)
            pem.write_bytes(base64.b64decode(values['BEAR_CI_TLS_' + name]))
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(root / 'CERT', root / 'KEY')
        with storage() as state, serve(state, context) as api, serve(state) as web:
            for name, token in state.tokens.items():
                file = root / name
                file.touch(mode=0o600)
                file.write_text(json.dumps(dict(
                    fixture='beartrail-local-d1-ui-v1', accountId=ACCOUNT, carId=CAR,
                    origin=api, token=token, platform=name, expiresAt=state.expiry,
                    caPemBase64=values['BEAR_CI_TLS_CA'])))
                adapter.read_manifest(file, name)
            yield state, root, api, web


def observe(web, booking, dates, status):
    with tempfile.TemporaryDirectory(prefix='bt-chrome-') as profile:
        chrome = os.environ['BT_TEST_CHROME']
        result = subprocess.run([chrome, '--headless', '--disable-background-networking',
                                 '--no-first-run', '--no-default-browser-check',
                                 '--user-data-dir=' + profile, '--virtual-time-budget=5000',
                                 '--dump-dom', web + '/'], check=True, capture_output=True,
                                text=True, timeout=60)
        expected = '|'.join([booking, CAR, dates['startDay'], dates['endDay'], 'android',
                             '30000', 'KGS', status, '000' if status == 'pending' else '111'])
        check(re.findall(r'<output>([^<]+)</output>', result.stdout) == [expected])
        print('BT_LOOPBACK_BROWSER_PASS ' + status, flush=True)


def devices():
    check(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1')
    check(sys.platform == 'darwin')
    with environment() as (state, root, _, web):
        android_pid = booking = None
        for platform, phase in adapter.PHASES:
            start = len(state.events)
            print('BT_LOOPBACK_BEGIN ' + phase, flush=True)
            try:
                pid = adapter.execute(platform, phase, root / platform)
            except Exception:
                # Only static event names, no payloads, test IDs or device logs.
                events = [action for who, action in state.events[start:] if who == platform]
                print('BT_LOOPBACK_DEVICE_STOP ' + phase + ' ' + ','.join(events),
                      flush=True)
                raise
            actions = [action for who, action in state.events[start:] if who == platform]
            check(state.errors == 0 and state.row and 'identity' in actions)
            check('listReservations' in actions and 'getRentalCalendar' in actions)
            check(actions.count('reserveRental') == int(phase == 'create'))
            check(actions.count('cancelReservation') == int(phase == 'cancel'))
            if phase == 'create':
                android_pid, booking = pid, state.row['id']
                check(set(state.tokens) == {'android', 'ios'})
            else:
                check('logout' in actions and platform not in state.tokens)
            if phase == 'verify':
                check(android_pid != pid and not state.tokens)
            status = 'pending' if phase == 'create' else 'cancelled'
            check(state.row['id'] == booking and state.row['status'] == status)
            observe(web, booking, state.dates, status)
            print('BT_BOOKING_UI_PASS ' + platform + ' ' + phase, flush=True)
    print('BT_LOOPBACK_BOOKING_PASS Android create, iOS cancel, Android restore, browser reads')


def self_test():
    with environment() as (state, root, api, web):
        trust = ssl.create_default_context(cafile=str(root / 'CA'))
        keys = state.tokens.copy()

        def call(who, action, data=None):
            session = action in ('identity', 'logout')
            path = '/api/client/session/' + action if session else '/api/booking'
            body = b'' if session else json.dumps({'action': action, 'input': data}).encode()
            request = Request(api + path, data=body, headers={
                'Authorization': 'Bearer ' + keys[who], 'Content-Type': 'application/json'})
            with urlopen(request, context=trust, timeout=5) as response:
                return json.load(response) if response.status != 204 else None

        def denied(who, action, data, status):
            try:
                call(who, action, data)
            except HTTPError as error:
                check(error.code == status)
            else:
                raise AssertionError('unexpected success')

        def view():
            with urlopen(web + '/view', timeout=5) as response:
                return json.load(response)

        for who in keys:
            check(call(who, 'identity')['platform'] == who)
        check(view()['rows'] == [])
        offer = dict(state.dates, id='test-1')
        check(call('android', 'quoteRental', offer)['totalMinor'] == 30000)
        accepted = dict(offer, acceptedCurrency='KGS', acceptedTotalMinor=30000)
        denied('android', 'reserveRental', dict(accepted, acceptedTotalMinor=1), 400)
        check(call('android', 'reserveRental', accepted)['accepted'])
        denied('android', 'reserveRental', accepted, 400)
        check(call('ios', 'listReservations', {'cursor': None})['rows'] == view()['rows'])
        check(not any(day['available'] for day in view()['days']))
        check(not call('ios', 'getRentalAvailability', state.dates)['available'])
        check(call('ios', 'cancelReservation', {'id': offer['id']})['cancelled'])
        denied('ios', 'cancelReservation', {'id': offer['id']}, 400)
        call('ios', 'logout')
        denied('ios', 'identity', None, 401)
        check(call('android', 'getReservation', {'id': offer['id']}) == view()['rows'][0])
        check(view()['rows'][0]['status'] == 'cancelled')
        check(all(day['available'] for day in view()['days']))
        check(call('android', 'getRentalAvailability', state.dates)['available'])
        call('android', 'logout')
        denied('android', 'identity', None, 401)
        check(not state.tokens and state.errors == 3)
    print('BT_LOOPBACK_FIXTURE_PASS synthetic HTTP clients only')


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['--self-test']:
            self_test()
        elif sys.argv[1:] == ['--devices']:
            devices()
        else:
            raise SystemExit(2)
    except Exception as error:
        print('BT_LOOPBACK_FAIL ' + type(error).__name__, file=sys.stderr)
        raise SystemExit(1)
