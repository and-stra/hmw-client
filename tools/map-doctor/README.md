# map-doctor - static asset checks for our maps (no game, no build)

Three read-only checks that look at what the existing gates do not:

| tool | question | needs |
|---|---|---|
| `map_doctor.py` | does every image/techset a map's materials name exist in a zone that loads with that map? | `zonetool\<map>\materials`, `asset_listing` |
| `name_lint.py` | do the map's entities, the mp/*table.csv rows and our own script calls name assets that exist? | `dump\assets\maps\mp\*.ents`, `dump\assets\mp\*.csv`, `GAME\mwx` |
| `shot-scan.ps1` | do the screenshots show a fallback colour (red / magenta / black / flat / checker)? | the matrix's PNGs |

The build checker (F1) proves that a zone source's names have definitions; the e2e matrix proves
a map loads and its console/missing-asset log is clean. Neither looks at what a material
*references* nor at the rendered image, so "present-but-wrong" art (CLEAN-FIX-3 C6/C7/C10) and
"shipped in a zone we do not load" only surface in playtest. These three close that gap from files.

## Run

```powershell
# everything: every installed usermap, the tables, our scripts, the last matrix screenshots
powershell -NoProfile -ExecutionPolicy Bypass -File tools\map-doctor\run-all.ps1 -All

# one map, no screenshots, fail the step when something is found
... run-all.ps1 -Map mp_carbon -Shots none -Fail

# single checks
python tools\map-doctor\map_doctor.py --map mp_carbon --show 20
python tools\map-doctor\name_lint.py --all --tables --text
powershell -File tools\map-doctor\shot-scan.ps1 -Dir F:\hmw-workspace\reports\CLEAN-MATRIX-2
```

Output goes to `F:\hmw-workspace\reports\map-doctor\<stamp>\` (never into the repo):
`all.tsv`, `<map>.tsv`, `cards.tsv`, `name-lint.tsv`, `shot-scan.tsv`.

The loaded zone set is taken from the running client's own log (`mwx-logs\load_times.log`, the
zones of the last session, with transient/imagefile zones and the session's own map zones
filtered out). `--zones <file>` (one zone per line) overrides it, e.g. for a zone-list experiment.

## Reading the output

`map_doctor.py`, `all.tsv`:

| column | meaning |
|---|---|
| `type` | `image` or `techset` (what the material asks for) |
| `refs` | how many materials of the map name it (higher = more likely visible) |
| `referrer` | one of those materials, so the asset can be found again |
| `in_ents` | the map's entity lump names it too (a prop that will not spawn) |
| `elsewhere` | it exists in a zone that is **not** loaded - the h1_playlist_infect class: the asset ships, the fix is a zone/part, not new art |

`cards.tsv` carries the arena card verdicts: `MISSING` (mapimage material in no loaded zone),
`LOWRES` (arena uses `preview_<map>` while `loadscreen_<map>` exists - CLEAN-FIX-3 C3),
`NO_LOADSCREEN` (no `loadscreen_<map>` anywhere - C2).

`name_lint.py`: `ents` = a prop/sound/material the entity lump asks for and the map cannot
provide; `table` = a `mp/*table.csv` row pointing at a missing asset; `text` = an asset-taking call
in `GAME\mwx` (`RegisterMaterial`, `precachemodel`, ...) whose name is in no loaded zone.

`shot-scan.ps1`: a flag is a candidate. `RED`/`MAGENTA` = a fallback-colour panel; `BLACK` = a
frame that is black but not the loading screen; `FLAT` = one saturated colour over a third of the
frame; `CHECKER` = the missing-image checkerboard; `WARM` = orange/red dominance. `dark`/`warm` are
also plain columns, so a real red effect on a night map can be told apart from a broken panel.
Loading-screen frames (`<map>-load-NN`, `lobby-card-*`) are skipped by default (`-Ignore`).

## Limits (read before trusting a list)

- `map_doctor.py` reports what the map's materials **reference**, not what the map **draws**. A
  zone ships materials nothing uses; the `refs`/`in_ents` columns rank them, they do not prove it.
- A material can be present and still render wrong (broken technique/statebits). The techset check
  catches a *missing* techset only; a broken one needs a render (screenshot or in game).
- `name_lint.py --text` only looks at asset-taking calls, not at every quoted string, to stay
  precise. A name that is a weapon ref (`h1_ak47`) or a map name is not an asset and is skipped.
- `shot-scan.ps1` sees whole-frame statistics. Small in-world artefacts (a red light, a black blob
  over water) are usually below the threshold; those are better found from the asset side
  (`map_doctor.py` names the missing texture/techset that causes them).
- Nothing here needs the game or a build, so it can run while a matrix or a build is running.

## Where it plugs in

- After a zone build: `map_doctor.py --all --fail` (seconds) before the matrix spends 15 minutes.
- After a matrix run: `shot-scan.ps1 -Dir reports\CLEAN-MATRIX-2 -Fail`.
- Before a playtest: `name_lint.py --tables --text` (the table rows are what the menus read).
