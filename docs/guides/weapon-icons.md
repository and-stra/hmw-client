# Weapon icons (MWR style) - tool and status

Goal: turn a ported weapon into the icons the game uses (CAC list, big CAC header, kill feed, HUD)
in the MWR style, with unique names, and wire them into the zone + weapon def.

## State (4 Dec 2026, QUEUE-19 part 9): working

The three old blockers are gone:

1. **Background** - the hmw-workbench MCP `screenshot` tool (and the CLI) has `grid` (default true),
   `background` (`scene` / `transparent` / `#rrggbb`) and `light` (albedo boost) since branch
   `icons-1`. `-nogrid -alpha` on the CLI, `"grid": false, "background": "transparent"` on MCP.
2. **Textures** - the workbench's asset roots now include `GAME\zonetool\hmw_weapons` (plus
   `F:\refs\dumps\*` and `GAME\dump\*`), so the ported weapon renders with its own materials.
3. **Format** - no converter needed: x64-zt builds a custom image from
   `images\<name>.png|.dds|.tga` (`gfx_image::parse_custom`, non-streamed, mips from the file).
   List `image,<name>` in the part and the PNG ships.

## Pipeline (crossbow example)

```
powershell -File tools\weapon-icons\make-icons.ps1
```

Renders the world model once at 1024x512 with hmw-workbench
(`-world -view orbit -nogrid -alpha -yaw 90 -pitch 9 -dist 58 -fov 30 -light 1.5`), gamma-lifts the
RGB (0.45: the AW crossbow's albedo is almost black, the MWR icons are lit much brighter), trims to
the alpha bounding box, centres it on 2:1 canvases and writes into the dump:

- `GAME\dump\hmw_aw_weapons\images\wpn_iw5_exocrossbow_icon_{cac,header,hud}.png` (512x256, 512x256,
  256x128)
- `GAME\dump\hmw_aw_weapons\materials\wpn_iw5_exocrossbow_icon_*.json` (the AW HUD-icon material
  `hud_icon_exocrossbow`, techset `2d_s1`, with the image name swapped)

`tools\zone\repack.ps1` lists the six assets as the `aw_crossbow` part's `extra` rows (they are not
in the dumped zone manifest) and `$DEF_RENAMES` points the def at them: `hudIcon` -> `_icon_cac`
(CAC row + header; the crossbow has no statstable row to carry a col-6 icon material) and
`killIcon`/`ammoCounterIcon`/`dpadIcon` -> `_icon_hud`. `_icon_header` is built for a future
statstable row, unused today.

Then rebuild the zone (`repack.ps1 -Zone hmw_weapons -DropDuplicates`) and `zone-check.ps1`.

## Style (measured against the MWR sniper rows)

The MWR CAC rows are side-on renders, muzzle to the left, ~2:1, the weapon filling the cell with a
small margin, lit from the upper left. Calibration for the crossbow: yaw 90, pitch 9, fov 30,
dist 58, light 1.5, gamma 0.45. Contact sheet (`hmw-workbench\review\icons\contact-sheet.png`):
crossbow next to an L118A render from the same pipeline and the in-game R700/Dragunov rows.

## Old batch renderer

`render_icons.py` (MCP driver `mcp_client.py`) still renders `<ref>-{list,header,hud}.png` into
`out/` for arbitrary refs; it now passes `grid: false, background: transparent, light` too. It stops
at the render - use `make-icons.ps1` for the assets the game loads.