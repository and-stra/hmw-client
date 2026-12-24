# Install / roll back the era zones (ZONES v4 item 7)
#
#   install-era-zones.ps1                 # install the v2 set (backs up first)
#   install-era-zones.ps1 -Set bc7        # install the BC7 second set instead
#   install-era-zones.ps1 -Back           # restore the last backup
#   install-era-zones.ps1 -WhatIf         # show what it would copy
#
# Refuses while F:\hmw-workspace\tmp\PLAYING.txt exists or an mwx.exe runs from the game folder
# (the `mwx.exe -mcp` server is allowed: it does not load zones).
param(
    [ValidateSet('v2', 'bc7')][string]$Set = 'v2',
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
if (-not (Test-Path $source)) { throw "no zone set at $source" }

if ($Back) {
    if (-not (Test-Path $backup)) { throw "no backup at $backup" }
    $files = Get-ChildItem $backup -File
    foreach ($f in $files) {
        $dst = Join-Path $target $f.Name
        if ($WhatIf) { Write-Output ("would restore " + $f.Name); continue }
        Copy-Item $f.FullName $dst -Force
        Write-Output ("restored " + $f.Name)
    }
    $era = Join-Path $target 'mwx_era_mwr.ff'
    $era2 = Join-Path $target 'mwx_era_mw2.ff'
    foreach ($f in @($era, $era2)) {
        if (Test-Path $f) {
            if ($WhatIf) { Write-Output ("would remove " + (Split-Path $f -Leaf)) }
            else { Remove-Item $f -Force; Write-Output ("removed " + (Split-Path $f -Leaf)) }
        }
    }
    Write-Output "rollback done"
    return
}

# --- backup once (the v1 files are the reference for -Back)
if (-not $WhatIf -and -not (Test-Path $backup)) {
    New-Item -ItemType Directory -Force $backup | Out-Null
    foreach ($z in 'mwx_ui', 'mwx_gameplay', 'mwx_factions', 'mwx_weapons', 'mwx_attachments',
                   'mwx_mw2_rifles', 'mwx_mw2_secondaries', 'mwx_mw2_smg_lmg_sniper') {
        Get-ChildItem (Join-Path $target "$z.*") -ErrorAction SilentlyContinue |
            Copy-Item -Destination $backup
    }
    Write-Output ("backed up " + (Get-ChildItem $backup -File | Measure-Object).Count + " file(s) to $backup")
}

# --- install, era zones first (additive), then the content zones
$order = @('mwx_era_mwr.ff', 'mwx_era_mw2.ff', 'mwx_ui.ff', 'mwx_factions.ff', 'mwx_factions.pak',
           'mwx_gameplay.ff', 'mwx_gameplay.pak', 'mwx_weapons.ff', 'mwx_weapons.pak',
           'mwx_attachments.ff', 'mwx_attachments.pak', 'mwx_mw2_rifles.ff', 'mwx_mw2_rifles.pak',
           'mwx_mw2_secondaries.ff', 'mwx_mw2_secondaries.pak', 'mwx_mw2_smg_lmg_sniper.ff',
           'mwx_mw2_smg_lmg_sniper.pak')
foreach ($name in $order) {
    $src = Join-Path $source $name
    if (-not (Test-Path $src)) { continue }
    $dst = Join-Path $target $name
    $size = [math]::Round((Get-Item $src).Length / 1MB, 1)
    if ($WhatIf) { Write-Output ("would install $name ($size MB)"); continue }
    Copy-Item $src $dst -Force
    Write-Output ("installed $name ($size MB)")
}
Write-Output "done - set '$Set' installed; roll back with -Back"
