# Rebase of the existing RU/EN release candidate — 22 December 2026

Not published. The previous approved development package remains untouched.
Target: `lomonosoffkg/Beartrail` commit `307ab801ec2e7e5ce631205d5a295226c428c124`, original HTML blob `90aafa7f2c18d390b011475ec7db43e7b623d99b`.
New candidate HTML blob: `bbbd8cba25673e704c50df2f0d69cac4921e034a`.

The new production base has local responsive fleet photos, deferred local Leaflet and revised headers. The rebase reuses only the previous reviewed editorial changes; no new claims, routes, prices, photos or services. The original 61 retained article blocks, existing executable scripts, inline styles and both WhatsApp anchors match the new input exactly. The removed card and explicit Tosor restriction are the only route changes. No private production HTML, binary assets or credentials are copied into this repository.

Local preparation (after obtaining a clean checkout of the exact production revision):
```sh
python3 release/prepare_rebased_rental.py /absolute/production-checkout /absolute/new-candidate
```
The script refuses a changed HEAD, unexpected source blobs, existing destination, symlinks and ambiguous edits. It copies the local public directory, preserving all other files, then writes the five reviewed release files. No deployment, merge, push or DNS changes are part of this procedure. Review the candidate and verify browser behavior with the actual production assets before any separately authorized release.

This rebase was evaluated against the actual GitHub production HTML at the pinned commit: exact input/output Git object hashes and article/script/style/contact preservation verified. The CI self-test uses the previous known offline fixture, proves exact reproduction of its existing RU/EN candidate and checks the four payload hashes. It is not a browser or deployment test of the new base. The older release workflow continues to verify the older pinned package. Do not treat that result as new-base browser evidence.
