"""Two concurrent runners, one live D1, fresh local TLS credentials per device.

Only bounded, synthetic booking operations and their results cross the job
boundary. The Android process owns the sole database until both UIs finish.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import time
from contextlib import contextmanager

import loopback_booking_check as api
from loopback_booking_check import check, observe
from android_loopback_booking import device_phase

ACTIONS = ('listReservations', 'getReservation', 'cancelReservation',
           'getRentalCalendar', 'getRentalAvailability')
HERE = Path(__file__).resolve().parent


def mail(tag, value=None, timeout=120):
    before = time.monotonic()
    mode = 'receive' if value is None else 'send'
    request = dict(mode=mode, tag=tag, seconds=timeout, value=value)
    courier.stdin.write(json.dumps(request) + '\n')
    courier.stdin.flush()
    for line in courier.stdout:
        if line.startswith('MESSAGE:'):
            check(len(line) < 4096)
            print('BT_MESSAGE_OK', mode, tag, round(time.monotonic() - before, 2), flush=True)
            return json.loads(line[8:])
    print('BT_MESSAGE_FAIL', mode, tag, flush=True)
    raise RuntimeError('message failed')


def validate(action, data, booking, dates):
    check(action in ACTIONS)
    if action == 'listReservations':
        check(data == {'cursor': None})
    elif action in ('getRentalCalendar', 'getRentalAvailability'):
        check(data == dates)
    else:
        check(data == {'id': booking})


def android():
    check(os.environ['BT_LOCAL_D1'] == '1')
    # Start the session clock only when the simulator can participate.
    check(mail('online', timeout=2100) == {'booted': True})
    with api.environment() as (state, root, _, web):
        check(isinstance(state, api.D1Fixture))
        first = device_phase(state, root, 'create')
        row = state.row
        check(row['status'] == 'pending' and row['platform'] == 'android')
        booking = row['id']
        observe(web, booking, state.dates, 'pending')
        mail('ready', {'id': booking, 'dates': state.dates})
        print('BT_D1_ANDROID_WAITING_FOR_IPHONE', flush=True)
        actions = []
        for index in range(16):
            msg = mail('request-' + str(index), timeout=1800 if index == 0 else 200)
            if msg == {'finished': True}:
                break
            action, data = msg['action'], msg['input']
            validate(action, data, booking, state.dates)
            with state.lock:
                result = state.rpc('ios', action, data)
            actions.append(action)
            print('BT_D1_IOS_RPC', action, flush=True)
            mail('reply-' + str(index), result)
        else:
            raise RuntimeError('missing finish')
        check(actions.count('cancelReservation') == 1)
        check({'getReservation', 'getRentalCalendar', 'listReservations'} <= set(actions))
        after = state.row
        check(after['cancelledAt'] and after == dict(row, status='cancelled',
                                                    cancelledAt=after['cancelledAt']))
        observe(web, booking, state.dates, 'cancelled')
        second = device_phase(state, root, 'verify')
        check(first != second and state.row == after and state.errors == 0)
        check('android' not in state.tokens)
        check(state.events.count(('android', 'reserveRental')) == 1)
        observe(web, booking, state.dates, 'cancelled')
        print('BT_TWO_DEVICES_ONE_D1_PASS create cancel restore browser', flush=True)


class IOSRelay(api.Fixture):
    def __init__(self, ready):
        super().__init__()
        self.booking = ready['id']
        check(self.dates == ready['dates'])
        self.index = 0

    def rpc(self, platform, action, data):
        check(platform == 'ios' and self.index < 15)
        validate(action, data, self.booking, self.dates)
        seq = str(self.index)
        self.index += 1
        print('BT_IOS_SEND', action, flush=True)
        mail('request-' + seq, {'action': action, 'input': data})
        result = mail('reply-' + seq, timeout=16)
        if action == 'listReservations':
            item, = result['rows']
            check(item['id'] == self.booking)
        return result


def ios():
    from ios_loopback_cancel import ios_cancel
    # Load the artifact client and complete the first upload before starting Drive.
    mail('online', {'booted': True})
    ready = mail('ready', timeout=1800)

    @contextmanager
    def relay():
        yield IOSRelay(ready)

    api.storage = relay
    with api.environment() as (state, root, _, _):
        ios_cancel(root / 'ios')
        actions = [a for who, a in state.events if who == 'ios']
        check(actions.count('cancelReservation') == 1 and not state.errors)
        check('logout' in actions and 'ios' not in state.tokens)
        check({'identity', 'listReservations', 'getReservation', 'getRentalCalendar'} <= set(actions))
        mail('request-' + str(state.index), {'finished': True})
        print('BT_IOS_UI_CANCEL_PASS shared D1 and logout', flush=True)


if __name__ == '__main__':
    courier = subprocess.Popen(['node', str(HERE / 'd1_mail.mjs')],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True)
    for key in ('ACTIONS_RUNTIME_TOKEN', 'ACTIONS_RESULTS_URL', 'ACTIONS_RUNTIME_URL'):
        os.environ.pop(key, None)
    try:
        {'android': android, 'ios': ios}[sys.argv[1]]()
    except Exception as error:
        print('BT_PAIR_FAIL', type(error).__name__, flush=True)
        sys.exit(1)
    finally:
        courier.stdin.close()
        try:
            courier.wait(timeout=8)
        except subprocess.TimeoutExpired:
            courier.kill()
            courier.wait()
