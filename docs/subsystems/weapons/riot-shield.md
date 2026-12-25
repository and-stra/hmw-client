# Riot Shield - findings only (no build), 25 Dec 2026 (OC-MW2GAPS)

MW2's Riot Shield is the one primary weapon era mw2 does not have. This note records what exists,
what is missing, and where the missing pieces could come from. Nothing was ported or built.

## What our install already has

- **The engine/script side of the weapon type.** H1 (MWR) still ships the riot-shield weapon class
  even though no def uses it: `_weapons::isriotshield()` (`weapontype(w) == "riotshield"`,
  H1-GSC/maps/mp/gametypes/_weapons.gsc:2587), the shield damage path with
  `self.shieldbullethits` and `level.riotshieldxpbullets`
  (_damage.gsc:1734-1757, _weapons.gsc:11), `_class::_detachall` resetting
  `self.frontshieldmodel` / `self.backshieldmodel` (_class.gsc:1374-1375), the shield fx hook
  `weapontype == "riotshield" && isDefined(self.shieldmodelvariant)`
  (animscripts/shared.gsc:83) and the bots' own check (`_bots_strategy.gsc:952`).
- **The attachment points on every soldier.** The workbench's `get_tags` on HMW's faction bodies
  (tf141, opfor, rangers) lists `tag_shield_back` next to `tag_weapon_left` and
  `tag_weapon_right` - the two tags MW2's script moves the shield between
  (IW4-GSC _class.gsc:579-604, `AttachShieldModel` / `MoveShieldModel` / `DetachShieldModel` with
  `weapon_riot_shield_mp` on `tag_weapon_left` / `tag_shield_back`).
- **The wearer's art and every impact.** H1 ships the riot-soldier bodies and heads the MW2 maps
  use (`mp_body_riot_tf141_desert`, `mp_body_riot_op_arab`, `mp_body_riot_op_militia`,
  `head_riot_*`), and the whole impact set: `vfx/weaponimpact/{small,large,expround}_riotshield*`,
  `mc|wc/impact_riotshield_01` (+ blood smear), the rumble files, and 19 shield footstep/bounce
  sounds (`step_*_riotshield*`, `grenade_bounce_riotshield`, `c4_bounce_riotshield`).
- **A script ref with nothing behind it.** `h2_riotshield_mp` is named in HMW's
  `_weapons::should_precache` (excluded from precache) and has no asset in any zone
  (`reports/asset-index.tsv`: no `weapon,h2_riotshield_mp`, no xmodel, no statstable row -
  hmw-reference.md s2.5).

## What is missing

1. the weapon def (`riotshield_mp` / `h2_riotshield_mp`): no def, no statstable row, no CAC entry;
2. the models: no view model and no world model (`viewmodel_riot_shield_mp`,
   `weapon_riot_shield_mp` - names taken from MW2's script, IW4-GSC _class.gsc:503-506);
3. the animation set: H1 has **no** shield anims at all (`asset-index.tsv`: 0 `xanim,pb_*shield`,
   0 `xanim,pt_*shield`, no `viewmodel_riotshield_*`), although it has 68 other `pt_*` player
   anims - so the third-person "carry the shield" set is the real gap.

## Where the pieces could come from: the MW3 install (`F:\games\mw3-run`)

Already dumped there (`dump/common_mp/`, iw5):

| piece | path | note |
|---|---|---|
| weapon defs | `weapons/iw5_riotshield_mp.json`, `riotshield_mp.json`, `iw5_riotshieldjugg_mp.json` | 497 fields; `riotShieldHealth 500`, `riotShieldDamageMult 0.5`, `riotShieldEnableDamage false`, `playerAnimType 11` - the MW2 fields to copy or replace |
| models | `xmodel/viewmodel_riot_shield_mp.xmb` (2.8 KB), `xmodel/weapon_riot_shield_mp.xmb` (1.7 KB) | headers only; the surfaces are `xsurface/viewmodel_riot_shield*.xsb` (2 files) and `xsurface/weapon_riot_shield_mp_lod{0..3}*.xsb` (4 files), 616 KB total |
| materials | `materials/weapon_riotshield.json`, `hud_icon_riot_shield.json`, `cardicon_riot_shield.json`, `death_riot_shield.json`, `specialty_blastshield*.json` | the MW3 deployable Blast Shield shares the look |
| animations | `xanim/` - **39** files: 9 `viewmodel_riotshield_*` (idle, ads up/down, melee, pullout, putaway, sprint in/loop/out) + 30 `pb_*_shield` / `pt_*_shield` (stand/crouch/prone/run/walk/sprint/laststand, `pt_stand_pullout_shield`, `pt_stand_putaway_shield`, `pt_melee_shield`, `pt_shield_grenade_throw`, `pt_shield_knife_throw`, `pt_shield_shellshock`) | the third-person set MW2 used |
| anim/AI wiring | `F:\cod-gsc-source\IW5-GSC\animscripts\riotshield\riotshield.gsc` | `anim.covertrans["riotshield"]` / `["riotshield_crouch"]` + the `detach shield` notetrack: what an animtree needs to play them |

Effort, if it is ever picked up: convert 39 iw5 xanims to H1's format (no converter of ours does
it; `tools/aw-port/xanim_shift.py` only shifts one channel - HMW's own iw5-derived weapon anims show
the conversion is possible), stage the 6 xsurfaces + 2 xmodels + 4 materials, write the def with
MW2's numbers (MW3's 500 health / 0.5 multiplier are MW3's, not MW2's) and a statstable row, then
the CAC row. The script side needs nothing: MW2's own `_class` code path exists in H1's `_class.gsc`
(`frontshieldmodel`/`backshieldmodel`, the `riotshield` weapon type, the damage path).

Bots: H1's bots already treat a `riotshield` weapon specially (`_bots_strategy.gsc:952`) and the
riot-soldier bodies ship, so a bot-held shield is the smallest in-game proof once the def exists.
