# Quoted booking recovery (isolated mobile module)

The journal is not wired to the demo or live app. The future UI must construct
one coordinator for a verified stable account and canonical API environment,
with a transport bound to that same session. Use the secure storage factory
on native clients; never use plain SharedPreferences for this record.

Before sending a user-accepted reservation, persist its original ID, terms,
amount and currency. A crash or ambiguous reply must not generate a new ID.
On startup or reauthentication, recover with getReservation only. Never infer
that a missing response means the car was not reserved. Keep the record until
the user sees the verified state and explicitly acknowledges it. Do not show
cancelled as active. A storage failure blocks the write. Malformed or unresolved
records remain intact for a future explicit recovery process.

One in-process coordinator serializes access; cross-process locking, actual
session binding, UI integration and a safe explicit resolution for a proven
nonexistent reservation remain release gates. The existing demo and network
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
Final nonexistence still needs an authoritative server-side finalization gate.
