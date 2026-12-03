# Emergency alerts / МЧС Кыргызстана

Implementation plan (not deployed).

- Verify official MChS and Kyrgyzhydromet publication endpoints and access terms before ingestion. Store source URL, original text, publication time, retrieval time, expiry when stated, region and verification status.
- Cover floods, mudflows, avalanches, rockfalls, landslides, storms, earthquakes and official road/pass closures. Verify road closures with responsible road authorities.
- Show active alerts on maps and route details. Match only verified geometry or named administrative areas; do not fabricate polygons or coordinates. Label regional matches as regional, not exact intersections.
- Deduplicate by source identifier and revision; retain corrections and cancellations. Unknown expiry must be labeled; stale feeds must not imply safety.
- Provide Russian, Kyrgyz and English summaries alongside original source; preserve official instructions and distinguish translations.
- Emergency number in Kyrgyzstan: 112. Verify before release. Never require login or payment to see safety alerts.
- Optional push notifications for selected routes/regions, with consent and deduplication. No paid infrastructure without approval.
- Tests: duplicate, cancellation, stale feed, unknown geography, regional matching, source outage and public access. Verify deployment separately.
