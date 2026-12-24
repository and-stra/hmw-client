# Eras: the frame (ERA-SPLIT E1)

Owner: MAIN (`F:\hmw-client-era`, branch `era-split`). Contract with the other workers:
`F:\hmw-workspace\tasks\ERA-CONTRACT.md`; plan: `tasks\ERA-SPLIT.md`.

## What exists

| piece | file |
|---|---|
| the era state, the dvar, the lookup filter | `src\client\component\era.cpp` / `era.hpp` |
| the table (frame + the `hmw` era) | `data\mwx\eras.json` |
| the per-owner fragments (joined over the table) | `data\mwx\eras\{mwr,mw2,modes}.json` (MWR, SIDE, MODES) |
| the generator of the two readers | `tools\era\gen-era.py` |
| GSC reader (generated) | `data\mwx\scripts\mp\mwx_era.gsc` |
| Lua reader (generated) | `data\mwx\ui_scripts\era\__init__.lua` |
| era hmw = no difference test | `tools\era\check-hmw.ps1` |
| where the overridden stock copy sits (measurement) | `F:\hmw-workspace\reports\ERA\lookup-proof.md` |

Three eras: `hmw` (default, today's behaviour, not in the menu), `mwr`, `mw2`.

## Reading it

- C++: `era::current()`, `era::data()` / `era::data(name)`, `era::table()`, `era::set(name, reload_menu)`,
  `era::on_change(cb)` / `era::remove(token)`, `era::valid(name)`.
- GSC: `scripts\mp\mwx_era::name()`, `::title()`, `::short()`, `::role(role)`, `::list(what)`,
  `::mode_state(mode)`, `::streak_kills(ref)`, `::attachments(gun)`, `::color(which)`.
- Lua: `MWXEra.Name()`, `.Data()`, `.Era(name)`, `.Role(role)`, `.ModeState(mode)`, `.OnChange(cb)`
  (the client calls the global `MWXEra_Changed(name)`).

Nobody caches an era list for good. Era hmw must behave exactly like the build before the frame:
every list empty, every lookup plain (`era::lookup_name` returns "" at once).

## An empty list means today's behaviour

Only `mwr` and `mw2` name things. `lua_skip` / `gsc_skip` / `tables` are the names where the HMW copy
is **not** used: the lookup answers with the era's copy. `tables` is `{"mp/perktable.csv": "stock"}` -
the value says which copy the era wants; `stock` is the only value that filters today.

## The run-time switch

`era::set` changes the state, writes the dvar `mwx_era`, runs every callback and reloads the menu Lua
(`ui_scripting::restart`: the LUI restart without the renderer restart, ~1.1 s measured on this PC).
Nothing is unloaded. In a match the menu is left alone (GSC loads per match anyway).

A LAN client takes the host's era from the `mwx_era` field of the getInfo answer (`party.cpp`); player 2
gets `+set mwx_era <era>` on its command line (`splitscreen.cpp`).

## The lookup filter and why the copy must be shipped

`fastfiles`' `DB_FindXAssetHeader` detour answers a name the current era filters with
`"<era>/<name>"` from our zone. The plan's first choice - read the copy HMW overrode out of the DB
entry list - does **not** work: the engine keeps one entry per name and the zone loaded last (HMW's)
wins, `nextOverride` stays 0 (measured; `reports\ERA\lookup-proof.md`). So ZONES has to ship the era's
copy under the prefix.

`mwx_era_chain <asset type> <name part>` (console) prints the entries of a name with their zone index
and name, and `mwx_era_chain zones` the loaded zones - the instrument for that proof.

## The test

`powershell -File tools\era\check-hmw.ps1` starts the reference client (313bccca) and the era client,
both in era hmw, and compares: the 38 zones in order, the count and pool size of every asset type,
the 128 dvars the source registers, the script-string count, missing assets, and the era status
(`mwx_era_status`, filter hits must stay 0).

Result of the first run (24 Dec 16:29, `reports\ERA\hmw-no-difference.md`): **no difference** - 38
zones in the same order, every pool equal, 128 dvars equal, 0 missing assets, filter hits 0.

## Still open (parked, in this order)

1. Class files per era (`players2\<era>\...`): the profile data is a binary engine blob; the classes
   are set through the playerdata (`stats.cpp`, `Custom_LiveStorage_PlayerDataSetCmd`) and edited by
   the menu. Needs a save/apply pair plus MWR's preset guns to be testable.
2. The lobby room and the class preview after a switch (they follow the menu reload; nothing to see
   before the era tables carry guns).
3. Zone build of the era copies (`<era>/<name>`) - ZONES, per the proof above.

A dedicated server reads the table too (+set mwx_era mwr on the server command line works); only the menu reload is client-only.
