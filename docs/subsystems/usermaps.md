# Usermaps (ported AW and MW3 maps)

A usermap is a map zone that lives outside the game's `zone` folder, in `GAME\hmw-usermaps\<map>\`. HMW's own ports and our AW and MW3 ports all use this layout. Disk size: [usermap-size.md](usermap-size.md).

## Layout

`GAME\hmw-usermaps\<map>\`:
- `<map>.ff` - the map zone (always).
- `<map>.arena` - one arena block: `map`, `longname`, `gametype` list, `description`, `mapimage`, `mapoverlay`, `allieschar`, `axischar`, `environment`, `mappack`. Example: `mp_dam.arena` (AW) and `mp_carbon.arena` (MW3). See [arena.md](arena.md) for how it is read.
- `<map>.pak` - streamed images. AW ports have it (`mp_dam`); MW3 ports have none, their images are inline (`mp_carbon` has only `.ff` + `.arena`).
- `<map>_load.ff` - loadscreen package. AW ports have it (`mp_dam_load.ff`); MW3 ports have none. open: `mw3-maps.md` says "does not produce one and the client does not need it"; the loadscreen then comes from the card in `mwx_ui`.

## Loading

`src/client/component/fastfiles.cpp`:
- `find_usermap` / `sys_create_file`: a request for `<map>.ff`, `<map>_load.ff` or `<map>.pak` resolves to `hmw-usermaps\<map>\<file>` for the current usermap (`fastfiles::set_usermap`).
- The `map <usermap>` command path does not say which usermap it means, so the file lookup falls back to the folder of that name and logs `fastfiles: <file> -> usermap <base>`. Background: [../history/usermap-map-command.md](../history/usermap-map-command.md).
- `set_usermap` also calls `arena::load_usermap_arena`, so the usermap's arena reaches the engine at map load.
- N35: on the first main tick the client registers the string dvar `mwx_usermaps` (comma-separated folder names that pass `usermap_exists`). It cannot be registered in `post_unpack` (string-dvar crash, see `AGENTS.md`).

## UI tabs

The private-match map selection is HMW's `LUI.MapSetup` with tabs `h1_tab`, `iw4_tab`, `iw5_tab`. Two of our scripts in `data/mwx/ui_scripts/` extend it:
- `aw_maps/__init__.lua`: "AW (2014)" tab. A hard-coded list `aw_all` (loadName, name, `MPUI_DESC_MAP_*` description, `loadscreen_<map>` image); only maps in `mwx_usermaps` are listed. The entries are appended to HMW's shared `package.loaded["data.iw5_maps"]` because the select/update events resolve a map by index in that table.
- `mw3_maps/__init__.lua`: "MW3 ports" tab (`mw3_ports_tab`). A list `mw3_all` of DLC/Face Off maps plus the base maps (carbon, exchange, interchange, radar, village); each has `image = preview_<map>`. It wraps `LUI.IW5Maps.MapFeeder` to hide the ports from HMW's own MW3 tab, and `LUI.MapSetup.AddTabs` to build the 5-tab list (`h1`, `iw4`, `iw5`, `aw`, `mw3_ports`) when ports exist.
- `aw_map_names/__init__.lua`: wraps `Lobby.GetMapName` and `Game.GetMapDisplayName` so maps the engine table does not know get their `MPUI_<NAME>` localized name (strings from `aw_map_strings.cpp`) instead of the load name.
- Wrapper rules (both scripts wrap `AddTabs` and `MapFeeder`, all chain to the captured function): [../tooling/hooks.md](../tooling/hooks.md).
- A port is listed when its folder exists. A new MW3 map needs an `mw3_all` row; an AW map needs an `aw_all` row.

## Map cards

- The card is the image the arena's `mapimage` names. AW cards are `loadscreen_<map>` (some `s1_loadscreen_<map>`), MW3 cards are `preview_<map>`; both materials live in our `mwx_ui` zone (`tools/zone/loadscreens.txt`).
- MW3 cards: `tools\mw3-port\stage-cards.ps1 -Map <map>` copies the port's `preview_<map>.iwi` and a `2d` material into `work\stage\mwx_ui`, then `tools\zone\repack.ps1 -Zone mwx_ui -NoDump` builds them (no game process running).
- A map with `image = ""` (in `mw3_all`: mp_park, mp_restrepo_ss) shows the checkerboard. open: add their cards.
- The lobby card reads the arena `mapimage`; since the arena work the old `LUI.MPLobbyMap.SetMapImage` wrapper is gone (9 Dec). After option D a map picked in the lobby gets its engine arena at once (`ui_mapname` callback).

## Porting scripts

- AW: `tools\aw-port\port-map.ps1 -Map <map>`: dump, CSV, GSC, build, deploy to `hmw-usermaps\<map>`, build `<map>_load`. Checks: `tools\aw-port\check-map.ps1`.
- MW3: `tools\mw3-port\port-map.ps1 -Map <map> -All`; deploy copies `<map>.ff` and `tools\mw3-port\templates\<map>.arena` to `hmw-usermaps\<map>`.
- Shared toolchain and gates: [ports/common.md](ports/common.md); map details [ports/aw-maps.md](ports/aw-maps.md), [ports/mw3-maps.md](ports/mw3-maps.md).

## Related

[arena.md](arena.md), [factions.md](factions.md), [usermap-size.md](usermap-size.md), [../history/usermap-map-command.md](../history/usermap-map-command.md).
