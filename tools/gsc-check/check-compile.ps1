# GSC compile gate: the real compiler over every .gsc we ship, sorted against the known list.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\gsc-check\check-compile.ps1 [-Root <repo>] [-Quiet]
#
# Two steps, both offline:
#   1. tools\era\check-gsc-compile.ps1  compiles every .gsc under data\mwx with gsc-tool (h1, pc/server),
#      with the same include chain the game has. Exit 1 on any failure; that is expected, step 2 sorts.
#   2. tools\gsc-check\gsc-compile-classify.py  gives every failure a class (tool limitation / reference
#      source / unloaded / REAL) and compares it with tools\gsc-check\gsc-compile-known.txt.
#
# The gate is green when every failure is a known one and none of them is a real fault. A new failure,
# a known entry whose class changed, or any real fault is red. ~7 minutes on this PC (394 files, one
# gsc-tool process each) - that is the price of compiling with the game's own compiler; -Quick in
# tools\era\check-all-eras.ps1 skips it while working.
#
# This is the single entry point: tools\gsc-check\check-all.ps1 and tools\era\check-all-eras.ps1 both
# call it, so the two gates can never disagree.
param(
    [string]$Root = '',
    [switch]$Quiet
)
$ErrorActionPreference = 'Stop'
if ($Root -eq '') {
    $Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
$Root = (Resolve-Path $Root).Path
$leaf = Split-Path $Root -Leaf

$workspace = ''
$parent = Split-Path $Root -Parent
foreach ($candidate in @((Split-Path $parent -Parent), $parent, 'F:\')) {
    if (-not $candidate) { continue }
    $found = Join-Path $candidate 'hmw-workspace'
    if (Test-Path $found) { $workspace = $found; break }
}
if ($workspace -eq '') { throw "no hmw-workspace next to $Root (looked at $parent and F:\)" }
$work = Join-Path $workspace "tmp\gsc-compile-work\$leaf"
$tsv = Join-Path $workspace "reports\ERA\gsc-compile-$leaf.tsv"

$python = $env:PYTHON
if (-not $python) {
    $candidate = Join-Path $workspace 'tools\python\python.exe'
    if (Test-Path $candidate) { $python = $candidate }
}
if (-not $python) { throw 'no python (F:\hmw-workspace\tools\python\python.exe)' }

$started = Get-Date
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\era\check-gsc-compile.ps1') `
    -Root $Root -Work $work -Out $tsv -Quiet | Out-Null
$compileExit = $LASTEXITCODE
if (-not (Test-Path $tsv)) {
    Write-Host '[gsc] the compile produced no tsv - gsc-tool is missing?' -ForegroundColor Red
    exit 1
}

& $python (Join-Path $PSScriptRoot 'gsc-compile-classify.py') --root $Root --tsv $tsv --work $work `
    --known (Join-Path $PSScriptRoot 'gsc-compile-known.txt')
$classifyExit = $LASTEXITCODE

$elapsed = [int]((Get-Date) - $started).TotalSeconds
if (-not $Quiet) {
    Write-Host ("[gsc] compile gate {0} ({1}s, compiler exit {2})" -f `
        ($(if ($classifyExit -eq 0) { 'green' } else { 'RED' })), $elapsed, $compileExit) `
        -ForegroundColor $(if ($classifyExit -eq 0) { 'Green' } else { 'Red' })
}
exit $classifyExit
