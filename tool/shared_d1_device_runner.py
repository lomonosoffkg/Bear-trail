#!/usr/bin/env python3
"""Trusted local device adapter for native-ui-orchestrator.py, no deployment."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
ANDROID = 'kg.beartrail.bear_trail'
IOS = 'kg.beartrail.bearTrail'
PHASES = (('android', 'create'), ('ios', 'cancel'), ('android', 'verify'))


class GuardError(RuntimeError):
    """A fixed, non-secret diagnostic from a failed adapter guard."""


def require(condition, message):
    if not condition:
        raise GuardError(message)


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
    # Simulator services can take longer immediately after boot/migration.
    # Keep a finite command budget and never print arbitrary arguments/output.
    simulator = args[:2] == ['xcrun', 'simctl']
    timeout = 60 if simulator else 20
    # Only retry the exact read-only booted-device query once. CI 50810036759
    # timed out here before handoff, although subsequent native tests passed.
    attempts = 2 if args == ['xcrun', 'simctl', 'list', 'devices', 'booted', '--json'] else 1
    for attempt in range(attempts):
        try:
            result = subprocess.run(args, input=data, capture_output=True, timeout=timeout)
            if attempt and result.returncode == 0:
                print('BT_SHARED_D1_SIMCTL_LIST_RECOVERED', flush=True)
            break
        except subprocess.TimeoutExpired:
            if simulator:
                operation = args[2]
                if operation in ('list', 'get_app_container', 'terminate', 'uninstall'):
                    print(f'BT_SHARED_D1_SIMCTL_TIMEOUT: {operation}', file=sys.stderr, flush=True)
            if attempt + 1 == attempts:
                raise
            print('BT_SHARED_D1_SIMCTL_LIST_RETRY', flush=True)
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


def driver_pid(log, nonce, platform, phase, *, probe=False):
    marker = 'BT_SHARED_D1_PROBE_RESULT' if probe else 'BT_SHARED_D1_DRIVER_RESULT'
    pattern = rf'{marker}: {nonce} {platform} {phase} pid=([1-9][0-9]*)'
    matches = [m[1] for line in log.splitlines()
               if (m := re.fullmatch(pattern, line.strip()))]
    require(len(matches) == 1, 'missing or duplicate driver result')
    return matches[0]


def probe_log_categories(log):
    # Emit fixed categories only. Even this credential-free probe may have
    # VM service URLs or private runner paths in Flutter's captured output.
    patterns = (
        ('manifest_wait', 'shared_d1_manifest_not_delivered'),
        ('driver_extension_wait', 'Flutter Driver extension is taking a long time'),
        ('driver_connected', 'Connected to Flutter application.'),
        ('driver_health', 'Flutter application health check failed'),
        ('test_failure', 'Some tests failed'),
        ('install_failure', 'Error installing'),
        ('launch_failure', 'Error launching application'),
        ('left_running', 'Leaving the application running.'),
    )
    return tuple(label for label, fragment in patterns if fragment in log)


# Flutter 3.38.9 PathUtils.getCacheDirectory prefers getCodeCacheDir().
# Dart Directory.systemTemp can therefore be code_cache, not cache.
ANDROID_TEMP_DIRS = ('code_cache', 'cache')


def android_ready_location(values):
    require(set(values) == set(ANDROID_TEMP_DIRS), 'invalid Android readiness locations')
    present = [(directory, pid) for directory, pid in values.items() if pid]
    require(len(present) <= 1, 'ambiguous Android readiness location')
    if not present:
        return None
    directory, pid = present[0]
    require(re.fullmatch(r'[1-9][0-9]*', pid), 'invalid Android readiness PID')
    return directory, pid


def defines(phase, nonce):
    return ['--dart-define=BEAR_CI_INTEGRATION=true', '--dart-define=BEAR_API_URL=',
            f'--dart-define=BEAR_SHARED_D1_PHASE={phase}',
            f'--dart-define=BEAR_SHARED_D1_NONCE={nonce}']


def source_head():
    head = output(['git', '-C', str(ROOT), 'rev-parse', 'HEAD'])
    require(re.fullmatch(r'[0-9a-f]{40}', head), 'cannot verify source HEAD')
    diff = run(['git', '-C', str(ROOT), 'diff', '--quiet', 'HEAD', '--'], check=False)
    if diff.returncode != 0:
        # Report only paths already committed in HEAD, never diff contents,
        # untracked file names, or arbitrary strings from tool errors.
        changed = run(['git', '-C', str(ROOT), 'diff', '--name-only', '-z',
                       '--no-renames', 'HEAD', '--'], check=False)
        tracked = run(['git', '-C', str(ROOT), 'ls-tree', '-r', '--name-only',
                       '-z', 'HEAD'], check=False)
        if changed.returncode == 0 and tracked.returncode == 0:
            known = set(tracked.stdout.split(b'\x00'))
            for raw in changed.stdout.split(b'\x00'):
                if raw in known and re.fullmatch(rb'[A-Za-z0-9_./-]{1,240}', raw):
                    print(f'BT_SHARED_D1_TRACKED_CHANGE: {raw.decode("ascii")}',
                          file=sys.stderr, flush=True)
        print(f'BT_SHARED_D1_SOURCE_DIFF_EXIT: {diff.returncode}', file=sys.stderr, flush=True)
        raise GuardError('tracked source is not clean')
    return head


# CocoaPods changes these two tracked Xcode integration files on a clean
# checkout (iOS CI 50750947522). Never normalize or accept changes in ROOT.
IOS_GENERATED_PATHS = {
    b'ios/Runner.xcodeproj/project.pbxproj',
    b'ios/Runner.xcworkspace/contents.xcworkspacedata',
}


def validate_generated_changes(raw):
    fields = raw.split(b'\x00')
    require(fields[-1] == b'' and (len(fields) - 1) % 2 == 0,
            'invalid isolated source diff')
    for status, path in zip(fields[0:-1:2], fields[1:-1:2]):
        require(status == b'M' and path in IOS_GENERATED_PATHS,
                'unexpected isolated source change')


def verify_isolated_source(source, head):
    require(output(['git', '-C', str(source), 'rev-parse', 'HEAD']) == head,
            'isolated build HEAD mismatch')
    diff = run(['git', '-C', str(source), 'diff', '--name-status', '-z',
                '--no-renames', 'HEAD', '--'])
    validate_generated_changes(diff.stdout)


@contextmanager
def build_source(head, phases):
    if not any(platform == 'ios' for platform, _ in phases):
        yield ROOT
        return
    # A detached local worktree contains the exact committed source. Xcode and
    # CocoaPods may generate their integration files there, never in ROOT.
    # No remote ref, credential or server fixture is used.
    with tempfile.TemporaryDirectory(prefix='beartrail-ios-source-') as tmp:
        source = Path(tmp) / 'checkout'
        result = subprocess.run(['git', '-C', str(ROOT), 'worktree', 'add',
                                 '--detach', '--quiet', str(source), head],
                                capture_output=True, timeout=120, check=False)
        require(result.returncode == 0, 'isolated worktree creation failed')
        try:
            verify_isolated_source(source, head)
            with tempfile.TemporaryFile() as log:
                result = subprocess.run(['flutter', 'pub', 'get', '--enforce-lockfile'],
                                        cwd=source, stdout=log, stderr=subprocess.STDOUT,
                                        timeout=300, check=False)
                require(result.returncode == 0, 'isolated dependency setup failed')
            verify_isolated_source(source, head)
            yield source
            verify_isolated_source(source, head)
        finally:
            # Remove only the disposable local worktree created above, including
            # its generated build files. Do not reset the original checkout.
            result = subprocess.run(['git', '-C', str(ROOT), 'worktree', 'remove',
                                     '--force', str(source)], capture_output=True,
                                    timeout=120, check=False)
            require(result.returncode == 0, 'isolated worktree cleanup failed')
    print('BT_SHARED_D1_ISOLATED_SOURCE_PASS: original checkout preserved',
          flush=True)


def prepared_binary(directory, platform, phase):
    return directory / f'{platform}-{phase}' / (
        'app-debug.apk' if platform == 'android' else 'Runner.app')


def preparation_phases(platform_only=None):
    require(platform_only in (None, 'android', 'ios'), 'invalid preparation platform')
    return tuple(item for item in PHASES if platform_only is None or item[0] == platform_only)


def preparation_kind(platform_only=None):
    return ('beartrail-prebuilt-ui-v1' if platform_only is None else
            f'beartrail-prebuilt-ui-preflight-v1-{platform_only}')


def read_prepared(directory, head, platform_only=None):
    phases = preparation_phases(platform_only)
    require(directory.is_absolute() and directory.is_dir()
            and not directory.is_symlink()
            and directory.stat().st_mode & 0o077 == 0, 'unsafe prepared directory')
    plan_path = directory / 'prepared.json'
    info = plan_path.stat()
    require(stat.S_ISREG(info.st_mode) and not plan_path.is_symlink()
            and info.st_mode & 0o077 == 0 and 0 < info.st_size <= 4096,
            'unsafe preparation record')
    plan = json.loads(plan_path.read_bytes())
    require(plan.get('fixture') == preparation_kind(platform_only)
            and plan.get('head') == head, 'prepared source HEAD mismatch')
    nonces = plan.get('nonces')
    require(isinstance(nonces, dict)
            and set(nonces) == {f'{p}-{s}' for p, s in phases}
            and all(isinstance(n, str) and re.fullmatch(r'[0-9a-f]{32}', n)
                    for n in nonces.values())
            and len(set(nonces.values())) == len(phases),
            'invalid preparation nonces')
    for platform, phase in phases:
        binary = prepared_binary(directory, platform, phase)
        require(not binary.parent.is_symlink() and not binary.is_symlink()
                and (binary.is_file() if platform == 'android' else binary.is_dir()),
                'prepared application missing')
    return nonces


def prepare(directory, platform_only=None):
    phases = preparation_phases(platform_only)
    # Compile before starting the server fixture. Its short-lived sessions must
    # not spend their authenticated window waiting for SDK/Gradle/Xcode builds.
    require(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1'
            and (sys.platform == 'darwin' or
                 (sys.platform.startswith('linux') and platform_only == 'android')),
            'preparation requires a disposable compatible host')
    require(directory.is_absolute(), 'absolute new preparation directory required')
    print('BT_SHARED_D1_PREPARE_CHECKOUT_BEGIN', flush=True)
    head = source_head()
    print('BT_SHARED_D1_PREPARE_CHECKOUT_PASS', flush=True)
    directory.mkdir(mode=0o700, exist_ok=False)
    nonces = {}
    with build_source(head, phases) as source:
        for platform, phase in phases:
            nonce = secrets.token_hex(16)
            nonces[f'{platform}-{phase}'] = nonce
            target = prepared_binary(directory, platform, phase)
            target.parent.mkdir(mode=0o700)
            android = platform == 'android'
            command = ['flutter', 'build', 'apk' if android else 'ios',
                       '--debug', '--no-pub', '--target', 'integration_test/shared_d1_ui_test.dart']
            if not android:
                command.append('--simulator')
            print(f'BT_SHARED_D1_PREPARE_BEGIN: {platform} {phase}', flush=True)
            # Do not expose private tool output or turn a build failure into a pass.
            with tempfile.TemporaryFile() as log:
                result = subprocess.run(command + defines(phase, nonce), cwd=source, stdout=log,
                                        stderr=subprocess.STDOUT, timeout=1800, check=False)
                if result.returncode != 0:
                    print(f'BT_SHARED_D1_PREPARE_BUILD_FAIL: {platform} {phase} exit={result.returncode}',
                          file=sys.stderr, flush=True)
                    raise RuntimeError('phase build failed')
            if android:
                shutil.copy2(source / 'build/app/outputs/flutter-apk/app-debug.apk', target)
            else:
                shutil.copytree(source / 'build/ios/iphonesimulator/Runner.app', target,
                                symlinks=True)
            if source != ROOT:
                verify_isolated_source(source, head)
            print(f'BT_SHARED_D1_PREPARE_PHASE_PASS: {platform} {phase}', flush=True)
    require(source_head() == head, 'source changed during preparation')
    fd = os.open(directory / 'prepared.json', os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as target:
        json.dump(dict(fixture=preparation_kind(platform_only), head=head, nonces=nonces), target)
    read_prepared(directory, head, platform_only)
    if platform_only is None:
        print('BT_SHARED_D1_PREBUILT_PREPARE_PASS: three debug variants; no device UI')
    else:
        print(f'BT_SHARED_D1_PLATFORM_PREPARE_PASS: {platform_only} {len(phases)} debug variants; no device UI')


def execute(platform, phase, manifest=None, *, probe=False):
    require((platform, phase) in PHASES, 'invalid phase')
    require(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1',
            'explicit disposable emulator/simulator required')
    directory = Path(os.environ.get('BT_SHARED_D1_PREPARED_DIR', ''))
    nonces = read_prepared(directory, source_head(), platform if probe else None)
    binary = prepared_binary(directory, platform, phase)
    nonce = nonces[f'{platform}-{phase}']
    if probe:
        # No session, server endpoint or credential in the isolated handoff probe.
        raw = json.dumps(dict(fixture='beartrail-device-handoff-probe-v1',
                              nonce=nonce, phase=phase), separators=(',', ':')).encode()
        port = None
    else:
        raw, port = read_manifest(manifest, platform)
    stem = 'beartrail-shared-d1-' + nonce
    android = platform == 'android'
    print(f'BT_SHARED_D1_HANDOFF_BEGIN: {platform} {phase}', flush=True)
    if android:
        serial = os.environ.get('BT_SHARED_D1_ANDROID_SERIAL', '')
        require(re.fullmatch(r'emulator-[0-9]+', serial), 'not an Android emulator')
        adb = ['adb', '-s', serial]
        require(output(adb + ['shell', 'getprop', 'ro.kernel.qemu']) == '1',
                'emulator property not verified')
        installed = output(adb + ['shell', 'pm', 'path', ANDROID])
        require(bool(installed) == (phase == 'verify'), 'unexpected installed state')
        device = serial
        endpoint = f'tcp:{port}' if port is not None else None
        if endpoint is not None:
            run(adb + ['reverse', '--no-rebind', endpoint, endpoint])

        ready_directory = None

        def read_ready():
            nonlocal ready_directory
            found = android_ready_location({
                folder: output(adb + ['shell', 'run-as', ANDROID, 'cat',
                                      f'{folder}/{stem}.ready'])
                for folder in ANDROID_TEMP_DIRS
            })
            if found is None:
                return ''
            folder, pid = found
            require(ready_directory in (None, folder), 'Android readiness location changed')
            if ready_directory is None:
                print(f'BT_SHARED_D1_ANDROID_READY_DIR: {folder}', flush=True)
            ready_directory = folder
            return pid

        def same_pid(pid):
            return output(adb + ['shell', 'pidof', ANDROID]) == pid

        def inject():
            # Atomic rename after all bytes arrive; never use a command-line secret.
            require(ready_directory in ANDROID_TEMP_DIRS, 'Android readiness location missing')
            prefix = f'{ready_directory}/{stem}'
            command = (f"run-as {ANDROID} sh -c 'umask 077; "
                       f"cat > {prefix}.partial && mv {prefix}.partial {prefix}.json'")
            run(adb + ['shell', '-T', command], data=raw)

        def cleanup():
            run(adb + ['shell', 'am', 'force-stop', ANDROID], check=False)
            run(adb + ['shell', 'run-as', ANDROID, 'rm', '-f',
                       *[f'{folder}/{stem}.{ext}' for folder in ANDROID_TEMP_DIRS
                         for ext in ('ready', 'partial', 'json')]],
                check=False)
            if endpoint is not None:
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
        print(f'BT_SHARED_D1_DEVICE_CHECK_PASS: {platform} {phase}', flush=True)
        args = ['flutter', 'drive', '--debug', '--keep-app-running', '--no-pub',
                '--device-id', device, '--driver', 'tool/shared_d1_driver.dart',
                '--target', 'integration_test/shared_d1_ui_test.dart',
                f'--use-application-binary={binary}'] + defines(phase, nonce)
        # Keep all Flutter output private; emit only validated non-secret evidence.
        with tempfile.TemporaryFile() as log:
            process = subprocess.Popen(args, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
                                       start_new_session=True)
            try:
                deadline = time.monotonic() + 780
                print('BT_SHARED_D1_DRIVE_STARTED', flush=True)
                saw_ready = False
                while time.monotonic() < deadline and process.poll() is None:
                    pid = read_ready()
                    if re.fullmatch(r'[1-9][0-9]*', pid):
                        if not saw_ready:
                            print('BT_SHARED_D1_READY_FILE_SEEN', flush=True)
                            saw_ready = True
                        if same_pid(pid):
                            break
                    time.sleep(0.5)
                else:
                    code = process.poll()
                    print(f'BT_SHARED_D1_READY_FAIL: seen={int(saw_ready)} exit={code}',
                          file=sys.stderr, flush=True)
                    raise GuardError('device readiness not received')
                print('BT_SHARED_D1_READY_PID_PASS', flush=True)
                inject()
                print('BT_SHARED_D1_MANIFEST_DELIVERED', flush=True)
                remaining = deadline - time.monotonic()
                require(remaining > 0, 'device phase timed out')
                code = process.wait(timeout=remaining)
                print(f'BT_SHARED_D1_DRIVE_EXIT: {code}', flush=True)
                require(code == 0, 'Flutter drive failed')
                log.seek(0)
                result = driver_pid(log.read().decode(errors='replace'), nonce, platform, phase,
                                    probe=probe)
                require(result == pid and same_pid(pid), 'device PID evidence mismatch')
            except Exception:
                if probe:
                    log.seek(0)
                    captured = log.read().decode(errors='replace')
                    for category in probe_log_categories(captured):
                        print(f'BT_SHARED_D1_PROBE_DIAG: {category}', file=sys.stderr, flush=True)
                raise
            finally:
                stop_drive(process)
    finally:
        # Cleanup must still run, but must not hide the original failure.
        failed = sys.exc_info()[0] is not None
        try:
            cleanup()
        except Exception:
            print('BT_SHARED_D1_DEVICE_CLEANUP_FAIL', file=sys.stderr, flush=True)
            if not failed:
                raise
    if probe:
        print(f'BT_SHARED_D1_HANDOFF_PROBE_PASS: {platform} {phase} pid={pid}', flush=True)
    else:
        print(f'BT_SHARED_D1_DEVICE_UI_PASS: {platform} {phase}')
        print(f'BT_SHARED_D1_DEVICE_PID: {platform} {phase} pid={pid}')
    return pid


def probe_platform(platform):
    """Exercise the real prebuilt device/driver handoff without any server."""
    require(os.environ.get('BT_SHARED_D1_DISPOSABLE') == '1', 'disposable device required')
    require(platform in ('android', 'ios'), 'invalid probe platform')
    if platform == 'android':
        serial = os.environ.get('BT_SHARED_D1_ANDROID_SERIAL', '')
        require(re.fullmatch(r'emulator-[0-9]+', serial), 'not an Android emulator')
        adb = ['adb', '-s', serial]
        require(output(adb + ['shell', 'getprop', 'ro.kernel.qemu']) == '1',
                'emulator property not verified')
        installed = lambda: bool(output(adb + ['shell', 'pm', 'path', ANDROID]))
        remove = lambda: run(adb + ['uninstall', ANDROID])
    else:
        device = os.environ.get('BT_SHARED_D1_IOS_UDID', '')
        require(re.fullmatch(r'[0-9A-Fa-f-]{36}', device), 'simulator UDID required')
        sim = ['xcrun', 'simctl']
        booted = json.loads(run(sim + ['list', 'devices', 'booted', '--json']).stdout)
        require(any(d.get('udid') == device and d.get('state') == 'Booted'
                    for group in booted['devices'].values() for d in group),
                'not a booted simulator')
        installed = lambda: bool(output(sim + ['get_app_container', device, IOS, 'data']))
        remove = lambda: run(sim + ['uninstall', device, IOS])
    require(not installed(), 'probe requires a fresh disposable device')
    used = set()
    try:
        for p, phase in preparation_phases(platform):
            pid = execute(p, phase, probe=True)
            require(pid not in used, 'reused probe process')
            used.add(pid)
    finally:
        # Remove only the ephemeral probe app installed on this fresh CI device,
        # before the independent ordinary native tests. No external resource.
        if installed():
            remove()
        require(not installed(), 'probe application cleanup failed')
    print(f'BT_SHARED_D1_PLATFORM_HANDOFF_PASS: {platform}; no server or booking', flush=True)


def self_test():
    from unittest.mock import patch
    listing = ['xcrun', 'simctl', 'list', 'devices', 'booted', '--json']
    expired = subprocess.TimeoutExpired(listing, 60)
    ok = subprocess.CompletedProcess(listing, 0, stdout=b'{}', stderr=b'')
    with patch.object(subprocess, 'run', side_effect=[expired, ok]) as mocked:
        require(run(listing) is ok and mocked.call_count == 2,
                'read-only simulator timeout recovery failed')
    with patch.object(subprocess, 'run', side_effect=[expired, expired]) as mocked:
        try:
            run(listing)
        except subprocess.TimeoutExpired:
            require(mocked.call_count == 2, 'unbounded simulator retry')
        else:
            raise AssertionError('repeated simulator timeout accepted')
    with patch.object(subprocess, 'run', side_effect=expired) as mocked:
        try:
            run(['xcrun', 'simctl', 'uninstall', 'device', IOS])
        except subprocess.TimeoutExpired:
            require(mocked.call_count == 1, 'mutating command retried')
        else:
            raise AssertionError('mutating command timeout accepted')
    with patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess(
            listing, 1, stdout=b'', stderr=b'')) as mocked:
        try:
            run(listing)
        except GuardError:
            require(mocked.call_count == 1, 'non-timeout failure retried')
        else:
            raise AssertionError('nonzero simulator command accepted')
    require(android_ready_location({'code_cache': '', 'cache': ''}) is None,
            'absent readiness accepted')
    for folder in ANDROID_TEMP_DIRS:
        values = {key: '42' if key == folder else '' for key in ANDROID_TEMP_DIRS}
        require(android_ready_location(values) == (folder, '42'),
                'valid Android readiness rejected')
    for invalid in ({'code_cache': '42', 'cache': '42'},
                    {'code_cache': '42', 'cache': '43'},
                    {'code_cache': '0', 'cache': ''},
                    {'code_cache': '../path', 'cache': ''},
                    {'other': '42', 'cache': ''}):
        try:
            android_ready_location(invalid)
        except GuardError:
            continue
        raise AssertionError('unsafe Android readiness accepted')
    require(probe_log_categories('private/path\nshared_d1_manifest_not_delivered\n'
                                 'Connected to Flutter application.') ==
            ('manifest_wait', 'driver_connected'), 'probe diagnostic classification failed')
    require(probe_log_categories('https://127.0.0.1:1234/private-value') == (),
            'arbitrary diagnostic output accepted')
    validate_generated_changes(b'')
    for path in IOS_GENERATED_PATHS:
        validate_generated_changes(b'M\x00' + path + b'\x00')
    for bad in (b'M\x00pubspec.lock\x00',
                b'M\x00lib/main.dart\x00',
                b'D\x00ios/Runner.xcodeproj/project.pbxproj\x00',
                b'M\x00ios/Runner.xcodeproj/project.pbxproj',
                b'M\x00ios/Runner.xcworkspace/contents.xcworkspacedata\x00'
                b'M\x00pubspec.yaml\x00'):
        try:
            validate_generated_changes(bad)
        except GuardError:
            continue
        raise AssertionError('unexpected generated change accepted')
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
    probe = good.replace('BT_SHARED_D1_DRIVER_RESULT', 'BT_SHARED_D1_PROBE_RESULT')
    require(driver_pid(probe, nonce, 'android', 'create', probe=True) == '42',
            'valid probe rejected')
    for evidence, is_probe in ((probe, False), (good, True)):
        try:
            driver_pid(evidence, nonce, 'android', 'create', probe=is_probe)
        except GuardError:
            continue
        raise AssertionError('probe and booking evidence confused')
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        head = 'a' * 40
        nonces = {f'{p}-{s}': f'{i:032x}' for i, (p, s) in enumerate(PHASES)}
        plan = dict(fixture='beartrail-prebuilt-ui-v1', head=head, nonces=nonces)
        for platform, phase in PHASES:
            binary = prepared_binary(directory, platform, phase)
            binary.parent.mkdir()
            if platform == 'android':
                binary.touch()
            else:
                binary.mkdir()
        plan_path = directory / 'prepared.json'

        def write_plan(value):
            plan_path.write_text(json.dumps(value))
            plan_path.chmod(0o600)

        write_plan(plan)
        require(read_prepared(directory, head) == nonces, 'valid preparation rejected')
        for invalid in (dict(plan, head='b' * 40),
                        dict(plan, nonces={k: 'a' * 32 for k in nonces})):
            write_plan(invalid)
            try:
                read_prepared(directory, head)
            except RuntimeError:
                continue
            raise AssertionError('invalid preparation accepted')
        partial = dict(plan, fixture=preparation_kind('android'),
                       nonces={k: v for k, v in nonces.items() if k.startswith('android-')})
        write_plan(partial)
        require(read_prepared(directory, head, 'android') == partial['nonces'],
                'valid Android preflight rejected')
        for target in (None, 'ios'):
            try:
                read_prepared(directory, head, target)
            except RuntimeError:
                continue
            raise AssertionError('partial preparation accepted for wrong scope')
        write_plan(plan)
        plan_path.chmod(0o644)
        try:
            read_prepared(directory, head)
        except RuntimeError:
            pass
        else:
            raise AssertionError('public preparation record accepted')
        write_plan(plan)
        prepared_binary(directory, 'android', 'verify').unlink()
        try:
            read_prepared(directory, head)
        except RuntimeError:
            pass
        else:
            raise AssertionError('missing prepared application accepted')
    print('BT_SHARED_D1_DEVICE_ADAPTER_HOST_PASS: marker and preparation checks; no device')


if __name__ == '__main__':
    try:
        if sys.argv[1:] == ['--self-test']:
            self_test()
        elif len(sys.argv) == 3 and sys.argv[1] == '--probe-platform':
            probe_platform(sys.argv[2])
        elif len(sys.argv) == 3 and sys.argv[1] == '--prepare':
            prepare(Path(sys.argv[2]))
        elif len(sys.argv) == 4 and sys.argv[1] == '--prepare-platform':
            prepare(Path(sys.argv[3]), sys.argv[2])
        else:
            require(len(sys.argv) == 4, 'expected platform phase manifest')
            execute(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
    except GuardError as error:
        # All guard messages are fixed strings written in this module.
        print(f'BT_SHARED_D1_DEVICE_ADAPTER_FAIL: {error}', file=sys.stderr)
        sys.exit(1)
    except Exception as error:
        # Never print exception contents, traceback, arguments, or drive logs.
        print(f'BT_SHARED_D1_DEVICE_ADAPTER_FAIL: {type(error).__name__}', file=sys.stderr)
        sys.exit(1)
