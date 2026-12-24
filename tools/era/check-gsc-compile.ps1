# Compile every .gsc we ship, the way the game does (v15 item 2).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\era\check-gsc-compile.ps1 [-Root <repo>] [-Keep]
#
# Why: tools\gsc-check only resolves cross-file calls, it never compiles - a file with a statement at
# file level (outside main(), e.g. `replacefunc` - MAIN's in-game fault on scripts\mp\mwx_era_gun.gsc)
# passes it and dies in the game. This runs the real compiler (gsc-tool, h1, pc/server) over every
# .gsc under data\mwx\scripts, data\mwx\maps and data\mwx\tests.
#
# Include roots, in the game's own order (later wins): the stock H1 scripts (F:\cod-gsc-source\H1-GSC),
# HMW's scripts (F:\cod-gsc-source\HMW-GSC), our own (data\mwx). They are assembled once in
# F:\hmw-workspace\tmp\gsc-compile-work, so a compile sees the same include chain the game has.
#
# Exit 1 on the first compile error; the failing file:line:message is printed and written to
# F:\hmw-workspace\reports\ERA\gsc-compile.tsv.
param(
    [string]$Root = 'F:\hmw-client-era-int',
    [string]$Tool = 'F:\x64-zt-ghosts\deps\gsc-tool\build\bin\x64\release\gsc-tool.exe',
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
$work = 'F:\hmw-workspace\tmp\gsc-compile-work'
$out = 'F:\hmw-workspace\reports\ERA\gsc-compile.tsv'

if (-not (Test-Path $Tool)) { throw "gsc-tool not found: $Tool (see work\agents\build-gsctool.ps1)" }

if (-not (Test-Path $work)) {
    Write-Host "[gsc] assembling include roots in $work" -ForegroundColor Cyan
    New-Item -ItemType Directory -Force $work | Out-Null
    foreach ($src in @('F:\cod-gsc-source\H1-GSC', 'F:\cod-gsc-source\HMW-GSC')) {
        if (Test-Path $src) {
            & robocopy $src $work /E /NFL /NDL /NJH /NJS /NP | Out-Null
        }
    }
}

# our own files are copied fresh on every run (they are what we compile). Two copies: one at the root
# (a game include says `scripts\mp\x`, which is GAME\mwx\scripts\mp\x) and one under mwx\ (a test says
# `mwx/tests/_test`, the game's mount name for GAME\mwx).
foreach ($sub in @('scripts', 'maps', 'tests')) {
    $from = Join-Path $Root "data\mwx\$sub"
    if (-not (Test-Path $from)) { continue }
    foreach ($prefix in @('', 'mwx\')) {
        $to = Join-Path $work ($prefix + $sub)
        New-Item -ItemType Directory -Force $to | Out-Null
        & robocopy $from $to /E /NFL /NDL /NJH /NJS /NP | Out-Null
    }
}

$files = @()
foreach ($sub in @('scripts', 'maps', 'tests')) {
    $dir = Join-Path $Root "data\mwx\$sub"
    if (Test-Path $dir) {
        $files += Get-ChildItem $dir -Recurse -Filter '*.gsc' | ForEach-Object { $_.FullName }
    }
}

$rows = @("# gsc compile check - $Root", '# file	state	message')
$failed = 0
$stdout = Join-Path $env:TEMP 'gsc-compile.out'
$stderr = Join-Path $env:TEMP 'gsc-compile.err'
Push-Location $work
try {
    foreach ($file in $files) {
        $relative = $file.Substring((Join-Path $Root 'data\mwx').Length).TrimStart('\') -replace '\\', '/'
        # Start-Process keeps gsc-tool's stderr out of PowerShell's error stream
        $process = Start-Process -FilePath $Tool -ArgumentList @('-m', 'comp', '-g', 'h1', '-s', 'pc', '-w', '.', $relative) `
            -NoNewWindow -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $text = @()
        if (Test-Path $stderr) { $text += Get-Content $stderr }
        if (Test-Path $stdout) { $text += Get-Content $stdout }
        if ($process.ExitCode -ne 0) {
            $failed++
            $message = ($text | Where-Object { $_ -match 'ERROR|error' } | Select-Object -First 1)
            if (-not $message) { $message = ($text | Select-Object -Last 1) }
            $message = "$message".Trim()
            Write-Host ("[FAIL] {0}" -f $relative) -ForegroundColor Red
            Write-Host ("       {0}" -f $message) -ForegroundColor Red
            $rows += ("{0}`tFAIL`t{1}" -f $relative, $message)
        }
        else {
            $rows += ("{0}`tPASS`t" -f $relative)
        }
    }
}
finally {
    Pop-Location
}

New-Item -ItemType Directory -Force (Split-Path $out -Parent) | Out-Null
$rows | Set-Content -Path $out -Encoding UTF8

if ($failed -gt 0) {
    Write-Host ("[gsc] {0} of {1} file(s) do not compile -> {2}" -f $failed, $files.Count, $out) -ForegroundColor Red
    exit 1
}

Write-Host ("[gsc] all {0} file(s) compile -> {1}" -f $files.Count, $out) -ForegroundColor Green
if (-not $Keep) { }
exit 0
