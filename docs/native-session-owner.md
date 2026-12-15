# Native session owner (isolated)

Single in-process serialized owner for the v2 secure record, verified identity and explicit rotation. A logout invalidates handles synchronously; persistence cleanup is serialized behind the current operation. Old handles may not be used for subsequent operations. A rejected restoration blocks and deletes its cached record. The returned cleanup flags describe only the cleanup call itself, not proof of remote revocation (an earlier operation may already have attempted revocation).

The future composition root must use a single owner per namespace, check handle identity before accepting asynchronous UI results, and supply an independently verified login record and server verifier. No production endpoint, provider, TrailStore wiring, multi-process coordination or OS crash durability is claimed. The tests use the existing fake preference/secure storage. No deployment.
