# Weapon scope (user decisions)

Which weapons MWX ships in Create-a-Class (CAC) and what each one must support. These are user decisions, not technical limits; change them only on a new user decision. The mechanics are in [cac.md](cac.md), [adding.md](adding.md), [porting.md](porting.md), [icons.md](icons.md).

## What is in CAC (4 Dec 2026)

CAC = HMW weapons + MWR stock DLC weapons + the AW crossbow only.
- Code: `stock_weapons::in_cac_scope` plus the AW crossbow (`iw5_exocrossbow`, its own enum slot, part 9). `src/client/component/ddl_weapon_enum.cpp` gives enum slots only to refs in that scope ([cac.md](cac.md), QUEUE-19: no index pinning).
- Out of scope, no slot: the 19 non-native `h1_*` duplicate rows, the 4 out-of-scope MWR rows (`h1_janpst`, `h1_junsho`, `h1_feblmg`, `h1_febsnp`), and the 2 AW pilot rows (`iw5_dlcgun23`, `iw5_dlcgun18`; M1 Garand and MP40 were removed from mwx on 7 Dec).
- Combat knife: out. The AW combat knife row was removed ([cac.md](cac.md) lists the remaining melee refs).
- Riot shield: wanted. open: whether the riot shield is shipped and selectable today; check [mwr.md](mwr.md) / `tests.json` before claiming it.
- Content freeze (6 Dec): no new content until CLEANUP-PLAN is done; weapons added since need a user yes.

## Full attachment support (7 Dec 2026)

Every weapon in mwx gets all the class attachments of its group, including the heartbeat sensor, in first and third person.
- Exempt: crossbow-type specials (the AW crossbow and similar), which do not take class attachments.
- A weapon that lacks an attachment model, notetrack or camo variant is a bug to fix, not to hide.
- How: [adding.md](adding.md) (attachment/camo steps), `tools/test/cac-attach-assets.ps1`, `cac-attach-match.ps1`, `cac-match-smoke.ps1` ([../../tooling/testing.md](../../tooling/testing.md)).
- open: the exact attachment list per weapon class is not restated here; `cac.md` and `hmw-reference.md` hold the tables.

## Icons (14 Dec 2026)

- All CAC weapon icons are coloured like the MWR DLC icons.
- The DLC weapons keep their stock art; they are not re-rendered.
- Source of the style: the icon renderer in [icons.md](icons.md) (`tools/weapon-icons/`, `make-icons.ps1`, `icon-check.ps1`, `icon-inventory.ps1`). The generation route chosen on 14 Dec is Gemini web packs (no API key). open: the pack workflow is not written down in `icons.md`.

## Principles

- Broken features get fixed, not disabled (6 Dec): crossbow camos and attachments are the example. Do not remove a feature from the CAC to make a test pass.
- Zone assets may only be removed under the asset-removal rule in `F:\hmw-workspace\AGENTS.md` (three proofs, reviewed list, build diff).
- Check before every weapon change: `powershell -File tools\gsc-check\check-all.ps1`, `tools/test/cac-smoke.ps1` (every ported weapon picked and read back), weapon tests `-Match "^(mwr_|hmw_)"`.

## Related

[cac.md](cac.md), [adding.md](adding.md), [porting.md](porting.md), [mwr.md](mwr.md), [hmw-reference.md](hmw-reference.md), [icons.md](icons.md).
