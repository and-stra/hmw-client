# Hooks, flags and wrapper map

A reference for where the client patches the engine and where scripts wrap each other. Source: the CLEAN-STATE Phase 2 static review of 15 Dec (`F:\hmw-workspace\work\clean-state\PHASE2-REVIEW.md`, on clean-state 5dae2573). Static pass only, nothing here was run.

## Hooked addresses

- 708 patched addresses across the component `.cpp` files in `src/client/component/` (jumps, calls, detours, byte copies, nops).
- Components register through `REGISTER_COMPONENT`; `post_unpack` runs in registration order, which is the link/compile order of the files. For the files below that order is experimental -> logger -> patches, so the later one wins when two write the same address. open: confirm the order from the component loader before relying on it.
- Same-file repeats are intended: party 0x12EF4E, fastfiles 0x398061, gameplay 0x4006AD, script_extension 0x512783 / 0x512AA6 (nop + jump/call pairs), stats 0x19E070 / 0x19D140 (if/else branches).

## Cross-file collisions (5 addresses, all in post_unpack)

| address | patches.cpp | experimental.cpp | other |
|---|---|---|---|
| 0x6BBB81 (`R_WarnOncePerFrame` call) | call `warn_once_per_frame_stub` (:818) | copy `C2 00 00` (:542) | logger.cpp:138 call `r_warn_once_per_frame_vsnprintf_stub` (MP) |
| 0x26D99F | nop 5 (:824) | nop 5 (:544) | |
| 0x8E31D8 | copy_string `h2_loading_animation` (:827) | same (:545) | |
| 0x8FBA04 | `set<float>` 350 (:837) | same (:548) | |
| 0x1D8710 (`Sys_Error`) | detour `sys_error_hook`, not on dedicated (:655) | | dedicated.cpp:239 jump `sys_error_stub` (dedicated) |

(Line numbers are from the 15 Dec review and drift.)
- 0x26D99F, 0x8E31D8, 0x8FBA04 (and 0xC393F, 0x53C9FA): `experimental.cpp` repeats `patches.cpp` byte for byte (HMW upstream duplication). Harmless, removable.
- 0x1D8710: split by `is_dedi()`, no conflict.
- 0x6BBB81: three different patches, one survives, two stubs are dead. Only the warning print path is affected, no crash or gameplay risk.
- Resolved 15 Dec (0ec1ce3d): the `[patch]` log in `load_times.log` shows the write order experimental -> logger -> patches; patches.cpp (`warn_once_per_frame_stub`) wins at 0x6BBB81. The duplicate writes in experimental.cpp and logger.cpp's overwritten hook were removed.

## Command-line flags (`utils::flags::has_flag`)

- Product: `dedicated`, `mcp`, `repack`, `repack-restore`, `nosteam`, `allow_root_io`.
- Split-screen debug switches (no tool passes them): `ss_no_input`, `ss_no_xinput`, `ss_no_focus`, `ss_no_link`, `ss_fake_pad`.
- Diagnostics, opt-in and off by default: `n20-watch`, `stab16-fulldump`, `trace-valloc`, `no-int2d-patch`, `no-driver-pin`, `no-fault-recovery` (used by `start-rate.ps1` arm C). `n20-restarted` is internal (the N20 self-restart sets it).
- Nothing dead runs by default. open: whether to remove the diagnostic switches (a docs/cleanup choice, not a fix).

## Tools gated by `-mwx-test`

One flag, read in `test_mode.cpp` (with the dvar `mwx_test_mode 1`: windowed 960x540, muted, no mouse capture, never paused). Without it a normal start runs none of these (QUEUE-19 N21):
- `debug_server.cpp` (debug HTTP interface 127.0.0.1:27099 / 27098), `debug_api.cpp`, `screenshot.cpp` (Present hook), `load_timing.cpp` (hang watchdog, hang dumps), `exception.cpp` (first-chance dumps and `mwx_debug_crash`).
- The MCP `start_client` / `start_server` and the test runners pass it. See [testing.md](testing.md), [mcp.md](mcp.md).

## Lua wrappers (`data/mwx/ui_scripts`)

Five engine functions are wrapped by more than one script. Every wrapper chains to the function it captured at load; no overwrite without a chain was found.

| function | wrapped by |
|---|---|
| `LUI.MapSetup.AddTabs` | `aw_maps`, `mw3_maps` (mw3 builds the 5-tab list incl. `aw_tab` when AW maps exist) |
| `LUI.IW5Maps.MapFeeder` | `aw_maps`, `mw3_maps` |
| `LUI.FlowManager.RequestAddMenu` | `cac_launcher_options`, `cac_no_elements` (each guarded by its own `__mwx_` flag) |
| `LUI.MOTD.TryForceOpenMOTD` | `motd` (set twice in one file) |
| `m_types_build["mp_main_menu"]` | `mods`, `splitscreen` (splitscreen captures at line 271) |

Consequence: load order matters, and a script that replaces instead of chains breaks the other. See [../subsystems/usermaps.md](../subsystems/usermaps.md) for the map tabs.

## GSC (`data/mwx`)

79 scripts: 52 `maps/mp` (mode and map support) and 15 whole gametypes (aon, arena, cranked, gtnw, infect, mprops, mugger, oic, ph, reinforce, rpg, sas, sharpshooter, slasher, srescue). open: per-file review of the stock functions each one replaces (docs rework Phase 2b); no runtime issue known.

## Related

[testing.md](testing.md), [../architecture/branches.md](../architecture/branches.md).
