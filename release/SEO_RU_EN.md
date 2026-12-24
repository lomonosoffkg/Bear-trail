# BearTrail: RU/EN rental content and search metadata

Prepared: 10 December 2026, Asia/Bishkek. This is a reviewed release candidate, not a deployment.

## Why this change is needed

The pinned production source has a Russian page and a few bilingual calculator labels, but no separate English rental page. The rental purpose is not explicit in its original title or H1. A saved demand study dated 9 December found relevant Russian and English queries, including `аренда авто бишкек`, `car rental bishkek`, `car rental kyrgyzstan`, `car hire kyrgyzstan`, and SUV price-per-day questions. This patch applies those findings to useful content rather than creating pages for every spelling variant.

The study contains 186 Google/Ahrefs country-keyword observations (81 English) and 520 phrases from the Bukvarix Yandex-derived database. These counts are research rows, not searches or customers. Ahrefs values are estimates shown as `<100`, `>100`, or `>1000`, with country filters and an unspecified latest-known 12-month period. Bukvarix uses World geography and does not disclose individual measurement periods. Neither dataset is a direct current export from Google Keyword Planner or regional Wordstat. The Google Trends sample was too sparse to establish seasonality.

## Resulting pages

| Page | Main intent | Contents |
| --- | --- | --- |
| `/` (RU) | Аренда авто / внедорожников в Бишкеке | Service H1 and introduction, preserved brand line, fleet, demo status, six rental questions, existing calculator and route tools |
| `/en/` (EN) | Car rental / car hire in Bishkek, Kyrgyzstan | English introduction, the same fleet facts and demo status, six rental questions, conditions, WhatsApp enquiry, clearly labelled links to Russian planning tools |

The main commercial purpose and core rental information match. The entire route catalogue and GPS/weather tools are not translated by this change. No new routes or partners are added. `self drive` remains a research topic until the actual rental conditions are approved; this patch does not infer availability from keyword demand.

Changes:

- Separate static English HTML, accessible without JavaScript or cookies.
- Unique page titles, descriptions, self-referencing canonical URLs, reciprocal `ru`, `en` and `x-default` alternate links.
- Ordinary visible language links; no geolocation or language-based redirect.
- Six visible FAQ answers per language. Native `<details>` does not require JavaScript.
- Organization, WebSite and WebPage JSON-LD reflecting the content on the page. No prices, Offers, ratings, legal address or availability claims.
- Sitemap entries for the two canonical URLs and a robots.txt sitemap reference.
- Shared local CSS with the existing expedition orange `#FF681F`, focus indicators and a skip link.
- The existing executable JavaScript, inline styles, fleet/route cards, calculator form and two Russian WhatsApp links are preserved.

## Confirmed facts and content limits

The production HTML lists three Toyota 4Runner vehicles and one Jeep Wrangler Rubicon. Its rates are illustrative; live availability and online booking are not connected. The English page makes the same limitations clear. Fleet totals do not claim availability on specific dates. Driver/equipment options remain planned extras. Driver-document requirements, deposits and insurance conditions are not invented.

The prerequisite release patch removes the old Tosor route card. Both language versions state the prohibition on driving BearTrail vehicles over Tosor Pass. The existence of other catalogue entries does not imply permission or confirmed road conditions.

No personal GPX coordinates, customer data or analytics collection are added. Existing GPX functionality and its separate privacy workstream are unchanged.

## Applying and validating the candidate

The patch targets `lomonosoffkg/Beartrail`, production commit `8a6ee1acf1a4603005b5e4bef160983a001303f8`.

1. First follow `release/README.md` for `production-tosor-seo.patch`.
2. Confirm that the resulting `public/index.html` Git blob is `e186aaa75c9d86985feea9c91bb3dbd38026d708`.
3. Apply `production-rental-ru-en.patch` in an isolated checkout after `git apply --check` succeeds.
4. Run `python3 release/validate_localized_rental.py BEFORE_PUBLIC AFTER_PUBLIC` from the release-package checkout. `BEFORE_PUBLIC` is the public directory after the Tosor patch and before this patch; `AFTER_PUBLIC` is the resulting public directory.
5. Compare resulting file blobs with `SEO_RU_EN_MANIFEST.json`. The expected Russian page blob is `cf006c16d0942deb67ce1861bbabad52cd69f3c4` and English page blob is `01eedff5865576c0843dad38333823b3dd3110c7`.

The dedicated `Rental SEO release checks` workflow reconstructs the pinned source, verifies both patches, and validates the resulting site. It has read-only contents permission and no deploy step. Its result must be checked on the exact PR commit; a local check does not prove a successful cloud run.

The first cloud run could not check out the private production repository with the development repository's scoped GITHUB_TOKEN. No additional credentials or permissions were added. The corrected workflow uses `prepare_ci_baseline.py` and the small `ci-production-baseline.json` fixture to reconstruct the known input from this repository's `website/index.html`. It verifies the development blob `28f5f07bfddd871ee1674ada9b6bab9f0c72223d` and reconstructed blob `e186aaa75c9d86985feea9c91bb3dbd38026d708`, reverses the old release patch to verify original production blob `27607b710dd7a460748cc61a89727d1729b1a729`, and then applies both release patches. This is an offline check of the pinned version, not a live production comparison. The fixture builder refuses to overwrite a non-empty directory and is never a production migration.

The production repository has automatic production and preview builds. Do not push or apply this release candidate there without the previously required publication approval. The release package is maintained in the isolated `Bear-trail` draft PR; merging that PR does not deploy these production patches.

Before an authorized deployment, check the then-current production HEAD and rebase the release patches if it has changed. Confirm the deployed English URL, redirects, page content, status codes and language links after deployment. Local checks do not prove indexing or an appearance in AI answers.

## Validation scope

The validator checks language and canonical identity, reciprocal alternates, visible content, JSON-LD, links/anchors, sitemap/robots, executable-code and form preservation, and the Tosor restriction. The release workflow checks the exact prerequisite and patch application. No test sends a WhatsApp message, submits a rental or loads a personal GPX.

This change does not establish complete visual testing on real mobile devices or confirm post-deployment indexing. Search Console data and actual enquiries must be measured after access and release; WhatsApp clicks must remain distinct from qualified enquiries and bookings.

## Primary technical references

- [Google: localized page versions](https://developers.google.com/search/docs/specialty/international/localized-versions)
- [Google: multilingual and multiregional sites](https://developers.google.com/search/docs/specialty/international/managing-multi-regional-sites)
- [Google: structured data policies](https://developers.google.com/search/docs/appearance/structured-data/sd-policies)
- [Google: AI search guidance](https://developers.google.com/search/docs/fundamentals/ai-optimization-guide)
- [Cloudflare: HTML handling](https://developers.cloudflare.com/workers/static-assets/routing/advanced/html-handling/)
- [Ahrefs: search-volume methodology](https://help.ahrefs.com/en/articles/72571-how-accurate-is-keyword-search-volume-in-ahrefs)
- [Bukvarix: API metric definitions](https://www.bukvarix.com/api_keywords.html)

Cloudflare's default HTML handling serves a folder index at a trailing-slash URL, matching the proposed `/en/` canonical. The actual production response still requires verification after an authorized release.

## Mobile first-screen correction (10 December 2026)

The reviewed 375×667 screenshots showed a split Russian heading word and contact controls below the fold. Only the shared release CSS changed; both language HTML blobs, the demo notice, existing scripts, routes, calculator and contact URLs remain unchanged. Mobile header spacing, heading size, hero spacing and touch targets are adjusted. The browser suite now checks whole-word rendering, that the demo notice precedes the two actions, and that both actions fit within the 375×667 viewport in Chromium and WebKit. Results must be confirmed in CI on the new SHA; narrower screens may require scrolling. No publication.
