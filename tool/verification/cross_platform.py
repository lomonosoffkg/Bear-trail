"""Run Chromium and the two Flutter API transports against one local D1.

In the Flutter checkout use flutter pub get --enforce-lockfile. In the website
checkout install npm dependencies and start node test/https.mjs on its default
port. From a second terminal in the website checkout run
python ../mobile/tool/verification/cross_platform.py

Requires Playwright for Python and its Chromium, or set BT_CHROMIUM to an
installed Chromium executable. Email delivery is simulated by the fixture.
No Android or iOS emulator is involved in this test.
"""

import json
import os
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright

ORIGIN = 'https://127.0.0.1:9443'
APP = Path(__file__).resolve().parents[2]
PHASES = ['pending', 'cancelled', 'web-cancelled', 'signed-out']


def check_browser(page, event):
    phase = event['phase']
    if phase == 'pending':
        page.locator('#bt-email').fill(event['email'])
        page.locator('#bt-send-code').click()
        page.locator('#bt-code').wait_for()
        mailbox = page.request.get(
            ORIGIN + '/test/mail', params={'email': event['email']},
            max_redirects=0,
        )
        page.locator('#bt-code').fill(mailbox.json()['code'])
        page.locator('#bt-verify').click()
    else:
        page.locator('#bt-refresh').click()

    if phase == 'signed-out':
        page.locator('#bt-email').wait_for()
        if page.locator('#bt-bookings li').count():
            raise RuntimeError('Booking data retained after revocation')
        return

    status = 'pending' if phase == 'pending' else 'cancelled'
    row = page.locator(
        f'#bt-bookings li[data-status="{status}"][data-booking-id="{event["id"]}"]'
    )
    row.wait_for()
    expected = 2 if phase == 'web-cancelled' else 1
    if page.locator('#bt-bookings li').count() != expected:
        raise RuntimeError('Unexpected history size in Chromium')
    if phase == 'cancelled':
        rental = event['rental']
        page.locator('#bt-car').select_option(rental['carId'])
        page.locator('#bt-start').fill(rental['startDay'])
        page.locator('#bt-end').fill(rental['endDay'])
        page.locator('#bt-quote').click()
        page.locator('#bt-reserve').click()
        page.locator('#bt-bookings li[data-status="pending"]').wait_for()


def main():
    command = [
        'dart', '--packages=' + str(APP / '.dart_tool/package_config.json'),
        str(APP / 'tool/verification/commercial_probe.dart'),
        str(Path('test/tmp/cert.pem').resolve()), '--browser',
    ]
    env = dict(os.environ, no_proxy='127.0.0.1,localhost', NO_PROXY='127.0.0.1,localhost')
    with sync_playwright() as driver:
        browser = driver.chromium.launch(
            executable_path=os.environ.get('BT_CHROMIUM'), headless=True,
        )
        context = browser.new_context(
            ignore_https_errors=True, service_workers='block',
        )
        context.route(
            '**/*',
            lambda r: r.continue_() if r.request.url.startswith(ORIGIN + '/') else r.abort(),
        )
        page = context.new_page()
        page.set_default_timeout(12000)
        page.goto(ORIGIN + '/#booking', wait_until='domcontentloaded')
        with subprocess.Popen(
            command, stdout=subprocess.PIPE, stdin=subprocess.PIPE,
            text=True, env=env,
        ) as client:
            try:
                phases = []
                for line in client.stdout:
                    if not line.startswith('{'):
                        print(line.strip(), flush=True)
                        continue
                    event = json.loads(line)
                    check_browser(page, event)
                    phases.append(event['phase'])
                    print('PASS Chromium UI on shared D1:', event['phase'], flush=True)
                    client.stdin.write('ok\n')
                    client.stdin.flush()
                if client.wait() != 0 or phases != PHASES:
                    raise SystemExit('Dart transport or shared UI check failed')
            finally:
                if client.poll() is None:
                    client.terminate()
                browser.close()


if __name__ == '__main__':
    main()
