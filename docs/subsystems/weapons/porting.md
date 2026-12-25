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
6. **Name builder** - the class builder (`custom_weapons::buildweaponname`) appends `_<attach1>`
   and `_camoNNN` to `<ref>_mp` for every ref. For a single-def weapon (the AW crossbow) that name
   has no asset, `giveweapon` fails and the player keeps the secondary (the F1 playtest bug).
   Fix it by **building the variants**, not by hiding the options: `tools\zone\gen-crossbow-variants.py`
   writes one def per sight kit (`iw5_exocrossbow_mp_acog/_reflex/_holo/_thermal`) into
   `work\dump\crossbow_variants\` (repack part `crossbow_variants`), and `aw_weapons.gsc`
   (`aw_has_variant`) drops a kit that has no def, so a combination without a def falls back to the
   nearest one instead of giving nothing. The variant def is the base JSON with a new
   `szInternalName` and `attachments: []`; the engine mounts the kit's model on the weapon's tags.
   Camos need **no** def: the engine strips `_camoNNN` from the name and applies the camo design to
   the weapon's camo materials - the model must have them (`m/mtl_crossbow_camo`,
   `ms/mtl_crossbow_camo`; the MWR guns point `gunModel` at a `*_vm_camo` model).
   Weapon name table: every def costs one of the 256 names (`weapon.cpp`
   `selectable_weapon_names`, frontend budget 240), so keep the variant count small.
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
    path, `spawn_player` proves the spawn helper. Every CAC kit on every gun:
    `tools\weapon-check\` (README there): `attach-check.ps1` (static tag/model check, game-dumped
    kit list), `runtime-tags.ps1` (the same tags in the running game), `weapon-shots.ps1`
    (in-game contact sheets: real lighting).

## Pitfalls (symptom -> cause -> where handled)

| symptom | cause | handled by |
|---|---|---|
| ported gun not in a class, no error | HMW's `isvalidprimary`/`isvalidsecondary` only know h1_/h2_ refs | `mwx_isvalidprimary` etc. installed on both `_class` and `custom_weapons` (`mwr_weapons.gsc`) |
| gun in the CAC list, match spawns the secondary | the class built a name the engine cannot compose (attachment not in the def's `attachments` list) | list the attachment in the def (`$DEF_ATTACH_ADD` in `repack.ps1`, or the source def); `aw_has_variant` in `aw_weapons.gsc` drops kits the def lacks. Never ship plain-clone variant defs: they shadow composition and show no optic (crossbow, 6 Dec) |
| optic mounts but the built-in sight stays / optic floats in air | the model has no `tag_<optic>` or the sight is not on a tag the attachment's `hideTags` hide (`tag_sight_front_on`) | workbench tag edit on the build dump (`F:\hmw-workbench\tools\fit-crossbow-tags.ps1` is the recipe: rename + add_tag + move_tag + save_model); verify hip **and** ADS in game (RPC `input {"action":"press","command":"+toggleads_throw"}`) |
| ported DLC gun invisible in a match | its transient row is `stock` mode: the resident model is dropped but its materials are not kept | `transients.csv` mode `build` (keeps the closure materials resident) |
| DLC gun shows another gun's model (Fang 45 = Scorpion, S-TAC = M40) | HMW pointed the def at a stand-in model; the real MWR model lives only in the stock transient zones | `tools\zone\stage-stock-models.ps1` (dump `mp_vm/wm_<ref>_base_tr` into `work\dump\mwr_stock_models`) + `$DEF_RENAMES`; a transient row may list `vm|scope` models |
| a fix table "does nothing" for `mwx_weapons` | the tables were keyed `hmw_weapons`, the zone is `mwx_weapons` (same parts) | the alias loop before `Get-GameDir` copies every `hmw_weapons` table entry to `mwx_weapons` |
| DLC gun offers few kits | the CAC shows a kit only if `Engine.DoesWeaponSupportAttachment` holds, i.e. the def's `attachments` list has it | `$DEF_ATTACH_ADD` (repack) + `attach_kits.cpp` (kit rows for the MWR attachments) |
| HUD weapon name is garbage for h1_/iw5_ guns | `CG_GetWeaponDisplayName` uses HMW's table | `getweapondisplayname` in `ui_scripting.cpp` reads the def's `szDisplayName` |
| CAC preview shows the gun without its furniture kit (MP5/Mini-Uzi front part) while a match has it | the virtual lobby loads `scripts\vlobby_patches\` instead of `scripts\mp\`, so `mwr_weapons.gsc::mwx_add_base_kit` never runs; H1's builder only adds `_f#base` when `mp\furniturekits\base.csv` has a row, and no zone of this build carries that table | `data\mwx\scripts\vlobby_patches\mwx_vl_cac_base_kit.gsc` (replaces `_vl_cac::buildweaponnamecac`, era mwr only) |
| sniper draws two scopes with an ACOG | HMW adds the weapon's own `<weapon>scope` token whenever the class has no `acogh2`/`thermal` kit, so an MWR `acogmwr` kit got the default scope on top | `mwx_strip_default_scope` in `mwr_weapons.gsc` (last step before the camo suffix, inside the replaced `buildweaponnamecamo`) |
| a launcher offers an optic it cannot mount | HMW's statstable row lists a kit for a model with no rail | `clear_attachment_columns` in `stock_weapons.cpp` (M320: columns 11..24 blanked) + no camo for it in `mwx_buildweaponnamecamo` |
| red hands on one faction | the viewhands model references a material no zone has (`m/mtl_viewmodel_arab_opfor_glove`) | `mwx_fixes` part: the material as a copy of a working faction glove (`repack.ps1`) |
| camo tab shows the wrong set | the tabs are the groups of `mp/camotable.csv` (a row with an empty first column separates two tabs); an orphan row after an extra separator is never offered | `override/mp/camotable.csv` in `mwx_fixes` (full table, our order), loaded through the client's `override/<name>` lookup |
| HUD shows garbage (`UI_MP/SCRIPTMENUS/.MENU`) | `szDisplayName` key has no localize asset | `gen-strings.py` + `strings-extra.txt` into `mwx_ui` |
| CAC pick silently does nothing | playerdata `Weapon` enum (8-bit, 228 members) lacks the ref | `ddl_weapon_enum.cpp`, patched in `CL_PlayerData_GetDDLBuffer` once per def |
| 30 s freeze when a gun is given | its transient zone is large / many transients queue | `tools\zone\transients.csv` + `transients.py`; remove stale rows; the lint flags rows of removed weapons |
| two `replacefunc` on one function, winner by load order | two scripts replace `_class::isvalidprimary` | one validator (`mwx_isvalidprimary`) is the only implementation; `aw_weapons` delegates to it |
| `getloadout` calls its own `buildweaponname`, not `_class`'s | HMW's script-local call | `mwx_buildweaponname` replaces both |
| camo/attachment model missing | the def's `attachments` list or the model's tags lack it | add the attachment to the def and the tag to the model (rows above); never hide the option |

## Replacing one of HMW's tables/assets

Our client resolves `override/<name>` before the normal asset (fastfiles.cpp): a zone that ships
`override/mp/camotable.csv` (a stringtable asset named exactly that) wins over HMW's copy without a
C++ hook. Use it for a *whole* table we must reorder (`mwx_fixes` part in `repack.ps1`); use
`stock_weapons.cpp` when rows must be appended or edited per load. Assets no dump has (a material a
stock model references) go into the same `work\dump\mwx_fixes` source with a row in its CSV.

## Cross-game notes

- **AW (`iw5_` refs)**: the AW assets are named `<ref>_mp` with no variants. The crossbow def lists
  `["acog","reflex"]` (HMW's h2 optics); the engine composes `iw5_exocrossbow_mp_acog/_reflex` and
  mounts the optic on the `tag_acog`/`tag_reflex` added to the crossbow models (6 Dec refit); the ADS
  view comes from the crossbow's own `vm_crossbow_reddot/acog_ads_up` anims, so the optic height is
  tied to them (heights: `$ANIM_HEIGHTS` in `repack.ps1`; change them with the tag, 18 Dec). The camo is applied to the base model (`m/mtl_crossbow_camo`). The AW zones are
  parked (content freeze) - only the crossbow is in scope, as a sniper.
- **MWR DLC**: the attachments are MWR kits (`acogmwr`, `reflexmwr`, ...) and the engine resolves
  the `_<kit>` suffix, so the row's attachment columns must list every kit the class should offer.
- **MW2/MW3**: HMW's own statstable/customweapons rows are authoritative; only the unreleased DLC
  guns need our rows (`h2_mp7`, `h2_fmg9`, `h2_pm9`, `h2_mp412`).
