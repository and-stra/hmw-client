# weapon-check: attachment checks and in-game weapon sheets

Three tools that check every gun the Create-a-Class offers, with exactly the attachments it
offers. Run them after any change to weapon defs, attach kits, the statstable, `repack.ps1`
(`DEF_RENAMES`, `DEF_ATTACH_ADD`) or the weapon zones.

| tool | needs | what it proves |
|---|---|---|
| `dump-cac-kits.ps1` | client with `-mwx-test`, in **PLAY ONLINE** (weapon defs load with the lobby) | writes `cac-kits.txt`: weapon -> kit -> attachments, from the game's own `Cac.GetValidAttachKits` + `mp/attachkits.csv` |
| `attach-check.ps1` | nothing running (hmw-workbench `-mcp`) | static: for every kit attachment, on the view and the world model: the attachment model is in a loaded zone and the gun model has the tag it mounts on (the model's root bone) |
| `runtime-tags.ps1` | client with `-mwx-test` in a match (one match per process) | game side: gives each gun the static check flagged and reads the parts of the model the game actually loaded (`getnumparts`/`getpartname`) |
| `weapon-shots.ps1` | client with `-mwx-test` in a match | one contact sheet per gun: bare, every visual kit, chosen camos, rendered by the game (real lighting/materials) |

```
powershell -File tools\weapon-check\attach-check.ps1 -Json F:\hmw-workspace\reports\attach-check.json
powershell -File tools\weapon-check\runtime-tags.ps1          # reads attach-check.json
powershell -File tools\weapon-check\weapon-shots.ps1 -Camos 1,42,368
```

## Rules the check emulates (learned 6 Dec 2026)

- An attachment is drawn by attaching `viewModels[0]` / `worldModels[0]` of the attachment asset to
  the gun model's bone that has the **attachment model's root bone name** (`tag_acog`,
  `tag_silencer1`, ...). No such bone on the gun = the attachment is not drawn where it belongs.
- The CAC offers a kit when its row's `valid` weapon types match and
  `Engine.DoesWeaponSupportAttachment(<weapon>_mp, <attachment>)` holds for every attachment in it
  (= the def's `attachments` list, widened by `DEF_ATTACH_ADD`). In the main menu no def is loaded
  and every attachment reads unsupported: dump from the lobby.
- A class passes the **kit ref** (`acogh2`), not the attachment (`acog`), to `buildweaponname`;
  HMW maps it through `mp/attachkits.csv`.
- The dumps hold the pre-build model names; `repack.ps1` `DEF_RENAMES` swaps models at build time
  (Fang 45, S-TAC). The check applies the same swaps.
- **x64-zt placeholders**: a dump of an asset that was not loaded at dump time is a 2-bone stand-in
  (`trim_char_f_1_1`, material `gfx_missing_fx`, ~1 KB). Ten such models ship in HMW's own zones and
  in ours (e.g. `weapon_stow_mid_up`, `h2_weapon_m82_clip`); the ACOG world model stand-in in
  `hmw_mwr_weapons` is harmless (the game keeps `common_mp`'s real one). The static check skips
  them; `runtime-tags.ps1` shows which one the game ends up with.
- Not checkable statically: stock MWR guns whose models only exist in stock transient zones (no
  dump) and HMW models the workbench cannot read; `runtime-tags.ps1` covers them.
