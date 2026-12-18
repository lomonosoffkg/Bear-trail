# Quoted booking recovery (isolated mobile module)

The normal demo and live entry points do not supply a journal. Use
one coordinator for a verified stable account and canonical API environment,
with a transport bound to that same session. Use the secure storage factory
on native clients. Never use plain SharedPreferences for this record.

Before sending a user-accepted reservation, persist its original ID, terms,
amount and currency. A crash or ambiguous reply must not generate a new ID.
On startup or reauthentication, recover with getReservation only. Never infer
that a missing response means the car was not reserved. Keep the record until
the user sees the verified state and explicitly acknowledges it. Do not show
cancelled as active. A storage failure blocks the write. Malformed or unresolved
records remain intact for a future explicit recovery process.

One in-process coordinator serializes access. Cross-process locking and
production session binding remain release gates. The existing demo and network
gateway are unchanged. No real session, remote database, customer or GPX data
is used in these tests.

Local acceptance is checked before reading, immediately before persisting,
and immediately after persisting. If expiry occurs during persistence, the
coordinator may remove only its own unchanged record before invoking reserve;
if cleanup fails it remains fail-closed. No error from an invoked reservation
is treated as proof of nonexistence. The server still checks expiry and price.

Explicit retry is separate from read-only startup recovery. After the user
reconfirms the original stored KGS amount, retryUnresolved may send only the
same original ID, terms and price, on the original session platform. It does
not refresh a quote or use a new ID; the server alone checks expiry, current
availability and replay. Any rejection or ambiguous result preserves the record.
The future UI must not retry automatically or offer retry as proof of absence.
Explicit abandonment now uses the server's abandonReservation command
(contract at BearTrail-CI 8c52c7006cd8c382bc66d252d733853b249dafc3).
Only an exact response with the original ID and status abandoned proves
retirement. A reservation_exists result must be reconciled against the
original terms and amount; abandonment never cancels an existing booking.
Any other response or error preserves the journal. Acknowledgement is
still required before deleting the exact local record. UI integration,
real session binding and physical-device validation remain release gates.

## Vehicle screen boundary

The existing VehicleView now has an injectable quoted flow: an authenticated session-bound journal supplies the server quote, the user explicitly accepts the exact KGS minor-unit amount, then the same journal submits it. Legacy live book/bookRoute writes are blocked both at TrailStore and ApiGateway; demo booking and historical operations remain unchanged. Only self-drive without extras is supported by the current quoted contract. The real composition root deliberately supplies no factory: no live transport or customer identity verifier exists yet. Do not configure it before implementing recovery UI, session verification, authoritative extras/prices and real integration tests. A seen result can be acknowledged; dismissal leaves the journal intact. A pending record blocks generating another quote.

## Orders recovery UI (fixture-only until authenticated transport exists)

The Orders screen now opens a read-only inspection of the original protected
intent, showing its dates and exact KGS amount. Check reads the server;
retry and abandonment require separate explicit confirmation. A stale
inspection (different stored record, account, environment or authenticated
coordinator) cannot trigger a write or acknowledgement. A verified result
remains in secure storage until acknowledged; closing the dialog preserves it.
The composition root still does not supply a commercial transport. The new
widget tests use synthetic sessions and in-memory storage. The separate
process tests below use native storage with a synthetic service.

## Booking recovery on cold launch

The debug-only cold-session probe uses the platform secure storage plugin
and an isolated account. Its last three processes exercise the same installed
app and data container, with no reinstall or data reset.

1. The fixture records a synthetic reservation and withholds the response.
   The host terminates the app while the request is unresolved.
2. A new process verifies the account and reads the original intent. It
   rejects a fresh quote, checks the same ID and amount via one getReservation
   call, and requires acknowledgement before clearing the journal.
3. Another process restores the account and verifies that the journal stays
   empty without a booking request. It then logs out.

Only a random synthetic receipt ID and the host phase are needed to simulate
the server across processes. The client recovers its booking through
BookingRecoveryJournal.secure. The probe checks the store and persistence
boundary. A deployed identity service, live booking API and physical iPhone
still require separate validation.
