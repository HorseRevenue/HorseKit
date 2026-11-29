# Changelog

## 2.0.0 — 2026-11-29

The products are named for what they do, and the plain `HorseKit` is the one every app adds.

| 1.x | 2.0 |
| --- | --- |
| `HorseKitCore` | `HorseKit` |
| `HorseKitUI` | `HorseKitUI` (unchanged) |
| `HorseKitSearchAds` | `HorseKitSearchAds` (unchanged) |
| `HorseKit` (everything, ad tracking included) | `HorseKit` + `HorseKitUI` + `HorseKitAttribution` |

Moving from 1.x: replace `import HorseKitCore` with `import HorseKit`. An app that used the
all-in-one `HorseKit` adds the `HorseKitUI` product for paywalls and `HorseKitAttribution` for the
IDFA, ATT and ad-network helpers, and imports them where it uses them. Nothing else changed.

## 1.14.0 — 2026-11-28

First public release. Purchases and entitlements through StoreKit 2, offerings, paywalls designed
in the Horse Revenue dashboard and drawn natively (`HorseKitUI`), remote config, experiments,
win-back and promotional offers, access codes, attribution (`HorseKit`) and product analytics.

Earlier versions were released privately.
