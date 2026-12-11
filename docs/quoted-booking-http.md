# Native quoted booking HTTP transport (isolated)

Matches BearTrail-CI's in-process fixture on commit
8c52c7006cd8c382bc66d252d733853b249dafc3. The fixture is not a deployed API.

- Explicit HTTPS /api/booking endpoint, immutable session bearer, exact action
  and input fields. No actor or platform override, legacy or admin operation.
- No redirects, application-level retry, credential logging, or fallback.
- 4 KiB request, 64 KiB response and 20 s total exchange bounds.
- All HTTP errors, malformed responses and transport exceptions remain
  ambiguous; the recovery journal must retain an unresolved write.
- Cancellation of an existing reservation remains separate and is not wired
  through this adapter.

The transport is deliberately not instantiated in main.dart. Real session
issuance, verification/revocation, server-side platform binding, separate
deployment approval and cross-runtime network tests remain release gates.
Unit tests use fake native HTTP objects, not a live TLS server or customer data.
