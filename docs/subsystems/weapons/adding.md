# How to add a weapon (end to end)

The short version: a weapon in this client needs **six** things â€” a statstable row, a name, a whitelist
entry, the zone content, a CAC row (icon/attachments/camos) and a test. The MWR port
(`docs\subsystems\weapons\mwr.md`) is the reference implementation; this guide is the order that works and the
places that bite.

Examples below use the MWR stock gun `h1_xmlar` (XM-LAR) and the melee `h1_meleejun6` (Sarsaparilla).

## 1. The statstable row â€” `src\client\component\stock_weapons_data.hpp`

The file holds the stock MWR `mp/statstable.csv` rows verbatim, 68 columns
(`column_count = 68`, `stock_weapons_data.hpp:5`), `row_count` (computed from the row table, `:99`). Columns that matter:

| col | value | note |
|---|---|---|
| 0, 1 | `4402`, `9021` | stock weaponId / sort id; must not collide with HMW's table |
| 2 | `weapon_assault` | class -> CAC group (primary/secondary) |
| 3 | `WEAPON_XMLAR` | localized name key |
| 4 | `h1_xmlar` | **the ref**; the asset is `<ref>_mp` |
| 6 | `asl_xmlar` | CAC icon image |
| 11-31 | `acogmwr reflexmwr glmwr ...` | the valid attachments, in CAC order |
| 65 | `Gold` | stock unlock/camo column (not the camo list) |

`stock_weapons.cpp` appends the rows to `mp/statstable.csv` and `mp/customweapons.csv` at runtime, but
only when the `<ref>_mp` asset is loaded (`stock_weapons.cpp:250`, the asset check right above it) and
only for refs `in_cac_scope()` (`:111`, `:270`); the customweapons rows are prepended so our weapons
come first in the CAC (`:294`). Two hard rules from that file:

- **A stock id that HMW already uses must be skipped.** `3040` was `h2_sickle` in HMW's table, so the
  `h1_deserteagle55` row uses `3042` (comment above the row in `stock_weapons_data.hpp`).
- **A weapon HMW already offers must not get a second row** (`hmw_duplicates` in the CAC Lua, step 5).

Appending a row is not enough: the table patch is only valid while the assets are loaded, so the zone
(step 4) has to ship them.

## 2. The name â€” `src\client\component\mwr_weapons.cpp` / localized strings

`WEAPON_*` keys usually resolve from the game's language table. When they do not (the DLC guns ship
their strings in `hmw_nightshade`, which is not loaded), override them:
`localized_strings::override(key, name)` in `post_unpack` (`mwr_weapons.cpp:89-96`), with the tables
`gun_names` (`:23`) and `melee_names` (`:51`). Melee rows use `MWX_*` keys, so every one of them needs
an override; the 10 DLC melee rows also need their own icon in column 6 (shovel fallback otherwise).

The switch `mwx_weapons` (bool, default 1) is registered there too (`mwr_weapons.cpp:101`); a bool is
safe in `post_unpack`, a string dvar is not (register it in `scheduler::once(main)`).

## 3. The whitelist â€” `data\mwx\scripts\mp\mwr_weapons.gsc`

HMW replaces the `_class` validators with hardcoded `h2_*` switches, so an `h1_*` ref is rejected and
silently falls back to the class table's default weapon. `mwr_weapons.gsc` re-installs
`isvalidprimary` (`:38`), `isvalidsecondary` (`:99`) and `isvalidmeleeweapon` (`:147`) 0.5 s after
`main()`, and also replaces `scripts\mp_patches\custom_weapons::isvalidprimary/isvalidsecondary`
(`:32-33`) because HMW's `getloadout` calls its own copies.

Add the ref to the right switch. A primary that is only in the *secondary* list is exactly the `sas`
bug: the gametype gives the crossbow as the primary, the whitelist rejects it and the player spawns
with the M21 (`reports/Q18-audit.md`, step 3 of QUEUE-18).

## 4. The zone â€” `tools\zone\repack.ps1` (+ streamed images)

Our content lives in **one** zone, `mwx_weapons`, assembled from parts: `$PARTS` in
`tools\zone\repack.ps1:46`, one entry per content group. For weapons:

| part | source | filter | what |
|---|---|---|---|
| `hmw_dlc` | `hmw_nightshade` | `weapon+attachment` | HMW DLC weapons + attachments |
| `hmw_dlc_ui` | `hmw_nightshade` | `ui` + `include` regex | CAC icons/names (no weapon references them) |
| `mwr_dlc` | `hmw_mwr_weapons` | `weapon`, `exclude ^h1_melee` | MWR stock DLC guns (`:59`) |
| `mwr_melee` | `hmw_mwr_weapons` | `weapon`, `include ^h1_melee` | MWR melee (`:61`) |
| `mwr_scopes` | `mwr_scopes` | `weapon+attachment` | Dragunov/R700/S-Tac scopes (`:70`) |

To add content: add a part (or extend one), then run `repack.ps1 -Zone mwx_weapons` (dump -> part csv ->
`GAME\zone_source\mwx_weapons.csv` -> build -> `GAME\zone\mwx_weapons.ff/.pak`). The parts are the only
supported way in; hand edits are not reproducible.

**Streamed images are the classic trap** (QUEUE-16/W2-b). A weapon's textures may be streamed: the
zone declares the image but the pixels live in an imagefile pak. `x64zt dumpasset image <name>
patch_common_mp -dump_streamed_image` writes `streamed_images\<name>.h1Image` + `<name>_streamN.pixels`;
stage them in `GAME\dump\<source>\streamed_images` (`repack.ps1:419-427`). The engine tries `images\`
before `streamed_images\` (`repack.ps1:547-551`), so a bare header left in `images\` shadows the real
pixels -> flat red or a D3D crash. After adding streamed images, delete the zonetool pak cache
(`%LOCALAPPDATA%\zonetool\h1\mwx_weapons.pak.streams`), otherwise the new pixels are not packed.

**Load order** (menu): `mwx_ui, mwx_gameplay, mwx_attachments, mwx_mw2_rifles,
mwx_mw2_smg_lmg_sniper, mwx_mw2_secondaries, mwx_weapons, mwx_factions` (`patches.cpp`), then the
lobby. An asset in `mwx_weapons` may *reference* anything loaded before it, never the other way round.
Budget: 8 `mwx_*` zones + the loaded mod = 9 fastfiles; a 10th stalls the next `imagefile48` map
(`docs\subsystems\zones.md:3-17`). New content goes into a new *part*, not a new zone.

## 5. The CAC row â€” `data\mwx\ui_scripts\cac_weapons\__init__.lua`

The CAC builds `Cac.Weapons` from `mp/customweapons.csv` once, when its UI script loads â€” before the
weapon zones finish loading, so appended rows are missed. `sync_cac_weapons()` (`:49`) re-scans the csv
when the class menu opens and adds the missing refs; `remove_out_of_scope()` (`:92`) drops the deny-list
(`out_of_scope` `:9`, `hmw_duplicates` `:19`) and every `iw5_*` ref (AW is out of scope). A row needs a
non-empty class and type in the csv or it never renders (the type is derived from the class in
`stock_weapons.cpp`).

Icons: column 6 of the statstable row is the CAC image; the icon must exist in the zone (usually
`hmw_dlc_ui` for HMW's, the weapon asset itself for ours). `docs\subsystems\weapons\icons.md` covers the
renderer.

## 6. Camos and attachments

- **Attachments**: the CAC does *not* read the statstable columns. HMW's
  `Cac.GetValidAttachKits` (`ui_scripts\mp\create_a_class\utils.lua`, in `hmw_files`) walks the attach kits
  of `mp/attachkits.csv` (attach1..4 + a `Valid` weapon-type column), takes the weapon type from the
  `Cac.Weapons` group the ref sits in (`Cac.H2MGetWeaponTypeFromWeaponWithoutCategory` +
  `Cac.KitWeaponTypes`), and keeps a kit only if `Engine.DoesWeaponSupportAttachment(<ref>_mp, attach)`
  is true for every attach of the kit - i.e. the weapon asset's own `attachments` list decides. The
  statstable columns 11-31 are only what `maps\mp\_utility::getweaponattachmentarrayfromstats` returns
  to GSC (HMW's own `h2_*` rows list just `reflexmwr` there). Each variant is `<ref>_mp_<attachment>`;
  `giveweapon` also accepts an unknown suffix, so a give test proves less than it seems.
  MWR snipers get their furniture-kit scope even with "no attachment" (`_dragunovscope` etc.).
- **Camos**: `mp/camotable.csv` (369 rows) is global; the CAC stores the camo *name* (`camo016` = snake
  skin), not the row index. The class script appends `_camoNNN` (`_camo00N`/`_camo0NN`/`_camoNNN`) and
  the engine applies the camo to the weapon's camo-ready material. In a match every audited gun shows
  its camo; only the CAC *preview* of the MAC-10 (`h1_febsmg`) stays plain (cosmetic, preview path).
- A weapon with neither list is fine (melee), but the audit table is the place to record what works.

## 6b. Porting rule: full attachment support (user, 7 Dec 2026)

A weapon ported into mwx supports **every attachment its class has in stock MWR** - heartbeat
sensor, silencer, foregrip, the optics (red dot, ACOG, hybrid, thermal, variable zoom), grenade
launcher / underbarrel shotgun where the class allows it - mounted in **first and third person**,
including the `_wet_camo` variants the rain maps swap in. Exempt are only the special weapons:
the crossbow, launchers, the riot shield and melee.

Why it is a rule and not a hope: the CAC builds its kit list from `mp/attachkits.csv` +
`Engine.DoesWeaponSupportAttachment(<ref>_mp, attach)` (section 6), so a missing attachment is
silent - the row simply does not offer it, and a model without the tag renders the attachment
floating or not at all.

How to prove it for a port (both, not one):
- an in-game sheet: every attachment of the class equipped on the weapon, first person (ADS and
  hip) and third person (`tools\weapon-check\weapon-shots.ps1`, the sheet like `reports\Q20-2b\`);
- runtime tags: the model the game *actually draws* (world and view model, plus the `_wet_camo`
  swap) carries every tag, checked with `tools\weapon-check\runtime-tags.ps1` /
  `attach-check.ps1` - a tag that exists only on the dump copy proves nothing.

A weapon that cannot meet it stays out of the CAC until it can (backlog item), it is not shipped
with a partial kit.

## 7. Tests - `data\mwx\tests\tests.json`

- `mwr_variants.gsc` (QUEUE-18): three entries `mwr_variants_primary`, `_hmwdlc`, `_melee`; every valid
  attachment singly and camos 1 and 368 per weapon, all variants asserted. A new gun joins one of these
  groups - the 29 one-gun `mwr_weapon` tests were removed on 7 Dec (QUEUE-20 part 8), the manifest has
  37 entries.
- `mwr_melee.gsc`: all melee refs in one test (they share the melee slot; `takeweapon` frees it).
- The targeted run is `powershell -File F:\hmw-workspace\bin\test-client.ps1 -Name <test>`; one full
  suite (`-Parallel 4`) at the end of a work part, never two in a row. GSC check
  before every commit: `powershell -File tools\gsc-check\check-all.ps1`.

## Checklist

- [ ] statstable row in `stock_weapons_data.hpp` (ids free, class, ref, icon, attachments) + `row_count`
- [ ] `<ref>_mp` in the frontend selectable set (`weapon.cpp`), level + selectable names under the budget
- [ ] name: stock `WEAPON_*` key, or an override in `mwr_weapons.cpp` (melee: always)
- [ ] whitelist entry in `mwr_weapons.gsc` (primary / secondary / melee)
- [ ] asset `<ref>_mp` in the zone: a part in `repack.ps1`, streamed images staged, pak cache cleared
- [ ] CAC: in scope (not in `out_of_scope`/`hmw_duplicates`)
- [ ] icons: `tools\weapon-icons\make-icons.ps1` / `hmw-workbench -icon` (CAC + header + HUD,TGA), never a HUD silhouette
- [ ] attachments: the weapon asset's `attachments` names match kits in `mp/attachkits.csv`; camo-ready material
- [ ] `tests.json` entry (`mwr_variants_primary`/`_hmwdlc`/`_melee`, or `mwr_melee`) pass 3x, gsc-check clean
- [ ] docs: `docs\subsystems\weapons\mwr.md` scope table and this guide's pitfalls

## Findings and pitfalls

(from `QUEUE-18`, Claude, 3 Dec 2026 â€” paths verified against the tree)

### Zones and images
- Our weapon content lives in `mwx_weapons`, built only by `tools\zone\repack.ps1` from dumps of
  HMW's zones (`$PARTS` table: one part per content group; `source` = HMW zone, `filter`, `include`/`exclude`).
  `hmw_nightshade` and `hmw_mwr_weapons` are NOT loaded by the game; their content is repacked into mwx_weapons
  (since Z3, 6 Dec: 8 `mwx_*` zones, see `guides/zones.md`).
- Load order (menu): mwx_ui, mwx_gameplay, mwx_attachments, mwx_mw2_rifles, mwx_mw2_smg_lmg_sniper,
  mwx_mw2_secondaries, mwx_weapons, mwx_factions, then vlobby. An asset of mwx_weapons may reference
  (not contain) anything loaded before it.
- Image kinds in a dump: (1) full images, (2) STREAMED images (pixels in an imagefile/pak; x64zt
  `-dump_streamed_image` writes `streamed_images\<name>.h1Image` + `<name>_streamN.pixels`), (3) BARE headers
  (file size = 123 + name length): x64zt writes these for images the source zone only references.
  A bare header built as a real image = red/checkerboard texture or a D3D crash (h2_usr, bad SRV).
  repack.ps1 turns bare headers into `image,,<name>` references; that is only correct when an earlier-loaded
  zone defines the image (60 of 100 did; the other 40 are references in HMW's own zones too).
- Streamed images must be staged in `F:\hmw-workspace\work\dump\<source>\streamed_images` and the pak
  cache cleared: move `%LOCALAPPDATA%\zonetool\h1\mwx_weapons.pak.streams` to the archive, or the new pixels are
  not packed. Self-pak images use fileIndex 96 (`mwx_weapons.pak`).
- Check after every rebuild: bare count in `GAME\zonetool\mwx_weapons\images`; 2 engine images stay bare on
  purpose (`$grey_specular`, `white_square`).

### Memory
- "Out of memory (29)" in Create-a-Class was not a RAM shortage: every previewed weapon streams its view model
  into the transient pool `mp_viewweap` (6 slots x 7.1 MB in the stock game). Switching faster than a
  view-model zone loads (~3 s) filled all slots; the next zone got slot 0xFFFF â†’ bad address â†’ error 487 â†’ code 29.
  Fix: `src\client\component\memory.cpp` detours the pool creator (game+0x74100) and gives mp_viewweap 16 slots
  (global slot table has room for 294, 150 used). A byte patch at game+0x74451 does NOT work (Arxan restores it).
  Other pools: mp_char_head 18, mp_char_shirt 18, mp_viewarm 4, mp_worldweap 104. More weapons in the CAC
  do not need more slots; faster switching does.
- Memory per client (RTX 5070 12 GB, 4 Dec): ~10.3-11.9 GB private commit at the main menu, up to
  ~13.4 GB commit / ~10.8 GB working set after a long CAC preview pass (no leak over 17 min). ~2.9 GB is
  the game's physical pool (the dedicated server has it too). 129-150 separate 32 MB zero blocks exist
  only on a client, scale with texture resolution (150 high, 129 lowest) and are untouched commit
  (pagefile reservation, not RAM): renderer/driver side, not VirtualAlloc, not heap. A 16 GB PC needs a
  system-managed pagefile and lower texture settings; the source of the 32 MB blocks is still open.
- Diagnostics: `-trace-valloc` logs every commit >= 8 MB with its caller stack to mwx-logs\load_times.log.

### Weapon rows and UI
- MWR DLC melee rows had the shovel icon: each row needs its own icon in `stock_weapons_data.hpp`
  (melee_rpgdud, melee_razor, melee_pointknife, melee_baton, melee_wrench, melee_chuckknife, melee_katana,
  melee_shillelagh, melee_graves_knife, melee_bottleranger).
- Out-of-scope weapons (AW) are kept out of the CAC (`data\mwx\ui_scripts\aw_weapons` returns early).
  QUEUE-19 part 9: the AW exo crossbow is the one exception - a `weapon_sniper` row in scope, its
  content moved into `mwx_weapons` (part `aw_crossbow`), and `sas` gives it as the primary again.
- The five unreleased HMW DLC guns (h2_bizon/mp7/fmg9/pm9/mp412) need their `mp/customweapons.csv`
  rows appended (`stock_weapons.cpp in_cac_scope`); h2_bizon also needs a statstable row (id 6052).
  Their attachment kits come from the def (`iw5*` names in `mp/attachkits.csv`); `iw5heartbeat`
  had to be renamed to `heartbeat` by the `hmw_dlc` post-process in `repack.ps1` (QUEUE-19 part 3).
- The CAC preview requests camo 0; camos are checked in QUEUE-18 step 2 (see `reports\Q18-audit.md`).

### CAC preview shows the previous gun / no model (QUEUE-19 part 9, 4 Dec 2026)
- The vlobby frontend precaches only the statstable/customweapons names plus the level's own names,
  under `weapon_precache_limit` (230 before, 240 now in the frontend).
- A weapon whose CAC row comes only from the playerdata `Weapon` enum (no statstable row - e.g.
  `iw5_exocrossbow`) is not registered: `mwxWeaponLookup <name>_mp` returns 0, the preview's
  `setpickupweapon` gets index 0 and the room keeps the previous model (or stays empty on a fresh
  start). The row/card icon also comes from the statstable (col 6, `Cac.GetImageNameFromStatsTable`),
  so an enum-only row needs its icon on the def or in the compiled `stock_weapons_data.hpp` row.
- Fix: add the `_mp` name to the selectable set in `weapon.cpp` and keep level + selectable names
  under the budget (255 count spin, WCAP-1). Diagnose with `mwxWeaponLookup <name>_mp` and
  `mwx-logs\weapon-precache.log` (enable `mwx_debug_weapons`).

### Stability (open)
- Startup crash: ~5% of cold starts with one client, ~17% with four starting at once (QUEUE-18 step 6,
  `reports\Q18-startrate.md`, 40 starts per arm). Every start that logs `STAB-16` dies right after
  (`STAB-0 execute fault at 0x0`); the recoveries do not save it. An Arxan SHA-1 guard computes a jump
  target from a code hash and jumps to garbage. Old (dumps since 30 Nov), not caused by weapons; stab-18
  (int 2D patch) and `-no-fault-recovery` do not change the rate; the integrity tables equal upstream
  h1-mod's; no hook is created at runtime. CPU contention raises the rate, which points at Arxan's timing
  checks. Runners retry such a start once.
- `sas`: the crossbow (AW) is in `mwx_weapons` since QUEUE-19 part 9 (sniper, in scope); the test
  requires it again and has no fallback.
- In `mwx_weapons` and in the CAC since QUEUE-19: h2_bizon, h2_mp7, h2_fmg9, h2_pm9, h2_mp412 (HMW's
  `mp/customweapons.csv` has no row; the five rows are appended). h2_m320 is listed but launchers have
  no attach kits. `h2_cm901_mp_iw5heartbeat` gives a weapon since the heartbeat rename (part 3).

