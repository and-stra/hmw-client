# Era logo for mwx_ui (SIDE, era-mw2, 24 Dec 2026, v11)

One white-on-transparent wordmark for the era selector (`data\mwx\ui_scripts\era_select`).

| era | logo the selector uses | where it comes from |
|---|---|---|
| MWR | `h1_logo_mw_medium` | the real stock MWR logo, already in `ui_mp.zone` (drawn by the stock main menu, `ui\lui\mp_menus\s1mpmainmenu.dec.lua:246`) - no asset of ours |
| MW2 | `mwx_era_logo_mw2` | this plate: `images/mwx_era_logo_mw2.png` + `materials/mwx_era_logo_mw2.json` |
| HMW | none | era hmw is today's menu; the selector adds nothing |

Why MW2 is our own drawing: no MW2 wordmark exists in HMW's or our zones. Every asset listing was
searched (`hmw_files`, `hmw_patch_ui_mp`, `hmw_patch_common_mp`, `hmw_post_gfx`, `ui_mp`, `ui`,
`mwx_ui`): the only MW2-named art is `mw2_main_background`, and that one sits in `common_ignore`, i.e.
it is not loaded. MW2 (2009) is not installed here either. ERA-SPLIT E3 allows a plain title in that
case. The plate is white text on transparent; the menu accent is tinted by the selector, not the
image.

## What ZONES does (only a worker with the game folder may do it)

    powershell -NoProfile -ExecutionPolicy Bypass -File tools\era-mw2\stage-era-logos.ps1 -Stage
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\zone\repack.ps1 -Zone mwx_ui -NoDump

`-Stage` copies the image, its material and the two `image,`/`material,` rows into
`<GAME>\stage\mwx_ui` (the part `loadscreens` of zone `mwx_ui` stages from that folder) and
`repack.ps1` builds them into `mwx_ui.ff`. The PNG is imported by x64zt itself
(`images\<name>.png`, DirectXTex LoadFromWICFile - the path `tools\zone\make-vote-preview.py`
documents), so no `.h1Image` conversion is needed. Nothing is removed: this is an addition to the part.

Without the zone the selector draws the era name as text instead (it checks `RegisterMaterial`), so
the menu never shows a checkerboard.

## Colours

Data, not assets: `colors.accent / accent_dim / background` in `data\mwx\eras\mw2.json`. MW2's accent
is HMW's own orange-gold (the era mw2 look is today's HMW look, v11; same values as frame `hmw` in
`eras.json`), MWR's is H1's menu green (`Colors.mw1_green`). The selector applies them to
`Colors.mw1_green`, `Colors.s1.text_focused` and `Colors.Swatches.HUD`, which H1 reads at build time
(`ui\lui\menutemplate.dec.lua:77,350-368`), and restores the stock values in era hmw.
