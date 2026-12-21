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
registry, remaining section/menu controls, direct API/GPX policy enforcement and
live integration remain release gates.

Second integration slice: `routes` is the proposed stable section ID already
used by the administrative browser fixture. A valid projection must include
both `routes` and the individual active route ID. Home hides the Routes tab
when the section is not allowed and displays existing bookings if that tab
was selected; stable tab IDs keep the other destinations unchanged. Section
changes notify the UI even if the route list is empty. Demo without an
injected session preserves all demo tabs. The actual server registry must
include the `routes` section and its child relationships before live use.
Fleet, permits and other section controls are not part of this change. Do not persist policy or fall back to
demo in production. Tests are synthetic; they do not validate real D1, Access
or a physical phone.

Third integration slice: a route-origin VehicleView retains the stable route
ID locally, hides the booking screen when that route or its parent closes,
and rechecks permission immediately before a new booking request (including
after login). The normal fleet vehicle view has no route ID and is unchanged.
Regression coverage closes and restores the route with the vehicle screen
already open, and checks that a stale booking action is rejected by TrailStore.
This is a client guard only: the existing booking API payload is unchanged
and carries no route ID. Server-authoritative route-linked booking and
atomic policy enforcement still require an agreed API contract before launch.

Fourth integration slice: a non-demo route-origin booking sends the distinct
`bookRoute` action with `routeId` and platform presentation context, never
falling back to the car-only `book` action after a server rejection. The legacy
Dart writer rejects the new action via its existing client allowlist and also
rejects a routeId on the old action rather than silently discarding it.
Ordinary rentals and local demo behavior are unchanged. This is a deliberately
fail-closed transition, not an implemented production booking endpoint. The
future authenticated writer must resolve the authoritative route and enforce
policy and inventory atomically with actual order persistence, not insert a
separate demo intent first. Platform claims are not authentication; global
safety restrictions apply to every channel. A route-free car rental remains a
separate operation and does not authorize access to closed routes. No new
production endpoint, data migration or deployment is configured here.

Lifecycle hardening: disposed TrailStore instances cannot restart visibility
polling or notify listeners. A pending response is invalidated on disposal.
The regression uses a synthetic delayed response and no real network.

The route-origin vehicle picker also listens to TrailStore while its modal
is open. A closed route hides the selectable cars immediately on a policy
notification; a fresh allowed projection can restore them. Selection and
navigation each recheck the route. Existing bookings are unaffected. The
widget regression uses a synthetic route and no production network.
