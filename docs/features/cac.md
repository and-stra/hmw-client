# Create-a-Class weapon enum (playerdata DDL `Weapon`)

The class slot `customClasses/<n>/weaponSetups/<0|1>/weapon` is an **8 bit index** into the
playerdata `Weapon` enum. A name that is not a member makes `Engine.SetPlayerData` return false,
so the pick silently does nothing. `src/client/component/ddl_weapon_enum.cpp` extends the enum
once per client, at the first lobby.

- 228 members ship with HMW. **51 of them repeat a name that already has an earlier index**
  (`none` x3, `camo016`..`camo062` x2, ...). A repeated index is unreachable through the name
  hash (lookup resolves to the first occurrence), so it is a free slot; it carries one of the
  ported names.
- **QUEUE-19 (4 Dec 2026, user): no index pinning** - a class saved with the old extension breaks
  (fresh installs for the group). The extension now gives a slot only to the refs that are in the
  CAC (`stock_weapons::in_cac_scope` + the AW crossbow), in a fixed deterministic order. The 19
  non-native `h1_*` duplicate rows, the 4 out-of-scope MWR rows (`h1_janpst/junsho/feblmg/febsnp`)
  and the 2 AW pilot rows (`iw5_dlcgun23/18`) no longer waste a slot (both weapons, M1 Garand and MP40, were removed from mwx on 7 Dec 2026); `iw5_exocrossbow` keeps its
  slot (part 9). That is 25 reclaimed slots.
- Verified 4 Dec 2026 on `q19-weapons` @ c6d13625: **228 members, 51 free slots, 44 added, 0
  skipped, 35 free after** (`[ddl] weapon enum:` log line, `reports\q19-enum-before.json` /
  `-after.json`). The field is 8 bit, so the hard ceiling stays **256 members** (256 - 228 = 28
  unused indices above the table, plus the 7 unused duplicate indices).
- The enum hash table is a compact array of `count` entries **sorted by hash**; the hash is a
  lowercase x31 hash (`h = h*31 + tolower(c)`, start 0) and lookup is a binary search. New
  entries are inserted in sorted position. (An open-addressing insert with `hash % max` breaks
  every name lookup in the enum - do not touch the table without the binary-search layout.)
- `mwx_cac_enum` (default 1) switches the extension off; `rpc ddl_dump` shows the table,
  `rpc ddl_extend` runs it once and reports.

### Open question: the weapon-name table ceiling (QUEUE-19 part 9, 4 Dec 2026)

The frontend's weapon-name table is the *engine's* 256-entry table (`zone-load-stall.md`, WCAP-1:
at count 255 a failed lookup spins), so the vlobby can hold ~254 names whatever the enum width:
today 128 level names + 105 selectable names = 233 (limit 240 in the frontend). Part 11 (512-member
enum) and any Ghosts port (~40 more guns) need **lazy per-tab registration** or a bigger/patched name
table - the enum extension alone does not lift this.

## In-scope refs and their index (ddl_dump after the extension, 4 Dec 2026)

| index | weapon ref | slot |
|---|---|---|
| 12 | h1_meleeshovel | native member |
| 24 | h1_meleeicepick | native member |
| 25 | h1_meleesickle | native member |
| 26 | h1_meleehatchet | native member |
| 27 | h1_meleeapr3 | native member |
| 46 | h2_pm9 | native member |
| 48 | h2_mp7 | native member |
| 66 | h2_fmg9 | native member |
| 94 | h2_mp412 | native member |
| 125 | h1_g3 | reused duplicate index |
| 171 | h1_m14 | reused duplicate index |
| 172 | h1_mp44 | reused duplicate index |
| 173 | h1_skorpion | reused duplicate index |
| 174 | h1_m60e4 | reused duplicate index |
| 175 | h1_saw | reused duplicate index |
| 176 | h1_dragunov | reused duplicate index |
| 177 | h1_remington700 | reused duplicate index |
| 178 | h1_kam12 | reused duplicate index |
| 179 | h1_xmlar | reused duplicate index |
| 180 | h1_aprast | reused duplicate index |
| 181 | h1_febsmg | reused duplicate index |
| 182 | h1_aprsmg | reused duplicate index |
| 183 | h1_aprpst | reused duplicate index |
| 184 | h1_augast | reused duplicate index |
| 185 | h1_augsmg | reused duplicate index |
| 186 | h1_junlmg | reused duplicate index |
| 187 | h1_junsnp | reused duplicate index |
| 188 | h1_augpst | reused duplicate index |
| 189 | h1_meleeapr1 | reused duplicate index |
| 190 | h1_meleeapr2 | reused duplicate index |
| 191 | h1_meleeapr4 | reused duplicate index |
| 192 | h1_meleeaug1 | reused duplicate index |
| 193 | h1_meleeaug2 | reused duplicate index |
| 194 | h1_meleeaug3 | reused duplicate index |
| 195 | h1_meleeaug4 | reused duplicate index |
| 196 | h1_meleebayonet | reused duplicate index |
| 197 | h1_meleeblade | reused duplicate index |
| 198 | h1_meleebottle | reused duplicate index |
| 199 | h1_meleefeb1 | reused duplicate index |
| 200 | h1_meleefeb2 | reused duplicate index |
| 201 | h1_meleefeb3 | reused duplicate index |
| 202 | h1_meleefeb4 | reused duplicate index |
| 203 | h1_meleefeb5 | reused duplicate index |
| 204 | h1_meleegladius | reused duplicate index |
| 205 | h1_meleejun1 | reused duplicate index |
| 206 | h1_meleejun2 | reused duplicate index |
| 207 | h1_meleejun3 | reused duplicate index |
| 208 | h1_meleejun4 | reused duplicate index |
| 209 | h1_meleejun5 | reused duplicate index |
| 210 | h1_meleejun6 | reused duplicate index |
| 211 | h1_meleepaddle | reused duplicate index |
| 212 | h2_bizon | reused duplicate index |
| 213 | iw5_exocrossbow | reused duplicate index |

Already members before the extension (no slot needed): the 5 melee natives above, `h1_rpg`,
`iw5_combatknife`, `h2_mp7`, `h2_fmg9`, `h2_pm9`, `h2_mp412`. The AW combat knife row was removed
from the CAC in QUEUE-19 and its defs/assets are gone from the tree (7 Dec 2026); only the enum
member and the `infect` loadout still name it.

The mapping is identical on every client of the same build; a class saved with a ported
weapon is not readable by an older client. Re-check this table in the release-prep content check.
