# MWX GSC cross-file check (Windows).
#
#   powershell -File tools\gsc-check\check-all.ps1 [-Root <repo>] [-Verbose]
#
# Checks every .gsc under data\ :
#   - cross-file calls  <path>::<function>(  must resolve to a script that exists in one of the
#     include roots and that defines <function>
#   - the HMW dump names maps\mp\gametypes\_gamescore as _gamescores.gsc: both are accepted
# Exits 1 when something is missing. This is the check that runs in the regression check; it does
# not compile the scripts (that needs gsct, see build.sh).
#
# NIGHT3-MODES (23 Dec 2026): two call rules the path check above cannot see are checked by
# tools\gsc-check\check-calls.py, which this script runs:
#   - a bare call to a function that only another script defines (the caller cannot type it:
#     `mwxgridironbotthrow` in scripts/mp, which stopped the whole bot script from loading);
#   - a method name the client's compiler cannot resolve (the `player sethealth(...)` class).
# DAY-MODES (23 Dec): the method rule no longer guesses from the reference GSC sources - it uses
# the tables the client really compiles with (deps\gsc-tool h1_func/h1_meth + every
# function::add/method::add in src\, listed in client-builtins.txt and verified here), and a
# builtin method called as a function is the third rule. --self-test proves all three still fire.
# A real compile still needs gsct (build.sh, GCC or clang): MSVC rejects gsc-tool's parser.hpp
# `emplace(const T&)` (it copies a unique_ptr), so there is no Windows build of it yet.

param(
  [string]$Root = "",
  [switch]$Quiet,
  [switch]$SkipRefs,
  # the real GSC compile (tools\gsc-check\check-compile.ps1, ~7 minutes): on by default, this is the
  # gate that catches a file the game's compiler rejects. -SkipCompile for a quick run while working.
  [switch]$SkipCompile,
  # extra .gsc tree to check (e.g. the pipeline's scripts dir of the WaW ports, outside the repo)
  [string]$ExtraRoot = ""
)

if ($Root -eq "") {
  $Root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
}

$roots = @(
  (Join-Path $Root "data\mwx"),
  (Join-Path $Root "data\cdata\scripts"),
  (Join-Path $Root "data\mods"),
  (Join-Path $Root "..\COD-GSC-Source\H1-GSC"),
  (Join-Path $Root "..\COD-GSC-Source\HMW-GSC")
) | ForEach-Object { (Resolve-Path $_ -ErrorAction SilentlyContinue).Path } | Where-Object { $_ }
if ($ExtraRoot -ne "") {
  $extra = (Resolve-Path $ExtraRoot -ErrorAction SilentlyContinue).Path
  if ($extra) { $roots = @($roots) + $extra }
}

if ($roots.Count -eq 0) {
  "no include roots found"
  exit 1
}

function Normalize([string]$path) {
  return ($path -replace '\\', '/')
}

# script path (maps/mp/gametypes/_utility) -> file
function Find-Script([string]$name) {
  $name = Normalize $name
  $candidates = @($name)
  # HMW's dump calls _gamescore _gamescores.gsc
  if ($name -match '(^|/)_gamescore$') { $candidates += ($name + 's') }
  if ($name -match '(^|/)_gamescores$') { $candidates += ($name -replace 's$', '') }

  foreach ($candidate in $candidates) {
    foreach ($root in $roots) {
      $file = Join-Path $root ($candidate + ".gsc")
      if (Test-Path -LiteralPath $file) { return (Resolve-Path -LiteralPath $file).Path }
      # a scripts dir that mirrors maps\ (pipeline\<map>\scripts\mp\... = maps\mp\...)
      if ($candidate -match '^maps/') {
        $stripped = Join-Path $root (($candidate -replace '^maps/', '') + ".gsc")
        if (Test-Path -LiteralPath $stripped) { return (Resolve-Path -LiteralPath $stripped).Path }
      }
    }
  }
  return $null
}

# A script that only the SINGLE PLAYER tree has (maps\<x>, not maps\mp\<x>) is not available to a
# multiplayer zone: H1 MP zones ship maps\mp\* and the common scripts, not maps\* (WAW-PILOT-1-22:
# maps\_utility::create_vision_set_fog linked fine here and broke every map in game).
function Is-Single-Player-Only([string]$file) {
  $normalized = Normalize $file
  if ($normalized -match '/maps/mp/') { return $false }
  if ($normalized -match '/H1-GSC/maps/' -or $normalized -match '/HMW-GSC/maps/') { return $true }
  return $false
}

function Has-Function([string]$file, [string]$function) {
  $text = Get-Content -Raw -LiteralPath $file
  # definitions look like "name(args)" or "function name(args)" at the start of a line
  $pattern = '(?m)^\s*(?:function\s+)?' + [regex]::Escape($function) + '\s*\('
  return [regex]::IsMatch($text, $pattern)
}

# GSC functions the client registers in C++ (gsc::function::add("name", ...)): a call to one of
# them is not a missing script function.
$builtins = @{}
$clientSrc = Join-Path $Root "src"
if (Test-Path $clientSrc) {
  foreach ($source in (Get-ChildItem -Path $clientSrc -Recurse -Include *.cpp,*.hpp -File)) {
    foreach ($match in [regex]::Matches((Get-Content -Raw -LiteralPath $source.FullName), 'gsc::function::add\("([A-Za-z0-9_]+)"')) {
      $builtins[$match.Groups[1].Value] = $true
    }
  }
}

$files = Get-ChildItem -Path (Join-Path $Root "data") -Recurse -Filter *.gsc -File
if ($ExtraRoot -ne "" -and (Test-Path -LiteralPath $ExtraRoot)) {
  $files += Get-ChildItem -Path $ExtraRoot -Recurse -Filter *.gsc -File
}
$errors = 0
$checks = 0

# scripts a usermap's own .ff provides (the check only sees data\, not the map zones). One
# `script\path  # reason` per line.
$knownMissing = @{}
$knownFile = Join-Path $PSScriptRoot "known-missing-scripts.txt"
if (Test-Path $knownFile) {
  foreach ($line in Get-Content $knownFile) {
    $name = ($line -split '#')[0].Trim()
    if ($name) { $knownMissing[(Normalize $name)] = $true }
  }
}

foreach ($file in $files) {
  $text = Get-Content -Raw -LiteralPath $file.FullName

  # strip line comments and strings so examples in comments do not count
  $clean = [regex]::Replace($text, '(?m)//.*$', '')
  $clean = [regex]::Replace($clean, '"(?:\\.|[^"\\])*"', '""')

  $matches = [regex]::Matches($clean, '([A-Za-z0-9_][A-Za-z0-9_\\/]*)::([A-Za-z0-9_]+)\s*\(')
  foreach ($match in $matches) {
    $scriptName = $match.Groups[1].Value
    $function = $match.Groups[2].Value
    $checks++

    $target = Find-Script $scriptName
    if ($null -eq $target) {
      if ($knownMissing.ContainsKey((Normalize $scriptName))) { continue }
      $errors++
      "{0}: missing script '{1}' (called {2}::{3})" -f $file.FullName.Replace($Root, '.'), $scriptName, $scriptName, $function
      continue
    }

    if (Is-Single-Player-Only $target) {
      $errors++
      "{0}: calls {1}::{2} - single player script only ({3}), no multiplayer zone ships it" -f $file.FullName.Replace($Root, '.'), $scriptName, $function, $target
      continue
    }

    if (-not (Has-Function $target $function)) {
      $errors++
      "{0}: missing function '{1}' in {2}" -f $file.FullName.Replace($Root, '.'), $function, $target.Replace($Root, '.')
    }
  }
}

# Local calls (WAW-PILOT-1-12): the cross-file check above cannot see a call to a function that
# should be in the same file. Our generated map scripts inline mwx_* helpers, and a missing helper
# (mwx_hp_spawnpoint/mwx_koth_zone_bad were left out once) only shows up when the game compiles the
# script. Every mwx_* call must be defined in the same file or in an included script.
foreach ($file in $files) {
  $text = Get-Content -Raw -LiteralPath $file.FullName
  $clean = [regex]::Replace($text, '(?m)//.*$', '')
  $clean = [regex]::Replace($clean, '"(?:\\.|[^"\\])*"', '""')
  $defined = @{}
  foreach ($definition in [regex]::Matches($clean, '(?m)^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\(')) {
    $defined[$definition.Groups[1].Value] = $true
  }
  $includes = @()
  foreach ($include in [regex]::Matches($text, '(?m)^\s*#include\s+([A-Za-z0-9_\\/]+)')) {
    $includes += $include.Groups[1].Value
  }
  $calls = [regex]::Matches($clean, '(?<![A-Za-z0-9_:.\\])(mwx_[A-Za-z0-9_]+)\s*\(')
  foreach ($call in $calls) {
    $name = $call.Groups[1].Value
    if ($defined.ContainsKey($name) -or $builtins.ContainsKey($name)) { continue }
    $found = $false
    foreach ($include in $includes) {
      $target = Find-Script $include
      if ($target -and (Has-Function $target $name)) { $found = $true; break }
    }
    if ($found) { continue }
    $errors++
    "{0}: calls {1}() but does not define it (and no #include provides it)" -f $file.FullName.Replace($Root, '.'), $name
  }
}

if (-not $Quiet) {
  "checked {0} files, {1} cross-file calls, {2} problems" -f $files.Count, $checks, $errors
}

# NIGHT3-MODES: the three call rules the path check above cannot see - a bare call to a function
# that only another script defines (the compiler then cannot type the call and the whole script
# fails to load: `mwxgridironbotthrow` in scripts/mp, 23 Dec), a method name the client's compiler
# has no table entry for, and a builtin method called as a function.
# tools\gsc-check\check-calls.py documents all three and its own self-test.
$calls = Join-Path $PSScriptRoot "check-calls.py"
$python = $env:PYTHON
if (-not $python) {
  # a checkout directly under a drive root has no grandparent path, so try the known places
  $workspace = Split-Path -Parent $Root
  foreach ($candidate in @(
      (Join-Path $workspace 'hmw-workspace\tools\python\python.exe'),
      'F:\hmw-workspace\tools\python\python.exe')) {
    if (Test-Path -LiteralPath $candidate) { $python = $candidate; break }
  }
}
if ($calls -and $python -and (Test-Path $calls) -and (Test-Path $python)) {
  $callOut = & $python $calls --root $Root --verify-list 2>&1
  $callExit = $LASTEXITCODE
  if ($callExit -ne 0) {
    $errors++
    $callOut | Where-Object { $_ -match 'cannot resolve|stale' } | ForEach-Object { $_ }
    "unresolved GSC calls (see tools\gsc-check\check-calls.py)"
  } elseif (-not $Quiet) {
    "calls: $callOut"
  }
  # the gate itself: the three rules must still catch their bug (a silently broken check is worse
  # than none)
  $selfOut = & $python $calls --root $Root --self-test 2>&1
  if ($LASTEXITCODE -ne 0) {
    $errors++
    $selfOut | ForEach-Object { $_ }
    "the calls gate's self-test failed"
  } elseif (-not $Quiet) {
    "calls: $selfOut"
  }
} elseif (-not $Quiet) {
  "calls: skipped (no check-calls.py or python)"
}

# GSC compile gate (MODESAME, 25 Dec 2026): gsc-check above only resolves cross-file calls, it never
# compiles - survival_dogs.gsc stopped every match while it was green. check-compile.ps1 runs the real
# compiler (gsc-tool, h1) over every .gsc we ship and sorts its failures with a known list
# (gsc-compile-known.txt): a new failure, a known entry whose class changed, or any real fault is red.
# The classes and the reasons are documented in gsc-compile-classify.py.
if (-not $SkipCompile) {
  $compile = Join-Path $PSScriptRoot "check-compile.ps1"
  if (Test-Path $compile) {
    $compileOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $compile -Root $Root 2>&1
    $compileExit = $LASTEXITCODE
    if ($compileExit -ne 0) {
      $errors++
      $compileOut | Where-Object { $_ -match 'REAL|not on the known|known as|compile gate|compile:' } |
        ForEach-Object { $_ }
      "the GSC compile gate is red (tools\gsc-check\check-compile.ps1)"
    }
    elseif (-not $Quiet) {
      $compileOut | Where-Object { $_ -match 'compile:' } | ForEach-Object { $_ }
    }
  }
  elseif (-not $Quiet) {
    "compile: skipped (no tools\gsc-check\check-compile.ps1)"
  }
}

# W0 reference lint (CLEANUP-PLAN.md): names our content references that no loaded zone
# defines, localized keys nobody registers, and the transient model consistency. A new error
# fails this check; known errors are listed in tools\zone-check\refs-baseline.txt.
if (-not $SkipRefs) {
  $refs = Join-Path $PSScriptRoot "..\zone-check\refs.ps1"
  if (Test-Path $refs) {
    & $refs -Quiet
    if ($LASTEXITCODE -ne 0) {
      $errors++
      "reference lint failed (see reports\lint.md)"
    }
  }
}

if ($errors -gt 0) { exit 1 }
exit 0

