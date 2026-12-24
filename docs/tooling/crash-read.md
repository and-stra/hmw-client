# How a crash is read in one minute (v25 point 2)

SIDE, 24 Dec 2026. For MAIN and MODES: the dump is in the game folder, the symbols are in `F:\refs\pdb`
(one folder per commit, named by the commit), and `cdbX64.exe` is on this PC. No debugger session, no
guessing.

## The three lines

```powershell
$dmp = "$env:TEMP\mwx-crash"          # any folder on F: - never C:
New-Item -ItemType Directory -Force $dmp | Out-Null
Expand-Archive -Force "F:\games\Call of Duty Modern Warfare Remastered\minidumps\hmw-mod-crash-*.zip" $dmp
# the newest .dmp inside $dmp, and the symbol folder of the commit the exe was built from:
cdbX64.exe -z (Get-ChildItem $dmp -Filter *.dmp | Sort-Object LastWriteTime | Select-Object -Last 1).FullName `
           -y "F:\refs\pdb\<commit>" -c ".ecxr; k 20; q"
```

- `-y` points at the **commit** of the running `mwx.exe` (`mwx-logs\era-status.txt` / the build summary
  names it; the folder name in `F:\refs\pdb` is that commit).
- `.ecxr` switches to the faulting context, `k 20` prints the 20 frames - the first three are the answer.
- `q` quits; the whole thing takes a few seconds.

## What the 10b / 10c crash looked like (the example)

```
mwx!console::dispatch_message
mwx!console::print
component_loader::post_load
```

Read as: a component logged from `post_load`, before the console component created its `printf` detour;
`detour::invoke` on an empty detour is a call through a null pointer. One line, one cause.

## Rules that came out of it

- **no `console::` call in a `post_load` or a component constructor** - the console exists from
  `post_unpack` on. `tools\era\check-console-phase.py` fails the gate on such a call (it is a step of
  `check-all-eras`).
- both ends are guarded anyway: `console::print` and `utils::hook::detour::invoke` check for a missing
  original and write to the debugger (`OutputDebugStringA`) instead of jumping to 0.

## Without a dump (the game hangs or closes silently)

1. `mwx-logs\fatal.log` and the tail of `mwx-logs\load_times.log` - the fatal box hook writes the box
   text there (title, text, flags, open zone).
2. `mwx-logs\ui_script_load.log` - the last Lua chunk that ran and any `error` line.
3. `mwx-logs\era-classes.log` - the profile read/write of the era.
4. `-mwx-test` makes a box end the process with **0xF471** instead of blocking it, so a runner fails
   fast with the reason already in the log.
