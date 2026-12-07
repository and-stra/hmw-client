# Branch model

The branch list at the end of this page is the 2 Dec 2026 snapshot (history); the current work
branches are `q20-*`/`q21-*`/`w0*` and `mwx` is at 37e876fb.

## Protected branch: `mwx`

`mwx` is the integration branch. Only the orchestrator (Claude) merges into it, after review of a
tested stack. Workers never commit to `mwx` directly and never merge into it (the single exception
was C0, approved for the 27 Nov cleanup run: `opencode/fixes` → `mwr-weapons` → `aw-weapons`, all
clean, `mwx` = `5bfa3e7f`).

Remote: `origin` = `git@github.com:and-stra/HorizonMW-Client.git`.

## Working branches

| branch | purpose |
|---|---|
| `cleanup` | the 27 Nov cleanup/migration-preparation work (C1–C8); reviewed and merged by Claude |
| `opencode/fixes` | test-infrastructure and menu fixes (stack 1) |
| `mwr-weapons` | the MWR DLC + melee port (stack 2) |
| `aw-weapons` | the AW pilot weapons, CAC enum, knife, "just play" part 1 (stack 3) |
| `archive/survival` | orphan branch: the survival prototype (scripts, tests, implementation snapshots) |
| `archive/cod-hmw-aw`, `archive/cod-hmw-aw-weapons` | commits from the old separate AW client clone, preserved |
| `main` | upstream/initial state, not used for work |

The three stack branches are linear (`mwx` → `opencode/fixes` → `mwr-weapons` → `aw-weapons`), so the
C0 merge was conflict-free. Keep new work on its own branch, one logical change per commit, and push
after each step.

## Release/prep stack

The "just play" release branch is stacked on `aw-weapons` (never on `mwx`). Part 2 of the "just play"
work goes there; `cleanup` stays architecture/tooling only.

## Archive branches

`archive/*` branches are append-only history: no cleanup, no rewrites. The survival branch is an
orphan (it has no parent) so the active tree can drop the feature without losing the code.

## Rules

- No `--force`, no rebase of shared branches, no merging into `mwx` without the orchestrator.
- One logical change per commit; push after each step; leave working trees clean.
- Merge with `--no-ff` when the orchestrator integrates a stack.

## Snapshot of every local branch (2 Dec 2026, CLEAN-1)

"Merged" = fully merged into `mwx` (`git branch --merged mwx`). **No branch is deleted.**
`zone-4` is the current work branch; `stable-1` is the deployed fallback build.

| branch | last commit | merged into `mwx` | what |
|---|---|---|---|
| `mwx` | 2026-11-30 | - (protected) | release branch; merges only |
| `main` | 2024-10-18 | yes | HMW upstream base (Oct 2024) |
| `cleanup` | 2026-11-30 | yes | migration follow-ups |
| `firstrun-1` | 2026-11-30 | yes | no recommended-settings dialog on a first start |
| `fix/no-steam-check` | 2026-11-30 | yes | start without the Steam registry key |
| `guid-1` | 2026-11-30 | yes | screenshot: capture the render target when Present is bypassed |
| `guid-2` | 2026-11-30 | yes | test: flat, typed runner summary (ConvertTo-Json hang) |
| `paths-1` | 2026-11-30 | yes | docs: host paths |
| `ports-1` | 2026-11-30 | yes | MCP: separate client/server port ranges |
| `runner-1` | 2026-11-30 | yes | backlog after QUEUE-1 |
| `shot-1` | 2026-11-30 | yes | screenshot: same as `guid-1` |
| `n1` | 2026-11-30 | no | docs: N1 dedicated-server crash is heap corruption at shutdown |
| `n2` | 2026-11-30 | no | docs: N2 LUI-load crash not reproducible on `57919617` |
| `n8` | 2026-11-30 | no | ui: register the cdata stats menu from an MWX ui_script |
| `repack-1` | 2026-12-01 | no | zone: `repack.ps1` survives a re-run over a stray dump |
| `repack-2` | 2026-12-01 | no | docs: QUEUE-8, nightshade + MWR together stalls the vlobby |
| `shot-2` | 2026-12-01 | no | screenshot: never block the renderer on a readback (SHOT-2) |
| `stable-1` | 2026-11-30 | no | the deployed fallback build (tests disabled while zones are missing) |
| `wcap-1` | 2026-12-01 | no | docs: backlog X2, QUEUE-9 findings |
| `wzone-1` | 2026-11-30 | no | cac: 9-zone startup list with MWR weapons and DLC content zones |
| `zlimit-1` | 2026-12-01 | no | docs: the three zone stalls, ZL-1 table, ZL-2 loader findings |
| `zlimit-2` | 2026-12-01 | no | docs: ZL-5, the 2 GB lead is a residency deadlock |
| `zone-2` | 2026-12-02 | no | docs: QUEUE-10 stall measurements, crash buckets |
| `zone-3` | 2026-12-02 | no | docs: QUEUE-11, the Sys_Error dialog, the repack stream data |
| `zone-4` | 2026-12-02 | no | QUEUE-12: duplicate check, zones without duplicates, cleanup |
