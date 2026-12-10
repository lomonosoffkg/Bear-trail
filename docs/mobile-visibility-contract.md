# Mobile visibility contract (not deployed)

Reference: BearTrail-CI commit 44834f965e19fb78c33f40df5f8234c7e838adee,
admin-prototype/public-http.mjs and client-visibility.mjs.

The Dart implementation accepts only fresh online projections for Android/iOS,
uses a monotonic clock and request-start TTL (max 60 seconds), rejects revision
rollback and malformed IDs, and invalidates in-flight results on connection
changes. Public HTTPS GET sends only platform, follows no redirects, caps the
response body, and has a bounded total timeout. No dependencies added.

First integration slice: TrailStore and RoutesView use the server projection
for each route's stable ID, intersected with the existing active flag. Both
entry to the route's vehicle picker and return from it recheck current policy.
The list is not mutated and historical orders are not filtered. A real gateway
without valid policy hides all route records; DemoGateway retains its local
demo catalog when there is no injected session. Home suspends policy on
backgrounding and resumes it in foreground; while active, a one-second
expiry check updates the rendered list and a 20-second poll refreshes policy.
Detected request failures clear the projection. There is no connectivity
plugin, so an otherwise silent network loss is not detected instantly:
freshness is bounded by the existing request-start TTL and the next poll.
Server-side policy enforcement remains mandatory.

A live mobile build must explicitly provide BEAR_VISIBILITY_ORIGIN in
addition to BEAR_API_URL; no production endpoint is configured here and
demo builds initiate no visibility traffic. The authoritative production ID
registry, other section/menu controls, direct API/GPX policy enforcement and
live integration remain release gates. Do not persist policy or fall back to
demo in production. Tests are synthetic; they do not validate real D1, Access
or a physical phone.
