# One command: every offline era check, in the order the merge needs them (v14, integration 2).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\era\check-all-eras.ps1 [-Quick]
#
# Runs, and stops at the first failure:
#   1. tools\era\gen-era.py --check        the readers are generated from the joined table (no stub)
#   2. tools\era\check-mwr.py              era mwr table complete (and NOT empty)
#   3. tools\era\check-mwr-calls.py        every cross-boundary call exists in the stock file
#   4. tools\era\check-mwr-bots.py         era mwr bot loadouts resolve
#   5. tools\modes\check-modes.py          modes x eras, every visible mode has its roles
#   6. tools\era-mw2\check-era-lua.py      our era Lua: no HMW-only name, structure, map list
#   7. tools\era-mw2\check-cac.py          era mw2 CAC rows
#   8. tools\era-mw2\check-era-assets.py   every ref of mwr.json / mw2.json exists in the game folder
#   9. tools\gsc-check\check-all.ps1       GSC cross-file calls
#  10. the empty-era guard: a joined era with 0 guns fails, whatever the checks above said
#
# -Quick skips 4 and 9 (the two slow ones) while working; the merge gate runs everything.
param(
    [switch]$Quick
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$python = 'F:\hmw-workspace\tools\python\python.exe'
$failed = @()
$passed = 0

function Run-Step {
    param([string]$Name, [string[]]$Command, [switch]$Skip)
    if ($Skip) {
        Write-Host ("[skip] {0}" -f $Name) -ForegroundColor DarkGray
        return
    }
    Write-Host ("[run ] {0}" -f $Name) -ForegroundColor Cyan
    & $Command[0] @($Command[1..($Command.Length - 1)]) 2>&1 | ForEach-Object { Write-Host "       $_" }
    if ($LASTEXITCODE -ne 0) {
        Write-Host ("[FAIL] {0} (exit {1})" -f $Name, $LASTEXITCODE) -ForegroundColor Red
        $script:failed += $Name
    }
    else {
        Write-Host ("[ ok ] {0}" -f $Name) -ForegroundColor Green
        $script:passed++
    }
}

Push-Location $repo
try {
    Run-Step 'readers current (gen-era.py --check)' @($python, 'tools\era\gen-era.py', '--check')
    Run-Step 'era mwr table (check-mwr.py)' @($python, 'tools\era\check-mwr.py')
    Run-Step 'era mwr table, generalised (check-era.py --era mwr)' @($python, 'tools\era\check-era.py', '--era', 'mwr')
    Run-Step 'era mw2 table (check-era.py --era mw2)' @($python, 'tools\era\check-era.py', '--era', 'mw2')
    Run-Step 'era mwr calls (check-mwr-calls.py)' @($python, 'tools\era\check-mwr-calls.py')
    Run-Step 'era mwr bots (check-mwr-bots.py)' @($python, 'tools\era\check-mwr-bots.py') -Skip:$Quick
    Run-Step 'modes x eras (check-modes.py)' @($python, 'tools\modes\check-modes.py')
    Run-Step 'era Lua (check-era-lua.py)' @($python, 'tools\era-mw2\check-era-lua.py')
    Run-Step 'era mw2 CAC (check-cac.py)' @($python, 'tools\era-mw2\check-cac.py')
    Run-Step 'era assets (check-era-assets.py)' @($python, 'tools\era-mw2\check-era-assets.py')
    Run-Step 'class files (era-classes-test.py)' @($python, 'tools\era\era-classes-test.py')
    Run-Step 'class blob codec (era-classes-blob-test.py)' @($python, 'tools\era\era-classes-blob-test.py')
    if (Test-Path 'tools\era\test-era-loadout.py') {
        Run-Step 'era loadout (test-era-loadout.py)' @($python, 'tools\era\test-era-loadout.py')
    }
    Run-Step 'class data rewrite (check-class-fix.py)' @($python, 'tools\era\check-class-fix.py')
    Run-Step 'LUI script era filter (check-ui-script-enum.py)' @($python, 'tools\era\check-ui-script-enum.py')
    Run-Step 'era hooks vs stock Lua (check-era-hooks.py)' @($python, 'tools\era-mw2\check-era-hooks.py')
    Run-Step 'no _b in a global initializer (check-global-address.py)' @($python, 'tools\era\check-global-address.py')
    Run-Step 'faction refs -> asset names (check-faction-names.py)' @($python, 'tools\era\check-faction-names.py')
    Run-Step 'no new field on a module table (check-lua-module-writes.py)' @($python, 'tools\era\check-lua-module-writes.py')
    Run-Step 'era mw2 CAC order (check-mw2-order.py)' @($python, 'tools\era\check-mw2-order.py')
    Run-Step 'no console:: in post_load (check-console-phase.py)' @($python, 'tools\era\check-console-phase.py')
    Run-Step 'GSC compiles (check-compile.ps1, known list)' @('powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'tools\gsc-check\check-compile.ps1') -Skip:$Quick

    if (-not $Quick) {
        Write-Host '[run ] GSC cross-file calls + reference lint (gsc-check)' -ForegroundColor Cyan
        $gscOut = & powershell -NoProfile -ExecutionPolicy Bypass -File 'tools\gsc-check\check-all.ps1' 2>&1
        $gscOut | ForEach-Object { Write-Host "       $_" }
        # gsc-check exits 1 on its refs warnings too, so read its own lines: 0 problems and 0 errors
        $problems = ($gscOut | Select-String -Pattern 'problems' | Select-Object -First 1).ToString()
        $refs = ($gscOut | Select-String -Pattern 'refs: (\d+) error' | Select-Object -First 1).ToString()
        $badProblems = $problems -and $problems -notmatch ' 0 problems'
        $badRefs = $refs -and $refs -match 'refs: ([1-9]\d*) error'
        if ($badProblems -or $badRefs) {
            Write-Host '[FAIL] gsc-check' -ForegroundColor Red
            $script:failed += 'gsc-check'
        }
        else {
            $script:passed++
        }
    }

    # the empty-era guard: both eras must really offer something after the join
    $dump = Join-Path $env:TEMP 'era-check-joined.json'
    & $python 'tools\era\gen-era.py' '--dump' $dump | Out-Null
    $guard = & $python -c @"
import json, sys
d = json.load(open(r'$dump', encoding='utf-8'))
bad = []
for era in ('mwr', 'mw2'):
    e = d['eras'][era]
    guns = sum(len(v) for v in e['guns']['primary'].values()) + sum(len(v) for v in e['guns']['secondary'].values())
    perks = sum(len(v) for v in e['perks'].values())
    camos = len(e['camos'])
    if guns == 0 or perks == 0 or camos == 0:
        bad.append('%s: %d guns, %d perks, %d camos' % (era, guns, perks, camos))
    else:
        print('%s: %d guns, %d perks, %d camos, %d lua_skip' % (era, guns, perks, camos, len(e['lua_skip'])))
print('EMPTY ' + '; '.join(bad) if bad else 'both eras are filled')
sys.exit(1 if bad else 0)
"@
    $guard | ForEach-Object { Write-Host "       $_" }
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[FAIL] empty era' -ForegroundColor Red
        $script:failed += 'empty era'
    }
    else {
        $script:passed++
    }
}
finally {
    Pop-Location
}

Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host ("FAILED: {0} ({1} passed)" -f ($failed -join ', '), $passed) -ForegroundColor Red
    exit 1
}
Write-Host ("all era checks passed ({0} steps{1})" -f $passed, $(if ($Quick) { ', quick' } else { '' })) -ForegroundColor Green
