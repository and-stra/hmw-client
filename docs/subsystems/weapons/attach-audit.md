# Attachment audit (SIDE-ATTACH-AUDIT)

`tools\attach-audit\audit.py` builds the CAC gun x attachment-role matrix from the deployed data
without starting the game, for the P34/P31/P32 questions (inconsistent kits per class, two
silencers on one gun, empty stat bars).

It reads (all read-only): `tools\weapon-check\cac-kits.txt` (the CAC dump), the weapon defs in
`work\dump\*\weapons` + `GAME\dump\patch_common_mp\weapons`, `repack.ps1` `$DEF_ATTACH_ADD`,
`attach_kits.cpp` `kit_rows[]`, `stock_weapons_data.hpp` (the statstable rows we ship),
`refs\binaries\h1_dump\h1_dump\mp\attachkits.csv` + `attachmenttable.csv`, the Q20 mount matrix
and `GAME\asset_listing\h1`.

    python tools\attach-audit\audit.py [--out F:\hmw-workspace\work\attach-audit]

Outputs: `matrix.tsv` (gun x role, cell = ok/missing/extra/dup/no-stats/should-not), `details.tsv`
(per gun x kit with the source of each state), `classes.tsv` (the measured class set per family
and class), `statrows.tsv` (statstable row findings), `exempt.tsv` (guns without kits).

The class set is measured, not assumed: a role belongs to a family+class when a majority of that
family's guns of the class offer it. MWR (`h1_*`) and HMW's ported guns (`h2_*`, `iw5_*`) are
never compared with each other. `cac-kits.txt` is the 7 Dec dump; the tool applies the two later
documented changes (Q21B/X20: `heartbeatmwr` retired, the guns use `heartbeat`).

Results and the harmonisation rules (stock MWR set per class, exceptions, canonical kit, fix list
with the file that changes each) live in `F:\hmw-workspace\tasks\ATTACH-RULES.md`; the matrix in
`F:\hmw-workspace\work\attach-audit\`. Fitting is a later main-worker task.
