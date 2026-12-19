# Native session transport — not deployed

Contract source: BearTrail-CI commit 6610bf52ee3c382f6d24e4b11a550cbce83cc837, admin-prototype/client-session-http-fixture.mjs. This adapter implements only POST /api/client/session/rotate and /api/client/session/logout, native opaque 64 lowercase hexadecimal bearer tokens, no cookies, query credentials or body. The caller must supply a previously verified absolute deadline; rotation must not extend it. No redirects, no automatic retries; lost rotation replies require fresh verified identity, and logout failure cannot prove revocation.

The adapter is deliberately not wired into main.dart or TrailStore. A trusted identity provider, account mapping, endpoint, atomic persistence of the successor and deadline, invalidation of old booking controllers and recovery after ambiguous rotation remain integration gates. The TLS tests use disposable loopback responses, not the actual Worker or a real customer session. No remote database, deployment, or production changes.

