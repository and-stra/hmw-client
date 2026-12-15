# Arena table and on-demand usermap arenas

The engine can hold only 128 arenas (map entries). MWX keeps every usermap arena in its own store and gives the engine only `basemaps.arena` plus the current usermap (ARENA-LAZY, "option D", 14 Dec). Code: `src/client/component/arena.cpp`.

## The 128 limit

- The engine copies arenas into `ui_arena_infos[]` and builds a map-info table from it (`UI_BuildMapInfos`, 0x4DE430). The UI list stops at 128: `cmp eax, 0x80` at 0x4DE9EA, with about 90 code refs to the table. Moving it is a long reverse-engineering job with Arxan risk (`F:\hmw-workspace\tasks\ARENA-LAZY.md`).
- HMW's `mp/basemaps.arena` has 75 entries (the separators are non-ASCII, so a plain regex counts 18). The stock 64-slot array was full before any usermap.
- Stage 1 (PT-FIX-3): `arena.cpp` owns a `MAX_ARENAS` (128) array `arena_infos` and repoints the three engine reads (`lea` at 0x4DE4A9, 0x4DE553, 0x4DE57B, disp32 at +3).
- With 75 base + about 52 usermap arenas the table was full and the alphabetically late maps (mp_village ...) were dropped silently. `report_cap` logs `arena: cap 128 reached, dropped: ...`.

## Option D: on demand

- `load_arenas_stub` (hooked at 0x4DE030, replaces the engine's arena load) resets the table, parses `mp/basemaps.arena` for the engine, then reads every `hmw-usermaps/<map>/<map>.arena` into `custom_values` (our store) without handing it to `GameInfo_ParseArenas`. `installed_usermaps` lists them.
- `load_usermap_arena(map)` gives one usermap's arena to the engine. Callers: the reload (for `ui_mapname`), a `ui_mapname` change (dvar callback, installed usermaps only) and `fastfiles::set_usermap` (map load). `parsed_usermaps` makes it once per reload.
- After an on-demand add the code sets `*ui_map_infos_dirty = 1` so the next map-info reader rebuilds the table. Without it the lobby card drew a checkerboard (commit d1e81f21). That rebuild calls `load_arenas_stub` again, which re-adds `ui_mapname`'s usermap.
- The MW3 and AW tabs are Lua lists with their own name and card ([usermaps.md](usermaps.md)); they never read the engine list.
- Log: `arena: engine N (base 75 + on-demand M, buffer pos P)`, `arena: N usermap arena(s) indexed (not in the engine list)`, `arena: usermap arena <path> loaded|missing`.

## Our own answers

`get_map_custom_stub` hooks `GameInfo_GetMapCustom` (0x4DDCF0, `getmapcustom()` in GSC and the Lua name/card/faction readers).
- It asks the engine first. If the engine answers non-empty, that answer stands.
- Otherwise it answers from `custom_values` (lower-case map -> key -> value): name (`longname`), card (`mapimage`), `allieschar`/`axischar` (see [factions.md](factions.md)), `environment`, `gametype`, `description`. This is also the only source on a dedicated server, which never builds the map-info table (the gametype fell back to marines without it).
- Values are interned (`intern_value`, a never-cleared `std::set`). The engine keeps the returned `char*` for the life of the customization screen, but every reload clears `custom_values`. Pointers into it gave "Customization: Unknown environment group: <mp_rust field>" (commit d2679ef5).
- Each (key, map) answer is logged once (`arena: getmapcustom <key> <map> -> '<value>' (engine|...)`, `CHANGED` on a different value); a value from our store logs `arena: fallback <key> <map> -> <value>`.

## Locking

One `std::recursive_timed_mutex` (`arena_mutex`) covers reload, parse and lookup (commit 6b6ab80d). Before it, two reloads interleaved (MenuSmoke "75 after basemaps" twice, "128 after usermaps" twice) and mp_rust's lookup read a neighbouring field.
- A lookup that cannot get the lock in 2 s logs `arena: getmapcustom <key> <map> waited 2 s for an arena reload (thread N) - reading unlocked` and goes on, so a lock-order hang cannot happen.
- The dedicated-server branch (`ui_num_arenas == 0 && is_dedi()`) is the only caller that starts a reload from a lookup.

## Other arena.cpp duties

- `localized_strings::override` for `MP_ATLAS`/`MP_SENTINEL` (name, short name, eliminated, forfeited); AW text keys no zone ships.
- Only runs in MP and dedicated (`post_unpack` returns otherwise).

## Commits

| commit | what |
|---|---|
| d2679ef5 | EVENING-FIX V1: intern the arena values, fallback and cap logs |
| 6b6ab80d | one reload at a time, lookups wait for it (CLEAN-STATE C2) |
| 60e16a1a | ARENA-LAZY: engine list = base + current usermap |
| d1e81f21 | mark the map-info table dirty after an on-demand arena |

## Open

- Acceptance a-f passed in CLEAN-STATE (14-15 Dec, evidence in `F:\hmw-workspace\work\clean-state\BUGS.md` row M1): tabs, 4 maps in game (engine 76 = 75 + 1, factions from the engine, 0 environment errors), a map change mp_dam -> mp_greenband, MenuSmoke, stock tabs. The MW3 card checkerboard on mp_park/mp_restrepo_ss is their empty `image` value, not this mechanism.
- open: the stale comment at the top of `arena.cpp` ("point the three engine reads ... 64-slot") predates option D; the array is still 128 slots.
