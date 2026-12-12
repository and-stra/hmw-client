# Stage the MW3 ports' map cards (map select image + `2d` material) into work\stage\mwx_ui, the
# source of repack.ps1's `loadscreens` part (mwx_ui).
#
#   powershell -File tools\mw3-port\stage-cards.ps1 -Map mp_nola
#   powershell -File tools\mw3-port\stage-cards.ps1 -Maps "mp_nola mp_terminal_cls"
#
# The image is the port's own preview_<map>.iwi from its build source (GAME\zonetool\<map>\images);
# the material is a copy of the `2d` card material with the map's image name. After staging run
#   powershell -File tools\zone\repack.ps1 -Zone mwx_ui -NoDump
# (needs no game process running: the zone file is locked while a client has it loaded).
#
# The .iwi files are game-derived and stay in work\stage; only this script is in the repo.
param(
    [string]$Map = '',
    [string]$Maps = '',
    [string]$Game = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$Stage = 'F:\hmw-workspace\work\stage\mwx_ui'
)
$ErrorActionPreference = 'Stop'
$list = if ($Maps) { $Maps.Split(' ', [StringSplitOptions]::RemoveEmptyEntries) } elseif ($Map) { @($Map) } else { throw 'pass -Map or -Maps' }
New-Item -ItemType Directory -Force (Join-Path $Stage 'images'), (Join-Path $Stage 'materials') | Out-Null
$template = @'
{
    "name": "preview_%MAP%",
    "techniqueSet->name": "2d",
    "gameFlags": 0,
    "sortKey": 60,
    "renderFlags": 0,
    "textureAtlasRowCount": 1,
    "textureAtlasColumnCount": 1,
    "textureAtlasFrameBlend": 0,
    "textureAtlasAsArray": 0,
    "surfaceTypeBits": 0,
    "cameraRegion": 12,
    "materialType": 0,
    "assetFlags": 0,
    "constantTable": null,
    "textureTable": [
        {
            "image": "preview_%MAP%",
            "semantic": 0,
            "samplerState": 226,
            "lastCharacter": 112,
            "firstCharacter": 99,
            "typeHash": 2695565377
        }
    ],
    "subMaterials": null
}
'@
$done = 0
foreach ($m in $list) {
    $iwi = Join-Path $Game "zonetool\$m\images\preview_$m.iwi"
    if (-not (Test-Path $iwi)) { Write-Warning "no preview image for $m ($iwi) - the map zone has no preview_$m either"; continue }
    Copy-Item $iwi (Join-Path $Stage "images\preview_$m.iwi") -Force
    $json = $template.Replace('%MAP%', $m)
    [IO.File]::WriteAllText((Join-Path $Stage "materials\preview_$m.json"), $json, (New-Object System.Text.UTF8Encoding($false)))
    "staged $m"
    $done++
}
"$done card(s) staged into $Stage; run repack.ps1 -Zone mwx_ui -NoDump"
