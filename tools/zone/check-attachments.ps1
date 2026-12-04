# QUEUE-19 part 3: check the attachment names of the HMW DLC (h2_*) and MWR (h1_*) weapon
# definitions against mp/attachkits.csv.
#
# HMW's Create-a-Class builds the attachment list from mp/attachkits.csv (attach1..attach4) and
# keeps a kit only when Engine.DoesWeaponSupportAttachment(<ref>_mp, attach) is true for every
# attach of the kit - i.e. the weapon def's own `attachments` array must use the same names as
# the kit. A def that lists `iw5heartbeat` while the kit uses `heartbeat` silently loses the kit
# (h2_cm901/as50/l118a/msr/iw5acr vs h2_g36c, QUEUE-19 part 3).
#
# The attachkits table is HMW's runtime mp/attachkits.csv (patch_common_mp); dump it first:
#   POST /rpc {"method":"command","params":{"command":"..."}} does not dump tables, so use the
#   x64zt dump the MCP rpc helper writes, or copy the file next to this report. -AttachKits
#   defaults to GAME\dump\q19-attachkits\attachkits.csv.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\zone\check-attachments.ps1 `
#       [-GameDir <game>] [-AttachKits <csv>] [-Out <md>]

param(
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$AttachKits = "",
    [string]$WeaponDump = "",
    [string]$Out = "",
    [string]$Only = '^(h2_|h1_)'
)

$ErrorActionPreference = 'Stop'

function Get-GameDir
{
    param([string]$Explicit)
    if ($Explicit) { return (Resolve-Path $Explicit).Path }
    if ($env:HMW_GAME_DIR) { return $env:HMW_GAME_DIR }
    $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $candidates = @(
        (Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'),
        'F:\hmw-workspace\paths.json'
    )
    foreach ($paths in $candidates)
    {
        if (Test-Path $paths)
        {
            $doc = Get-Content $paths -Raw | ConvertFrom-Json
            if ($doc.games.mwr_hmw) { return $doc.games.mwr_hmw }
        }
    }
    throw 'game folder not found: pass -GameDir, set HMW_GAME_DIR or paths.json'
}

$game = Get-GameDir $GameDir
if (-not $WeaponDump) { $WeaponDump = Join-Path $game 'zonetool\hmw_weapons\weapons' }
if (-not $AttachKits) { $AttachKits = Join-Path $game 'dump\q19-attachkits\attachkits.csv' }
if (-not (Test-Path $WeaponDump)) { throw "missing weapon dump: $WeaponDump" }
if (-not (Test-Path $AttachKits)) { throw "missing attachkits csv: $AttachKits (dump HMW's mp/attachkits.csv to that path first)" }

if (-not $Out)
{
    $workspace = 'F:\hmw-workspace'
    $paths = 'F:\hmw-workspace\paths.json'
    if (Test-Path $paths)
    {
        $doc = Get-Content $paths -Raw | ConvertFrom-Json
        if ($doc.repos.hmw_workspace) { $workspace = $doc.repos.hmw_workspace }
    }
    $Out = Join-Path $workspace 'reports\Q19-attach.md'
}

# attach1..attach4 of every kit; the CAC passes these names to DoesWeaponSupportAttachment
$kits = Import-Csv -Path $AttachKits
$kitNames = @{}
$kitRows = 0
foreach ($kit in $kits)
{
    $kitRows++
    foreach ($column in 'attach1', 'attach2', 'attach3', 'attach4')
    {
        $value = $kit.$column
        if ($value -and $value.Trim() -ne '')
        {
            $kitNames[$value.Trim().ToLower()] = $true
        }
    }
}

$attachmentRoot = Join-Path $game 'zonetool\hmw_weapons\attachments'
$weapons = Get-ChildItem $WeaponDump -Filter '*.json' | Where-Object { $_.BaseName -match $Only } | Sort-Object Name

$rows = New-Object System.Collections.Generic.List[object]
$missing = New-Object System.Collections.Generic.List[object]
foreach ($file in $weapons)
{
    $ref = $file.BaseName -replace '_mp$', ''
    $json = Get-Content $file.FullName -Raw | ConvertFrom-Json
    $attachments = @($json.attachments | Where-Object { $_ -and $_.Trim() -ne '' })
    $ok = 0
    $bad = New-Object System.Collections.Generic.List[string]
    foreach ($attachment in $attachments)
    {
        $name = $attachment.Trim()
        if ($kitNames.ContainsKey($name.ToLower()))
        {
            $ok++
            continue
        }
        $bad.Add($name)
        $asset = if ($attachmentRoot) { Test-Path (Join-Path $attachmentRoot ($name + '.json')) } else { $false }
        $suggest = @()
        foreach ($kit in $kitNames.Keys)
        {
            if ($kit -eq ('iw5' + $name.ToLower()) -or $kit -eq ('h2_' + $name.ToLower()) -or
                $kit.Contains($name.ToLower()) -or $name.ToLower().Contains($kit))
            {
                $suggest += $kit
            }
        }
        $missing.Add([pscustomobject]@{
            ref = $ref; attachment = $name; asset = $asset
            suggest = (@($suggest | Sort-Object -Unique) -join ', ')
        })
    }
    $rows.Add([pscustomobject]@{
        ref = $ref; total = $attachments.Count; ok = $ok; bad = ($bad -join ', ')
    })
}

$outDir = Split-Path -Parent $Out
if ($outDir) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('# Q19 attachment names (QUEUE-19 part 3)')
$lines.Add('')
$lines.Add(("- attachkits: ``{0}`` ({1} kits, {2} distinct attach1..4 names)" -f $AttachKits, $kitRows, $kitNames.Count))
$lines.Add(("- weapon defs: ``{0}`` ({1} files, filter ``{2}``)" -f $WeaponDump, $weapons.Count, $Only))
$lines.Add(("- missing from attachkits: **{0}**" -f $missing.Count))
$lines.Add('')
$lines.Add('## Missing (the CAC cannot offer these kits)')
$lines.Add('')
$lines.Add('| weapon | attachment | attachment asset in hmw_weapons | kit name that exists |')
$lines.Add('|---|---|---|---|')
foreach ($m in $missing)
{
    $lines.Add(("| {0} | {1} | {2} | {3} |" -f $m.ref, $m.attachment, $(if ($m.asset) { 'yes' } else { 'no' }), $m.suggest))
}
$lines.Add('')
$lines.Add('## Every weapon def')
$lines.Add('')
$lines.Add('| weapon | attachments | in attachkits | missing |')
$lines.Add('|---|---|---|---|')
foreach ($row in $rows)
{
    $lines.Add(("| {0} | {1} | {2} | {3} |" -f $row.ref, $row.total, $row.ok, $row.bad))
}
$lines.Add('')

Set-Content -Path $Out -Value $lines -Encoding UTF8
Write-Host ("[attach] {0} weapon defs, {1} missing attachment name(s) -> {2}" -f $weapons.Count, $missing.Count, $Out)
if ($missing.Count -gt 0)
{
    $missing | ForEach-Object { Write-Host ("[attach]   {0}: {1} (asset={2}, kit={3})" -f $_.ref, $_.attachment, $_.asset, $_.suggest) }
}
