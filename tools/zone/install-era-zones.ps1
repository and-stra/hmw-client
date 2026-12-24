# Install / roll back the era zones (ZONES v5 items 3+4)
#
#   install-era-zones.ps1 -List                 # print the set (generated from the folder)
#   install-era-zones.ps1                       # install the whole set (backs up first)
#   install-era-zones.ps1 -Only mwx_mw2_rifles  # one zone only (smallest first)
#   install-era-zones.ps1 -Back                 # restore the last backup
#   install-era-zones.ps1 -WhatIf               # show, copy nothing
#
# The file list, sizes and hashes are generated from the folder every run (`zones\` by default,
# `-Set bc7` for the second set) - never kept by hand.
# Refuses while F:\hmw-workspace\tmp\PLAYING.txt exists or an mwx.exe runs from the game folder
# (the `mwx.exe -mcp` server is allowed: it does not load zones).
param(
    [ValidateSet('v2', 'bc7')][string]$Set = 'v2',
    [string]$Only = '',
    [switch]$List,
    [switch]$Back,
    [switch]$WhatIf,
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered'
)
$ErrorActionPreference = 'Stop'
$work = 'F:\hmw-workspace\work\era-zones'
$playing = 'F:\hmw-workspace\tmp\PLAYING.txt'
$target = Join-Path $GameDir 'mwx\zone'
$backup = Join-Path $work 'backup-v1'
$source = if ($Set -eq 'bc7') { Join-Path $work 'zones-bc7' } else { Join-Path $work 'zones' }
if (-not (Test-Path $source)) { throw "no zone set at $source" }

# --- the set, generated from the folder
$eraFirst = @('mwx_eras.ff', 'mwx_era_mwr.ff', 'mwx_era_mw2.ff')
$files = Get-ChildItem $source -File | Sort-Object Name | ForEach-Object {
    [pscustomobject]@{
        Name = $_.Name
        Bytes = $_.Length
        Sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower()
        Path = $_.FullName
    }
}
$order = @()
foreach ($name in $eraFirst) { $order += $files | Where-Object { $_.Name -eq $name } }
$order += $files | Where-Object { $_.Name -notin $eraFirst } | Sort-Object Name
if ($Only) {
    $order = $order | Where-Object { $_.Name -like "$Only.*" -or $_.Name -eq $Only }
    if (-not $order) { throw "no files for zone '$Only' in $source" }
}

if ($List) {
    "{0,-28} {1,12} {2}" -f 'file', 'bytes', 'sha256'
    foreach ($f in $order) { "{0,-28} {1,12} {2}" -f $f.Name, $f.Bytes, $f.Sha256 }
    "{0,-28} {1,12}   ({2} file(s), set '{3}')" -f 'total', (($order | Measure-Object Bytes -Sum).Sum), $order.Count, $Set
    return
}

# --- guards
if (-not $Back -and (Test-Path $playing)) {
    throw "PLAYING.txt exists - the user has the game; not touching the zones."
}
$runners = Get-CimInstance Win32_Process -Filter "Name='mwx.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -like "$GameDir*" -and $_.CommandLine -notmatch '-mcp' }
if (-not $Back -and $runners) {
    throw ("mwx.exe is running from the game folder (pid " +
        (($runners | ForEach-Object { $_.ProcessId }) -join ', ') + ") - stop it first.")
}

if ($Back) {
    if (-not (Test-Path $backup)) { throw "no backup at $backup" }
    foreach ($f in (Get-ChildItem $backup -File)) {
        if ($WhatIf) { Write-Output ("would restore " + $f.Name); continue }
        Copy-Item $f.FullName (Join-Path $target $f.Name) -Force
        Write-Output ("restored " + $f.Name)
    }
    foreach ($name in @('mwx_eras.ff', 'mwx_era_mwr.ff', 'mwx_era_mw2.ff')) {
        $p = Join-Path $target $name
        if (Test-Path $p) {
            if ($WhatIf) { Write-Output ("would remove " + $name) }
            else { Remove-Item $p -Force; Write-Output ("removed " + $name) }
        }
    }
    Write-Output "rollback done"
    return
}

# --- backup once (the shipped files are the reference for -Back)
if (-not $WhatIf -and -not (Test-Path $backup)) {
    New-Item -ItemType Directory -Force $backup | Out-Null
    Get-ChildItem $target -Filter 'mwx_*' -File | Copy-Item -Destination $backup
    Write-Output ("backed up " + (Get-ChildItem $backup -File | Measure-Object).Count + " file(s) to $backup")
}

foreach ($f in $order) {
    $dst = Join-Path $target $f.Name
    $size = [math]::Round($f.Bytes / 1MB, 1)
    if ($WhatIf) { Write-Output ("would install {0} ({1} MB)" -f $f.Name, $size); continue }
    Copy-Item $f.Path $dst -Force
    Write-Output ("installed {0} ({1} MB)" -f $f.Name, $size)
}
Write-Output ("done - {0} file(s) of set '{1}'" -f $order.Count, $Set)

