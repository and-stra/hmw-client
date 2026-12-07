# Weapon icons (MWR style) - tool and status

Goal: turn a ported weapon into the icons the game uses (CAC list, CAC header, kill feed, HUD) in
the MWR style, with unique names, and wire them into the zone + weapon def.

## State (4 Dec 2026, QUEUE-19 part 9): render pipeline done, in-game wiring waits for approval

`hmw-workbench` branch `icons-1` has an **icon render mode** (`-icon`): a studio pixel shader
(linear HDR, three view-space lights **top-lit** - key at ~65 deg elevation with a weak low fill,
hemisphere ambient, two-band reflection, ACES tonemap, sRGB encode, a studio contrast curve), 4x
supersampling with 4x MSAA, near-ortho side view, transparency. The `mwr_*` presets (size, yaw 90,
pitch 8, margin 0.01, exposure 1.0, contrast 1.40, the three lights, ambient) are in
`tools\weapon-icons\style.json` and are the workbench defaults. Details and the calibration numbers
are in the workbench's `docs/porting/guide.md` section 9.

```
powershell -File tools\weapon-icons\make-icons.ps1        # crossbow by default
```

1. `hmw-workbench.exe -icon -weapon <def> -world -out <tmp>` renders `<def>_icon_{cac,header,hud}`
   (TGA + PNG);
2. the script trims each render to its alpha box, pads it to 512x256 / 512x256 / 256x128 with a 4%
   margin and writes `wpn_iw5_exocrossbow_icon_*.tga` (+ `.png` for review) into
   `F:\hmw-workspace\work\dump\hmw_aw_weapons\images` and the three 2d materials (`2d_s1`, the AW
   HUD-icon material with the image swapped) into `...\materials`;
3. `tools\zone\repack.ps1` lists the six assets as the `aw_crossbow` part's `extra` rows (`mwx_weapons`).

**TGA, not PNG**: x64-zt builds a custom image from `images\<name>.dds|.tga|.png`, but the PNG path
is `LoadFromWICFile` and WIC needs COM (no `CoInitialize` in x64-zt), so a PNG builds as zonetool's
1x1 red placeholder. TGA (`LoadFromTGAFile`, uncompressed 32-bit BGRA, descriptor 0x28) works.

**Wired**: the crossbow's statstable row (id 6100, col 6) and its def point at the rendered
`wpn_iw5_exocrossbow_icon_cac/_header/_hud` materials (`stock_weapons_data.hpp`, `aw_weapons.cpp`).
Note the CAC row icon comes from the *statstable* col 6 (`Cac.GetImageNameFromStatsTable`).

## HMW's own guns (7 Dec 2026)

Some HMW CAC icons are MW2/MW3 renders (slanted camera). `tools\weapon-icons\render-hmw-icons.ps1`
re-renders them with the same workbench icon mode (one 3x render, `-icon-margin 1.5 -alpha`, trimmed,
padded to 512x256, TGA + PNG, `-Sheet` for a review sheet); the list is `hmw-icons.txt`
(`<weapon ref>=<icon image>`). Two ways into the game:

- the icon image lives in a zone we build (`mwx_weapons`: mp7, msr, pm9, as50, g36c, ksg, d25s, pkm,
  l118a, iw5acr, usr, aac, fmg9): `repack.ps1` `$ICON_IMAGES` replaces the image file in the part
  source;
- the icon is HMW's `h2m_weapon_*` (HMW's early zones; a same-name asset in our zone does **not**
  replace it, see `guides/zones.md`): `gen-mwx-fixes.py` writes `mwx_h2m_weapon_*` materials + images
  (part `hmw_icons` in `mwx_factions`) and the client points statstable column 6 at them
  (`stock_weapons.cpp` `use_mwx_icons`, only when the material is loaded).

Since 7 Dec 2026 **every HMW CAC icon is ours**: the 18 guns that were still on HMW's MW2-era art
(aa12, fn2000, ak74u, usp, colt45, m79, rpg, cheytac, barrett, wa2000, m21, m40a3, rpd, m240 and
the four below) render now. The workbench fixes behind that are in
`hmw-workbench\docs\porting\guide.md` section 9 (camo base colour by texture typeHash, hidden
placeholder/decal surfaces, composite models, rest pose).

Still on HMW's icon: cm901, m320, mp412, p226 - these are HMW image names (`weapon_cm901`, ...),
not `h2m_weapon_*`, and the client's `use_mwx_icons` only rewrites `h2m_weapon_*` statstable
cells; their renders exist (`work\icons\`) but need that client change. h2_mp5 keeps the stock
MWR `smg_mp5` icon on purpose.

## Style

Side-on render, muzzle to the left, ~2:1, the weapon filling the frame (97% width) with a small
margin and sitting slightly low. The stock MWR icons are **top-lit**: bright scope/receiver/stock
tops, darker undersides, magazines and grips. The studio shader's high key, weak low fill, rim and
ACES curve plus the contrast curve produce that; no gamma lift. Calibration against the four stock
CAC icons (`sni_dragunov`, `sni_r700`, `asl_ak47`, `smg_mp5`) with `icon-stats.ps1` (mean/p5/p50/p95
luminance, saturation, bbox framing, top/bottom lighting ratio): the crossbow icon measures mean L
0.305, p5 0.077, p50 0.278, p95 0.607, sat 0.123, bbox 97.3% width, top/bottom 1.20 - all inside
the stock range. Contact sheets: `hmw-workbench\review\icons\contact-sheet-3/4.png` (sheet 4 is the
top-lit one, also copied to the workspace `reports\q19-shots\`).

## Old batch renderer

`render_icons.py` (MCP driver `mcp_client.py`) still renders `<ref>-{list,header,hud}.png` into
`out/` for arbitrary refs (it now passes `grid: false, background: transparent`). It stops at the
render - use `make-icons.ps1` / the `-icon` command for the assets the game loads.
