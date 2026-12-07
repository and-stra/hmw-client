# Custom-zone map-load stall (`imagefile48.pak`)

Status: **fixed 27 Nov 2026** (startup list reduced to 7 zones; verified in section 7).
Originally release-critical.

With a custom weapon zone loaded (`hmw_aw_weapons.ff` or `hmw_mwr_weapons.ff`), loading
`mp_crash` stalls at `imagefile48.pak` (2.24 GB); without the zone the same map completes the
imagefile load in ~3 s. `sas` and `aw_crossbow` on `mp_shipment` are green.

This document records the characterisation, the hypotheses and their measured results.

## 1. Characterisation (26 Nov)

| run | custom zone | `mp_crash` | last load line | pak |
|---|---|---|---|---|
| no zone | - | PASS 42 s | `mp_shirt_006_p_tr` | - |
| `hmw_aw_weapons.ff` 19.8 MB | AW crossbow | STALL >240 s | `imagefile48` | 2,138 MB |
| `hmw_aw_weapons.ff` 10.6 MB, no images/streamed pixels | AW crossbow | STALL | `imagefile48` | 2,138 MB |
| `hmw_mwr_weapons.ff` 56 MB (parked) | MWR DLC+melee | STALL | `imagefile48` | 2,138 MB |
| `hmw_stalltest.ff` 172 B, one rawfile (assetbase 0) | minimal | STALL | `imagefile48` | 2,138 MB |
| `hmw_stalltest.ff` 1.9 KB, one xanim (assetbase 1460) | minimal | STALL | `imagefile48` | 2,138 MB |

`mp_shipment` is not a reliable discriminator: earlier `aw_crossbow`/`sas` runs on it passed, but a
later run with the same zone also stalled at imagefile48. The stall is the **next imagefile load
after the custom zone is registered**, not the map name.

The static script-buffer experiment (16 MB `char storage[]` instead of the lazy PMem script block)
made the **no-custom-zone** `mp_crash` run stall too; it was reverted. That is a strong hint that
the stall is a large contiguous allocation that a small custom-zone allocation can push out of
reach, not a weapon-data problem.

## 2. Hypotheses

| # | hypothesis | test | result |
|---|---|---|---|
| a1 | load timing, same call | minimal zone in the `try_load_all_zones` vector, async no-sync | STALL |
| a2 | separate load | minimal zone in a second `DB_LoadXAssets` call, `DB_LOAD_SYNC` | STALL |
| a3 | flags | minimal zone with `DB_ZONE_CUSTOM` only | STALL |
| b | stream/offset >2 GB | the stall is always the 2,138 MB `imagefile48`; a 1.9 KB zone without a `.pak` still triggers it | **not proven**; no pak handle shift is needed |
| c | memory/pool | 8 GB `mem_low`/`mem_high` pools (was 4 GB) | no effect; reverted |
| d | load after map | AW zone loaded after cgame is initialized | map loads and `ph_listen` passes, but the zone is too late for level-init spawn/loadout (tests fail); see section 5 |

## 3. Swapping the zone list (27 Nov)

A temporary experiment reads `mwx-logs/zone-list.txt` instead of the built-in startup list
(`patches.cpp`, removed again after the investigation), so one build can test every zone list.
`tools/archive/swap-test.ps1` (superseded by `tools/zone/repack.ps1`) writes the list, loads `mp_crash` and records the last zone
started, the working set at the menu, and (on a stall) the process/thread state and the engine's
`g_zoneCount`/`g_zoneIndex` read from the live process.

| case | zones | result | startup | menu RSS | last zone |
|---|---|---|---|---|---|
| a | 6 HMW + `hmw_stalltest` (7) | PASS 39 s | 56 s | 5,020 MB | `mp_shirt_006_p_tr` |
| b | 8 HMW (without `hmw_dlc_killstreaks`) + `hmw_stalltest` (9) | PASS 41 s | 52 s | 6,483 MB | `mp_shirt_006_p_tr` |
| c | 9 HMW + `hmw_stalltest`, stalltest first (10) | STALL >180 s | 55 s | 6,525 MB | `imagefile48` (2,138 MB) |
| d | 8 HMW + a copy of `hmw_ar1` as `hmw_copyzone` (9) | not usable | - | - | hangs at `techsets_common_mp` during startup (duplicate zone content) |

Cases a-c say: **9 startup zones load `mp_crash`, 10 do not, and the order does not matter**.
Case d could not be used as a "free" 10th zone: a byte copy of a loaded zone makes the *menu*
zone load hang at `techsets_common_mp` (duplicate assets), so there is no zero-cost extra zone.
The count, not the content or size of the 10th zone (172 B / 1.9 KB / 19.8 MB / 56 MB all behave
the same), is the deciding factor.

`hmw_nightshade`, `hmw_dlc_factions` and `hmw_dlc_killstreaks` are not in HMW's own `ui_init`
list; MWX added them in `d698d8ca` so more weapons show in Create-a-Class. They are the three
zones that take the startup list from 6 (HMW's own) to 9 - and the custom weapon zone makes 10.

## 4. Minimal repro

`GAME\zone_source\hmw_stalltest.csv` + `GAME\zonetool\hmw_stalltest`:

```text
xanim,h1_wpn_asl_xmlar_idle
```

`hmw_stalltest.ff` = 1876 bytes; adding it to the zone list is enough to stall `mp_crash` at
`imagefile48`. The zone was temporary and is now in `_migration\archive\mwx-debug\backups\zone-stall\` (zone file,
172 B variant, CSV and the zonetool source folder); it is not in `patches.cpp`.

## 5. Where it hangs (stack of the stalled client)

`GET/POST rpc {"method":"stacks"}` (new in this step, `exception::get_thread_stacks`) walks every
thread of the game process from the debug server thread, so it also answers while the main thread
is stuck. At the stall (10 startup zones, `imagefile48`):

- `g_zoneCount` = 43 (read from the live process with `_migration\archive\mwx-debug\readmem.ps1`), i.e. 43 zone
  entries resident - far below any obvious 64/96 limit. It grows 32 → 40 → 43 during the map load
  and then stops.
- The main thread is in the Windows message loop (`win32u`/`USER32`, then `mwx+0x66E4B`), not in
  the loader.
- One game worker thread sits in `SleepEx+0x91` with the game stack
  `h1_mp64_ship+0x3A1F42 → 0x3A225F → 0x3A259B → 0x399F54` (the DB/zone-loader family; the
  imagefile hooks live at 0x3A0CA5/0x3A0CF5). It is a **retry loop with a timed sleep**, not a
  lock wait: the load never completes and the thread keeps sleeping.
- No thread is in the pak reader (`h1_mp64_ship+0x5B2xxx`).

`h1_mp64_ship.exe` is Arxan-packed (the bytes at those RVAs are not valid code on disk), so the
exact counter that stops being set could not be identified from the exe.

Releasing the three menu zones at map start (a first attempt) did work as intended - the resident
count dropped 32 → 28 and the working set fell from 5,050 to 4,331 MB - but `imagefile48` still
hung. So freeing zone memory/entries *after* the 10 zones were loaded does not repair the state.

## 6. Fix: keep the startup list at HMW's own size

MWX now loads the six zones HMW's own `ui_init` loads plus the AW weapon zone: **7 startup
zones**. `hmw_nightshade`, `hmw_dlc_factions` and `hmw_dlc_killstreaks` (added in `d698d8ca`
only so more weapons show in Create-a-Class) are no longer loaded at startup. 7 zones is the
configuration of experiment a, which loads `mp_crash` in 39 s. Consequence: the HMW content from
those three zones (nightshade/DLC faction/DLC killstreak assets) is not in the Create-a-Class
list anymore; the AW and MWR weapon zones are unaffected.

## 7. Verification (27 Nov)

On the 7-zone build (6 HMW + `hmw_aw_weapons`), all on `mp_crash`:

| test | runs | result |
|---|---|---|
| `ph_listen` | 3 | 12/12 each (142.1 / 130.3 / 131.2 s) |
| `aw_crossbow` | 3 | 15/15 each (58.5 / 59.2 / 58.6 s) |
| `sas` | 3 | 8/8 each (56.3 / 55.9 / 56.6 s) |

`_migration\archive\mwx-debug\zone-stall\second-map.ps1`: startup (process -> main menu) **43.1 s**, then
`mp_crash` **43.4 s** and `mp_shipment` **9.8 s** in the same client. With 9/10 startup zones the
same startup took 52-56 s.

Full suite `-Parallel 2`: **37/38 green**, only `survival` fails (known, B5). Menu smoke: 3 passes;
one run had a single flaky mode pick (`rpg` -> `gun` while the chooser list was still building),
which the smoke now retries once.

## 8. Next / open

- The exact engine counter behind the 10-zone threshold is still unknown (Arxan-packed exe); the
  fix avoids it rather than raising it.
- `hmw_nightshade`, `hmw_dlc_factions`, `hmw_dlc_killstreaks` are no longer loaded at all. If
  their Create-a-Class content is needed again, load them lazily when the CAC opens and unload
  them when it closes - do not load them at startup, and re-test a map start after visiting the
  CAC (unloading after a 10-zone startup did *not* repair the stall).

## Frontend -> virtual lobby "stalls" (27 Nov 2026)

A few Play Online runs stayed in the vlobby load for >60 s and the debug port stopped answering
(load_times.log ended with start mp_vlobby_room_path). Bisect:

- the commit before the CAC row filter (d85fc004): 4/5 cold runs, then **10/10** on the same build;
- the fixed-list filter build (8d79fac8): **5/5** cold runs.

The failed runs happened while a heavy x64zt dump/index job was reading the same disk. The
mp_vlobby_room_path line is a streaming start, not a missing done marker. Conclusion: the
frontend->lobby "stall" was **I/O starvation from the test jobs**, not the zone count (8 startup
zones, 56 zone starts in the load log, unchanged) and not the row filter. Rule for tests: no dump,
index or zone build while a client is starting/loading.

# The three stalls, measured again (1 Dec 2026, QUEUE-6 / `zlimit-1`)

Two different stalls had been mixed up; the third (Create-a-Class) is the same family as S-map.
Keep them apart:

| stall | trigger | where it stops | is it the zone count? |
|---|---|---|---|
| **S-map** | 10 startup fastfiles **and a map that loads `imagefile48`** | the next map's `imagefile48` load never finishes (`start imagefile48`, no `done`) | only with `imagefile48`: 10 fastfiles load `mp_rust` (ZL-5) |
| **S-lobby** | `hmw_nightshade` + `hmw_mwr_weapons` at startup | `mp_vlobby_room_path` | no - already stalls with 7-8 zones (WZONE-1); still stalls when both live in one zone (REPACK-2) |
| **S-cac** (QUEUE-5) | 9 startup zones, Create-a-Class open | the lazy `hmw_nightshade` load and the `mp_vm_*` preview zones | probably S-map (the CAC needs a 10th zone); see ZL-1 note |

## ZL-1: what the S-map limit depends on

Method (no rebuild per case): start the 9-zone client from `patches.cpp`, add the extra zone at the
main menu through the debug-server RPC `zone_load` (a second `DB_LoadXAssets` call), then `map
mp_crash`. PASS = `in_game` inside the timeout; STALL = no `in_game` and `mwx-logs/load_times.log`
ends at `start imagefile48`. Synthetic zones were built with `x64zt -buildzone` from
`GAME\zone_source\hmw_zl_*.csv` (our own assets only, nothing from HMW's zones).

| case | startup + added zone | zones | `mp_crash` | `g_zoneCount` at the stall | last load line |
|---|---|---|---|---|---|
| a | 9 + none | 9 | PASS 12-13 s | - (47 resident after the load) | `mp_shirt_006_p_tr` |
| b | 9 + `hmw_zl_raw` (180 B, one rawfile, no pak) | 10 | STALL | 43 | `imagefile48` |
| c | 9 + `hmw_zl_many` (1.1 KB, 100 rawfiles, no pak) | 10 | STALL | 43 | `imagefile48` |
| d | 9 + `hmw_nightshade` (480 MB, real zone with a `.pak`) | 10 | STALL | 43 | `imagefile48` |

**The limit is the number of loaded fastfiles: currently 9 of a maximum of 9.** What the 10th zone
contains makes no difference (180 B of rawfile, 100 rawfiles, or a 480 MB zone with a pak), and it is
not the resident zone table: a passing load ends with 47 resident zones, the stall sits at 43.

Not re-measured here: the `6 HMW + 3/4/5` startup variants (the threshold is on the total, and the
9-vs-10 boundary above is the same measurement), the 1/50/500-image and 200 MB-pak variants (case b
already shows the content does not matter), and the S-lobby/S-cac rows (WZONE-1 and QUEUE-5 data
stand). The 27 Nov "releasing zones after the load does not repair it" result also holds for a zone
unloaded before the map: the state that matters is not the zone table.

## ZL-2: the code that waits

The exe is Arxan-packed on disk but decrypted in memory. A copy of the live module image (PE header +
all sections, 296 MB, `.text` decrypted) was taken with `ReadProcessMemory` from outside the process
at the menu and at the stall: `F:\refs\runtime-dumps\h1_mp64_ship-menu-dump.bin` (+
`.sections.json`; not in any repo). Disassembly: capstone 5.0.9, installed into
`F:\hmw-workspace\tools\python` only (no system install).

Stall stack of the loader thread (S-map, case b):

```
SleepEx -> h1_mp64_ship+0x7A89F -> 0x36892B -> 0x36882A -> 0x36844C
         -> 0x3A2026 -> 0x3A225F -> 0x3A259B -> 0x399F54
```

- `0x399EC8` is the DB zone-load wait: it drains the pending list and waits on the async lock
  `[0x5F5BA08]` with at most 5 retries (sleep `[0xE961548+0x10] / 10` ms). A retry loop, not a lock
  wait - the load never completes, the thread keeps sleeping.
- `0x3A2190` / `0x3A1BF5` read the zone blocks. `0x3A1640(block)` is the "is this block loaded"
  predicate: (1) back-pressure `[0x6311A70] - [0x630D4F8] == 0x100` - a 256-entry block ring at
  `0x6310270` (24-byte entries, index = counter & 0xFF); (2) a per-block ready test `0x368330` on the
  entry at `0x60E2D80 + 24*(offset/23232) + 96*(offset%23232)`; (3) queue it in the ring.
- **The exhausted resource is one stream block that never becomes ready**, not a table: the pending
  list `[0x6306108]` (array `0x6304180`) holds 1-6 entries at the stall and never drains, while
  `[0x6311A70] == [0x630D4F8]` (every queued block reports done), so the 256 back-pressure is not it.
- The zone tables are large enough: `g_zoneInfo` (`0x5F5A370`, 72-byte entries `name[64]` + flags +
  isBaseMap) is a consumed ring (a 10th zone overwrites slot 0); `g_zones` (504-byte entries) holds
  47-48 zones in a passing load and 43 at the stall; the engine's own cap is `0x180` (384),
  "Max zone count exceeded" (`0x901E30`, checked against `g_zoneCount` at `0x397FE7`).
- The failing file is `imagefile48.pak` (2,241,925,616 B, above 2^31); after it the six
  imagefile-derived zones (`mp_shirt_006_p_tr`, `mp_shirt_018_p_tr`, `mp_shirt_028_p_tr`,
  `mp_head_010_tr`, `mp_head_020_tr`, `mp_head_028_tr`) never load - that is exactly the 43 vs 47/48
  difference.

## ZL-3: no patch (no proven fixed limit)

No fixed table, pool or array with a ~10-entry limit was found, so nothing was enlarged: a patch on a
guess would risk the map load for no proven gain. What is measured instead:

- the stream-cache block descriptors (`[0x1E71180]` count, bitmaps at `0x1DB8800`/`0x60E0000`,
  descriptor list `0x1E16380`) reach ~40,000 in **both** states: 39,986 after a passing `mp_crash`,
  40,118 at the stall - close enough that a budget (not a fixed count) is the plausible mechanism;
- a memory budget error would print "Exceeded transient resident memory budget when allocating pools"
  (`0x901FA1`) - the console at the stall has **no** error line at all, only the `start imagefile48`
  line, so the failure is silent.

Best next lead: read the descriptor allocator (`0x3A3A00` / the `0x3A3xxx` family around
`[0x1E71180]`) and measure whether a 10th zone pushes the descriptor set over a budget so that
`imagefile48`'s blocks never get residency (the ready test stays false, which is what the retry loop
waits on). That needs a breakpoint-free experiment: compare `[0x1E71180]` and the free/used counts at
the *start* of the imagefile48 load with 9 vs 10 zones.

Consequence for the CAC: a lazy extra zone (`mwx_cac_zones`) cannot work at the 9-zone limit - it is
always the 10th fastfile. HMW's CAC content has to live in one of the 9 startup zones instead
(merge/repack), which is the zone-pack task X2.

## ZL-5: the 2 GB lead (1 Dec 2026, `zlimit-2`)

Question: is the S-map stall an offset overflow at the one pak above 2^31, `imagefile48.pak`
(2,241,925,616 B)?

Method: `tools\zl\zl5-run.ps1` (workspace tool, no rebuild) samples three things every 150 ms while
the map loads: the pending list (`[0x6306108]` count, `0x6304180` ids), the queued stream slots
(`[0x1E71180]`), and the 24-byte block-table entry of every pending id
(`0x60E2D80 + 24*(id/23264 + 4*(id%23264))`). The 10th zone is added at the menu over `zone_load`.
The load log is read live to mark `start`/`done imagefile48`.

| run | fastfiles | map | result | slots `[0x1E71180]` | pending ids |
|---|---|---|---|---|---|
| z9crash | 9 | `mp_crash` | PASS 13.6 s | 30,260 menu -> 40,118 at +0.6 s, 39,986 after | `imagefile48` done 0.96 s after start |
| z10crash | 10 | `mp_crash` | STALL 100 s | same 40,118 at +0.6 s, **frozen** | 4 ids stay pending 21 s, then 70,705 / 70,735 / 70,737 never |
| r10rust | 10 | `mp_rust` | **PASS 9.5 s** | 42,064 | `imagefile48` never opened |

1. **Ten fastfiles are not a limit by themselves.** `mp_rust` (a map whose `load_times.log` never
   opens `imagefile48`; 138 earlier green runs) loads with the 10th zone in 9.5 s and reaches
   42,064 queued slots - above the 40,118 the `mp_crash` stall freezes at. So the 10th zone is only
   fatal when the next map loads `imagefile48`.
2. **9 vs 10 at the same point are identical.** 0.6 s after `start imagefile48` both runs sit at
   40,118 slots and the same four blocks are pending (39,380 / 39,383 / 39,385 / 39,390). With 9
   zones they become ready 0.3 s later and the file finishes in 0.96 s; with 10 zones they stay
   pending for 21 s, the loader keeps asking for other blocks and the slot count never moves again.
3. **The pending ids are stream slots, not file offsets.** Each id resolves to a 24-byte entry
   (data pointer, end pointer, zone); observed block sizes are 1.2 KB - 129 KB, so 23,264 is only
   the stride of the transposed table, not a block size. Highest id anywhere: 88,531 (`mp_rust`,
   passing), inside the 93,056-slot table (`0x16B80` bits at `0x60E0000`). **No byte offset above
   2^31 appears in the data**, and the slot table is not exhausted (33,082 bits set at the stall vs
   33,210 after a passing load).

**Result: overflow: no.** The >2^31 offset is not observable and is not needed: what is measured is
a residency deadlock - with `imagefile48` in the load the stream table stops at 40,118 queued slots
and the blocks the map asks for next never become ready; one more fastfile (any content, 180 B is
enough) turns "slow but finishing" into "never". There is no counter with a ~10 limit to patch, and
`mwx_zone_limit_patch` would have nothing to enlarge, so no patch was written.

Consequence: the 9-fastfile budget is a **margin**, not a table limit. 6 HMW + 2 ours + `mod` = 9
stays the plan, and a map load must never be given a 10th fastfile.

## REPACK-2: the merged zones still stall the virtual lobby (1 Dec 2026)

`hmw_weapons` (nightshade + MWR weapons, 273.5 MB) + `hmw_gameplay` (factions + killstreaks,
399.2 MB) as the 7th/8th startup zones: `mp_crash` 3x and `mp_shipment` 3x load, the vlobby does
**not**. Clicking PLAY ONLINE starts `patch_mp_vlobby_room` / `mp_vlobby_room` / the imagefiles, then
`start mp_vlobby_room_path` and never finishes: the main thread spins on two cores, the debug
`status` goes stale (`stale_ms` 124 s) while the renderer keeps drawing the lobby, and no map can be
started from there. That is the same stall WZONE-1 saw with `hmw_nightshade` + `hmw_mwr_weapons` in
two zones - merging them into one zone does not remove it.

Bisect (same `hmw_gameplay`, only `hmw_weapons` changed):

| hmw_weapons built from | vlobby | note |
|---|---|---|
| MWR DLC + melee only (118.1 MB) | **loads** (`virtual_lobby` true, fresh status) | the pre-repack content |
| hmw_nightshade only (192.5 MB) | worse: the *startup* `hmw_gameplay` load never finishes (client idle at 3.9 GB, no `done` line) | nightshade is resident before the next zone loads |

So the trigger is HMW's nightshade content, not the zone count and not the merge: with nightshade
resident, the *next* zone load can stop completing (S-lobby when it is the vlobby, a plain startup
stall when it is `hmw_gameplay`). This matches the ZL-5 result (a residency deadlock in the stream
cache): nightshade's 811 MB of images fill it, and the following load never gets its blocks.
Consequence: nightshade's content cannot be a startup zone; it stays out of the startup list (the
lazy `mwx_cac_zones` route, off by default) until the deadlock itself is fixed.

## QUEUE-8 (1 Dec 2026): the trigger is the *pair*, and the main thread spins in a name lookup

`repack-2` (from `repack-1`), one build with a temporary `mwx-logs/zone-list.txt` override so all
lists ran on the same exe (`tasks\q8-vlobby.ps1`: one client per run, PLAY ONLINE, poll `status`).
`vlobby` = the virtual lobby came up; `mp_crash` = `---- in game on`.

| case | startup zones | vlobby | mp_crash |
|---|---|---|---|
| A1 stable-1 list (6 HMW + original nightshade + factions + killstreaks) | 9 | **PASS 3/3**, 12 s | PASS 18 s |
| A2 same, original nightshade -> rebuilt nightshade-only zone (192.5 MB) | 9 | **PASS 5/5**, 12 s | PASS 16 s |
| A3 6 HMW + nightshade + factions + `hmw_mwr_weapons` | 9 | **STALL 2/2** | PASS 18 s |
| A4 6 HMW + nightshade + `hmw_mwr_weapons` | 8 | **STALL 2/2** | PASS 17 s |
| A7 6 HMW + `hmw_mwr_weapons` (no nightshade) | 7 | **PASS 2/2** | - |
| A5 6 HMW + merged `hmw_weapons` + `hmw_gameplay` | 8 | STALL 2/2 (one startup stall at `hmw_gameplay`) | - |
| A6 6 HMW + merged `hmw_weapons` | 7 | STALL 2/2 | - |
| C1 6 HMW + nightshade + `hmw_mwr_nodupe` (mwr weapons minus the 1,096 names nightshade has) | 8 | STALL 2/2 | - |

Conclusions:

- **The rebuild is not the cause.** A rebuilt nightshade-only zone (the same part file, 192.5 MB, no
  streamed images) loads the vlobby 5/5. The first A2 attempt stalled twice at *startup* while the
  27,088-file copy of a broken build was being moved - I/O, not content.
- **Nightshade + MWR is not a zone-count budget.** 8 and 9 zones both stall; stable-1's 9 zones pass;
  A6 (7 zones) stalls; A7 (7 zones, MWR only) passes. The *pair* nightshade + an MWR weapon zone is
  the trigger, in one zone or two.
- **It is not the 1,096 duplicate `type,name` rows** (C1 drops them and still stalls).
- **Not the transient pool budget.** `pools=0` at every stall (the pool table is never even
  initialised) and "Exceeded transient resident memory budget" appears in no log of any run.
- The two stall signatures: (a) `start mp_vlobby_room_path` + main thread in
  `G_SetupLevelWeaponDef` -> our precache -> `G_GetWeaponForName` -> name lookup (0x2E0A30), with the
  name table's count at 255; (b) after bounding that probe loop, the vlobby load reaches
  `mp_vlobby_room` / `start mp` and the DB worker sleeps in its retry loop (the ZL-5 family).
  Both end with 3-4 pending stream blocks that never become ready (`desc` frozen at 33,327).
- A pass has 5 transient pools (`mp_char_head`, `mp_char_shirt`, `mp_viewarm`, `mp_viewweap`,
  `mp_worldweap`) with 16-4,959 blocks used; a stall has none.

### The name table (RP-B static result)

`G_GetWeaponForName` (0x461180) parses the weapon name and asks `0x2E2290`, which looks the name up in
a **256-entry table** (`0x2151EFD0`, count at `0x389EB30`, last-hit cache at `0x389EB38`) and, on a
miss, *registers* the name via `0x2E31B0` (`count++; table[(byte)count] = name`). The probe loop
(`0x2E0AC0`..`0x2E0AFA`) exits when `probe >= count+1`, and `probe` is a **byte**: at `count = 255`
the test can never be true and a failed lookup spins the main thread forever. Measured live: count
55 -> 255 during one vlobby load with nightshade + MWR, 0 -> 1 in a run that stalls later. Bounding
the loop (`mov ecx,0xFF` at `0x2E0AE3`) removes that spin but does not load the vlobby - the second
signature above then appears. No `mwx_mem_budget_patch` is shipped: it does not fix the stall.

### zonetool reference rows (RP-C, unproven)

`zonetool.exe`'s h1 CSV parser knows the directives `require`, `ignore`, `reference`, `iterate`
(strings at `0x6EF6F8`). `reference,image,<name>` builds a 131-byte zone with no embedded asset, so
the row is accepted and stored as a link entry; a reference to a name that no loaded zone has
(`does_not_exist_xyz`) still loads without error and `asset_exists` stays false, so the runtime
semantics of a reference row are **not** proven. Referencing cannot fix S-lobby either: the pair
stalls with the duplicate-free zone as well.

## QUEUE-9 (1 Dec 2026): S-lobby is the 256-entry weapon name table (WCAP-1/2)

One build (wcap-1), the startup list swapped through `mwx-logs\zone-list.txt` (read only with
`mwx_test_mode` on the command line), `mwx_debug_weapons 1` writes `mwx-logs\weapon-precache.log`
(the console tail is lost on quit).

| case | startup zones | weapon assets | table after level weapons | table after our precache | vlobby |
|---|---|---|---|---|---|
| A stable-1 list | 9 | 243 | 128 | 242 | **PASS 11 s** |
| B 6 HMW + nightshade + `hmw_mwr_weapons` | 8 | 266 | 128 | 255, next miss spins | **STALL** |
| C 6 HMW + `hmw_weapons` + `hmw_gameplay` | 8 | 276 | 128 | 255, next miss spins | **STALL** |
| D `mp_crash`, repack list | 8 | 215 | 67 | 214 | **PASS 18 s** |

- The table is filled by **our** precache stub (`weapon.cpp`), not by HMW: after the level's own
  weapons it registers every weapon asset of every loaded zone.
- The vlobby already has 128 names; a match has 67. The new names are HMW's `h2_*` weapon defs
  (74), the MWR DLC guns and melee (34: 11 guns + 23 melee) and 19-39 killstreak/projectile
  weapons (`ac130_*`, `harrier_*`, `pavelow_*`, `sentry_*`, `predator_*`, `reaper_*`,
  `nuke_mp`, `stinger_mp`, ...). Base MWR `h1_*` weapons and the `*loading_*` variants are
  already in the level list; none of them is new.
- **The second stall was a consequence.** With the budget there is no first spin, and the vlobby
  loads in 11-12 s every time; the DB worker's retry loop (ZL-5) never appears.
- **The table is frozen once the level is up.** `mwxWeaponLookup <name>` for a name that is not
  registered returns 0 and leaves the count unchanged (measured in the vlobby at limit 150), so a
  name the budget skipped is *not* registered later for that level.
- Fix: `mwx_weapon_precache_limit` (default 230, 0-255) stops new registrations, the
  Create-a-Class / `mp/customweapons.csv` + `mp/statstable.csv` names go first, the rest
  (killstreaks, projectiles) last and are the ones skipped. The frontend (`mapname
  mp_vlobby_room`) skips the precache entirely: nothing there gives a weapon and the CAC reads
  its rows from the stringtables and the weapon assets, not from this table. A match still
  precaches (67 -> 214, under the limit). Verified: B 3/3, C 3/3, `mp_crash` 3/3, the frontend
  stays at 128 names.

## 9. QUEUE-10 (1-2 Dec 2026): the startup-zone stall, dumps and the weapon patch

The client now dumps itself when a load makes no progress (TOOLS-1, `mwx_hang_dump`); every stall
of the night has the same shape: the loader stops at the **last startup zone** (`start
hmw_gameplay` with the QUEUE-9 list, `start hmw_dlc_factions` with the ZONE-4 list), the main
thread waits in `ui_init -> db_find_xasset_header_stub -> h1_mp64_ship+0x395330` (the DB lock
acquire, see the Ghidra export `F:\refs\ghidra\h1_ours\export\395330.c`), and the asset-lookup ring
in the dump ends on the UI's first faction-emblem materials (`m/mtl_char_mp_patch_emblem_faction_*`)
- a hit on an entry whose zone is still loading. That is the section 6 "one stream block never
reports ready" family, now at the startup zone load.

Measured on 2 Dec (listen host, `mwr_h1_g3` + `mp_crash`, one at a time):

| variant | starts | hang |
|---|---|---|
| 8 zones incl. the rebuilt hmw_gameplay | 7 | 4 |
| 8 zones, HMW's original hmw_dlc_factions | 4 | 2 |
| 10 zones (stable-1 list) | 4 | 4 |
| 7 zones (no factions zone) | 6 | 5 |
| per-zone `DB_LoadXAssets(DB_LOAD_SYNC)` | 5 | 5 |
| plain menu start (no map) | 60 | 0 |

So it is not the zone list, not the load mode and not the runner timing; it needs a map load after
the startup zones. Two confounders were found and fixed: `patch_num_weapons_reg` (WNUM-1, disabled -
it adds out-of-bounds writes above 255) and a **full disk** (the 11.6 GB hang dumps filled F: to
0 bytes at 01:52; the dumps were moved to `E:\hmw-hang-dumps-queue10` (the `E:` drive is gone since 4 Dec 2026; hang dumps now live in `F:\hmw-dumps`) and the client now keeps 2).
The stall remains at ~1 start in 3 with the disk free and the patch off, i.e. unchanged from
WCAP-4's measurement.

Next: the stream-block ready test (`0x368330`) and the block back-pressure (`0x6311A70`) are the
place to look; the dump now carries the full memory image and every thread stack, so the block
that never reports ready can be identified without guessing.

## 10. QUEUE-11 (2 Dec 2026): the stall was a hidden fatal-error dialog, not the stream block

The section 9 reading ("the loader waits for a stream block") was wrong. cdb on the intact QUEUE-10
full dumps (22-10-40, 23-02-32, 23-09-06) and on the zone-3 dumps of 2 Dec (hang-2026-12-02-08-48-08
and 08-52-35, shipped 9-zone list, open zone `hmw_dlc_factions`) shows thread **"Stream"** in
`user32!MessageBoxW`: `Create2DTexture( ~weapon_acog_iw6_spc-rgb&weap~de073c2f, 128, 128, 0, 77 )
failed` (E_INVALIDARG, the D3D11_SUBRESOURCE_DATA pSysMem offsets are on a NULL base). The game's
Sys_Error opened a dialog nobody clicks; the main thread waited on the DB lock = "the stall".

Measured (same harness, 20 starts each): **stable-1: 0 hangs / 19 in game; zone-3: 12 hangs / 5 in
game**. The client code family is the same; the difference is zone-3's rebuilt `hmw_weapons` (the
HMW nightshade streamed images repacked into it, pixel base NULL). `zone-check` reports 0 identical
duplicates and 0 collisions between the startup zones, so it is not a name clash - the repack lost
the stream data.

Shipped (STALL-1B): the Sys_Error detour (log the text, test mode = one dump and exit, never a
hidden box on a worker thread) and the CreateTexture2D wrapper (NULL pixel data -> create empty,
dvar `mwx_null_texture_fix`, 1 default). 30 starts: 0 hangs, 29 in game. The empty textures are a
workaround; the real fix is rebuilding `hmw_weapons` with its stream data.
## ZONE-5: the duplicate check is the gate, the drop is off (2 Dec 2026)

Rule from now on: **an asset lives in exactly one loaded zone.** `tools\zone-check\zone_check.py
dups` enforces it (every type incl. streamed images, FAIL on any name two loaded zones define) and
`bin\zone-check.ps1` runs it over the startup list + mod. `repack.ps1 -DropDuplicates` can drop the
duplicates before the build (logged `[repack] dropped <n> duplicates (<zone>)`), but it is **off by
default**: dropping the 39 MWR weapons broke their CAC rows (`row '' not rendered` - the stock
`patch_common_mp` weapon has no name row), so our copies are needed. The shipped zone keeps its
155 assets.

Measured on the drop build (103 assets): `zone-check` 0 duplicates / 0 collisions; 30 cold starts
28 ok, 2 silent exits (the documented ~15 s concurrent-start exit, `load_timing.cpp`), **9/30 with
106 `created empty` lines**; 10-zone probe (8 startup + two one-image zones) 5/5 ok, 1/5 with the
same 106 lines - no 10-zone stall any more, so the old limit was the stall, not a table limit.

**N9 is open with its cause unknown.** The 106 lines are 53 distinct images - all of our zone's
images, streamed and not - failing while `hmw_dlc_factions` loads. They are not a cross-zone
duplicate (ZCHECK-1: no loaded zone declares them; every dump CSV and the `.ff` files checked).
Two fix rounds (only stream files the source zone lists; one streamed hash per base name) changed
nothing (3/10); the second was reverted. The data exists (21/30 starts are clean), it is just not
available at texture creation in ~30% of starts - the ZL-2 stream-readiness family.

Load order is unchanged (`hmw_weapons` 7th, `hmw_dlc_factions` 8th, mod last): only weapons and
attachments were ever dropped, no image/material/techset, so no material references a dropped asset.

Gap: `common_mp`, `pre_gfx`, `post_gfx` have no dump on this PC (`common_mp` needs ~20 GB while
dumping), so their assets are not part of the exclusion.
## 11. N9 closed: the 53 streamed images had no pixels (2 Dec 2026)

The trace (`mwx_image_trace`, 6 starts) showed our 53 images loaded with `pixelData = 0x0` at
load time (zone `hmw_dlc_factions`), while HMW's streamed images in the same sweep were valid.
Good starts never requested our images during startup, so the "30%" was "does the frontend touch
an ACOG before the menu", not a race.

The dump had no pixels. `dump\hmw_nightshade\streamed_images\*.h1Image` were 151-byte structs
with 0 `_stream*.pixels`: x64-zt `dump_streamed_image` opens `<fastfile>.pak` through
`filesystem::get_zone_path`, `hmw_nightshade.pak` is in `GAME\hmw-mod\zone\`, and the dump ran
with the `.ff` copied into `GAME\zone\`. The open failed, the pixels were skipped, and
`hmw_weapons.pak` was 316 bytes. At load the engine builds the base level from `image->pixelData`
and got NULL.

Fix: re-dump `hmw_nightshade` with a copy of its `.pak` next to the `.ff` (copy, never move), then
rebuild. 53 `.h1Image` + 199 `_stream*.pixels`; `_stream0` == `dataLen1` and
`_stream0..3` == `dataLen2`. `hmw_weapons.pak` is now 56.4 MB. The resident-pixel variant
(`pixelData` from `_stream0`) was tried and reverted: the zone stores `width/height` 1 and the
engine takes the streamed path only, so the resident path called `Create2DTexture(..., 1, 1)`
and hit Sys_Error. No client change is needed; the zonetool CLI in `repack.ps1` and
`build-zone.ps1` is `buildzone <zone>` / `dumpzone <zone>` (the current x64-zt has no dashed
commands and no `dumpcsv`).
