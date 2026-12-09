# Offline analysis of a Modern Warfare 3 (IW5) map zone with x64-zt - no game process needed.
# Reads and verifies the zone, writes the asset list, dumps the rawfiles (map GSC, vision, entities)
# and prints the numbers the port report needs. See docs/guides/mw3-maps.md section 2 and 7.
#
# x64-zt must be built with the iw5 module: tools\build.bat h1+iw5 in F:\x64-zt
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$Game = 'F:\games\Call of Duty Modern Warfare 3',
    [string]$ZoneTool = 'F:\x64-zt\build\bin\x64\Release\zonetool.exe',
    [string]$Out = 'F:\hmw-workspace\work\mw3-port'
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $ZoneTool)) { throw "zonetool not found: $ZoneTool (build F:\x64-zt with --games=h1,iw5)" }
New-Item -ItemType Directory -Force $Out | Out-Null
Push-Location $Out
try {
    "== inspect =="
    & $ZoneTool -game iw5 -path $Game inspect $Map 2>&1 | Select-Object -First 14

    "== verifyzone =="
    $verify = & $ZoneTool -game iw5 -path $Game verifyzone $Map 2>&1
    $verify | Select-Object -Last 3
    if ($verify -notmatch 'passed') { throw "verifyzone failed for $Map" }

    "== listzone =="
    & $ZoneTool -game iw5 -path $Game listzone $Map 2>&1 | Select-Object -Last 2

    "== dumpzone =="
    & $ZoneTool -game iw5 -path $Game dumpzone $Map 2>&1 | Select-Object -Last 3

    $csv = Join-Path $Out "dump\$Map\$Map.csv"
    if (-not (Test-Path $csv)) { throw "no CSV at $csv" }
    $rows = Get-Content $csv
    $inZone = $rows | Where-Object { $_ -notmatch '^[^,]+,,' }
    $ref = $rows | Where-Object { $_ -match '^[^,]+,,' }

    "== assets =="
    "rows=$($rows.Count) in-zone=$($inZone.Count) referenced=$($ref.Count)"
    $inZone | ForEach-Object { ($_ -split ',')[0] } | Group-Object | Sort-Object Count -Descending |
        ForEach-Object { "{0,-16} {1}" -f $_.Name, $_.Count }

    "== game modes (configstring tables in the zone) =="
    $modes = $rows | Select-String -Pattern 'stringtable,mp/configstrings/' -AllMatches
    if ($modes) {
        $modes | ForEach-Object { ($_.Line -split '/')[-1] -replace '^cs_pc_.*?_' , '' -replace '\.csv$', '' } |
            Sort-Object -Unique | ForEach-Object { $_ }
    }

    "== files =="
    Get-ChildItem (Join-Path $Out "dump\$Map") -Recurse -File |
        Where-Object { $_.Name -notlike '*.csv' } |
        ForEach-Object { "{0,9} {1}" -f $_.Length, $_.FullName.Substring($Out.Length + 1) }
}
finally {
    Pop-Location
}
