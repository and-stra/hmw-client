# Startup crashes and the crash-dump buckets (HARDEN-1, 2 Dec 2026; re-bucketed for EXC-1)

Source: the crash zips in `GAME\minidumps\` (7-day window), bucketed from their `info.txt`
(exception code + first stack frame). HARDEN-1: `F:\hmw-workspace\tools\zl\harden_buckets.py`,
`logs\harden-1-buckets.json`. EXC-1: `F:\hmw-workspace\tools\zl\exc1_buckets.py`,
`logs\exc-1-buckets.json`, which **excludes** the recovery artefacts.

## EXC-1 re-bucket (2 Dec, 2,630 dumps, 2,435 artefacts excluded)

| count | exception | top frame | reading |
|---|---|---|---|
| 44 | 0xC0000005 | `0x1405A4E96` <- `gsc::load_custom_script+0x5AD` | our GSC compiler: `compiler.compile()` on a rawfile, bad ScriptFile pointer read in the engine. |
| 30 | 0xC0000005 | `OpenAdapter10+0x2BF1B` (AMD driver) | GPU driver thread. |
| 27 | 0xC0000005 | `0x1400BCB13` | a `strlen`-style walk over a bad string pointer. |
| 18 | 0xC0000005 | `RtlFreeHeap` | heap corruption (free of a bad pointer). |
| 13 | 0xC0000005 | `NVAPI_Thunk+0xD19FE` -> `SetDependencyInfo` | NVIDIA driver thread. |
| 12 | 0xC0000005 | `0x1405A51A9` | the 0x530-stride script struct family (table store past its end). |
| 10 | 0xC0000005 | `SetDependencyInfo+0x5921C` (NVIDIA) | driver thread. |
| 8 | 0xC0000005 | `RtlSizeHeap` | heap corruption. |
| 7 | 0xC0000005 | `?` (no frame) | dump without a walked stack. |
| 3 | 0xC0000005 | `NVDEV_Thunk` (NVIDIA) | driver thread. |

The excluded 2,435: `0xC0000025` (2,388) and `0xC0000028` (47) — the old filter's own recovery
artefacts (see below), not crashes. The 2,435/2,630 = 93% share matches HARDEN-1.

## HARDEN-1 buckets (before the filter fix)

| count | exception | top frame | reading |
|---|---|---|---|
| 2269 | 0xC0000025 | `ntdll!RtlRaiseStatus` | **not a crash**: our recovery path. `exception::reset_state` calls `Com_Error` from the exception filter; the engine's error path unwinds and raises STATUS_NONCONTINUABLE_EXCEPTION, which the filter dumps as a second crash. 91% of the dumps are this artifact. |
| 39 | 0xC0000005 | `0x1405A4E96` <- `gsc::load_custom_script` | our GSC compiler: `compiler.compile()` on a rawfile, bad ScriptFile pointer read in the engine (`mov r14, [rbx+0x40]`). |
| 33 | 0xC0000028 | `ntdll!RtlRaiseStatus` | the same recovery artifact (STATUS_BAD_STACK). |
| 27 | 0xC0000005 | `0x1400BCB13` | a `strlen`-style walk (`cmp byte [rdi+r8], 0`) over a bad string pointer. |
| 26 | 0xC0000005 | `OpenAdapter10+0x2BF1B` (AMD driver) | GPU driver thread. |
| 17 | 0xC0000005 | `RtlFreeHeap` | heap corruption (free of a bad pointer). |
| 12 | 0xC0000005 | `0x1405A51A9` | the same 0x530-stride script struct family as 0x1405A4E96 (a table store past its end). |
| 11 | 0xC0000005 | `NVAPI_Thunk` (NVIDIA) | driver thread. |
| 10 | 0xC0000005 | `SetDependencyInfo` (NVIDIA) | driver thread. |
| 8 | 0xC0000005 | `RtlSizeHeap` | heap corruption. |

## Upstream comparison (`F:\refs\h1-mod`, `git log --since=2024-09-01`)

| candidate | matches a bucket? |
|---|---|
| `719ba74`/`ba44e49` fonts before vid_restart / missing fontstyles | no: no font frame in any bucket |
| `7329d8d` http crash | no: no http/curl frame |
| `91901ba` don't wait for the vlobby `_path` ff | not a crash, but it is the closest thing to the stall: we do not have that code at all (our base is Sep 2024) |
| `a925fc1` `driver_profile.cpp` (exe-name spoof for AMD) | the AMD bucket is 26/2487 (1%), the NVIDIA ones 21 - see below |
| `d429b2e`/`49be494` weapon loops | no: the 3 dumps at `0x2E0AEB` are the pre-patch spin, and the patch itself corrupts (WNUM-1) |

No ported fix was applied: none of the buckets matches a proven upstream fix.

## The one thing worth fixing first

The recovery path turns every crash into a non-continuable exception, so the dump that gets written
is the *second* one and the original crash is only in the dump written a second earlier (same
build, different file). `exception_filter` should not call `Com_Error` (which unwinds from a filter);
it should write the dump, set the state and let the main loop raise the error. Until then, sort the
dumps by exception code before analysing (skip 0xC0000025 / 0xC0000028).

## The driver experiment (not run)

The task asked for 20 cold starts with the exe name spoofed to `h1_mp64_ship.exe` for the NVIDIA
driver profile vs 20 without. Not run: the AMD/NVIDIA buckets are 57 of 2,487 dumps (2%) and the
queue's remaining time went to the startup stall, which hits ~1 start in 3. The port itself is
`a925fc1` (`driver_profile.cpp`, 226 lines + `game_module.cpp`); it is a *feature* port and the
user's stability-only rule applies, so it should be its own task with a 40-start experiment.
