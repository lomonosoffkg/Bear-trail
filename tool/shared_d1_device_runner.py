#!/usr/bin/env python3
"""Trusted local device adapter for native-ui-orchestrator.py, no deployment."""
import json
import os
from pathlib import Path
import re
import secrets
import signal
import stat
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
ANDROID = 'kg.beartrail.bear_trail'
IOS = 'kg.beartrail.bearTrail'
PHASES = {('android', 'create'), ('ios', 'cancel'), ('android', 'verify')}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def read_manifest(path, platform):
    info = path.stat()
    require(stat.S_ISREG(info.st_mode) and not path.is_symlink()
            and info.st_mode & 0o077 == 0 and 0 < info.st_size <= 16384,
            'unsafe manifest file')
    raw = path.read_bytes()
    obj = json.loads(raw)
    match = re.fullmatch(r'https://127\.0\.0\.1:([1-9][0-9]{3,4})',
                         obj.get('origin', ''))
    require(match and 1024 <= int(match[1]) <= 65535
            and obj.get('fixture') == 'beartrail-local-d1-ui-v1'
            and obj.get('platform') == platform
            and obj.get('accountId') == 'synthetic-cookie-browser'
            and obj.get('carId') == 'cookie-browser-car'
            and type(obj.get('expiresAt')) is int
            and obj['expiresAt'] > int(time.time() * 1000),
            'invalid disposable fixture')
    return raw, int(match[1])


def run(args, *, data=None, check=True):
    result = subprocess.run(args, input=data, capture_output=True, timeout=20)
    if check:
        require(result.returncode == 0, 'device command failed')
    return result


def output(args):
    result = run(args, check=False)
    return result.stdout.decode('utf-8', errors='replace').strip() if result.returncode == 0 else ''


def stop_drive(process):
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)


def driver_pid(log, nonce, platform, phase):
    pattern = rf'BT_SHARED_D1_DRIVER_RESULT: {nonce} {platform} {phase} pid=([1-9][0-9]*)'
    matches = [m[1] for line in log.splitlines()
               if (m := re.fullmatch(pattern, line.strip()))]
    require(len(matches) == 1, 'missing or duplicate driver result')
    return matches[0]


def execute(platform, phase, manifest):
    require((platform, phase) in PHASES, 'invalid phase')
    require(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1',
            'explicit disposable emulator/simulator required')
    raw, port = read_manifest(manifest, platform)
    nonce = secrets.token_hex(16)
    stem = 'beartrail-shared-d1-' + nonce
    android = platform == 'android'
    if android:
        serial = os.environ.get('BT_SHARED_D1_ANDROID_SERIAL', '')
        require(re.fullmatch(r'emulator-[0-9]+', serial), 'not an Android emulator')
        adb = ['adb', '-s', serial]
        require(output(adb + ['shell', 'getprop', 'ro.kernel.qemu']) == '1',
                'emulator property not verified')
        installed = output(adb + ['shell', 'pm', 'path', ANDROID])
        require(bool(installed) == (phase == 'verify'), 'unexpected installed state')
        device = serial
        endpoint = f'tcp:{port}'
        run(adb + ['reverse', '--no-rebind', endpoint, endpoint])

        def read_ready():
            return output(adb + ['shell', 'run-as', ANDROID, 'cat', f'cache/{stem}.ready'])

        def same_pid(pid):
            return output(adb + ['shell', 'pidof', ANDROID]) == pid

        def inject():
            # Atomic rename after all bytes arrive; never use a command-line secret.
            command = (f"run-as {ANDROID} sh -c 'umask 077; "
                       f"cat > cache/{stem}.partial && mv cache/{stem}.partial cache/{stem}.json'")
            run(adb + ['shell', '-T', command], data=raw)

        def cleanup():
            run(adb + ['shell', 'am', 'force-stop', ANDROID], check=False)
            run(adb + ['shell', 'run-as', ANDROID, 'rm', '-f',
                       *[f'cache/{stem}.{ext}' for ext in ('ready', 'partial', 'json')]],
                check=False)
            run(adb + ['reverse', '--remove', endpoint])
    else:
        device = os.environ.get('BT_SHARED_D1_IOS_UDID', '')
        require(re.fullmatch(r'[0-9A-Fa-f-]{36}', device), 'simulator UDID required')
        sim = ['xcrun', 'simctl']
        booted = json.loads(run(sim + ['list', 'devices', 'booted', '--json']).stdout)
        require(any(d.get('udid') == device and d.get('state') == 'Booted'
                    for group in booted['devices'].values() for d in group),
                'not a booted simulator')
        require(not output(sim + ['get_app_container', device, IOS, 'data']),
                'iOS simulator app must start absent')

        def temp_dir():
            value = output(sim + ['get_app_container', device, IOS, 'data'])
            return Path(value) / 'tmp' if value else None

        def read_ready():
            folder = temp_dir()
            path = folder / f'{stem}.ready' if folder else None
            return path.read_text().strip() if path and path.is_file() else ''

        def same_pid(pid):
            app = output(sim + ['get_app_container', device, IOS, 'app'])
            command = output(['ps', '-p', pid, '-o', 'comm='])
            return bool(app and command and Path(command).resolve() == (Path(app) / 'Runner').resolve())

        def inject():
            folder = temp_dir()
            require(folder and folder.is_dir(), 'simulator data unavailable')
            partial = folder / f'{stem}.partial'
            fd = os.open(partial, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, 'wb') as target:
                target.write(raw)
            partial.rename(folder / f'{stem}.json')

        def cleanup():
            run(sim + ['terminate', device, IOS], check=False)
            folder = temp_dir()
            if folder:
                for ext in ('ready', 'partial', 'json'):
                    (folder / f'{stem}.{ext}').unlink(missing_ok=True)

    try:
        args = ['flutter', 'drive', '--debug', '--keep-app-running', '--no-pub',
                '--device-id', device, '--driver', 'tool/shared_d1_driver.dart',
                '--target', 'integration_test/shared_d1_ui_test.dart',
                '--dart-define=BEAR_CI_INTEGRATION=true', '--dart-define=BEAR_API_URL=',
                f'--dart-define=BEAR_SHARED_D1_PHASE={phase}',
                f'--dart-define=BEAR_SHARED_D1_NONCE={nonce}']
        # Keep all Flutter output private; emit only validated non-secret evidence.
        with tempfile.TemporaryFile() as log:
            process = subprocess.Popen(args, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                       start_new_session=True)
            try:
                deadline = time.monotonic() + 780
                while time.monotonic() < deadline and process.poll() is None:
                    pid = read_ready()
                    if re.fullmatch(r'[1-9][0-9]*', pid) and same_pid(pid):
                        break
                    time.sleep(0.5)
                else:
                    raise RuntimeError('device readiness not received')
                inject()
                remaining = deadline - time.monotonic()
                require(remaining > 0, 'device phase timed out')
                require(process.wait(timeout=remaining) == 0, 'Flutter drive failed')
                log.seek(0)
                result = driver_pid(log.read().decode(errors='replace'), nonce, platform, phase)
                require(result == pid and same_pid(pid), 'device PID evidence mismatch')
            finally:
                stop_drive(process)
    finally:
        cleanup()
    print(f'BT_SHARED_D1_DEVICE_UI_PASS: {platform} {phase}')
    print(f'BT_SHARED_D1_DEVICE_PID: {platform} {phase} pid={pid}')


def self_test():
    nonce = 'a' * 32
    good = f'BT_SHARED_D1_DRIVER_RESULT: {nonce} android create pid=42'
    require(driver_pid(good, nonce, 'android', 'create') == '42', 'valid evidence rejected')
    for bad in ('', good + '\n' + good, good.replace(nonce, 'b' * 32),
                good.replace('create', 'verify'), good.replace('pid=42', 'pid=0')):
        try:
            driver_pid(bad, nonce, 'android', 'create')
        except RuntimeError:
            continue
        raise AssertionError('invalid evidence accepted')
    print('BT_SHARED_D1_DEVICE_ADAPTER_HOST_PASS: marker checks only; no device')


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['--self-test']:
            self_test()
        else:
            require(len(sys.argv) == 4, 'expected platform phase manifest')
            execute(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
    except Exception:
        # Never print traceback, command arguments, file contents or drive logs.
        print('BT_SHARED_D1_DEVICE_ADAPTER_FAIL: local phase failed', file=sys.stderr)
        sys.exit(1)
