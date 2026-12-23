# Factions and environment of ported maps

Which team names, emblems, head icons, music and soldier characters a ported map shows, and where each comes from. Code: `src/client/component/factions.cpp` (+ `.hpp`), `src/client/component/arena.cpp`.

## The chain

1. The map's `.arena` names the teams: `allieschar` / `axischar` (faction refs) and `environment` ([usermaps.md](usermaps.md), [arena.md](arena.md)).
2. GSC reads them with `getmapcustom("allieschar")` etc.; the answer comes from the engine map-info table, else from our own store (`get_map_custom_stub`). A map script must not set `game["allies"]` / `game["axis"]` itself (removed 10 Dec; [ports/aw-maps.md](ports/aw-maps.md)).
3. The ref selects a row of `mp/factionTable.csv`. Only HMW's `hmw_pre_gfx` ships that table, so `factions::patch_stringtable` (called from `fastfiles.cpp` when the table loads) appends our rows to the loaded copy. A missing row left the team name empty and the material lookup asked for `material,_soft` (`mwx-logs\missing-assets.log`).
4. Names are localized strings; `factions.cpp` and `arena.cpp` override the keys (`localized_strings::override`) that no zone ships.

## Rows we add (`factions.cpp`)

Each row copies a template row of the stock table, then overrides columns. Columns are the table's 0-based ones: 5 emblem material, 8 spawn music alias, 9 victory music alias, 17 head icon material.

| ref | template | names | overrides |
|---|---|---|---|
| marines | tf141 | `MP_MARINES_NAME` / `MPUI_MARINES_SHORT` | none |
| atlas | delta | `MP_ATLAS` / `MP_ATLAS_SHORT_NAME` | emblem and head icon `faction_128_atlas`; `at_spawn_music`, `at_victory_music` |
| sentinel | gign | `MP_SENTINEL` / `MP_SENTINEL_SHORT_NAME` | emblem and head icon `faction_128_sentinel`; `se_spawn_music`, `se_victory_music` |

- If the template ref is missing, the code falls back to `opfor`, then row 0.
- Name strings: `MP_MARINES_*`, `MP_SAS_NAME`, `MPUI_SAS_SHORT` in `factions.cpp`; `MP_ATLAS_*`, `MP_SENTINEL_*` in `arena.cpp`.
- Commits: 4d867060 (marines row), 811c7da1 (atlas/sentinel rows, X19), 2903523e (AW emblems/head icons/stings, P1 X19 tail).

## AW ports: Atlas vs Sentinel

- Arena: `allieschar "atlas"`, `axischar "sentinel"` (e.g. `mp_dam`). Soldier models stay HMW's (option A, user 12 Dec).
- Emblem and head icon: AW's own `faction_128_atlas` / `faction_128_sentinel` (material + image). `tools\zone\stage-aw-factions.py --write` dumps them from AW `ui_mp`/`patch_ui_mp` into `work\p1\aw-factions`, rewrites the AW `2d_s1` techset to H1's `2d` (never stage `_s1` without its techniques) and stages `work\stage\aw_factions`, which the `aw_factions` part of `tools\zone\repack.ps1` builds into `mwx_ui`.
- Music: `at_*` / `se_*` aliases are already in H1's `common_mp`; audio is in `soundfile46.pak`. The script only checks that and prints it.
- Task notes: `F:\hmw-workspace\tasks\AW-FACTIONS.md`; findings `F:\hmw-workspace\reports\AW-LAST-A7-factions.md` (written before the P1 work, so its "audio not reachable" step is out of date).

## MW3 ports

- The arena templates (`tools\mw3-port\templates\<map>.arena`, 23 files) all use `allieschar "marines"` / `axischar "opfor"`, so MW3 ports show the marines and opfor rows of the stock table, not MW3's own factions.
- open: MW3 ports with MW3-specific factions (Delta/PMC/Africa style) are not implemented; `mw3-maps.md` item "the arena's chars" is the only source.
- The MW2/MW3 stock maps keep their `mp/basemaps.arena` factions (mp_dome delta vs ic, mp_bootleg pmcmw3 vs africa).

## WaW armies (SIDE-WAW-FACTIONS-1, 22 Dec)

The four WaW rows (`marines_waw`, `japanese`, `russian`, `german`) also set the table's sound
columns: 7 = voice prefix (`UW_`, `JW_`, `RW_`, `GW_`), 8 = spawn music, 9 = victory music.

- H1's `_music_and_dialog::init` builds `game["music"]["spawn_*"/"victory_*"]` from
  `getteamspawnmusic`/`getteamwinmusic` (columns 8/9) and `game["voice"][team] =
  getteamvoiceprefix(team) + "1mc_"` (column 7), so the announcer alias is
  `<prefix>1mc_<game["dialog"][event]>`.
- WaW's own announcer prefixes are `US_`/`RU_` (H1's stock sets - must not be replaced) and
  `JP_`/`GE_`; ours are `UW_`/`JW_`/`RW_`/`GW_` so the stock maps keep their voices.
- WaW has 102 announcer lines per faction; H1 has 80 events. The 44 that match get WaW audio
  (`<prefix>1mc_<event>`, part `waw_armies_sound`); the rest get an alias with a null primary and
  the template faction's line as its `secondaryAliasName` (`GL_`/`AB_`/`RU_1mc_<event>`), so no
  event is silent.
- Music: WaW's `mp_spawn_<army>`/`mp_victory_<army>` (localized map zones) ship as
  `waw_spawn_<ref>`/`waw_victory_<ref>`; the one shared defeat track ships as `waw_defeat`
  (H1's `getteamlosemusic` returns the shared `mp_defeat`, so a per-faction defeat needs a GSC
  hook - not done).
- Audio: WaW keeps MP music and voices as streamed `.wav` in its `.iwd` files
  (`sound/Stream/Music/mp/...`, `sound/voiceovers/mp/<lang>/...`, `sound/battlechatter/...`),
  ADPCM 4-bit 44.1 kHz stereo; `tools\zone\stage-waw-armies-sound.py` converts them to flac with
  the source rate kept and writes the alias table, `voice-table.tsv` (event -> H1 alias -> WaW
  alias, per faction) and `audio-format.tsv` (source -> flac probe per file).
- The alias -> audio mapping needs the streamed file name, which the stock `wawport` dropped:
  `F:\hmw-workspace\work\waw-armies\oat` (branch `waw-armies`) carries `SAT_STREAMED` dir/name
  into the IW3 zone, so the H1 dump of a converted WaW zone shows the real file.

## WaW armies: bodies, heads and hands (SIDE-DAY2 item 2, 23 Dec)

The four WaW armies get their own **3P body, 3P head and 1P hands per class**, chosen by the
engine's own costume system - no model call, because `setmodel` on a player does nothing in MP.
Code: `src/client/component/armies.cpp` (+ `.hpp`), `data\mwx\scripts\mp\mwx_armies.gsc`, one
hook in `arena.cpp`.

1. `mp/costumemodeltable.csv` (HMW's `hmw_pre_gfx`, always loaded) is patched like the faction
   table: 20 body rows (category `shirt`), 20 head rows (`head`) and 5 hands rows (`gloves`,
   column `viewmodel`) are appended, one per army and weapon class. H1's own ghillie rows prove
   the shape: `tag_origin,gloves,...,viewhands_h1_sas_woodland_ghillie_mp_camo,...,woodland,ally,sniper`.
2. The rows are scoped by the table's groups, not by the map: group1 = the **environment**,
   group2 = ally/!ally, group3 = the weapon class, group4 = `!female`. Stock rows use
   `desert`/`woodland`/`urban`, so the two WaW values (`waw_pacific`, `waw_europe`) can only match
   on the 23 ports.
3. `arena.cpp` answers `getmapcustom("environment")` with that value for the 23 ports (their
   arenas carry no `environment` key at all, so the engine had nothing to match). `armies.cpp`
   holds the map -> pairing table below; it is the same pairing `tools\waw-port\gen-waw-arenas.py`
   writes into `allieschar`/`axischar` from WaW's own map scripts.
4. Class mapping is WaW's 5 character classes onto MWR's 5 weapon classes, so the engine's
   weapon-class group selects the body: assault->assault, shotgun->cqb, lmg->lmg,
   sniper->rifle (the camo/ghillie body), smg->smg. A player without one of those (pistol,
   launcher) falls back to the assault body.
5. `mwx_armies.gsc` precaches the two armies in play (the models ship in the `mwx_factions`
   bodies part) and logs one `[mwx-armies]` line per player spawn with the body/head/hands the
   table should have picked - that is the in-game check. `mwx_waw_armies 0` turns it off.

| pairing | maps (23) | environment | allies / axis |
|---|---|---|---|
| Pacific | airfield, castle, courtyard, docks, drum, hangar, kneedeep, kwai, makin, makin_day, shrine | `waw_pacific` | `marines_waw` (USA) / `japanese` |
| Europe | asylum, bgate, dome, downfall, nachtfeuer, outskirts, roundhouse, seelow, stalingrad, suburban, subway, vodka | `waw_europe` | `russian` / `german` |

- Size: the staged bodies part is 102.0 MB (53.9 MB as a built fastfile): 49.3 MB is unique per
  army (USA 11.4, Japan 17.8, Russia 11.8, Germany 8.3) and 52.7 MB is shared (98 images + 64
  materials: skin detail, burn masks, camo foliage, and the 5 viewhands models). So a per-army
  zone split (POLISH-PLAN section 2) would save at most ~25-50 MB of always-loaded memory and
  cost 2 extra fastfiles plus a loader hook; one part in `mwx_factions` is the shape we ship.
- open: the engine's customization code may log `Customization: Unknown environment group:
  waw_pacific` once when the soldier-customization screen is built for a WaW map (it already had
  no environment to match before). If it shows up in a test run, the follow-up is a console
  filter or adding the two groups where the engine keeps its known list.
- open: `self.voice` (battlechatter) is left stock; WaW's own battlechatter sets are not staged
  (only the announcer lines and the music are, see above).

## Environment

- `environment "urban"` / `"desert"` etc. in the arena selects the customization/envmod group. The value comes back from `getmapcustom("environment")`; an empty value logs `Customization: Unknown environment group: <x>` in the console.
- Acceptance used for ARENA-LAZY: 0 "Unknown environment group" lines and no `arena: fallback` line with an empty value in a 60 s war on mp_carbon, mp_radar, mp_dam, mp_greenband.
- The intern fix for a dangling `char*` here is in [arena.md](arena.md) (commit d2679ef5).

## Open

- open: `F:\hmw-workspace\reports\B-FACTIONS` holds only screenshots (client-stuck, mp_dam delta spawn / ingame / teamselect); there is no text report to cite.
