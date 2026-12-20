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
