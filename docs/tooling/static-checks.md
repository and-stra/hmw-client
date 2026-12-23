# Static map checks (map-doctor) - the art a map names, checked without the game

`tools\map-doctor\` holds three read-only checks that cover what the build checker and the e2e
matrix do not: a material's own references, the per-map entity lump, the `mp/*table.csv` rows, and
the pixels of the screenshots the matrix already saves. Nothing here starts the game or builds a
zone, so it runs before a build, after a build and next to a running matrix.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\map-doctor\run-all.ps1 -All
```

| check | finds | example it would have caught |
|---|---|---|
| `map_doctor.py` | a map material's `textureTable` image or `techniqueSet` that no loaded zone has; the arena card verdict (`MISSING`, `LOWRES`, `NO_LOADSCREEN`) | the ported maps' missing soldier/faction textures, `preview_` cards used for a sharp map (C3) |
| `name_lint.py` | `*.d3dbsp.ents` model/material/sound/fx values, `mp/gametypestable.csv`, `mp/factiontable.csv`, `mp/awardtable.csv`, and asset-taking calls in `GAME\mwx` | the AW mode icons and HMW faction props/stings that no loaded zone ships (C5, C7) |
| `shot-scan.ps1` | screenshots whose frame is a fallback colour (red / magenta / black / flat / checker) | the red mode panel and the black Predator screen |

Details, columns and limits: `tools\map-doctor\README.md`.

## Relationship to the reference lint

[`lint.md`](lint.md) (`tools\zone-check\refs.ps1`, part of the pre-commit check) validates the
references **our content** makes - GSC precache names, weapon defs, string keys, the MAP SELECT Lua
and the material images of the materials it sees. It does not walk a map's own materials, the
entity lumps or the `mp/*table.csv` rows, and it never looks at a rendered frame. The two are
complements: keep refs.ps1 green for our zones, use map-doctor for the maps themselves.

## Reading a finding

A finding is a **candidate**, ranked, not a verdict:
- `refs` (map_doctor) = how many of the map's materials name the missing asset; higher is likelier
  to be visible.
- `in_ents` / an `ents` row = a prop or sound the entity lump asks for; it silently does not spawn.
- `elsewhere` = the asset ships in a zone that is **not** loaded (the `h1_playlist_infect` class):
  the fix is a zone/part, not new art.
- A material can be present and still render wrong (broken technique/statebits). The techset check
  only catches a **missing** techset; a broken one needs a render.

## GSC calls - the compile rules, checked without the game

`tools\gsc-check\check-calls.py` (run by `check-all.ps1`, so by every pre-commit check) covers the
three call errors the path check cannot see. They are compile failures, not runtime ones: the
script that hits one never loads, and the mode or the test that needed it is simply missing in game
(that is how `player sethealth(...)` and a bare `mwxgridironbotthrow(...)` cost a night, 23 Dec 2026).

The client compiles every script under `data\` from disk itself (`script_loading.cpp`, an
`xsk::gsc::h1::context`), so the names it can resolve are exactly the H1 tables in
`deps\gsc-tool\src\gsc\engine\h1_func.cpp` / `h1_meth.cpp` plus every `function::add("name", ...)` /
`method::add("name", ...)` in `src\`. That union is `tools\gsc-check\client-builtins.txt`
(`check-calls.py --list` regenerates it; `--verify-list` in check-all fails when it drifts).

| rule | what it catches |
|---|---|
| method position | `obj name(...)` where `name` is not a builtin method and not defined in the script or an `#include`: `player sethealth(x)`, `elem setpoint(...)`, `self giveperk(...)` (giveperk is `maps\mp\_utility`'s script function) |
| bare cross-file call | `name(...)` where `name` is defined in another scriptfile (ours or H1/HMW's): the caller must write `maps\mp\...::name(...)` |
| method as function | `getvelocity(x)`: the assembler asks `func_id("getvelocity")` and only a method id exists |
| unresolved `#include` | `#include mwx\tests\nope`: the compiler reads the include at compile time and the whole script fails |

`check-calls.py --self-test` feeds one snippet per class (plus the fixed forms) through the same
code, and check-all runs it: a silently broken gate is worse than none. A real compile still needs
`gsct` (`build.sh`, GCC or clang - MSVC rejects gsc-tool's `parser.hpp emplace(const T&)`), so this
is a proof by table, not a bytecode build.
