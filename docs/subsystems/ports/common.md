# Map ports: shared toolchain and gates

What AW and MW3 map ports have in common: the converter (x64-zt), the scripts, the accepted stock gaps and the gate a port must pass. Per-game detail: [aw-maps.md](aw-maps.md), [mw3-maps.md](mw3-maps.md).

## Converter: x64-zt

- Fork of the zonetool-style tool: `F:\x64-zt`, github `and-stra/x64-zt` (remote `origin`). Binary used by the scripts: `GAME\x64zt.exe`.
- Branches in use (local): `mw3-aipaths` (checked out; also on origin), `techset-json-guard`, `aipaths-v26`, `mw3-park`, `develop`. Remote also has `max-image-size`, `mw3-fx-fix` (merged into `mw3-aipaths`, e8d25615).
- `mw3-aipaths`: f89aa5dc and 9b6a372a make the H1 aipaths writer take Bot Warfare waypoints (`parse_from_botwarfare`, `src/games/h1/assets/aipaths.cpp`); 779f994a compresses RGBA iw5 normal maps to BC5 instead of failing.
- `techset-json-guard`: 42017ffe reads a `.techset.json` without killing the build.
- Dumps: AW is dumped with `dumpmap h1 <map>` in the AW install; MW3 with `tools\mw3-port\mw3-dump.ps1` and the zonetool DLL (32-bit MW3, read-only install, run root on F:).

## Scripts

| script | job |
|---|---|
| `tools\aw-port\port-map.ps1 -Map <m>` | AW: dump, copy to `GAME\zonetool\<m>`, `generatecsv`, map GSC, `buildzone`, deploy to `hmw-usermaps\<m>`, build `<m>_load`. Switches `-SkipDump -SkipBuild -NoDeploy -NoCache -MaxImageSize` |
| `tools\aw-port\check-map.ps1 -Map <m>` (`-All`, `-Port` for live checks) | the automatic port checks, one `PASS/FAIL` line each |
| `tools\aw-port\closure-exclusions.txt` | names the closure check accepts as missing (`type,name,reason`, prefix `*`) |
| `tools\mw3-port\port-map.ps1 -Map <m> -All` | MW3: `-Stage -Csv -Textures -Materials -Bots -Build -Deploy` |
| `tools\mw3-port\mw3-build.ps1 -Csv / -Build / -Deploy` | stage the dump, generate and fix the CSV, build the zone, deploy |
| `tools\mw3-port\fx-gaps.csv` | `map,fx,source,from`: fx a port asks for at runtime that its dump lacks; `-Csv` stages each (source `stage` = an H1/HMW zone, `map:<n>` = the map's own effect) |
| `tools\mw3-port\techset-forced.txt`, `techset-overrides.txt` | techset rewrites |
| `tools\mw3-port\stage-cards.ps1` | map cards into `mwx_ui` ([../usermaps.md](../usermaps.md)) |
| `tools\mw3-port\bw-waypoints.py` | Bot Warfare waypoints to aipaths CSV ([../bots.md](../bots.md)) |

`port-map.ps1` (MW3) refuses an MW3 run root on `D:`; the MW3 install is read-only and dumps go to F:.

## Stock gaps

`F:\hmw-workspace\work\aw-rebuild\stock-gaps.txt`: accepted `type,name` rows the runtime may request without a result, because H1's stock zones have no data (examples: `material,waypoint_esports_sab_target*`, `sound,underwater_enter/exit`, `physics_suitarmor_default`). The e2e check (d) fails on any missing-asset name not in this file. esports/MLG caster assets are out of scope (14 Dec).

## The gate (user decisions)

- A port ships all modes, bots and props at once (11 Dec): the arena's mode list, bot paths ([../bots.md](../bots.md)) and the prop-hunt/mprops prop set, not a map first and the rest later.
- MW3 ports meet the same 100% compat standard as AW ports (14 Dec), with bots as good as the existing MW3 maps.
- No added ladders; full MWX mode compatibility (5 Dec, AW maps).
- Zone asset removals follow the asset-removal rule (3 proofs, reviewed list, build diff) in `F:\hmw-workspace\AGENTS.md`.
- Port-only changes stay in our own zones and `hmw-usermaps`; HMW zones are never edited.

## The end-to-end checker

`tools\test\e2e-map.ps1 -Map <m>` (drives `mode-run.ps1`, one private-match lobby, 6 bots):
- a) modes: every mode in the arena's list (or `-Modes`, `-CoreModes`) loads, 45 s in game (objective modes 180 s), 0 console script errors, bots move, objective modes need bot score > 0.
- b) streaks: `streaks.ps1`, every hardpoint granted and used once, no crash.
- c) end: war with a 1-minute limit ends and shows the end screen.
- d) missing: `mwx-logs\missing-assets.log` only holds names in `stock-gaps.txt`.
- e) hud: a war HUD shot to `reports\shots\awfinish\<m>.png`.
Output: `work\awfinish\e2e\<m>.json` and one row in `F:\hmw-workspace\reports\AW-FINISH-matrix.md`. `e2e-all.ps1` runs the maps. Usage: [../../tooling/testing.md](../../tooling/testing.md).
- Note: c does not test map rotation; a client-hosted private match does not rotate.

## Open

- open: `closure-exclusions.txt` sits in `tools\aw-port` and `port-map.ps1` (MW3) does not reference it; whether the MW3 flow has an equivalent closure check is not documented.
- open: the AW matrix has FAIL rows (e.g. mp_bigben2: koth/dom bots score 0, hp died) at the 14 Dec snapshot; current state is in the matrix file, not here.
