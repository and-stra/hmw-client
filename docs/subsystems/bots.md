# Bots

How bots get into a match, which modes have an H1 bot script, how objective modes need our own, and how ported maps get bot paths. Code: `src/client/component/bots.cpp`, `data/mwx/scripts/mp/mwx_bots_objectives.gsc`, `tools/mw3-port/`.

## Adding bots

- `bots.cpp` only adds them: `SV_AddBot` with a random name (`SV_BotGetRandomName`), team join and spawn, limited by the free client slots. Bot behaviour is GSC (`maps\mp\bots\_bots*`, in the game's `patch_common_bots_mp`).
- Test drivers: `mode-run.ps1 -Bots 6`, `e2e-map.ps1` (6 bots) - see [../tooling/testing.md](../tooling/testing.md).

## The rule: a mode needs a bot script to play its objective

Source: `F:\hmw-workspace\docs\tools\hmw-game-notes.md`, section "Bot objective logic per gametype" (14 Dec, PARALLEL-6 / AW-BOTS).
- A bot plays an objective only when a gametype bot script sets `level.bot_funcs["gametype_think"]`. Without one it keeps `bot_war_think`: roam and fight, never capture, plant or carry. The team score stays 0 although the bots "work".
- H1 ships bot scripts only for: conf, dd, dm, dom, gun, hp, koth, oldschool, sab, sd, war (`maps\mp\bots\_bots_gametype_<gt>.gsc`). No GSC calls their `main()`; the engine starts them per gametype. But `_bots.gsc::setup_callbacks()` runs later and puts `bot_war_think` back, so `mwx_bots_objectives.gsc` installs the mode's own callbacks again: hp and koth every 2 s, dom/sd/sab/conf/dd once per life (18 Dec; dd 23 Dec; before that their bots played Team Deathmatch on every map). Checked 18 Dec on mp_greenband and mp_village: dom captures and defends flags, sd and sab plant, conf scores. open: gun not measured; oldschool has no bot code to start (below).
- Every mode without an H1 bot script (our ball mode `ball`/Gridiron, ctf, infect, Gunfight, Hunted, ph/mprops, other party modes with an objective) needs our own bot think as an mwx `scripts\mp\*.gsc`: `init()` sets `level.bot_funcs["gametype_think"]` plus any setup it needs, and restarts the think on bots already in the game (notify the old think, thread the new one).

## Our own thinks (BOT-BLOCK, 23 Dec 2026)

`data/mwx/scripts/mp/mwx_bots_*.gsc`, one file per mode, all with the same install: `init()` guards on
the map and `g_gametype`, waits for `level.bot_funcs`, `bot_waittill_bots_enabled()` and
`gameflagwait("prematch_done")`, then a watch thread re-installs the callbacks every second and starts
the think on every bot that has none (the per-life flag is cleared on `death`, so a respawn - and a
team switch - gets the think again). The think body is always the stock one
(`self[[self.personality_update_function]]()` every 0.05 s, so combat, melee and movement keep
working); the objective work runs beside it in a child thread that sets script goals.

| file | mode | the objective rule |
|---|---|---|
| `mwx_bots_infect.gsc` | infect | infected (axis) sprint at the nearest living survivor, clear the goal inside 64 units so the melee takes over; survivors keep the war behaviour; infected do not pick weapons up |
| `mwx_bots_ctf.gsc` | ctf | attackers carry the enemy flag home / take it at base or from the ground / escort; defenders return a dropped flag, chase a carrier, else protect the base |
| `mwx_bots_cranked.gsc` | cranked | under 9 s of fuse, sprint at the nearest enemy (a kill resets the fuse) |
| `mwx_bots_mugger.gsc` | mugger | walk to the nearest dropped tag |
| `mwx_bots_arena.gsc` | arena | take the neutral flag while it is up |
| `mwx_bots_reinforce.gsc` | reinforce | take the flag while it is not ours, protect it once it is |
| `mwx_bots_srescue.gsc` | srescue | walk to the nearest tag of a dead teammate |
| `mwx_bots_lethal.gsc` | any | a bot whose lethal is a throwing knife throws it at a visible enemy (900 units, 3 s cooldown) |
| `mwx_bots_ph.gsc` | ph, mprops | props (defenders) hide: walk to a `node_hide_anywhere` node and freeze (`disable_movement`/`disable_rotation`), a hunter within 200 unfreezes and re-hides; mad props instead sprints the props at the nearest soldier. Soldiers sweep at a guessed prop position (`botgetimperfectenemyinfo`) instead of standing |
| `mwx_bots_slasher.gsc` | slasher | the slasher sprints at the nearest survivor; the survivors keep `_hodgepodge::botmmlogic()`'s hide goals and the mode's fight rule |

ph, mprops and slasher are the modes where H1 sets `level.bot_ignore_personality = 1`
(`_hodgepodge::initprophunt`/`initmmmode`): the stock `bot_war_think` returns on that flag before its
first update, so the bots did not move at all - not even the hide goals `botmmlogic` hands out. Those
three thinks therefore run the personality update themselves (no `bot_ignore_personality` guard) and
put the mode's rule beside it.

Each has a `*_bots` test in `data/mwx/tests/` that lets the mode do the work (a bot must bank the tag,
take the flag, revive, score, hide, sweep, close in) - the test never moves a player. Still open: the
prop side does not choose its own prop model (the gametype assigns a random one from `level.proplist`
in `handleprop()`); a bot hides with the model it was given.

### dd and oldschool (DAY3-MODES, 23 Dec 2026)

- **dd (demolition)** has H1's own bot script, and the same fault as dom/sd/sab/conf: its
  `main()` installs `bot_dd_think`, `_bots.gsc::setup_callbacks()` puts the war think back. Its think
  also needs what `main()` builds (`level.bombzones[*].bottargets`, `level.protect_radius` from
  `bot_dd_ai_director_update`), so `mwx_bots_objectives.gsc::mwx_dd_bots_install()` runs `main()`
  once when `level.bot_gametype_precaching_done` is missing and then keeps the callbacks installed.
  Map limit: dd needs `dd_bombzone` gameobjects and `mp_dd_spawn*` spawns. The MW3/AW port trees have
  both (30 of 35, checked 23 Dec); the 22 WaW ports have neither (0 `dd_bombzone`, 0 `mp_dd_spawn*`)
  - there dd stays a lobby option that cannot be played, a map limit, not a script one.
- **oldschool** is not a gametype (H1's table has 11, oldschool is `g_oldschool` on top of one). H1's
  `_bots_gametype_oldschool.gsc` has **no `main()` and no `setup_callbacks()`**, and no GSC calls
  `bot_oldschool_init()`/`bot_think_oldschool()`: the pickup logic is dead code. It also needs
  `oldschool_pickup` entities, and none of our 57 port trees has one. So oldschool bots are war bots;
  `oldschool_bots` only checks that `g_oldschool 1` (class bypass + skorpion loadout) does not break
  bot spawning, the loadout or the fight.

## The koth pattern

`data/mwx/scripts/mp/mwx_bots_objectives.gsc` (commit 3bdd101e, PARALLEL-6):
- Koth bots never captured, stock mp_crash included, because nothing runs the shipped `_bots_gametype_koth::main()`. The script calls it once when the shipped setup did not run (checked through the level flag `setup_bot_koth` writes), then restarts the think on the bots already spawned. Log line `[mwx-koth] ... installed here | already installed`.
- `mwx_bot_cache_entrances_to_zones` replaces the stock hp/koth function with the same body plus a nearest-node fallback: a zone trigger holding no path node (mp_aground_ss hp zone 3) used to kill the precache thread, leaving every bot static. Reuse it for any new mode with zones.
- That fallback node can lie outside the trigger (mp_exchange, radio -522 84 258: 170 units away), and a bot standing on it never captures. `mwx_koth_step_inside_watch` moves bots near such a radio to a floor spot inside its trigger; radios with two or more nodes inside are not touched.
- One single node inside is not enough (mp_cement, 20 Dec): every bot gets the same node, there node 59 at the zone's edge behind a wall, and gets stuck on the way. Such a radio uses the floor under the trigger's centre too, if a player fits there.
- `mwx_koth_settle_radios` puts the radio props our AW scripts spawn (target `mwx_hq_visual`) on the floor once koth has paired them with their triggers: under the trigger's centre where a player fits, else at the nearest node inside the trigger; the HUD icon moves with it. `setupradios` needs the radio inside the trigger only at its start, and the centre can be in a prop or below the ground (mp_lost: 184 units). Crate model: origin = its centre (+15.6); laptop: origin = its bottom. Radios that ship with a map (mp_dam, mp_prison, MW3) are not touched.
- GSC trap: an entity keeps its old bounds until the next frame, so `setorigin` + `istouching` in one frame tests the old place. Spawn a new entity at the spot instead.
- Installed from `init()`; scripts/mp `init()` runs before the gametype `main()` and also in the frontend, so it checks the map name first.

### The WaW ports (NIGHT2-MODES, 23 Dec 2026)

The 22 WaW maps have **no map script of ours**, so `mwx_mode_tags()` - which does all of the above for
the AW/MW3 ports - never runs there. They ship WaW's own HQ set and nothing else
(`work\p3\ents\mp_waw_*.ents`: 5-7 `hq_hardpoint` radios, each inside its own `radiotrigger` brush,
0 `hp_zone_center`, 0 `hp_zone_trigger` on every map):

- **koth:** nothing added the gametype to the radios' `script_gameobjectname` (still `"hq"`), so
  `_gameobjects::main()` deletes the hill the gametype paired and no capture registers.
  `mwx_bots_objectives.gsc` now does the `mode_tags` retag from scripts/mp init. The pathing is fine:
  every castle radio has a path node within 0-48 units (588 nodes,
  `GAME\zonetool\mp_waw_castle\aipaths`).
- **hp:** `level.zones` is built only by `mode_tags` on ports, so it stayed undefined and
  `hardpointmainloop()` had nothing to activate (`games_mp.log`: `[mwx-hp] <map>: h1 path 0, zones 0,
  spawns tdm`). `mwx_hp_aw.gsc` seeds `level.globalvariable[0] = "hp"` and builds the zone list from
  the HQ radios (`mwx_hp_port_zones`).
- **Diagnosis switch:** `set mwx_modes_debug 1` prints `[mwx-obj] <map> <mode>: radios N [origin trig
  1 <trigger origin> size <x y z> in <players inside>] ..., zones N <origins>, hp zones N, bots N in
  zone N` every 10 s. On mp_waw_makin_day 3-4 players stood within 100 units of a radio for 75 s and
  the score stayed 0 - so check "players inside" before blaming the bots.
- **Arena trap:** a WaW map *rebuild* writes the arena from the WaW template, which lists 8 modes
  (`dm war dom conf sd sab ctf twar`): koth and hp vanish from the lobby. 7 maps lost them on 22-23
  Dec. Repair without a rebuild: `tools\mw3-port\add-modes-to-arenas.ps1 -Modes koth,hp -Map <maps>
  -Apply` (dry run by default).
- **Why not a map script per WaW map (NIGHT3-MODES, 23 Dec):** the ports run `mode_tags` from
  `maps\mp\<map>.gsc`, and the client compiles those from disk (`script_loading.cpp::
  load_custom_script`), so 22 WaW map scripts would work without a zone rebuild. It is still the
  bigger change: each one inlines ~21 KB of `mode_tags` (~460 KB of duplicates, `gen-map-scripts.py`
  would have to grow a WaW mode), a WaW zone ships **no** scriptfile at all
  (`asset_listing\h1\mp_waw_dome.zone`), so our file would become the map's only script and we cannot
  check offline that a minimal one keeps the WaW load intact (the ports' scripts call `_load::main()`
  and set the map fx), and a new map needs a new file. The two guards are generic rather than
  WaW-specific - `mwx_hp_aw.gsc` builds `level.zones` from the HQ radios whenever `mode_tags` did not,
  and the `script_gameobjectname` retag in `mwx_bots_objectives.gsc` is idempotent and runs from
  scripts/mp init on every map - so they cover the next script-less port for free.

## Sources for a new bot script (port, do not write from scratch)

Decompiled dumps in `F:\cod-gsc-source`, in this order:
1. S1X-GSC (AW, same bot framework): ball, ctf, infect, sr, twar, horde, gun, conf, dm, dom, hp, sd, war.
2. S2-GSC (WWII): ball, ctf, infect, oitc, prop, aon, onevone, demo, control, lockdown, dogfight.
3. IW6-GSC (Ghosts, different framework): cranked, mugger, blitz, grind, sotf, siege, infect.
Port the bot script together with the gametype script it reads (field names like `level.ball` must match). Check every builtin exists in H1 (`tools\gsc-check\check-all.ps1`).

Test gate for an objective mode: team-score column > 0 in a 180 s `e2e-map.ps1` run; "bots move" is not enough.

## Bot loadouts (S17, 23 Dec)

H1's own random bot classes are dead in our build: `_bots_loadout::init()` reads
`mp/botClassTable.csv`, which no zone we load ships (only `mp/bottemplatetable.csv`, `hmw_files`), so
`level.botloadoutsets` stays empty, `bot_setup_callback_class()` returns `"class0"` and every bot
plays the same stock default class.

`data/mwx/scripts/mp/mwx_bots_loadout.gsc` gives each bot its own class instead:
- Every bot that appears in `level.players` gets `bot_class = "callback"` and
  `classcallback = ::mwx_bot_class_callback` **before** `_bots.gsc::bot_think()` sends its
  `class_select` (`_menus::waitforclassselect` accepts `"callback"` for a bot) - the loadout is
  built by `_class::getloadout` when the bot spawns, so the spawn-time weapon streaming still sees it.
- The class is built from the class tables, never from a guessed list: guns = every ref
  `mp/statstable.csv` column 4 that `_class::isvalidprimary` / `isvalidsecondary` accept (HMW's list
  plus the MWR DLC and mwx guns in `scripts\mp\mwr_weapons.gsc`), attachments = only what
  `getattachmentsforweapon()` returns for that gun and `isvalidattachkit()` accepts, camo from
  HMW's `isvalidcamo` whitelist, perks from `_perks::validateperk`'s slot lists, grenades from
  `isvalidequipment` / `isvalidoffhand`.
- Difficulty is unchanged: a gun is only picked when its statstable row lists the bot's difficulty
  (column 58) and an attachment only when its `attachkits.csv` `BotDifficulty` column does.
- Modes that hand out their own weapon keep it: the script does nothing when
  `level.bypassclasschoicefunc` (oic, gun, infect, aon, sas, sharpshooter, oldschool, hodgepodge,
  gunfight, hunted), `level.custom_giveloadout` or `level.bots_gametype_handles_class_choice` is set.
- Calling card + emblem: a random row from `mp/callingcards.csv` / `mp/emblemsorbackings.csv` on
  the bot's card fields (`playercardpatch`/`playercardbackground`) plus the two "apply emblem"
  pers flags. Nothing is written to playerdata - a bot's playerdata is not its own, and the
  in-match scoreboard reads the card from there (`_scoreboard.gsc`), so a per-bot card in the
  scoreboard still needs an engine-side answer.
- Names: `data/mwx/bots.txt` (deployed to `GAME\mwx\bots.txt`) is our made-up list; `bots.cpp`
  reads it before `hmw-mod/bots.txt` and falls back to the engine's names.
- Log lines: `[mwx-botloadout] <map>: N primary / M secondary CAC gun(s), K camo(s)` and one
  `[mwx-botloadout] <name> (<difficulty>): <primary>+<kit> / <secondary>+<kit> / perks / grenades`
  per bot, first spawn only.

## Waypoints and aipaths for ported maps

- AW ports: open: how AW maps get bot pathing is not described in the tooling; `aw-maps.md` records the x64-zt dumper writing no `aipaths` for early ports. Check a built AW zone for an `aipaths` row before assuming.
- MW3 ports: the dump has no `aipaths`. `tools\mw3-port\port-map.ps1 -Map <map> -Bots -Waypoints <wps_<name>.gsc> -Build -Deploy` converts Bot Warfare waypoints (retail names, e.g. `wps_getaway.gsc` for mp_hillside_ss):
  - `tools\mw3-port\bw-waypoints.py --csv-out` writes `zonetool\<map>\aipaths\<map>.csv`;
  - `Set-AipathsRow` adds the row `aipaths,aipaths/<map>.csv` to the zone CSV, above `map_ents` (map_ents appends the `node_pathnode` entities);
  - the map's own node entities are dropped (the waypoint set replaces them; otherwise `getallnodes()` is 0, seen on mp_moab);
  - `-Csv` regenerates the CSV from scratch and puts the aipaths row back when the folder exists (T9).
- x64-zt (`F:\x64-zt`, github `and-stra/x64-zt`), branch `mw3-aipaths`: `path_data::parse_from_botwarfare` in `src/games/h1/assets/aipaths.cpp`; commits f89aa5dc (fill vis/exposure/zones/state arrays) and 9b6a372a (write the Erosion path-data shape). See [ports/common.md](ports/common.md).
- Fallback without native paths: `bw-waypoints.py --gsc-out` writes a GSC module with `level.teleportgetactivenodesfunc` and `level.bot_random_path_function` that walk the waypoint graph by origin goals.
- open: which MW3 ports are on native aipaths and which on the GSC fallback; `mw3-maps.md` says waypoint files exist for all MW3 maps, with `-Bots` still pending for some.
- Upstream waypoint sets are still maintained (`ineedbots/iw4_bot_warfare` for MW2, `iw5_bot_warfare` for MW3): a better path graph for one of our ports is a `-Bots -Waypoints wps_<retail>.gsc -Build -Deploy` rerun, no re-dump (the `zonetool\<map>` tree is the build source). Check `parse_from_botwarfare` in x64-zt first if the `.gsc` format moved.
- HMW's own usermaps (`mp_afghan`, `mp_dome`, `mp_hardhat`, ... - shipped in `hmw-usermaps`, no `.arena`) keep their path data inside HMW's `.ff`, so changing their paths needs our own zone, i.e. a full re-port; measure their bot quality first (`e2e-map` bots move/score once they have arenas, backlog X23).

## Related

[modes.md](modes.md), [ports/mw3-maps.md](ports/mw3-maps.md), [ports/aw-maps.md](ports/aw-maps.md).
