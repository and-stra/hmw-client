# Z2 manifest: every asset of the 8 HMW content zones -> the target zone (read-only on the game).
#   powershell -File tools\zone\z2-manifest.ps1 [-DumpRoot <dir>] [-Out <file>]
param(
    [string]$DumpRoot = "F:\hmw-workspace\work\dump",
    [string]$Out = "F:\hmw-client\tasks\Z2-MANIFEST.md"
)
$ErrorActionPreference = "Stop"

# source zone -> target zone (the plan's table)
$targets = [ordered]@{
    hmw_ar1            = "mwx_weapons"
    hmw_smg            = "mwx_weapons"
    hmw_shotgun        = "mwx_weapons"
    hmw_rangers        = "mwx_weapons"
    hmw_nightshade     = "mwx_weapons"
    hmw_mwr_weapons    = "mwx_weapons"
    hmw_aw_weapons     = "mwx_weapons"
    hmw_attachments    = "mwx_attachments"
    hmw_killstreak     = "mwx_killstreaks"
    hmw_dlc_killstreaks = "mwx_killstreaks"
    hmw_dlc_factions   = "mwx_factions"
}
# duplicate winner: earlier in this list wins (HMW's own zone keeps its asset; a rebuilt zone only
# adds what is missing). The plan says "newest wins" - the dumps' mtimes are equal enough that the
# source order is the deterministic rule; the manifest lists every duplicate either way.
$priority = @("hmw_nightshade", "hmw_ar1", "hmw_smg", "hmw_shotgun", "hmw_rangers", "hmw_mwr_weapons",
    "hmw_aw_weapons", "hmw_attachments", "hmw_killstreak", "hmw_dlc_killstreaks", "hmw_dlc_factions")

function Read-Csv([string]$path)
{
    if (-not (Test-Path $path)) { return @() }
    $rows = @()
    foreach ($line in Get-Content $path) {
        if ($line -match '^//' -or $line -eq '') { continue }
        $p = $line -split ',', 3
        if ($p.Count -eq 2) { $rows += [pscustomobject]@{ type = $p[0]; name = $p[1]; ref = $false } }
        elseif ($p.Count -eq 3 -and $p[1] -eq '') { $rows += [pscustomobject]@{ type = $p[0]; name = $p[2]; ref = $true } }
    }
    return $rows
}

# file index per dump: basename (+extension) -> length; streamed image pairs counted once
$index = @{}
foreach ($zone in $targets.Keys) {
    $dir = Join-Path $DumpRoot $zone
    if (-not (Test-Path $dir)) { continue }
    foreach ($f in Get-ChildItem $dir -Recurse -File -ErrorAction SilentlyContinue) {
        $index[$f.BaseName] = $f.Length
    }
}

$all = @()
foreach ($zone in $targets.Keys) {
    $csv = Join-Path (Join-Path $DumpRoot $zone) ($zone + ".csv")
    foreach ($r in (Read-Csv $csv)) {
        $all += [pscustomobject]@{
            source = $zone; target = $targets[$zone]; type = $r.type; name = $r.name; ref = $r.ref
            bytes = if ($index.ContainsKey($r.name)) { [int64]$index[$r.name] } else { 0 }
        }
    }
}

# duplicates: same type+name in more than one source
$dups = $all | Group-Object { "$($_.type),$($_.name)" } | Where-Object { $_.Count -gt 1 } | ForEach-Object {
    $winner = $_.Group | Sort-Object { $priority.IndexOf($_.source) } | Select-Object -First 1
    [pscustomobject]@{ type = $winner.type; name = $winner.name; sources = ($_.Group.source -join ', '); winner = $winner.source }
}

# images: streamed pixel files (the .pak part)
$streamed = @{}
$streamBytes = 0
foreach ($zone in $targets.Keys) {
    $sd = Join-Path (Join-Path $DumpRoot $zone) "streamed_images"
    if (-not (Test-Path $sd)) { continue }
    foreach ($f in Get-ChildItem $sd -File -Filter "*.pixels" -ErrorAction SilentlyContinue) {
        $base = ($f.BaseName -replace '_stream\d+$', '')
        if (-not $streamed.ContainsKey($base)) { $streamed[$base] = $true; $streamBytes += $f.Length }
    }
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("# Z2 manifest - HMW content zones -> the 4 target zones")
$lines.Add("")
$lines.Add("Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') from ``$DumpRoot`` (read-only; the game was not")
$lines.Add("touched). One row per asset of the 8 content zones, grouped by target zone and type; duplicates")
$lines.Add("list every source and the winner (source order: $($priority -join ' > ')).")
$lines.Add("")
$lines.Add("| target | assets | rows | bytes (files found) | of which references |")
$lines.Add("|---|---|---|---|---|")
foreach ($target in @("mwx_weapons", "mwx_attachments", "mwx_killstreaks", "mwx_factions")) {
    $rows = @($all | Where-Object { $_.target -eq $target })
    $bytes = ($rows | Measure-Object bytes -Sum).Sum
    $refs = @($rows | Where-Object { $_.ref }).Count
    $lines.Add(("| {0} | {1} | {2} | {3:N1} MB | {4} |" -f $target, (@($rows | Select-Object -ExpandProperty name -Unique)).Count,
            $rows.Count, ($bytes / 1MB), $refs))
}
$lines.Add("")
$lines.Add("## per target and type")
$lines.Add("")
$lines.Add("| target | type | rows | bytes |")
$lines.Add("|---|---|---|---|")
foreach ($g in ($all | Group-Object { "$($_.target)|$($_.type)" } | Sort-Object Name)) {
    $b = ($g.Group | Measure-Object bytes -Sum).Sum
    $t = $g.Name -split '\|'
    $lines.Add(("| {0} | {1} | {2} | {3:N1} MB |" -f $t[0], $t[1], $g.Count, ($b / 1MB)))
}
$lines.Add("")
$lines.Add("## duplicates ($($dups.Count) names appear in more than one source zone)")
$lines.Add("")
$lines.Add("| type | name | sources | winner |")
$lines.Add("|---|---|---|---|")
foreach ($d in ($dups | Select-Object -First 200)) {
    $lines.Add(("| {0} | ``{1}`` | {2} | {3} |" -f $d.type, $d.name, $d.sources, $d.winner))
}
if ($dups.Count -gt 200) { $lines.Add("| ... | $($dups.Count - 200) more | | |") }
$lines.Add("")
$lines.Add("## streamed images (the .pak part)")
$lines.Add("")
$lines.Add(("- {0} distinct streamed images, {1:N1} MB of pixel data (`streamed_images\*.pixels`); their" -f $streamed.Count, ($streamBytes / 1MB)))
$lines.Add("  `.h1Image` headers ride in the zone, the pixels go to `mwx_weapons.pak` (Z3, S1b).")

$dir = Split-Path -Parent $Out
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$lines | Set-Content -Path $Out -Encoding UTF8
Write-Host ("wrote {0}: {1} assets, {2} duplicates, {3} streamed images" -f $Out, $all.Count, $dups.Count, $streamed.Count)