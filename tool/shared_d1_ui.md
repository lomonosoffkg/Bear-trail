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
Place the role manifest at `beartrail-shared-d1.json` inside the app's
`Directory.systemTemp` (Android cache or iOS simulator tmp) immediately before
each phase, mode 0600. It is consumed after parsing. Reinject the Android
manifest for verify, without clearing secure storage or preferences. Forward
only the fixture's native loopback TLS port via the disposable emulator
transport; do not expose it publicly or disable certificate verification.
On iOS, use the simulator's host loopback. Do not record manifests in logs or
artifacts; clean them and the forwarding rules on runner exit.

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
