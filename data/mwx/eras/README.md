# data\mwx\eras\ - the per-owner era fragments (ERA-SPLIT)

One file per owner, joined over `data\mwx\eras.json` by the client (`era.cpp`) and by
`tools\era\gen-era.py`. Objects merge key by key; arrays and scalars replace. Name only what your era
changes - an empty list means today's behaviour.

| file | owner | fills |
|---|---|---|
| `mwr.json` | MWR worker | the `mwr` era: guns, attachments, camos, equipment, perks, streaks, feel, and the names HMW's layer must not answer (`lua_skip`, `gsc_skip`, `tables`) |
| `mw2.json` | SIDE worker | the `mw2` era: the same fields, cut to MW2, plus logo + colours |
| `modes.json` | MODES worker | the ONE mode list (root `modes`) and, per era, only `roles` (guns, items, capabilities) + `crate` |

Shape (every key optional):

```json
{
	"mwr": {
		"name": "Call of Duty: Modern Warfare Remastered",
		"short": "MWR",
		"logo": "",
		"colors": {"accent": [0.82, 0.82, 0.82], "accent_dim": [0.3, 0.3, 0.3], "background": [0.05, 0.05, 0.05]},
		"lua_skip": ["ui_scripts/mp/create_a_class/__init__.lua"],
		"gsc_skip": ["maps/mp/gametypes/_hodgepodge"],
		"tables": {"mp/perktable.csv": "stock"},
		"guns": {"primary": {"assault": ["h1_ak47"]}, "secondary": {"pistol": ["h1_m9"]}},
		"attachments": {"h1_ak47": ["reflex", "silencer"]},
		"camos": ["h1_camo_woodland"],
		"lethal": ["h1_fraggrenade_mp"],
		"tactical": ["h1_flashgrenade_mp"],
		"perks": {"1": ["specialty_lightweight"], "2": [], "3": []},
		"killstreaks": [{"ref": "uav", "kills": 3}],
		"deathstreaks": [],
		"modes": {"dd": "hidden"},   // only the documented hmw exception - the modes are the same in every era
		"roles": {"starter_pistol": "h1_m9", "melee": "h1_knife"},
		"feel": {},
		"crate": {"model": "me_woodcrateclosed", "look": ""}
	}
}
```

A fragment may also be written as `{"eras": {"mwr": {...}}}`, and any other top-level object merges
into the root of the table (e.g. `{"frame": {...}}`).

After changing a json: `python tools\era\gen-era.py` (rewrites `data\mwx\scripts\mp\mwx_era.gsc` and
`data\mwx\ui_scripts\era\__init__.lua`), `python tools\era\gen-era.py --check` before a commit.
No system python on this PC: `F:\hmw-workspace\tools\python\python.exe`.

Note (measured, `F:\hmw-workspace\reports\ERA\lookup-proof.md`): a name HMW's zone overrides is not
kept in the DB entry list, so the era's own copy must be shipped as `<era>/<name>` in our zone.
