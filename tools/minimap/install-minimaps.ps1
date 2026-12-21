# install-minimaps.ps1 - SIDE-MINIMAP-INSTALL: put the restyled AW compass image into a map zone.
#
# One map at a time, all work in a scratch folder under F:\hmw-workspace\work\minimap-install:
#   1. copy the deployed <map>.ff/.pak into <scratch>\zone (copies, NOT hardlinks: buildzone
#      writes zone\<map>.ff and would write through a hardlink into the game folder)
#      + hardlinks to GAME\zone\imagefile*.pak (the dump reads the stock streamed images from them)
#   2. dumpzone <map> -dump_streamed_image  -> the source of the zone we shipped
#   3. robocopy dump\<map> -> zonetool\<map>, CSV = GAME\zone_source\<map>.csv (NOT generatecsv:
#      port-map.ps1 added the rumble + closure rows to it)
#   4. the restyled compass_map_<map>.h1Image replaces the dumped one (same file name, same size)
#   5. buildzone <map>, verifyzone, listzone: the asset list must still hold every name of the
#      deployed zone and every CSV row (a dropped row is a hard stop, port-map.ps1 Assert-ZoneOutput)
#   6. deploy: back up the deployed .ff (+ .pak when it changed) under <WorkDir>\backup\<map>,
#      copy the built pair to GAME\hmw-usermaps\<map>, then the in-game compass check
#
# The images come from tools\minimap\h1image.py (work\minimap-style\aw-h1image).
# Usage:
#   install-minimaps.ps1 -Map mp_sector17 -NoDeploy      # build + check only, no game file touched
#   install-minimaps.ps1 -Map mp_dam,mp_lab2             # build + deploy
#   install-minimaps.ps1 -Map mp_dam -SkipDump           # reuse <scratch>\dump\mp_dam
param(
    [Parameter(Mandatory = $true)][string[]]$Map,
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$Images = 'F:\hmw-workspace\work\minimap-style\aw-h1image',
    [string]$WorkDir = 'F:\hmw-workspace\work\minimap-install',
    [switch]$SkipDump,
    [switch]$NoDeploy
)

$ErrorActionPreference = 'Stop'
$zt = Join-Path $GameDir 'x64zt.exe'
if (-not (Test-Path $zt)) { throw "no $zt" }
if (-not (Test-Path $Images)) { throw "no $Images (run tools\minimap\h1image.py batch first)" }

# AW renamed a few maps: mp_fracture's zone carries compass_map_mp_cargoship2
# (docs/subsystems/ports/aw-maps.md)
$Alias = @{ 'mp_fracture' = 'mp_cargoship2' }

function Say([string]$message) {
    Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $message)
}

function Link-File([string]$path, [string]$target) {
    if (Test-Path $path) { return }
    try { New-Item -ItemType HardLink -Path $path -Target $target | Out-Null }
    catch { Copy-Item $target $path }
}

function Invoke-ZoneTool([string]$scratch, [string]$arguments, [string]$label) {
    $log = Join-Path $scratch ("zt-{0}.log" -f $label)
    $p = Start-Process -FilePath $zt -ArgumentList $arguments -WorkingDirectory $scratch `
        -RedirectStandardOutput $log -RedirectStandardError ($log + '.err') -NoNewWindow -PassThru -Wait
    $lines = @(Get-Content $log -ErrorAction SilentlyContinue)
    if ($p.ExitCode -ne 0) {
        throw "$label failed (exit $($p.ExitCode)): $((($lines | Select-Object -Last 6) -join ' | '))"
    }
    return ($lines -join "`n")
}

function Get-Listing([string]$scratch, [string]$map, [string]$copyTo) {
    $listing = Join-Path $scratch "asset_listing\h1\$map.zone"
    if (Test-Path $listing) { Remove-Item $listing -Force }
    Invoke-ZoneTool $scratch "-game h1 -path . listzone $map" ("list-" + (Split-Path $copyTo -Leaf)) | Out-Null
    if (-not (Test-Path $listing)) { throw "listzone $map wrote no $listing" }
    Copy-Item $listing $copyTo -Force
    return @(Get-Content $copyTo | Where-Object { $_ } | ForEach-Object { $_.Trim() })
}

$failures = @()
foreach ($m in $Map) {
    Say "=== $m"
    $usermap = Join-Path $GameDir "hmw-usermaps\$m"
    $ff = Join-Path $usermap "$m.ff"
    $pak = Join-Path $usermap "$m.pak"
    foreach ($f in @($ff, $pak)) { if (-not (Test-Path $f)) { throw "missing $f" } }

    $scratch = Join-Path $WorkDir $m
    $zoneDir = Join-Path $scratch 'zone'
    New-Item -ItemType Directory -Force $zoneDir | Out-Null
    # a leftover hardlink (or a build from a -NoDeploy run) must go: buildzone writes zone\<map>.ff
    Remove-Item (Join-Path $zoneDir "$m.ff"), (Join-Path $zoneDir "$m.pak") -Force -ErrorAction SilentlyContinue
    Copy-Item $ff (Join-Path $zoneDir "$m.ff") -Force
    Copy-Item $pak (Join-Path $zoneDir "$m.pak") -Force
    foreach ($p in Get-ChildItem (Join-Path $GameDir 'zone') -Filter 'imagefile*.pak') {
        Link-File (Join-Path $zoneDir $p.Name) $p.FullName
    }
    Say ("scratch: {0} ({1} MB zone copy)" -f $scratch, [Math]::Round(((Get-Item (Join-Path $zoneDir "$m.ff")).Length + (Get-Item (Join-Path $zoneDir "$m.pak")).Length) / 1MB))

    # 1. dump the deployed zone (v2 reads the fastfile directly, no game start)
    $dump = Join-Path $scratch "dump\$m"
    if ($SkipDump -and (Test-Path (Join-Path $dump "$m.csv"))) {
        Say "dump reused: $dump"
    }
    else {
        Say "dumpzone $m -dump_streamed_image"
        $out = Invoke-ZoneTool $scratch "-game h1 -path . dumpzone $m -dump_streamed_image" "dump-$m"
        $errors = @($out -split "`n" | Where-Object { $_ -match '\[ ERROR \]' })
        if ($errors.Count) {
            Say "dump errors ($($errors.Count)) - a streamed image that the dump cannot read is a stop:"
            $errors | Select-Object -First 8 | ForEach-Object { Say ("  " + $_.Substring(0, [Math]::Min(200, $_.Length))) }
            throw "dumpzone $m reported $($errors.Count) error(s)"
        }
        if (-not (Test-Path (Join-Path $dump "$m.csv"))) { throw "dumpzone wrote no dump\$m\$m.csv" }
    }

    # 2. build source + the CSV that shipped the deployed zone
    $source = Join-Path $scratch "zonetool\$m"
    New-Item -ItemType Directory -Force $source | Out-Null
    robocopy $dump $source /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy dump -> zonetool failed ($LASTEXITCODE)" }
    $csv = Join-Path $GameDir "zone_source\$m.csv"
    if (-not (Test-Path $csv)) { throw "no $csv - the build needs the CSV that shipped the deployed zone" }
    New-Item -ItemType Directory -Force (Join-Path $scratch 'zone_source') | Out-Null
    Copy-Item $csv (Join-Path $scratch "zone_source\$m.csv") -Force

    # 3. the restyled image
    $suffix = $m
    if ($Alias.ContainsKey($m)) { $suffix = $Alias[$m] }
    $imageName = "compass_map_$suffix"
    $newImage = Join-Path $Images "$imageName.h1Image"
    $oldImage = Join-Path $source "images\$imageName.h1Image"
    if (-not (Test-Path $newImage)) { throw "no $newImage" }
    if (-not (Test-Path $oldImage)) { throw "the dump has no images\$imageName.h1Image" }
    if ((Get-Item $oldImage).Length -ne (Get-Item $newImage).Length) {
        throw "$imageName.h1Image is $((Get-Item $newImage).Length) bytes, the dumped asset $((Get-Item $oldImage).Length) - different asset name?"
    }
    Copy-Item $newImage $oldImage -Force
    Say "image: $imageName.h1Image ($((Get-Item $newImage).Length) bytes, same size as the dumped one)"

    # 4. the asset list of the deployed zone, before the build overwrites the scratch copy
    $deployedList = Get-Listing $scratch $m (Join-Path $scratch "$m.deployed.zone")
    Say "deployed zone lists $($deployedList.Count) assets"

    # 5. build + verify
    Say "buildzone $m"
    Invoke-ZoneTool $scratch "-game h1 -path . buildzone $m" "build-$m" | Out-Null
    $newFf = Join-Path $zoneDir "$m.ff"
    $newPak = Join-Path $zoneDir "$m.pak"
    foreach ($f in @($newFf, $newPak)) {
        if (-not (Test-Path $f)) { throw "the build wrote no $f" }
        if ((Get-Item $f).Length -le 0) { throw "$f is empty" }
    }
    Say ("built: {0} MB ff + {1} MB pak" -f [Math]::Round((Get-Item $newFf).Length / 1MB), [Math]::Round((Get-Item $newPak).Length / 1MB))
    $verify = Invoke-ZoneTool $scratch "-game h1 -path . verifyzone $m" "verify-$m"
    if ($verify -notmatch 'passed') { throw "verifyzone $m failed: $((($verify -split "`n" | Select-Object -Last 6) -join ' | '))" }
    Say "verifyzone passed"

    # 6. the built zone must list every name of the deployed zone and every CSV row
    $newList = Get-Listing $scratch $m (Join-Path $scratch "$m.built.zone")
    $old = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $deployedList) { [void]$old.Add($n) }
    $newSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $newList) { [void]$newSet.Add($n) }
    $vanished = @($deployedList | Where-Object { -not $newSet.Contains($_) })
    $added = @($newList | Where-Object { -not $old.Contains($_) })
    if ($vanished.Count) { throw "$($vanished.Count) asset(s) of the deployed zone are not in the built zone: $(($vanished | Select-Object -First 8) -join ', ')" }
    Say "asset list: $($newList.Count) names, $($added.Count) added, none vanished"
    if ($added.Count) { Say ("  added: " + (($added | Select-Object -First 8) -join ', ')) }

    $listed = $newSet
    $dropped = New-Object System.Collections.Generic.List[string]
    foreach ($line in [IO.File]::ReadLines((Join-Path $scratch "zone_source\$m.csv"))) {
        $row = $line.Trim()
        if ($row -notmatch '^(xmodel|fx|material|image|sound|rawfile),') { continue }
        if ($listed.Contains($row)) { continue }
        $parts = $row -split ',', 2
        if ($listed.Contains("$($parts[0]),,$($parts[1])")) { continue }
        $dropped.Add($row)
    }
    if ($dropped.Count) { throw "the build dropped $($dropped.Count) CSV row(s): $(($dropped | Select-Object -First 8) -join ', ')" }
    Say "csv: every row of $m.csv is in the zone"

    if ($NoDeploy) {
        Say "NoDeploy: built pair left in $zoneDir"
        continue
    }

    # 7. deploy, with a backup of what is replaced
    $backup = Join-Path $WorkDir "backup\$m"
    New-Item -ItemType Directory -Force $backup | Out-Null
    Copy-Item $ff (Join-Path $backup "$m.ff") -Force
    $oldPakHash = (Get-FileHash $pak -Algorithm SHA256).Hash
    $newPakHash = (Get-FileHash $newPak -Algorithm SHA256).Hash
    if ($oldPakHash -ne $newPakHash) { Copy-Item $pak (Join-Path $backup "$m.pak") -Force }
    Say ("backup: {0} MB in {1}{2}" -f [Math]::Round(((Get-Item (Join-Path $backup "$m.ff")).Length) / 1MB), $backup, $(if ($oldPakHash -ne $newPakHash) { " (+ pak changed)" } else { " (pak unchanged, not kept)" }))

    Copy-Item $newFf $ff -Force
    if ($oldPakHash -ne $newPakHash) { Copy-Item $newPak $pak -Force }
    Say "deployed: $ff"
    Say "rollback: copy $backup\$m.ff back to $usermap\"

    Remove-Item $newFf, $newPak -Force
}

Say "done: $($Map.Count) map(s), $(if ($NoDeploy) { 'build only' } else { 'built and deployed' })"
