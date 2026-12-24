# Era logos for mwx_ui (SIDE, era-mw2, 24 Dec 2026)

Two white-on-transparent wordmarks for the era selector (`data\mwx\ui_scripts\era_select`). LUI
tints them with the era accent, so the images carry no colour of their own and one pair serves every
era colour.

| file | era | material | LUI `logo` |
|---|---|---|---|
| `images/mwx_era_logo_mwr.png` | MWR | `mwx_era_logo_mwr` | `h1_logo_mw_medium` is the stock MWR logo and already ships in `ui_mp`; this plate is the fallback when the selector wants the same shape as MW2 |
| `images/mwx_era_logo_mw2.png` | MW2 | `mwx_era_logo_mw2` | `mwx_era_logo_mw2` (`data\mwx\eras\mw2.json` -> `logo`) |

Why our own text and not the games' logos: MW2 (2009) is not installed on this PC and MWR's own logo
is already a stock asset (`h1_logo_mw_medium`, drawn by the stock main menu, ui\lui\mp_menus\
s1mpmainmenu.dec.lua:246). ERA-SPLIT E3 says "logos: from the games installed here (own use), else a
plain text title" - the MW2 plate is that plain title.

## What ZONES does (only a worker with the game folder may do it)

    powershell -NoProfile -ExecutionPolicy Bypass -File tools\era-mw2\stage-era-logos.ps1 -Stage
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\zone\repack.ps1 -Zone mwx_ui -NoDump

`-Stage` copies the two images, their materials and the two `image,` rows into
`<GAME>\stage\mwx_ui` (the part `loadscreens` of zone `mwx_ui` stages from that folder), and
`repack.ps1` builds them into `mwx_ui.ff`. The PNG is imported by x64zt itself (`images\<name>.png`,
DirectXTex LoadFromWICFile - the same path `tools\zone\make-vote-preview.py` documents), so no
`.h1Image` conversion is needed. Nothing is removed: this is an addition to the part.

Without the zone, the selector draws the era name only (it checks `RegisterMaterial`), so the menu
never shows a checkerboard.

## Colours

The era colours are data, not assets: `colors.accent / accent_dim / background` in
`data\mwx\eras\mw2.json` (MW2) and the MWR worker's `eras\mwr.json`. The selector applies them to
`Colors.mw1_green`, `Colors.s1.text_focused` and `Colors.Swatches.HUD` at the switch, so the next
menu build uses them (H1 reads those at build time: ui\lui\menutemplate.dec.lua:77,350-368).
