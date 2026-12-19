# Read-only native booking history (not deployed)

The isolated BookingHistoryClient validates the existing listReservations RPC
contract: 20 rows, startDay descending then id ascending, exact fields, KGS
minor-unit totals, cancelled history, and nextCursor matching a full page.
It uses the same HTTPS transport and authenticated session as quoted booking.
Its caller must provide a session generation check that stays false after
logout/account replacement, and clear already rendered rows on session changes.
No cache, real customer credentials, route coordinates, release configuration,
or app screen is added. Do not use the legacy DemoGateway as a fallback.
Next: mirror the reviewed transport and history module into the private D1
test harness and exercise cross-platform history over loopback TLS, then
bind the mobile account screen to the real authenticated session.

## Isolated mobile presentation

The Orders screen includes a read-only history panel, loaded explicitly only when a trusted composition root injects bookingHistoryTransportFactory and a client login has established a session. main.dart does not configure it. One page is kept in widget memory; an opaque per-login handle invalidates late reads on logout, account replacement and identity changes, even with the same token. No automatic request, legacy write fallback, customer data or production endpoint is added. Existing order and recovery screens remain available. Vehicle IDs are shown until an authoritative label mapping is available. Two widget tests cover paging and late responses across logins. Physical devices and production authentication remain separate release gates.

## Local logout on connection failure

Clear the in-memory account, history generation and quoted recovery session immediately, then delete the saved token before requesting remote logout. A failed remote logout is reported as an error and cannot restore the local session. This does not prove server-side revocation; production session expiry/revocation still needs separate verification. A secure-storage deletion failure also remains an error and must not be presented as a successful logout. The regression uses synthetic credentials and a failed remote reply.

## Selected reservation cancellation (isolated controller)

A selected history row can be inspected using the same authenticated booking transport. The controller checks the immutable row fields against the selected record, consumes explicit cancellation authorization before any write, rechecks the reservation and the login before each request, and reconciles after cancellation. A lost response requires a new explicit read, never automatic retry. Concurrent operations are rejected. The session callback must remain false forever after logout. Four synthetic tests cover the normal flow, lost reply, logout during preflight, and mismatched responses. This controller is not yet wired to the mobile screen or production identity.

## Selected cancellation presentation (not deployed)

The history panel selects one pending reservation at a time, checks status explicitly, and displays a separate confirmation control. A failed response consumes the confirmation and requires another read; no automatic write occurs. Page navigation and other selections are blocked during selection, and widget disposal or logout invalidates the controller. The synthetic widget test exercises a committed cancellation with a lost reply and read-only reconciliation. The production transport remains unconfigured.
