# Weapon icons (MWR style) - tool and status

Goal: turn a ported weapon into the icons the game uses (CAC list, CAC header, kill feed, HUD) in
the MWR style, with unique names, and wire them into the zone + weapon def.

## State (4 Dec 2026, QUEUE-19 part 9): render pipeline done, in-game wiring waits for approval

`hmw-workbench` branch `icons-1` has an **icon render mode** (`-icon`): a studio pixel shader
(linear HDR, three view-space lights, hemisphere ambient, two-band reflection, ACES tonemap, sRGB
encode), 4x supersampling with 4x MSAA, near-ortho side view, transparency. Details and the
calibration numbers are in the workbench's `docs/porting/guide.md` section 9.

```
powershell -File tools\weapon-icons\make-icons.ps1        # crossbow by default
```

1. `hmw-workbench.exe -icon -weapon <def> -world -out <tmp>` renders `<def>_icon_{cac,header,hud}`
   (TGA + PNG);
2. the script trims each render to its alpha box, pads it to 512x256 / 512x256 / 256x128 with a 4%
   margin and writes `wpn_iw5_exocrossbow_icon_*.tga` (+ `.png` for review) into
   `GAME\dump\hmw_aw_weapons\images` and the three 2d materials (`2d_s1`, the AW HUD-icon material
   with the image swapped) into `...\materials`;
3. `tools\zone\repack.ps1` lists the six assets as the `aw_crossbow` part's `extra` rows.

**TGA, not PNG**: x64-zt builds a custom image from `images\<name>.dds|.tga|.png`, but the PNG path
is `LoadFromWICFile` and WIC needs COM (no `CoInitialize` in x64-zt), so a PNG builds as zonetool's
1x1 red placeholder. TGA (`LoadFromTGAFile`, uncompressed 32-bit BGRA, descriptor 0x28) works.

**Not wired yet**: the client-side icon pointing (stock statstable row 6100 col 6 and the def's
`hudIcon`/`killIcon`) is prepared but disabled until the user approves the render mode - see
`CHECKPOINT-Q19-9d/9f` in the workspace. Note the CAC row icon comes from the *statstable* col 6
(`Cac.GetImageNameFromStatsTable`), and the crossbow's row lives in the compiled
`stock_weapons_data.hpp` (id 6100), not in a zone CSV.

## Style

Side-on render, muzzle to the left, ~2:1, the weapon filling the frame with a small margin, lit from
the upper left. The stock MWR rows are darker and more contrasty than a flat render: the studio
shader's key/fill/rim and ACES curve are what produce that look; no gamma lift.

## Old batch renderer

`render_icons.py` (MCP driver `mcp_client.py`) still renders `<ref>-{list,header,hud}.png` into
`out/` for arbitrary refs (it now passes `grid: false, background: transparent`). It stops at the
render - use `make-icons.ps1` / the `-icon` command for the assets the game loads.