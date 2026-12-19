# Native session owner (isolated)

Single in-process serialized owner for the v2 secure record, verified identity and explicit rotation. A logout invalidates handles synchronously; persistence cleanup is serialized behind the current operation. Old handles may not be used for subsequent operations. A rejected restoration blocks and deletes its cached record. The returned cleanup flags describe only the cleanup call itself, not proof of remote revocation (an earlier operation may already have attempted revocation).

TrailStore accepts a paired nativeSessionOwner and nativeLogin for an explicitly configured client. The provider supplies an account-bound record with an absolute deadline. The owner verifies that record independently. The store then checks the catalog snapshot for the same client before it exposes any orders. The demo and legacy API gateways cannot be used with this mode, which never reads or writes a v1 login. An account change requires logout first.

Use one owner per storage namespace and a fresh quoted booking client per session. Bind the provider, verifier, gateway, booking transports and storage to the same trusted service. The store checks the original handle on history operations and around booking calls, including reconciliation after a write. Expiry hides the snapshot and triggers cleanup after any ongoing operation. Disposal clears the local view and leaves the record available for a future verified restore. Do not rotate the owner behind the store.

TrailStore.rotateNativeSession explicitly invalidates the prior UI and booking handles before rotating. A matching snapshot is required before rebinding. If a queued rotation loses its current handle to expiry, the owner attempts to block restoration, delete the stored record and revoke the expired token. A duplicate queued request cannot remove the replacement session. The regression suite covers late old-session replies, ambiguous rotation failure, and successor snapshot identity mismatch or network failure, including a fresh store after cleanup. The native quoted flow uses a synthetic provider, in-process booking service and platform storage plugins. The cold-session probe exercises ten distinct processes on Android and iOS simulators, including interruption before activation and before a rotation reply. The last three launches cover booking recovery after a lost reply, as described in quoted-booking-recovery.md. The normal main.dart entry point is unchanged. A production provider, deployed API, server-backed native lifecycle and physical device validation remain separate work.

## Issued proof result boundary (isolated)

BearTrail-CI at e09694b7051959e0df465795a62c8a58a1424c3f returns only {token, expiresAt} (epoch milliseconds) from admin-prototype/client-proof-issuance.mjs. NativeSessionOwner.acceptIssued accepts that exact shape, verifies the account independently, and uses the same blocked/active secure-storage sequence as verified login. TrailStore.authenticateIssued invokes an explicitly injected one-time exchange and requires the matching catalog snapshot before binding booking history. It does not accept an account ID from the exchange result. No default HTTP endpoint, native browser callback, provider, or commercial login UI is wired. The callback must be scoped to the trusted initiating flow and must not retry a consumed code. If an exchange completes after its initiating lifecycle has been superseded, the composition must discard and best-effort revoke the orphaned issued credential. Unit tests use synthetic results; real TLS integration remains a separate gate.

Issued login adoption now checks the initiating store lifetime before touching secure storage, and again after each asynchronous persistence/verification boundary. A valid late result arriving after disposal is best-effort revoked without modifying storage or revoking the token already owned by this owner. If disposal occurs during an in-flight write, cleanup is attempted after the write returns; this is not an OS crash-durability guarantee. The provider remains responsible for the trusted single-use exchange and never reusing another login's token. Two regression tests exercise disposal before the exchange response and during independent identity verification. No production provider is configured.

A competing fresh issued proof queued behind an accepted login is rejected. Its independent session is best-effort revoked, without changing the existing secure record or revoking its exact token. The trusted proof issuer must produce a fresh independent session, not a token from an existing rotation lineage. The regression test also queues a duplicate of the owned token and verifies it is not revoked.

## Native identity transport (isolated)

The app-side NativeSessionHttp.identity implements the POST /api/client/session/identity contract validated by BearTrail-CI dac723f635c0d9662e2cd360f14b7cf3e2fdd225. It accepts only bounded JSON over verified HTTPS, requires the private no-store policy, matches the expected native platform, rejects expired deadlines and can require the exact issued or cached expiry. A valid unauthenticated 401 returns null; other errors fail closed. It sends no account identifier or body and does not follow redirects. Tests exercise loopback TLS with a dedicated trust context. No production host is selected. The caller must still integrate the typed result with the owner across adoption, restore and rotation, checking the expected account and deadline before persisting or exposing any session; main.dart remains unchanged.

## Deadline-bound HTTPS composition (isolated)

`NativeSessionOwner.withHttp` explicitly binds a single trusted HTTPS origin to secure storage and bearer identity, rotation and logout, for iOS or Android. Every identity verification (issued proof, verified record, cached restoration and rotation successor) requires the exact absolute deadline and the expected platform. An altered cached deadline or mismatched successor fails closed and follows the existing cleanup path; the server may still be unreachable during best-effort revocation. The account must also match the independently verified record. The old callback remains for isolated synthetic callers, not for the HTTPS factory. The loopback TLS regression uses synthetic tokens and fake storage; it does not configure a production provider, gateway, screen or physical device. main.dart and deployment remain unchanged.

## Device-loopback identity integration

The quoted booking integration test now uses `NativeSessionOwner.withHttp` and
`TrailStore.authenticateIssued` with a disposable TLS certificate on the actual
emulator/simulator loopback interface. The test verifies the identity response,
platform, absolute deadline, persistence, and logout via HTTPS before asserting
that the booking history is cleared. The provider issuance, catalog, booking
and cancellation are still synthetic/in-process fixtures; this is not the
server D1 implementation or production sign-in. Both booking workflows generate
a new one-day test-only key and certificate in runner temporary storage and
require the two TLS success markers. No trust override or customer credentials
are used. The debug-only test is not included in a release build.

### TLS fixture follow-up (2026-12-19)

The second iOS booking attempt at f438f42 reached the test and failed at
authenticateIssued (line 258, expected true, got false). The store deliberately
returns a generic error, so the exact underlying exception was not established.
Dart 3.10.8 uses the Apple SSL trust policy on this platform. The fixture
previously used a single CA:TRUE self-signed certificate as its server leaf.
Generate a separate disposable root and CA:FALSE server leaf with IP SAN,
serverAuth EKU and SHA-256, and trust only the root. Keep PEM inputs as supported
by the pinned SDK's security_context.cc implementation. Add an unauthenticated
TLS preflight that must return 401 before any session issuance. A failure now
distinguishes transport from adoption; the latter reports only the fixture
request action names and generic store error. Do not disable certificate or
hostname checks. Require the preflight and existing identity/logout markers.

The previous verbose test output included encoded one-day fixture key material.
Both booking workflows now filter direct and Xcode-encoded define values before
console and artifact logging and remove the temporary JSON on step exit.
No production credential is involved. OpenSSL validates the generated chain.
The new simulator/emulator results must still be confirmed in CI.

### Native TLS rotation coverage

The baseline `c8271c41149e36b4f13404488342ca60e6f03ed1` passed all five workflows. The device-loopback identity/logout and ten-process recovery checks passed on both platforms: [iOS booking](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50436873804/job/155623615655), [Android booking](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50436873792/job/155623533488).

The next test extends that synthetic fixture to cover one real loopback HTTPS rotation through TrailStore and NativeSessionOwner. It checks the same account and absolute expiry, persistence of the successor, rejection of the original bearer and stale history handle, subsequent quoted booking/cancellation, and denial of the successor after logout. The two booking workflows require BT_NATIVE_ROTATE_TLS_PASS. All session credentials and booking data are synthetic; no commercial service, remote D1, signing, or deployment is configured. The new assertions require their own successful cloud run.

### Device-loopback rejected issuance (2026-12-19)

The baseline 546ff86305eb872c5a5c1552321826a42f69df5a passed all five mobile workflows, including the second simulator attempt ([run 50443099596](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50443099596)). The server snapshot of the exact identity transport passed both synthetic HTTPS/D1 scenarios ([workerd job 155660747341](https://github.com/lomonosoffkg/BearTrail-CI/actions/runs/50448415887/job/155660747341)). The new device test adds two separately issued synthetic sessions with a wrong server platform or a mismatched issued deadline. It requires rejection before UI adoption, blocked restore, no persisted session or legacy token, exactly one logout per rejected token, subsequent server denial, and no booking actions. A fresh valid issuance must still complete the existing rotation, booking, cancellation and logout flow. Both native jobs require BT_NATIVE_IDENTITY_REJECTION_TLS_PASS. These assertions are pending new CI; no runtime application code, provider, remote D1 or deployment changes.

### Device-loopback restoration (2026-12-19)

On `afb7c596a1867862c3aa66dee89a661fdb2f4290` the new identity rejection markers passed on [iOS](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50470386540/job/155729886424) and [Android](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50470386575/job/155729886735); each also completed ten distinct process recovery stages. The next device test discards the original store and owner after successful HTTPS rotation, recreates both on the same isolated platform storage namespace, and requires independent identity verification of the persisted successor before booking. It rejects the old history handle and then exercises the existing booking and cancellation UI. After logout it deliberately reinstates the synthetic cached record and active marker and requires server denial, guest state, no extra logout, and durable cache cleanup. Both workflows require BT_NATIVE_RESTORE_TLS_PASS and BT_NATIVE_REVOKED_RESTORE_TLS_PASS. Store recreation here is within one process; the independent ten-process probe remains separate. No runtime code, commercial service, remote D1, or deployment changes. New results require CI.

### Cross-account cached restoration (2026-12-19)

All five mobile workflows passed on `57c70898213fb50cb1ef94fe5a57d860575e1bb4` (including the [Android APK retry](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50475993516/job/155761847015) after Maven Central HTTP 429). The new device-loopback test writes a disposable cached record with an account different from the independently verified HTTPS identity, while the synthetic bearer remains valid. A new store and owner must remain guests, expose no booking handle, clear the platform secure record and block restore without revoking the unrelated valid credential or invoking booking actions. The test independently confirms the valid credential and explicitly cleans it up. Both native workflows require BT_NATIVE_ACCOUNT_MISMATCH_RESTORE_TLS_PASS. This is a new integration assertion, pending CI, not a real provider or remote D1 test. No application code, dependencies, deployment or production changes.

### Unverified cache and transient identity failure (2026-12-19)

On `29e275a151e884cc1c6f9521ab3cb6fcfc00396f`, all five mobile workflows passed. The cross-account restoration marker was observed in [iOS](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50486636005/job/155780005203) and [Android](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50486635988/job/155780005340); ten distinct process recovery stages also passed on each platform. Source inspection found a related ownership inconsistency: restore assigned its remote revocation token before independent identity verification, so a thrown verification error (including deadline mismatch or an unavailable identity endpoint) could trigger logout for an unverified cached bearer. Defer ownership until the verified account matches. Keep local blocking/deletion on failure and the existing cleanup for trusted new issuance and verified owned sessions. Extend the loopback HTTPS test to require no remote logout after a rejected cached deadline or HTTP 503, and confirm the disposable server credential remains valid before explicit fixture cleanup. These new tests require CI; no provider selection, production data, deployment or dependency changes.

### Device regression for unverified cached credentials (2026-12-19)

All five mobile workflows passed on `a516e20f1fe49a7ce03e604049c00b82cba78eb5` including the [iOS booking retry](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50492706592/job/155815895951), ten distinct process stages and successful evidence upload. Add device-loopback HTTPS regression coverage for an altered cached expiry and HTTP 503 during restoration, using real simulator/emulator secure storage. Both must fail initialization, remove the cached record, block restore, preserve the unrelated valid synthetic server session and expose no booking handle. Retrying initialization must load only a guest catalog without another identity request. The two native booking workflows require BT_NATIVE_UNVERIFIED_RESTORE_TLS_PASS. Pending CI; no runtime or dependency changes, commercial endpoint or deployment.

### Logout racing cached identity verification (2026-12-19)

All five mobile workflows on `fe7442022da33f4f73251acd34d489ee2c29f1e3` passed. The device regression marker `BT_NATIVE_UNVERIFIED_RESTORE_TLS_PASS` was observed in [iOS booking](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50504248833/job/155834094366) and [Android booking](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50504248729/job/155834094070). The [unsigned arm64 build](https://github.com/lomonosoffkg/Bear-trail/actions/runs/50504248700/job/155834094025) also passed.

Add three deterministic unit regressions for logout requested while independent verification of a cached bearer is in flight. Matching identity must permit exactly one best-effort remote logout; a foreign identity or verifier outage must permit none. In all cases the owner must not expose an authenticated handle, the cached record must be deleted and restore blocked, and a new owner must not invoke verification again. These tests use synthetic credentials and fake storage and are pending CI. No runtime changes, provider selection, dependency updates or deployment.

### Shared inventory preflight (2026-12-20)

Before a new quoted rental, TrailStore queries the authenticated getRentalAvailability contract using the selected vehicle and dates. A negative result stops before quote, confirmation or recovery journal writes; a malformed response or transport failure is unknown and blocks submission. The session and route visibility must still be current after the read. A positive result is advisory only, not a hold: the server must still validate quote and reservation atomically. Demo booking and existing reservation recovery remain unchanged. This step does not synchronize the calendar grid itself or configure a production endpoint. Unit, native fixture and ten-process probe changes require fresh CI.

### Selected-date inventory preview (2026-12-20)

Authenticated quoted clients now make a read-only getRentalAvailability request when confirming a calendar selection. Occupied or unknown dates are not accepted; a later conflict at booking clears the selected dates and refreshes the advisory calendar. The final quote still performs a separate fresh inventory check and the server remains authoritative. Guests retain date selection and must authenticate before quoting. Tests assert that the selection does not create a quote, hold or journal entry. The grid still uses the advisory legacy ranges; this is not full calendar synchronization or a deployed service. New CI is required.
