"""Android-only Flutter Drive exercise against a local test fixture.

Android runs twice on one clean emulator. The app’s Dart client uses
the iOS test identity between these launches. No iOS app or real site runs.
"""
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import shared_d1_device_runner as adapter
from loopback_booking_check import ACCOUNT, check, environment, observe


def log_stages(log):
    """Restrict captured Flutter output to fixed labels, even for failed tests."""
    size = log.seek(0, os.SEEK_END)
    log.seek(max(0, size - 4 * 1024 * 1024))
    output = log.read().decode('utf-8', errors='replace')
    labels = set(adapter.probe_log_categories(output))
    for needle, label in (
        ('HandshakeException', 'https'),
        ('SocketException', 'socket'),
        ('TrailError', 'application'),
        ('PlatformException', 'platform'),
        ('invalid_shared_d1_driver_evidence', 'driver_evidence'),
        ('Application did not reach the expected state', 'ui_wait'),
        ('would not hit test', 'tap'),
        ('TestFailure', 'expectation'),
        ('overflowed by', 'layout'),
        ('Unhandled exception', 'uncaught'),
        ('Lost connection to device', 'device_lost'),
        ('BT_SHARED_D1_DEVICE_UI_PASS:', 'ui_finished'),
    ):
        if needle in output:
            labels.add(label)
    # The source locations refer only to integration_test/shared_d1_ui_test.dart.
    for frame in re.finditer(r'\bshared_d1_ui_test\.dart[: \t]+([0-9]{1,3})\b', output):
        line = int(frame[1])
        for limit, label in ((88, 'fixture'), (118, 'sign_in'), (129, 'quote'),
                             (134, 'acknowledge'), (142, 'return_to_fleet'),
                             (178, 'history'), (190, 'calendar'), (203, 'sign_out'),
                             (218, 'teardown'), (228, 'navigation'),
                             (250, 'login_dialog'), (265, 'history_control')):
            if line <= limit:
                labels.add(label)
                break
    return sorted(labels) or ['empty' if not size else 'unclassified']


def drive(phase, manifest):
    """Use a platform-only build record exclusively for this Android test."""
    check(sys.platform.startswith('linux') and phase in ('create', 'verify'))
    check(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1')
    serial = os.environ['BT_SHARED_D1_ANDROID_SERIAL']
    check(serial == 'emulator-5554')
    prepared = Path(os.environ['BT_SHARED_D1_PREPARED_DIR'])
    plan = adapter.read_prepared(prepared, adapter.source_head(), 'android')
    nonce = plan['android-' + phase]
    binary = adapter.prepared_binary(prepared, 'android', phase)
    payload, port = adapter.read_manifest(manifest, 'android')
    adb = ['adb', '-s', serial]
    package = adapter.ANDROID
    check(adapter.output(adb + ['shell', 'getprop', 'ro.kernel.qemu']) == '1')
    installed = adapter.run(adb + ['shell', 'pm', 'list', 'packages', package]).stdout
    check(('package:' + package in installed.decode().splitlines()) == (phase == 'verify'))
    args = ['flutter', 'drive', '--debug', '--keep-app-running', '--no-pub',
            '--device-id', serial, '--driver', 'tool/shared_d1_driver.dart',
            '--target', 'integration_test/shared_d1_ui_test.dart',
            f'--use-application-binary={binary}'] + adapter.defines(phase, nonce)
    stem = 'beartrail-shared-d1-' + nonce
    endpoint = f'tcp:{port}'
    run_as = adb + ['shell', 'run-as', package]
    pidof = adb + ['shell', 'pidof', package]
    adapter.run(adb + ['reverse', '--no-rebind', endpoint, endpoint])
    try:
        with tempfile.TemporaryFile() as log:
            process = subprocess.Popen(args, cwd=adapter.ROOT, stdout=log,
                                       stderr=subprocess.STDOUT, start_new_session=True)
            try:
                print('BT_ANDROID_LOOPBACK_START ' + phase, flush=True)
                deadline = time.monotonic() + 780
                while time.monotonic() < deadline and process.poll() is None:
                    ready = adapter.android_ready_location({
                        folder: adapter.output(run_as + ['cat', f'{folder}/{stem}.ready'])
                        for folder in adapter.ANDROID_TEMP_DIRS
                    })
                    if ready and adapter.output(pidof) == ready[1]:
                        folder, pid = ready
                        break
                    time.sleep(0.5)
                else:
                    raise RuntimeError('readiness')
                print('BT_ANDROID_LOOPBACK_PID_VERIFIED', flush=True)
                path = f'{folder}/{stem}'
                install = (f"run-as {package} sh -c 'umask 077; "
                           f"cat > {path}.partial && mv {path}.partial {path}.json'")
                adapter.run(adb + ['shell', '-T', install], data=payload)
                print('BT_ANDROID_LOOPBACK_INJECTED', flush=True)
                check(process.wait(timeout=max(1, deadline - time.monotonic())) == 0)
                log.seek(0)
                actual = adapter.driver_pid(log.read().decode(errors='replace'), nonce,
                                            'android', phase)
                check(actual == pid == adapter.output(pidof))
                print('BT_ANDROID_LOOPBACK_DRIVER_PASS ' + phase, flush=True)
                return pid
            except Exception:
                print('BT_ANDROID_LOOPBACK_DIAG ' + ','.join(log_stages(log)), flush=True)
                raise
            finally:
                adapter.stop_drive(process)
    finally:
        try:
            adapter.run(adb + ['shell', 'am', 'force-stop', package], check=False)
            adapter.run(run_as + ['rm', '-f', *[
                f'{folder}/{stem}.{suffix}' for folder in adapter.ANDROID_TEMP_DIRS
                for suffix in ('ready', 'json', 'partial')]], check=False)
        finally:
            adapter.run(adb + ['reverse', '--remove', endpoint])


def simulated_ios(state, root, api, booking):
    """Mobile-shaped HTTPS requests with the fixture's independent test identity."""
    trust = ssl.create_default_context(cafile=str(root / 'CA'))
    token = state.tokens['ios']

    def call(action, data=None):
        path = '/api/client/session/' + action if data is None else '/api/booking'
        body = b'' if data is None else json.dumps({'action': action, 'input': data}).encode()
        request = Request(api + path, data=body, headers={
            'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json'})
        with urlopen(request, context=trust, timeout=10) as response:
            return None if response.status == 204 else json.load(response)

    check(call('identity') == dict(accountId=ACCOUNT, platform='ios', expiresAt=state.expiry))
    key = {'id': booking}
    row = call('getReservation', key)
    check(row['status'] == 'pending' and row['platform'] == 'android')
    check(call('listReservations', {'cursor': None}) == {'rows': [row], 'nextCursor': None})
    check(call('getRentalAvailability', state.dates)['available'] is False)
    check(call('cancelReservation', key) == {'cancelled': True})
    after = call('getReservation', key)
    check(after['cancelledAt'] is not None and
          after == dict(row, status='cancelled', cancelledAt=after['cancelledAt']))
    check(call('getRentalAvailability', state.dates)['available'] is True)
    check(call('logout') is None)
    try:
        call('identity')
    except HTTPError as error:
        check(error.code == 401)
    else:
        raise AssertionError('revocation')


def device_phase(state, root, phase):
    start = len(state.events)
    try:
        pid = drive(phase, root / 'android')
    finally:
        accepted = ('identity', 'getRentalCalendar', 'getRentalAvailability', 'quoteRental',
                    'reserveRental', 'getReservation', 'listReservations', 'logout')
        events = [action for who, action in state.events[start:] if who == 'android']
        print('BT_ANDROID_LOOPBACK_API ' + ','.join(e for e in events if e in accepted),
              flush=True)
    check(state.errors == 0 and state.row)
    check({'identity', 'listReservations', 'getRentalCalendar'} <= set(events))
    check(events.count('reserveRental') == int(phase == 'create'))
    check(events.count('logout') == int(phase == 'verify'))
    return pid


def dart_cancellation(state, root):
    # The validated synthetic manifest only travels through the subprocess pipe.
    payload, _ = adapter.read_manifest(root / 'ios', 'ios')
    result = subprocess.run(['dart', 'tool/ios_role_booking_check.dart'],
                            input=payload, cwd=adapter.ROOT, capture_output=True, timeout=75)
    check(result.returncode == 0 and b'BT_IOS_ROLE_DART_CLIENT_PASS' in result.stdout)
    check(state.errors == 0 and state.row['status'] == 'cancelled')
    check(state.events.count(('ios', 'cancelReservation')) == 1)
    check(state.events.count(('ios', 'getRentalCalendar')) == 2)
    check(state.events.count(('ios', 'listReservations')) == 2)
    check('ios' not in state.tokens)
    print('BT_IOS_ROLE_DART_CLIENT_PASS on host, no iOS simulator', flush=True)


def scenario():
    with environment() as (state, root, api, web):
        first = device_phase(state, root, 'create')
        check(set(state.tokens) == {'android', 'ios'})
        booking = state.row['id']
        observe(web, booking, state.dates, 'pending')
        dart_cancellation(state, root)
        observe(web, booking, state.dates, 'cancelled')
        second = device_phase(state, root, 'verify')
        check(first != second and not state.tokens and state.errors == 0)
        check(state.events.count(('android', 'reserveRental')) == 1)
        check(state.events.count(('ios', 'cancelReservation')) == 1)
        check(state.row['id'] == booking and state.row['status'] == 'cancelled')
    print('BT_ANDROID_LOOPBACK_PASS Android create and restore, Chrome, Dart iOS role')


def self_test(dart=False):
    with tempfile.TemporaryFile() as log:
        check(log_stages(log) == ['empty'])
        log.write(b'private/sample shared_d1_ui_test.dart:132:7\nTrailError\n')
        check(log_stages(log) == ['acknowledge', 'application'])
    with environment() as (state, root, api, web):
        terms = dict(state.dates, id='synthetic-example')
        state.rpc('android', 'quoteRental', terms)
        state.rpc('android', 'reserveRental', dict(terms, acceptedCurrency='KGS',
                                                   acceptedTotalMinor=30000))
        if dart:
            dart_cancellation(state, root)
        else:
            simulated_ios(state, root, api, terms['id'])
        check(state.row['status'] == 'cancelled' and state.errors == 0)
        check(set(state.tokens) == {'android'})
        check(state.events.count(('ios', 'cancelReservation')) == 1)
    print('BT_ANDROID_LOOPBACK_FIXTURE_ONLY_PASS no mobile app')


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['--device']:
            scenario()
        elif sys.argv[1:] == ['--dart-test']:
            self_test(dart=True)
        elif sys.argv[1:] == ['--self-test']:
            self_test()
        else:
            raise SystemExit(2)
    except Exception:
        print('BT_ANDROID_LOOPBACK_FAIL', file=sys.stderr)
        raise SystemExit(1)
