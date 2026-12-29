# Fonts

The typefaces of the Noah Shrader theme (`Theme.noahShrader`, set in `BrandFace`). They are the faces of the site in `noahshrader`, converted from its WOFF2 files to TrueType (Apple's font loader does not read WOFF2) and bundled in both apps.

| File | Family | Use |
| --- | --- | --- |
| `Exposure.ttf`, `Exposure-Italic.ttf` | Exposure, variable (`EXPO` axis) | Headings |
| `InstrumentSans.ttf` | Instrument Sans, variable (`wght` 400 to 700) | Text |

- **Instrument Sans** is licensed under the SIL Open Font License 1.1.
- **Exposure** is 205TF's typeface (Federico Parra Barrios), not an open font: these are 205TF's Trial release, as on the site, filled out with the characters the trial lacks (see the site's `src/styles/fonts/README.md`). It is in use here on that understanding, for the person's own use. Get the full licence from 205TF before the app, or a build of it, goes to anyone else.
- The two Exposure files had the same family and PostScript names, so they are renamed (`Exposure-Regular`, `Exposure-Italic`) to be told apart when registered; nothing else of the fonts was changed.
