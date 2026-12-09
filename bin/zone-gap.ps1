#Requires -Version 5.1
<#
    zone-gap - "is everything of HMW's zones actually loaded in a match?" (PT-FIX item 0)

    Compares every asset name of the 9 HMW content zones mwx stopped loading (tools\zone\zone-gap-hmw.txt)
    against the zones a match loads: the startup/stock list (tools\zone\zone-gap-loaded.txt, from
    mwx-logs\load_times.log), our own zones (GAME\zone_source\<zone>.csv - the exact build list) and
    the 141 transient gun-model zones (GAME\zone_source\mp_*_tr.csv). Missing listings are created with
    `x64zt listzone` (read-only, writes GAME\asset_listing\h1\<zone>.zone).

        powershell -File bin\zone-gap.ps1                # check, exit 1 when anything is missing
        powershell -File bin\zone-gap.ps1 -List          # only create the missing listings
        powershell -File bin\zone-gap.ps1 -Out F:\hmw-workspace\reports\zone-gap.tsv
#>
[CmdletBinding()]
param(
    [string]$ClientDir = 'F:\hmw-client-pt',
    [string]$GameDir = '',
    [string]$Out = '',
    [switch]$List
)

$ErrorActionPreference = 'Stop'

function Get-Json([string]$path) { if (Test-Path $path) { return (Get-Content $path -Raw | ConvertFrom-Json) } return $null }

$paths = Get-Json 'F:\hmw-workspace\paths.json'
if (-not $GameDir) {
    if ($env:HMW_GAME_DIR) { $GameDir = $env:HMW_GAME_DIR }
    elseif ($paths -and $paths.games.mwr_hmw) { $GameDir = $paths.games.mwr_hmw }
    else { throw 'game folder not found: pass -GameDir or set paths.json games.mwr_hmw' }
}
if (-not $Out) { $Out = Join-Path $ClientDir 'zone-gap.tsv' }

$py = 'F:\hmw-workspace\tools\python\python.exe'
if (-not (Test-Path $py)) { throw "python not found: $py" }
$tool = Join-Path $GameDir 'x64zt.exe'
if (-not (Test-Path $tool)) { throw "x64zt not found: $tool" }
$listingDir = Join-Path $GameDir 'asset_listing\h1'
$srcDir = Join-Path $GameDir 'zone_source'

$hmw = @(Get-Content (Join-Path $ClientDir 'tools\zone\zone-gap-hmw.txt') | Where-Object { $_ -and -not $_.StartsWith('#') })
$loaded = @(Get-Content (Join-Path $ClientDir 'tools\zone\zone-gap-loaded.txt') | Where-Object { $_ -and -not $_.StartsWith('#') })
# the transient gun-model zones (built from zone_source\mp_*_tr.csv, not a listing)
$transients = @(Get-ChildItem $srcDir -Filter '*_tr.csv' -File | ForEach-Object { $_.BaseName })
Write-Host ("[gap] {0} HMW zones, {1} loaded zones, {2} transient zones" -f $hmw.Count, $loaded.Count, $transients.Count)

# create the listings the check needs (x64zt looks only in GAME\zone; our zones come from their CSV)
$need = @($hmw + $loaded) | Where-Object {
    -not (Test-Path (Join-Path $listingDir ($_ + '.zone'))) -and
    -not (Test-Path (Join-Path $listingDir ('english\' + $_ + '.zone'))) -and
    -not (Test-Path (Join-Path $srcDir ($_ + '.csv')))
}
if ($need.Count -gt 0) {
    Write-Host ("[gap] listing {0} zone(s): {1}" -f $need.Count, ($need -join ' '))
    Push-Location $GameDir
    try {
        foreach ($z in $need) {
            # one zone per invocation: `listzone --all` would also list the unloaded HMW zones
            $in = "listzone $z`nquit`n"
            $in | & $tool 2>&1 | Out-Null
            if (-not (Test-Path (Join-Path $listingDir ($z + '.zone')))) {
                Write-Host ("[gap] WARNING: no listing for {0} (zone file missing in GAME\zone?)" -f $z) -ForegroundColor Yellow
            }
        }
    } finally { Pop-Location }
}
if ($List) { return }

$loadedFile = Join-Path $env:TEMP 'zone-gap-loaded.txt'
($loaded + $transients) | Set-Content -Path $loadedFile -Encoding ASCII

# PT-FIX item 3: UI tables must not name an asset that no loaded zone has (the kill/killstreak/rank
# splash popups read `mp/splashtable.csv` = stringtable in hmw_pre_gfx and drew the broken default art
# for rows whose image was missing). Refresh the dump with:
#   x64zt:  dumpasset stringtable mp/splashtable.csv hmw_pre_gfx      (hmw_pre_gfx.ff in GAME\zone)
$tableArgs = @()
$splashTable = Join-Path $GameDir 'dump\assets\mp\splashtable.csv'
if (Test-Path $splashTable) {
    $tableArgs = @('--table', "$splashTable|art=3,sound=9")
} else {
    Write-Host "[gap] splash table not dumped ($splashTable) - table check skipped" -ForegroundColor Yellow
}

# PT-FIX-3: the dropped (unreferenced) materials are allowed; the gate checks "referenced by HMW
# content" - see tools\parity\material-closure.py
$allowFile = Join-Path $env:TEMP 'zone-gap-allow.txt'
$allowParts = @()
foreach ($a in @('tools\zone\zone-gap-allow.txt', 'tools\zone\zone-gap-allow-unreferenced.txt')) {
    $ap = Join-Path $ClientDir $a
    if (Test-Path $ap) { $allowParts += (Get-Content $ap) }
}
$allowParts | Set-Content -Path $allowFile -Encoding UTF8

& $py (Join-Path $ClientDir 'tools\zone\zone-gap-full.py') --game $GameDir --loaded $loadedFile `
    --hmw (Join-Path $ClientDir 'tools\zone\zone-gap-hmw.txt') --out $Out `
    --allow $allowFile @tableArgs
$gapExit = $LASTEXITCODE

# PT-FIX-3 follow-up: a dropped material must not still be *named* by a script or a table. The
# closure sees asset-graph edges only; `precacheshader("...")` / `RegisterMaterial("...")` and table
# cells are strings, so those references are invisible to it (reaper/turret HUD, pointflash,
# gfx_smk_white_atlas were dropped this way and missed at runtime).
$dropRefs = Join-Path $ClientDir 'tools\zone\drop-refs.py'
if (Test-Path $dropRefs) {
    $dropOut = Join-Path $ClientDir 'zone-gap-drop-refs.tsv'
    & $py $dropRefs --game $GameDir --out $dropOut
    if ($LASTEXITCODE -ne 0) {
        Write-Host ("[gap] drop-list names still named by a script/table: {0}" -f $dropOut) -ForegroundColor Red
        $gapExit = 1
    }
} else {
    Write-Host "[gap] drop-refs.py missing - script/table name check skipped" -ForegroundColor Yellow
}
exit $gapExit


