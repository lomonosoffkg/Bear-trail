# Localization expansion

Target locales: ru, en, ky, zh-Hans, fr, it, es, tr, ar, de, ja, ms, hi.

Implement shared locale selection for web and Flutter, persisted user preference, supported device locale detection and English fallback. Translate UI, booking, services, route descriptions, permit guidance and emergency alerts. Preserve original official warnings and label translations; review safety and legal translations before release. Support Arabic RTL, Unicode fonts, locale-specific dates and numbers. Use Flutter localization delegates and verify support for each locale, including custom delegates where needed. Do not expose a locale as fully translated until coverage and rendering tests pass. Chinese defaults to simplified; Malay uses ms. Test switching, persistence, missing translations, RTL and layouts. No paid translation API without approval.

Status: requirements only; implementation and deployment pending.
