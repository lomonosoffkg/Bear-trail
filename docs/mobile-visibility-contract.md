# Mobile visibility contract (not deployed)

Reference: BearTrail-CI commit 44834f965e19fb78c33f40df5f8234c7e838adee,
admin-prototype/public-http.mjs and client-visibility.mjs.

The Dart implementation accepts only fresh online projections for Android/iOS,
uses a monotonic clock and request-start TTL (max 60 seconds), rejects revision
rollback and malformed IDs, and invalidates in-flight results on connection
changes. Public HTTPS GET sends only platform, follows no redirects, caps the
response body, and has a bounded total timeout. No dependencies added.

This module is intentionally not yet wired to the existing DemoGateway,
TrailStore, screens or app startup. The public visibility endpoint is not yet
deployed; no production traffic is initiated. Next: agree on authoritative IDs,
connect refresh/lifecycle/expiry notification and enforce per-route and section
visibility in catalog, detail, GPX and action entry points. Existing legal,
emergency and historical booking access stay independent. Server-side policy
enforcement is mandatory; platform is not an authenticated identity. Do not
persist visibility or use a demo fallback in production when policy is missing.
CI tests are synthetic; they do not validate real D1, Access or a physical phone.
