"""iOS simulator cancels a synthetic Android HTTP client's loopback reservation.

No Android app runs here. The separate dual-device workflow is authoritative
for that scenario. A disposable local Python fixture serves synthetic data.
"""
import json
import os
from pathlib import Path
import re
import secrets
import ssl
import subprocess
import sys
import tempfile
import time
from urllib.request import Request, urlopen

import shared_d1_device_runner as adapter
from loopback_booking_check import ACCOUNT, check, environment, observe


def ios_cancel(manifest):
    """Run only the iOS phase. Keep the standard three-device plan untouched."""
    check(sys.platform == 'darwin' and os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1')
    udid = os.environ['BT_BOOKING_UDID']
    check(re.fullmatch(r'[0-9A-Fa-f-]{36}', udid))
    prepared = Path(os.environ['BT_SHARED_D1_PREPARED_DIR'])
    nonce = adapter.read_prepared(prepared, adapter.source_head(), 'ios')['ios-cancel']
    app = adapter.prepared_binary(prepared, 'ios', 'cancel')
    raw, _ = adapter.read_manifest(manifest, 'ios')
    sim = ['xcrun', 'simctl']
    booted = json.loads(adapter.run(sim + ['list', 'devices', 'booted', '--json']).stdout)
    check(any(d['udid'] == udid and d['state'] == 'Booted'
              for group in booted['devices'].values() for d in group))
    container = sim + ['get_app_container', udid, adapter.IOS]
    check(not adapter.output(container + ['data']))

    def same_process(pid):
        bundle = adapter.output(container + ['app'])
        command = adapter.output(['ps', '-p', pid, '-o', 'comm='])
        return bool(bundle and command and
                    Path(command).resolve() == (Path(bundle) / 'Runner').resolve())

    args = ['flutter', 'drive', '--debug', '--keep-app-running', '--no-pub',
            '--device-id', udid, '--driver', 'tool/shared_d1_driver.dart',
            '--target', 'integration_test/shared_d1_ui_test.dart',
            f'--use-application-binary={app}'] + adapter.defines('cancel', nonce)
    stem = 'beartrail-shared-d1-' + nonce
    folder = None
    # Never forward Flutter output containing ephemeral host or device details.
    with tempfile.TemporaryFile() as log:
        process = subprocess.Popen(args, cwd=adapter.ROOT, stdout=log,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        try:
            deadline = time.monotonic() + 780
            while time.monotonic() < deadline and process.poll() is None:
                data = adapter.output(container + ['data'])
                if data:
                    folder = Path(data) / 'tmp'
                    ready = folder / (stem + '.ready')
                    if ready.is_file():
                        pid = ready.read_text().strip()
                        if re.fullmatch(r'[1-9][0-9]*', pid) and same_process(pid):
                            break
                time.sleep(0.5)
            else:
                raise adapter.GuardError('iOS app did not signal readiness')
            print('BT_IOS_LOOPBACK_READY_PID_PASS', flush=True)
            partial = folder / (stem + '.partial')
            fd = os.open(partial, os.O_CREAT | os.O_WRONLY | os.O_EXCL, 0o600)
            with os.fdopen(fd, 'wb') as stream:
                stream.write(raw)
            partial.rename(folder / (stem + '.json'))
            check(process.wait(timeout=max(1, deadline - time.monotonic())) == 0)
            log.seek(0)
            marker = adapter.driver_pid(log.read().decode(errors='replace'), nonce,
                                        'ios', 'cancel')
            check(marker == pid and same_process(pid))
            print('BT_IOS_LOOPBACK_DRIVER_PID_PASS', flush=True)
        except Exception:
            # Share only fixed diagnostic categories, never raw device output.
            from android_loopback_booking import log_stages
            print('BT_IOS_DRIVE_DIAG ' + ','.join(log_stages(log)), flush=True)
            raise
        finally:
            adapter.stop_drive(process)
            adapter.run(sim + ['terminate', udid, adapter.IOS], check=False)
            if folder:
                for suffix in ('.ready', '.partial', '.json'):
                    (folder / (stem + suffix)).unlink(missing_ok=True)


def scenario():
    with environment() as (state, root, api, web):
        trust = ssl.create_default_context(cafile=str(root / 'CA'))
        token = state.tokens['android']

        def simulated_android(action, data=None):
            session = action in ('identity', 'logout')
            path = '/api/client/session/' + action if session else '/api/booking'
            body = b'' if session else json.dumps({'action': action, 'input': data}).encode()
            request = Request(api + path, data=body, headers={
                'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json'})
            with urlopen(request, context=trust, timeout=5) as response:
                return None if response.status == 204 else json.load(response)

        check(simulated_android('identity')['accountId'] == ACCOUNT)
        key = 'test-' + secrets.token_hex(12)
        offer = dict(state.dates, id=key)
        check(simulated_android('quoteRental', offer)['totalMinor'] == 30000)
        accepted = dict(offer, acceptedCurrency='KGS', acceptedTotalMinor=30000)
        check(simulated_android('reserveRental', accepted)['accepted'] is True)
        check(not simulated_android('getRentalAvailability', state.dates)['available'])
        print('BT_LOOPBACK_SIMULATED_ANDROID_HTTP_CREATED', flush=True)
        observe(web, key, state.dates, 'pending')
        try:
            ios_cancel(root / 'ios')
        finally:
            actions = [a for who, a in state.events if who == 'ios']
            # Only fixed, accepted action names are stored by the fixture.
            print('BT_IOS_LOOPBACK_CALLS ' + ','.join(actions), flush=True)
        check(actions.count('cancelReservation') == 1)
        check(all(a in actions for a in ('identity', 'listReservations', 'getReservation',
                                        'getRentalCalendar', 'logout')))
        check('ios' not in state.tokens)
        observe(web, key, state.dates, 'cancelled')
        row = simulated_android('getReservation', {'id': key})
        check(row['id'] == key and row['status'] == 'cancelled')
        check(simulated_android('getRentalAvailability', state.dates)['available'] is True)
        simulated_android('logout')
        check(not state.tokens and not state.errors)
        check(state.events.count(('android', 'reserveRental')) == 1)


if __name__ == '__main__':
    try:
        scenario()
    except Exception as error:
        print('BT_IOS_LOOPBACK_FAIL ' + type(error).__name__, file=sys.stderr)
        raise SystemExit(1)
    print('BT_IOS_LOOPBACK_CANCEL_PASS iOS simulator, Chrome and simulated Android HTTP')
