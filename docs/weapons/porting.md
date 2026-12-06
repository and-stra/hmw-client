# Porting a weapon (MWR / MW2 / MW3 / AW content into MWX)

Everything a new weapon needs, in the order that works, and every pitfall the cleanup work hit
(6 Dec 2026, F1 crossbow) with its symptom, cause and where it is handled now.

## The recipe

1. **Assets** - dump the source zone (`x64zt dumpzone <zone> -game h1|s1 ...`), collect the weapon
   def, view/world models, surfaces, materials, techsets, images (streamed images need
   `-dump_streamed_image` and the `imagefile*.pak` files visible to the tool), icon and sounds.
   Build our zone with `tools\zone\repack.ps1` (never by hand, never into a repo).
2. **Zone membership** - the weapon def, its models and its materials must be in a zone the client
   loads at startup (`src\client\component\patches.cpp` list) or in a transient zone the weapon's
   `hasTransientModels` loads. `tools\zone-check\refs.ps1` checks every name.
3. **Transient row** - `tools\zone\transients.csv` (`ref, def, source dump zone, view model, world
   model, mode`), then `python tools\zone\transients.py --list tools\zone\transients.csv` (it builds
   the zones and `transient\common_core_mp.asslist`). A row for a weapon that exists in no zone is a
   lint error; a removed weapon must lose its row (the stale `h2_bizon` row cost a 30 s load).
4. **CAC row** - `src\client\component\stock_weapons_data.hpp` (one row: ids, class, name key, ref,
   icon, attachment columns) and `stock_weapons::in_cac_scope` (the ref). The row id must not
   collide with HMW's; the name key must be localized (see 7).
5. **Validators** - `data\mwx\scripts\mp\mwr_weapons.gsc` (`mwx_isvalidprimary` /
   `isvalidsecondary` / `isvalidmeleeweapon`). They are installed for both the `_class` and the
   `custom_weapons` functions; a weapon missing here is silently dropped from a class.
6. **Name builder** - a weapon with **one** def (`<ref>_mp`, no `_<attachment>`/`_camoNNN`
   variants) must be built as the plain name: `mwx_buildweaponname` in `mwr_weapons.gsc` does that
   for `iw5_` refs. Otherwise the class builds a name with no def, `giveweapon` fails and the player
   keeps the secondary (the crossbow bug).
7. **Localization** - the def's `szDisplayName` is a *key*: it must exist as a localize asset named
   exactly that key in a loaded zone. `tools\zone\gen-strings.py` writes our keys into `mwx_ui`
   (`tools\zone\strings-extra.txt` for keys that no C++ table has, e.g. `WEAPON_*` of a ported
   gun); the C++ overrides only cover `Engine.Localize`, not a compiled `&"KEY"` or the HUD name.
   A missing key shows garbage in the HUD (`UI_MP/SCRIPTMENUS/.MENU` for the crossbow).
8. **Playerdata enum** - the CAC stores a class slot as an 8-bit index into the playerdata `Weapon`
   enum. `ddl_weapon_enum.cpp` extends that enum at runtime (once per DDL def, in
   `CL_PlayerData_GetDDLBuffer`) for every in-scope ref. The enum holds at most 256 members
   (51 free duplicate indices + appends).
9. **CAC UI** - `data\mwx\ui_scripts\cac_weapons\__init__.lua` (in-scope filter) and, for AW,
   `data\mwx\scripts\mp_patches\aw_weapons.gsc` (build name + validator).
10. **Icons** - `hmw-workbench -weapon <name> -icon -out <dir>` (4x supersampled TGA/PNG), then
    pack the TGA set into the icon zone with x64-zt.
11. **Camos / attachments** - decide per weapon: a single-def weapon (crossbow) has no
    `_camoNNN`/`_<attachment>` variants, so it must keep the plain name (5) and the CAC should not
    offer camos/attachments it cannot show. Stock-class kits come from the stock statstable.
12. **Checks** - `tools\gsc-check\check-all.ps1` (includes the reference lint), then the workbench
    sheets (`tools\sheets\make-sheets.ps1 -Mode attach|camo|icons`), then
    `test-client.ps1 -Name <test>`; `tools\test\cac-attach-match.ps1 -Weapon <ref>` proves the class
    path, `spawn_player` proves the spawn helper.

## Pitfalls (symptom -> cause -> where handled)

| symptom | cause | handled by |
|---|---|---|
| ported gun not in a class, no error | HMW's `isvalidprimary`/`isvalidsecondary` only know h1_/h2_ refs | `mwx_isvalidprimary` etc. installed on both `_class` and `custom_weapons` (`mwr_weapons.gsc`) |
| gun in the CAC list, match spawns the secondary | the class built a name with no def (`_<attachment>`/`_camoNNN` on a single-def weapon) | `mwx_buildweaponname` (plain `<ref>_mp` for `iw5_`), single-def rule in 6 |
| HUD shows garbage (`UI_MP/SCRIPTMENUS/.MENU`) | `szDisplayName` key has no localize asset | `gen-strings.py` + `strings-extra.txt` into `mwx_ui` |
| CAC pick silently does nothing | playerdata `Weapon` enum (8-bit, 228 members) lacks the ref | `ddl_weapon_enum.cpp`, patched in `CL_PlayerData_GetDDLBuffer` once per def |
| 30 s freeze when a gun is given | its transient zone is large / many transients queue | `tools\zone\transients.csv` + `transients.py`; remove stale rows; the lint flags rows of removed weapons |
| two `replacefunc` on one function, winner by load order | two scripts replace `_class::isvalidprimary` | one validator (`mwx_isvalidprimary`) is the only implementation; `aw_weapons` delegates to it |
| `getloadout` calls its own `buildweaponname`, not `_class`'s | HMW's script-local call | `mwx_buildweaponname` replaces both |
| camo/attachment model missing | the source has no variant (AW crossbow, some MWR DLC) | keep the plain name; offer only the attachments that mount (workbench `-fit-report`) |

## Cross-game notes

- **AW (`iw5_` refs)**: the AW assets are named `<ref>_mp` with no variants; the attachments are
  engine-side (ADS anim/reticle only). The camo is applied to the base model. The AW zones are
  parked (content freeze) - only the crossbow is in scope, as a sniper.
- **MWR DLC**: the attachments are MWR kits (`acogmwr`, `reflexmwr`, ...) and the engine resolves
  the `_<kit>` suffix, so the row's attachment columns must list every kit the class should offer.
- **MW2/MW3**: HMW's own statstable/customweapons rows are authoritative; only the unreleased DLC
  guns need our rows (`h2_mp7`, `h2_fmg9`, `h2_pm9`, `h2_mp412`).
