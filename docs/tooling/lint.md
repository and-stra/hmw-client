# Reference lint (W0) - the names our content uses, checked statically

`tools\zone-check\refs.ps1` (Python part: `zone_check.py refs`) checks every reference our
content makes against what the zones the client loads actually contain. It runs without the
game and without dumping the loaded zones, so it is part of the pre-commit check
(`tools\gsc-check\check-all.ps1`; `-SkipRefs` skips it).

```
powershell -File tools\zone-check\refs.ps1 [-Out <file>] [-Json <file>] [-Quiet]
```

Report: `F:\hmw-workspace\reports\lint.md` (not in the repo). Exit code 1 when there is an
error that is not in the baseline.

## What it checks

| check | source | rule |
|---|---|---|
| string keys | `data\mwx` GSC `&"KEY"` / `iString("KEY")`, Lua `Engine.Localize("KEY")` | the key must be in a localize asset (stock dump, HMW/our `localizedstrings` dumps) or in a `localized_strings::override` in C++ |
| assets | GSC `precachemodel`/`precacheshader`/`loadfx`, weapon defs (`hudIcon`, `killIcon`, `worldModel`, `gunModel`, ...), the MAP SELECT Lua | the name must be defined by a zone of the load set |
| material images | a referenced material's `textureTable` | every image must exist (else the checkerboard) |
| weapon names | def `szDisplayName` | a key (contains `_`) must be localized |
| transients | `tools\zone\transients.csv` | the def's `gunModel`/`worldModel` must equal the row, `hasTransientModels` must be set, and a `build` row's model must be in its built `mp_{vm,wm}_<ref>_base_tr` zone |
| maps | installed `hmw-usermaps` + `aw_maps` Lua | the MAP SELECT preview material must exist, and a `preview_<map>_vote` is reported when missing |

The load set is the per-zone asset listing the game ships (`GAME\asset_listing\h1\*.zone`),
the startup zones of `patches.cpp`, the transient `mp_*_tr` zones, the mod zones and the
dumped `*_load` map zones. Localize keys come from `F:\refs\binaries\h1_dump\h1_dump\localize.json`
(stock), every `localizedstrings` dump on this machine, our `data\zonetool\*\localizedstrings`
sources and the C++ override table.

## Severity

- **error** - nothing loaded defines the name, or the key is registered nowhere. Fails the check.
- **known** - an error listed in `tools\zone-check\refs-baseline.txt` with the CLEANUP item that
  fixes it. Listed, does not fail. Remove the line when the item is fixed.
- **warning** - incomplete evidence: H1/HMW's own localize assets and map zones are only partly
  dumped, and a compiled `&"KEY"` ref that only C++ registers is the AON-hint class (the
  frontend path is covered, a HUD label resolved by string index is not).
- **allowlisted** - `tools\zone-check\refs-allow.txt`, a name that exists where the lint cannot
  see it, with the reason.

## Limits (by design)

- It cannot see HMW's own localize asset (the patch zones are not dumped) or a map zone that was
  never dumped; a key or name used by H1/HMW's own scripts is therefore a warning, not an error.
- It does not render anything: a material whose images exist can still be the wrong texture.
  That is what the workbench sheets (W1-W4) are for.
