# add-modes-to-arenas - put gunfight/gridiron/hunted into every deployed usermap's arena file.
#
#   powershell -File tools\mw3-port\add-modes-to-arenas.ps1            # dry run (default)
#   powershell -File tools\mw3-port\add-modes-to-arenas.ps1 -Apply     # writes, with backups
#   powershell -File tools\mw3-port\add-modes-to-arenas.ps1 -Apply -Modes koth,hp -Map mp_waw_castle,mp_waw_dome
#
# Why: the arena rawfile carries a map's `gametype` list and the lobby only offers a gametype on a
# map that lists it. The client reads GAME\hmw-usermaps\<map>\<map>.arena from disk
# (src\client\component\arena.cpp), so the list can be fixed without rebuilding a map zone. The
# port tools' templates (tools\mw3-port\templates\*.arena) are the source for a *future* rebuild and
# were fixed in the modes-2 branch; the 84 maps deployed before that still lack the three modes.
#
# NIGHT2-MODES (23 Dec 2026): a WaW map *rebuild* writes its arena from the WaW template, which
# lists 8 modes (dm war dom conf sd sab ctf twar) - koth and hp are gone after a rebuild (7 maps lost
# them tonight: castle, docks, bgate, asylum, dome, courtyard, airfield). -Modes/-Map repair that
# without touching a zone; the durable fix is the WaW template.
#
# Every changed file is backed up to F:\archive\2026-12-22_modes-arenas\<map>\<map>.arena (a copy;
# the game file stays where it is), and a row is added to F:\archive\README.md.
param(
    [switch]$Apply,
    [string[]]$Modes = @('gunfight', 'gridiron', 'hunted'),
    [string[]]$Map = @(),
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$ArchiveDir = 'F:\archive\2026-12-22_modes-arenas',
    [string]$ArchiveReadme = 'F:\archive\README.md'
)

$ErrorActionPreference = 'Stop'
# -File passes "a,b,c" as one string; accept both forms
$modes = @($Modes -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Map = @($Map -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$maps = Join-Path $GameDir 'hmw-usermaps'

if (-not (Test-Path $maps)) { throw "missing $maps" }

$changed = New-Object System.Collections.Generic.List[string]
$skipped = 0

foreach ($dir in Get-ChildItem $maps -Directory) {
    if ($Map.Count -gt 0 -and $Map -notcontains $dir.Name) { continue }
    $arena = Join-Path $dir.FullName ($dir.Name + '.arena')
    if (-not (Test-Path $arena)) { continue }

    $lines = Get-Content $arena
    $index = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*gametype\s+"([^"]*)"') { $index = $i; break }
    }
    if ($index -lt 0) {
        Write-Warning "$($dir.Name): no gametype line, skipped"
        continue
    }

    $current = [regex]::Match($lines[$index], '^\s*gametype\s+"([^"]*)"').Groups[1].Value
    $missing = @($modes | Where-Object { $current -split '\s+' -notcontains $_ })
    if ($missing.Count -eq 0) { $skipped++; continue }

    $updated = ($current.Trim() + ' ' + ($missing -join ' ')).Trim()
    $lines[$index] = ($lines[$index] -replace '"[^"]*"', ('"' + $updated + '"'))
    $changed.Add($dir.Name)

    if (-not $Apply) { continue }

    $backup = Join-Path (Join-Path $ArchiveDir $dir.Name) ($dir.Name + '.arena')
    New-Item -ItemType Directory -Force -Path (Split-Path $backup) | Out-Null
    if (-not (Test-Path $backup)) { Copy-Item -LiteralPath $arena -Destination $backup }

    Set-Content -LiteralPath $arena -Value $lines
}

if ($changed.Count -eq 0) {
    "all deployed arenas already list $($modes -join '/') ($skipped maps checked)"
    exit 0
}

if (-not $Apply) {
    "$($changed.Count) arena(s) would gain $($modes -join '/'): $($changed -join ' ')"
    "dry run - pass -Apply to write (backups go to $ArchiveDir)"
    exit 0
}

if (Test-Path $ArchiveReadme) {
    $row = "- ``2026-12-22_modes-arenas`` - from ``GAME\hmw-usermaps\<map>\<map>.arena`` - the arena files of $($changed.Count) usermaps before gunfight/gridiron/hunted were added to their gametype list - the lobby only offers a gametype on a map that lists it - ~0.4 KB each"
    Add-Content -LiteralPath $ArchiveReadme -Value $row
}

"patched $($changed.Count) arena(s), $skipped already had the modes; backups in $ArchiveDir"
$changed -join ' '
