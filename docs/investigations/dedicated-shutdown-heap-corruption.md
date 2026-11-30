# Dedicated-server crash after map load: heap corruption at shutdown (30 Nov 2026)

Status: **open, cause not proven.** The crash is a heap corruption that Windows reports at process
shutdown, not an access violation in game code, and it does **not** produce a crash dump (the
`minidumps\` handler never runs). Numbers below are from `mwx` `57919617` + `n1` (`d201d096`).

## What the event log says (the decisive evidence)

`Get-WinEvent` -> Application Error, `mwx.exe`, last 26 hours: **351 events**:

| exception | count | module / offset | meaning |
|---|---|---|---|
| `0xC0000374` | 296 | `ntdll.dll+0x112FC5` (`RtlReportFatalFailure`) | heap corruption detected by the heap manager |
| `0xC0000409` | 41 | `mwx.exe+0x2BC4BD` (`__fastfail`) | fastfail (stack/CFG guard or fatal app exit) |
| `0xC0000005` | 14 | various | the older access violations |

They start at 07:00 the same day and are spread over **every** build of the day (07:00-18:30,
including builds from before this queue), so this is pre-existing, not a regression of
`runner-1`/`firstrun-1`/`guid-2`/`ports-1`.

## It happens on every process exit, not only on failures

`test-client.ps1 -Name war` (passing run, 12/12 asserts, `done`): exactly one `0xC0000374` event
follows at the moment the server process ends (18:29:37). The four menu-smoke clients of the N2
measurement (17:53, 17:58, 18:02, 18:06, 18:10 - all reported pass) each left one heap-corruption
event as well.

So the server always dies with heap corruption while it shuts down; when that death lands before
the test result is written, `run-tests.ps1` reports `server exited (code )` and the test counts as
failed. That is why the failures look random (1/3, 7/52) and why they cluster in `-Parallel 4`
runs, where the shutdown races with the result write.

## What was excluded / not excluded

| experiment | runs | result |
|---|---|---|
| `ph_terminal` (HEAD `57919617`) | 3 | 3/3 pass (12 asserts), no `server exited` |
| `war` (HEAD `57919617`) | 3 | **1/3** `server exited`, log ends mid `patch_mp_shipment` load |
| `war` + `mwx_cac_enum 0` (DDL Weapon-enum extension off) | 3 | 3/3 done; heap-corruption events still in the window |
| `war` + statstable/customweapons table copy disabled (temporary local build) | 3 | **1/3** `server exited` -> the table copy is **not** the cause |
| `war` (HEAD again, after the experiments) | 1 | pass, one `0xC0000374` at exit |

Because the crash also occurs when the test passes, the 1/3 vs 0/3 rates above are not a signal;
the only firm conclusion is that the StringTable copy is excluded.

## Why there is no dump to symbolise

`mwx-logs\last_crash.txt` was last written at 17:25 and stayed unchanged through all runs above.
`0xC0000374` is raised by the heap manager inside `ntdll` and terminates the process before the
project's exception handler can write a minidump. The 17:25 dumps (26 of them, `0xC0000025` storms
in `exception::reset_state`) are the handler itself crashing while handling a different fault.

## Next step (needs one more session)

1. Enable PageHeap for the test server so the corrupting **free** is caught at once:
   `gflags /p /enable mwx.exe /full` (Debugging Tools), run `war` once, read the stack of the
   allocation/free, then `gflags /p /disable mwx.exe`.
2. Until then, treat `server exited (code )` in a parallel suite as this known shutdown crash:
   rerun the test alone (it passes) instead of hunting a per-test bug.
3. Watch the rate: a build that removes it will drop the `0xC0000374` count in the event log to 0
   on a full suite, which is a cheap regression check (`Get-WinEvent` filter above).
