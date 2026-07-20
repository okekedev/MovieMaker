# App Store promo screenshots

Bold, per-panel App Store screenshot set for Movie Maker, localized into
6 languages (en-US, de-DE, es-MX, fr-FR, ja, pt-BR).

## Layout
- `build/` — the source: `promo_iphone.html`, `promo_ipad.html`, shared copy
  in `i18n.js`, the Playwright renderer `render.js`, and `fonts/` (Gabarito +
  Hanken Grotesk, embedded).
- `assets/photos/` — royalty-free nature photos (Lorem Picsum / Unsplash
  license) used inside the recreated UI.
- `appstore/<locale>/` — final PNGs. `iphone_1..5` = 1320×2868 (iPhone 6.9"),
  `ipad_1..5` = 2048×2732 (iPad 12.9"/13"). Panels: home, combine, format,
  editor, rewards.

## Regenerate
```
cd build
npm i playwright && npx playwright install chromium   # once
# iPhone (per language): 440×956 @3x
node render.js promo_iphone.html <out>/iphone 560 980 3 <lang>
# iPad (per language): 1024×1366 @2x
node render.js promo_ipad.html   <out>/ipad   1200 1420 2 <lang>
```
`<lang>` ∈ en, de-DE, es-MX, fr-FR, ja, pt-BR (default en).

## Upload to App Store Connect
- `../scripts/asc_prestage_v28.py` — create the version, set en-US What's New,
  seed screenshot sets.
- `../scripts/asc_upload_localized.py` — replace every locale's iPhone + iPad
  sets with the matching localized renders.
