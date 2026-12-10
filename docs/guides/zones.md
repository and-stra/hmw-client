# zone-check: asset name collisions between our zones and the zones loaded before them

## Our zones (since Z3, 6 Dec 2026)

Our content is **8 zones**, all built from **dumps of HMW's/MWR's zones** by
`tools\zone\repack.ps1` (the user's rule change of 1 Dec: our own zones may repack HMW assets,
built only by script; dumps and built zones never go into a repo):

| zone | holds | replaces |
|---|---|---|
| `mwx_weapons` | every weapon outside MWR's stock zones: HMW's DLC weapons (CM901, ACR 6.8, L118A, AS50, D25S, MSR, M320 GLM, KSG, ...), the MWR stock DLC weapons + melee, the AW crossbow (part `aw_crossbow`), the elemental camos, with their CAC icons, names, preview and world/view models | `hmw_nightshade`, `hmw_mwr_weapons`, `hmw_aw_weapons` |
| `mwx_factions` | factions/team emblems, DLC factions, the arab glove fix, the MWR-style HMW CAC icons (part `hmw_icons`) | `hmw_dlc_factions` |
| `mwx_gameplay` | in-match leftovers: killstreaks + their models, stock prop-hunt models, stock melee sounds/fx, faction announcer voices, splash images, the missing-asset stand-ins (renamed from `mwx_killstreaks` 10 Dec) | `hmw_dlc_killstreaks`, `hmw_killstreak`, the stock `patch_common_mp` |
| `mwx_attachments` | attachments + the MWR thermal | `hmw_attachments` |
| `mwx_mw2_rifles`, `mwx_mw2_smg_lmg_sniper`, `mwx_mw2_secondaries` | the HMW MW2 weapon sets (ar1 / smg+lmg+sniper / shotgun+pistols) | the matching `hmw_*` zones |
| `mwx_ui` | usermap loadscreens, our mode strings, UI assets | `hmw_patch_ui_mp` |

HMW's own zones stay in `hmw-mod\zone` but are **not loaded**: 8 zones + the loaded mod = 9
fastfiles, the measured limit (`investigations/zone-load-stall.md`, ZL-5: a 10th fastfile stalls
the next map that streams `imagefile48`). **Never add a tenth zone**; new content goes into a new
*part* of an existing one (`src\client\component\patches.cpp` holds the list).

### Parts: how to add content

Each zone is assembled from part files, one per content group, so new content = a new part:

```
GAME\zone_source\mwx_weapons\{hmw_dlc,hmw_dlc_ui,mwr_dlc,mwr_melee,aw_crossbow,...}.csv
GAME\zone_source\mwx_factions\{factions,arab_glove,hmw_icons}.csv
```

The part table is `$PARTS` in `tools\zone\repack.ps1`: `part`, `source` (a zone name that is dumped
from `GAME\zone` or `hmw-mod\zone`), `filter` (`weapon`, `weapon+attachment`, `ui` = material/image/localize, `all`) and an optional
`include`/`exclude` regex on the asset name. To add content:

1. add an entry to `$PARTS` (a new part name, the source zone, the filter);
2. run `powershell -File tools\zone\repack.ps1 -Zone <zone>` - it dumps the source zone if
   `F:\hmw-workspace\work\dump\<zone>\<zone>.csv` is missing (paths.json `zones.dump`), writes the
   part file, merges the parts into `GAME\zone_source\<zone>.csv` (de-duplicated by `type,name`),
   optionally drops assets that another loaded zone already defines (`-DropDuplicates`, off by
   default; logged as `[repack] dropped <n> duplicates (<zone>)`), copies the source assets into
   `GAME\zonetool\<zone>` and builds `GAME\zone\<zone>.ff/.pak` (the previous `.ff/.pak` is kept as
   `.bak-<stamp>`);
3. `-Zone mwx_weapons` builds one zone, `-NoDump` reuses the dumps, `-Clean` throws the generated
   sources away first, `-NoBuild` stops after the merged CSV.

Options: `-GameDir`, or `HMW_GAME_DIR`, or `paths.json` (`games.mwr_hmw`). The tool is
`GAME\x64zt.exe`. A source zone that only exists in `hmw-mod\zone` is copied into `GAME\zone` for
the dump and moved to `_migration\archive\zone-dump-copies\` afterwards (the client searches
`hmw-mod` first, so that copy is never what the game loads).

A build must rewrite the zone after the `.bak-<stamp>` copy was taken; `repack.ps1` restores the
backup and fails otherwise (a killed `x64zt` used to be reported as a successful build with the old
size). The `hmw_dlc` part is `weapon+attachment`, not `all`: with all 4,525 nightshade rows the
`x64zt -buildzone` link phase did not finish in 52 minutes (one saturated core, no I/O) in WCAP-3,
so the whole zone is not a buildable part; add the missing content as a smaller part instead.

## Why

The engine loads our zones (`mwx_ui` ... `mwx_factions`, in the order of `patches.cpp`) **after**
the stock MWR zones. An asset with the same name as one of theirs replaces it for
the whole game, not only for our weapons. The AW port did exactly that with generic materials,
techsets and images and broke Create-a-Class previews (docs/weapons/aw-plan.md, the regression
section; the AW weapons are gone except the crossbow, which ships as `mwx_`-named parts).

Rule, from now on:

- our zones contain **no asset whose name already exists** in a zone loaded before ours,
  unless the content is identical, or the name is listed in `overrides.txt` (empty on purpose);
- shared assets that already exist in HMW/MWR are **referenced**, not included;
- an AW asset that differs from a same-named HMW/MWR asset gets an AW-specific name
  (`_aw` suffix) and the referencing material/model is repointed to it.

### A same-name asset is not a reliable override (7 Dec 2026)

Checked in game: our `mwx_factions` shipped materials named like HMW's CAC icons
(`h2m_weapon_*`, defined in HMW's early zones) and `mwx_attachments` shipped `thermalmwr*`; the game
kept HMW's icons (also through `RegisterMaterial(name)`) and the stock MWR guns kept the stock thermal
(their weapon assets hold pointers to the attachment structs of the zone loaded first). So when we
*want* to replace something HMW/MWR loads earlier, give our asset its own name (`mwx_` prefix) and
point the users at it - in the client (statstable cell, asset pointer) or in an asset we build
ourselves. Examples: `stock_weapons.cpp` `use_mwx_icons` (statstable icon column), `weapon.cpp`
`use_mw2_thermal_model` (attachment model pointers). An override that works today, such as
`override/mp/camotable.csv`, is a stringtable read by name when it is first used.

## What "identical" means

Same dumped content, not just the same name:

- material: sha1 of the material JSON **plus** the sha1 of every image/techset it names;
- model/animation: sha1 of the `.xmb` **plus** every material name embedded in it;
- image: sha1 of the `.h1Image` header **plus** all `<name>_streamN.pixels` payloads;
- everything else: sha1 of the dumped file.

A zone build links assets by pointer, so a linked asset is byte-identical by construction -
those show up as `identical` and are allowed. A name that appears with **different** content
is a collision and fails the build.

## Use

```
powershell -File tools\zone-check\build-index.ps1          # (re)build index\prior.json
powershell -File tools\zone-check\build-index.ps1 -List    # what is indexed
$py tools\zone-check\zone_check.py check --zone-source "<GAME>\zonetool\mwx_factions" --index tools\zone-check\index\prior.json
```

(`$py` = the workspace interpreter, `F:\hmw-workspace\tools\python\python.exe`; there is no
`py -3` on this PC, X6 in the backlog.)

`check` also enforces the **startup zone list** of `src\client\component\patches.cpp`: more than the
measured limit (9 loaded fastfiles, `STARTUP_ZONE_LIMIT`, see
`investigations/zone-load-stall.md`) fails the check, so a build cannot silently add a 10th startup
zone. On its own:

```
$py tools\zone-check\zone_check.py startup [--limit N]
$py tools\zone-check\zone_check.py duplicates --zone-source <zonetool dir> --zone-source <dir> --index index\prior.json
```

`duplicates` lists asset names that appear in more than one of our zones, or in one of ours and one
of HMW's (the index has to contain that HMW zone).

`build-zone.ps1` runs the check after every build and throws on a collision. `overrides.txt`
holds the deliberate exceptions, one `type/name` per line.

## Index coverage

Indexed from the dumps on this machine (`F:\hmw-workspace\work\dump` + `refs\dumps`):
`patch_common_mp`, `patch_ui_mp`, `ui_mp`, `hmw_patch_common_mp`, `hmw_patch_ui_mp`,
`hmw_attachments`, `hmw_ar1`, `hmw_rangers`, `post_gfx`, `hmw_dlc_factions`.

**Not yet indexed** (the script prints the current list): `common_mp`, `hmw_smg`,
`hmw_shotgun`, `hmw_killstreak`, `pre_gfx`, `patch_code_post_gfx_mp`. Until they are dumped,
a collision in those zones is not detected. Dump with
`build-index.ps1 -Dump` (x64zt, one zone per run; `common_mp` needs ~20 GB free while dumping,
delete the dump afterwards - the index keeps only names + hashes).

Everything in the index is generated data (names + sha1); it is safe to rebuild at any time.

## Limits

- The check runs on the **zonetool source** of a zone (what we author). It does not yet
  re-read the built `.ff`; the source is the only place a differing asset can come from,
  because everything else is linked by reference. `-Verify` (dump the built zone and compare)
  is the planned extension for release checks.
- Names are compared case-sensitively, like the asset system.
- Only the directories in `TYPE_DIRS` are indexed; add a mapping there when a new asset type
  appears in a zone we ship.

## Zone sources in git

The text parts of the sources live in `assets/zones/<zone>/` (CSV, converted weapon/attachment
JSON, overrides, build scripts) - today only the dead `hmw_aw_weapons` and `hmw_mwr_weapons` CSVs
are left there (kept as history, see `assets/zones/README.md`); the live parts are generated by
`repack.ps1` into `GAME\zone_source\`. The binary parts (streamed pixels, xsurface .xsb, .xmb,
compiled shaders .cso) are game-derived and stay in the dumps, re-created with the dump commands.
The current built zones stay in `GAME\zone\`.
