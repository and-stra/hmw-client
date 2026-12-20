# Stage the real stock MWR gametype icon images (h1_game_mode_*) into the mwx_gametype_icons part
# (CF3-MODEPANEL, 17 Dec 2026).
#
#   powershell -File tools\zone\stage-gametype-icons.ps1
#   powershell -File tools\zone\repack.ps1 -Zone mwx_ui -NoDump
#
# The gametype_icons part had the materials only; x64zt then built the images the materials name
# as 154-byte default placeholders inside mwx_ui, shadowing the real ui_mp images that load first.
# The mode-preview panel (PlaylistDetailsPanel uses the gametypes table image column) therefore drew
# the red placeholder for every Standard mode (user screenshot image-7: Search & Destroy).
# This dumps each image from the stock ui_mp zone into work\dump\mwx_gametype_icons (game-derived,
# stays in work\dump) and lists it in the part manifest. Adding only.
param(
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$DumpRoot = 'F:\hmw-workspace\work\dump',
    [string]$TempDir = 'F:\hmw-workspace\tmp\gametype-icons'
)
$ErrorActionPreference = 'Stop'
$tool = Join-Path $GameDir 'x64zt.exe'
$part = Join-Path $DumpRoot 'mwx_gametype_icons'
$names = @(
    'h1_game_mode_temp', 'h1_game_mode_domination', 'h1_game_mode_free_for_all',
    'h1_game_mode_gun', 'h1_game_mode_hard_point', 'h1_game_mode_headquarters',
    'h1_game_mode_killconfirmed', 'h1_game_mode_sabotage',
    'h1_game_mode_search_and_destroy', 'h1_game_mode_team_deathmatch'
)
if (Test-Path $TempDir) { Remove-Item -Recurse -Force $TempDir }
New-Item -ItemType Directory -Force $TempDir, (Join-Path $part 'images') | Out-Null
Push-Location $TempDir
try {
    foreach ($n in $names) {
        $out = & $tool -game h1 -path $GameDir dumpasset image $n ui_mp 2>&1
        if (($out -join "`n") -notmatch 'dumped to') { throw "dumpasset image $n ui_mp failed: $($out | Select-Object -Last 3)" }
    }
} finally { Pop-Location }
$copied = 0
foreach ($n in $names) {
    $src = Join-Path $TempDir "dump\assets\images\$n.h1Image"
    if (-not (Test-Path $src)) { throw "no $src" }
    Copy-Item $src (Join-Path $part "images\$n.h1Image") -Force
    $copied++
}
$csv = Join-Path $part 'mwx_gametype_icons.csv'
$rows = @(Get-Content $csv)
$added = 0
foreach ($n in $names) {
    $row = "image,$n"
    if ($rows -contains $row) { continue }
    Add-Content -Path $csv -Value $row
    $added++
}
"gametype icons: $copied image(s) staged into $part; $added manifest row(s) added"
