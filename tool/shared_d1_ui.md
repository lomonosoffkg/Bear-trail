# Shared local D1: native device UI phases

This is an opt-in test entrypoint, not a deploy or commercial sign-in. Use the
existing BearTrail-CI `native_ui_fixture()` context for the entire run. Do not
use remote D1, production endpoints, customer accounts, or real GPX files.

The orchestrator must keep the same fixture process alive across these phases:

1. Android `create`: start with clean disposable device state, use the android
   manifest, log in through the real Flutter dialog, select three days, accept
   the server quote, and confirm a single pending history row. Keep the app's
   session storage intact. Web and iOS must be able to see this booking.
2. iOS `cancel`: use the independent ios manifest, log in, load the same
   booking, inspect it, cancel it explicitly through the UI, confirm released
   inventory, and log out.
3. Android `verify`: use the original android manifest and app data, in a
   new process. Require restored authentication, one cancelled history row,
   all three days released, logout and removal of the history UI.

Every phase requires `BEAR_CI_INTEGRATION=true`, an empty `BEAR_API_URL`,
and `BEAR_SHARED_D1_PHASE` set to the phase name. No credentials in defines.
Before starting the server fixture, use the same isolated checkout on a
disposable Mac with both SDKs available. Run the existing dependency setup
(including the iOS booking workflow's Flutter readiness fix), then:

```sh
export BT_SHARED_D1_DISPOSABLE=1
python3 tool/shared_d1_device_runner.py --prepare /absolute/new/private/phase-builds
export BT_SHARED_D1_PREPARED_DIR=/absolute/new/private/phase-builds
```

For preparations containing iOS, compile from a disposable detached local Git
worktree at the same HEAD. Enforce the dependency lock there; only modifications
to the two generated CocoaPods Xcode integration files are accepted in that
worktree (never in the original checkout). Any other tracked change, deletion,
or HEAD mismatch fails preparation. The original checkout remains subject to
the strict clean-source gate. The worktree is removed before writing the
preparation record. `BT_SHARED_D1_ISOLATED_SOURCE_PASS` identifies that step;
it does not prove device UI execution.

Preparation builds and keeps three separate debug variants (Android create,
iOS cancel, Android verify), each with its own nonce, without a server
manifest. It records the clean source HEAD, and the private preparation
directory must be new. Start the local D1 fixture only after
`BT_SHARED_D1_PREBUILT_PREPARE_PASS`. The adapter requires that record and
passes the saved application binary to Flutter Drive instead of rebuilding
while the short-lived synthetic sessions are active. No commercial session
policy is changed. A failed preparation leaves no usable record; start with
a new private directory. Do not upload this directory or any fixture manifest.

Use the executable `tool/shared_d1_device_runner.py` as the server
orchestrator's `--device-runner`. It requires already booted disposable
emulators/simulators, `BT_SHARED_D1_DISPOSABLE=1`,
`BT_SHARED_D1_ANDROID_SERIAL` and `BT_SHARED_D1_IOS_UDID`. It uses
`flutter drive --debug --keep-app-running` with a dedicated integration
driver: Flutter 3.38.9's ordinary `flutter test` device cleanup uninstalls
the app and would erase Android session state before verify.

Each prepared phase has its own non-secret nonce. The running app writes a
readiness file containing its PID in its cache/tmp. The adapter checks that
PID against the selected emulator/simulator, then atomically injects
`beartrail-shared-d1-<nonce>.json` with mode 0600. The app consumes it after
parsing. The host verifies the integration driver's successful response and
the same live device PID before reporting pass. It stops only the test app,
retains its data across Android phases, and removes its own temporary
manifest and adb reverse mapping. No credentials are passed in defines or
stdout. Existing installed apps in create/cancel cause refusal. No public
endpoint or certificate bypass is supported.

The host self-test (`python3 tool/shared_d1_device_runner.py --self-test`)
checks marker parsing and rejects invalid preparation records (wrong HEAD,
duplicate nonce, unsafe file mode, missing binary). It does not build an app. The existing Android and iOS booking jobs additionally
run `--prepare-platform android` or `--prepare-platform ios` with a fresh private
output directory to compile the actual phase entrypoint on the corresponding
host. These platform-only records cannot authorize the full three-phase runner;
`BT_SHARED_D1_PLATFORM_PREPARE_PASS` is compilation evidence only. No fixture,
app installation, or customer data is involved in compilation. On the already
booted disposable CI devices, `--probe-platform android` / `ios` now exercise
the actual prebuilt Flutter Drive handoff, atomic file delivery, nonce and
live PID validation without any server or credential. Android runs create
then verify with distinct PIDs and a SharedPreferences sentinel that must
survive the replacement app. Only the ephemeral probe installation is removed
before the independent native tests. `BT_SHARED_D1_PLATFORM_HANDOFF_PASS`
proves device handoff only; it cannot authorize the full server scenario.
A real dual-device execution is still required; hosted Mac Android emulator
support is not assumed.

The fixture must start with no bookings and the phases must remain within the
same Bishkek calendar month. The UI selects the 10th to 13th of the following
month. The seeded vehicle is `cookie-browser-car` and the synthetic quote is
30000 minor KGS. These are not commercial prices.

Require `BT_SHARED_D1_DEVICE_UI_PASS: android create`,
`BT_SHARED_D1_DEVICE_UI_PASS: ios cancel`, and
`BT_SHARED_D1_DEVICE_UI_PASS: android verify` from actual device test
executions. The orchestrator must independently check the same booking ID
from the web UI and retain the process IDs. Ordinary standalone native CI does
not launch this external-fixture test. No marker may be inferred from analysis,
format checks, host unit tests, or the previous per-device fixture.

## Device handoff failure diagnostics

CI 50769078185 returned RuntimeError before Android handoff; CI 50769078062
returned TimeoutExpired after simulator boot/migration. Neither passed the
handoff. The adapter now reports fixed stage markers for device validation,
Drive startup, readiness file/PID, manifest delivery and exit. A simulator
command has a bounded 60-second timeout (other commands remain 20 seconds).
Only fixed categories from captured output are emitted for a credential-free
probe failure; never emit raw logs, paths, service URLs or exception contents.
Cleanup still runs and cannot replace an earlier error. The actual cause of
missing Android readiness or the exact timed-out iOS command requires new CI.

### Android cache location correction

On a183213a, iOS handoff passed in CI 50779445679. Android CI 50779445699
reported `BT_SHARED_D1_READY_FAIL: seen=0 exit=1` and `manifest_wait`
after the driver connected. Flutter 3.38.9's PathUtils.getCacheDirectory
prefers Android getCodeCacheDir(), whereas the host read only cache.
The host now checks the nonce-specific readiness file in code_cache and cache
using run-as, rejects ambiguous/invalid readiness, and injects the manifest
only into the directory selected by the readiness file and validated live PID.
Only the fixed directory name is logged; both nonce-specific locations are
cleaned. The iOS handoff is unchanged. Host self-test covers the directory
selection; device CI must confirm the actual cause and both Android phases.

### 2026-12-21: bounded simulator recovery and controlled boot-order probe

Run 50810036759 timed out at the read-only simctl list query before the iOS handoff; independent native booking and all ten cold-session phases passed. Only the exact booted-device listing retries once on TimeoutExpired; nonzero responses and mutating operations remain failures. Dual-host run 50810036661 timed out at 21 minutes with Android boot incomplete (emulator increased RAM to 4096 MB and reduced virtual cores to 1). Test Android-first startup on the same standard Intel image without increasing the 30-minute job cap. Android and iOS must both respond after the second boot; this remains a host probe, not a booking or server test.
