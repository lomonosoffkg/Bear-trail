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
