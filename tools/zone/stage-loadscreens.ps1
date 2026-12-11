# Stage the MAP SELECT / loading screen images (and their materials) into work\stage\mwx_ui, the
# source of the repack.ps1 part `loadscreens` (mwx_ui). Reads tools\zone\loadscreens.txt.
#
#   powershell -File tools\zone\stage-loadscreens.ps1            # stage everything that is missing
#   powershell -File tools\zone\stage-loadscreens.ps1 -Force     # restage all listed images
#   powershell -File tools\zone\stage-loadscreens.ps1 -Only loadscreen_mp_plaza2ab
#
# AWFIX: an image is also taken from a map's build source (GAME\zonetool\<map>\images), which is where
# a ported AW map keeps its own loadscreen; the embedded name is renamed to the file name
# (rename_image.py; x64-zt prefixes AW images with s1_) and a missing material is copied from a
# working stock one. That is what makes -Only work for a map without a loadscreens.txt row, so
# port-map.ps1 can stage a fresh port's card by itself.
#
# An image is taken from the dumps (work\dump\*\images\<name>.h1Image); when the dump does not have
# it, the source zone is copied into GAME\zone (x64zt resolves zone\<name>.ff only) and the image +
# material are dumped with `dumpasset`; the temporary copy is archived afterwards.
param(
    [string]$List = (Join-Path $PSScriptRoot "loadscreens.txt"),
    [string]$GameDir = "",
    [string]$StageDir = "",
    [string[]]$Only = @(),
    [switch]$Force
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$paths = Join-Path (Split-Path -Parent $repo) "hmw-workspace\paths.json"
$doc = if (Test-Path $paths) { Get-Content $paths -Raw | ConvertFrom-Json } else { $null }
$game = if ($GameDir) { $GameDir } elseif ($doc.zones.game) { $doc.zones.game } else { "F:\games\Call of Duty Modern Warfare Remastered" }
$dumpRoot = if ($doc.zones.dump) { $doc.zones.dump } else { Join-Path $game "dump" }
$stageRoot = if ($doc.zones.stage) { $doc.zones.stage } else { Join-Path $game "stage" }
$stage = if ($StageDir) { $StageDir } else { Join-Path $stageRoot "mwx_ui" }
$tool = Join-Path $game "x64zt.exe"
$py = if ($doc -and $doc.tools -and $doc.tools.python) { $doc.tools.python } else { Join-Path (Split-Path -Parent $repo) "hmw-workspace\tools\python\python.exe" }
$only = @($Only | ForEach-Object { $_.Split(",") } | Where-Object { $_ })

New-Item -ItemType Directory -Force -Path (Join-Path $stage "images"), (Join-Path $stage "materials") | Out-Null

function Find-Dump([string]$pattern) {
    $hit = Get-ChildItem -Path (Join-Path $dumpRoot "*\images\$pattern") -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    # AWFIX: a ported map's own loadscreen lives in its build source, not in the dumps
    $hit = Get-ChildItem -Path (Join-Path $game "zonetool\*\images\$pattern") -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}

# AWFIX: AW's internal image name is not always the map name (mp_blackbox's loadscreen is
# s1_loadscreen_mp_backbox). Map the wanted name to the name in the dump.
$sourceImage = @{ 'loadscreen_mp_blackbox' = 's1_loadscreen_mp_backbox' }

# AWFIX: the AW loadscreen material is not in the map dump (only the image is); a stock H1
# loadscreen material is the template (same 2d techset, one texture row).
function New-Material([string]$name, [string]$image, [string]$path) {
    $template = Get-ChildItem -Path (Join-Path $stage "materials\loadscreen_mp_*.json") -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -notlike "*_vote" } | Select-Object -First 1
    if (-not $template) { throw "no template material in $stage\materials (stage a stock loadscreen first)" }
    $json = Get-Content $template.FullName -Raw | ConvertFrom-Json
    $json.name = $name
    foreach ($t in @($json.textureTable)) { $t.image = $image }
    [IO.File]::WriteAllText($path, ($json | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
}

$staged = 0; $skipped = 0; $missing = @()
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $image, $zone = $line.Split("=")
    if ($only.Count -and $image -notin $only) { continue }
    $img = Join-Path $stage "images\$image.h1Image"
    $mat = Join-Path $stage "materials\$image.json"
    if (-not $Force -and (Test-Path $img) -and (Test-Path $mat)) { $skipped++; continue }

    # 1. the dumps (a usermap dump carries its own loadscreen)
    $srcName = if ($sourceImage.ContainsKey($image)) { $sourceImage[$image] } else { $image }
    $src = Find-Dump "$srcName.h1Image"
    $matSrc = Get-ChildItem -Path (Join-Path $dumpRoot "*\materials\$srcName.json") -ErrorAction SilentlyContinue | Select-Object -First 1
    $matSrc = if ($matSrc) { $matSrc.FullName } else { $null }
    if (-not $matSrc) {
        # AWFIX: a ported AW map's build source has the image but no material (see New-Material)
        $matSrc = Get-ChildItem -Path (Join-Path $game "zonetool\*\materials\$srcName.json") -ErrorAction SilentlyContinue |
            Select-Object -First 1
        $matSrc = if ($matSrc) { $matSrc.FullName } else { $null }
    }

    # 2. dump from the source zone
    $temp = $false
    if ((-not $src -or -not $matSrc) -and $zone -ne "usermap" -and $zone -ne "?") {
        $ff = Join-Path $game "zone\$zone.ff"
        if (-not (Test-Path $ff) -and (Test-Path (Join-Path $game "hmw-mod\zone\$zone.ff"))) {
            Copy-Item (Join-Path $game "hmw-mod\zone\$zone.ff") $ff; $temp = $true
        }
        foreach ($t in @('image', 'material')) {
            $name = if ($t -eq 'image') { $image } else { "m/$image" }
            "dumpasset $t $name $zone" | & $tool *> (Join-Path $env:TEMP "stage-loadscreen-$image-$t.log")
        }
        $src = Find-Dump "$image.h1Image"
        $matSrc = Get-ChildItem -Path (Join-Path $game "dump\assets\materials\m\$image.json"), (Join-Path $game "dump\assets\materials\$image.json") -ErrorAction SilentlyContinue | Select-Object -First 1
        $matSrc = if ($matSrc) { $matSrc.FullName } else { $null }
        if ($temp -and (Test-Path $ff)) {
            $keep = "F:\archive\2026-12-07_q20-dumpcopies\GAME\zone"
            New-Item -ItemType Directory -Force -Path $keep | Out-Null
            Move-Item $ff (Join-Path $keep "$zone.ff") -Force
        }
    }

    if (-not $src) { $missing += $image; continue }
    Copy-Item $src $img -Force
    # AWFIX: x64-zt prefixes AW images with s1_; the material and the file name must match the name
    # the Lua map table and the engine look up (loadscreen_mp_<map>)
    if (Test-Path $py) { & $py (Join-Path $repo "tools\aw-port\rename_image.py") $img $image | Out-Null }
    if ($matSrc) { Copy-Item $matSrc $mat -Force } else { New-Material $image $image $mat }
    $staged++
    "staged $image"
}
# F11 (7 Dec): the AW ports have no map-vote previews (MWR/MW3 maps have preview_/loadscreen_<map>_vote
# in hmw_nightshade), so the vote screen drew a checkerboard. Each is a copy of the map's loadscreen
# material under the vote name (same image, the way the stock vote materials reuse their image).
# AWFIX: all 12 ported maps (the vote/lobby card looks up <mapimage>_vote, see mplobbymap.lua).
$awVote = [ordered]@{
    mp_bigben2 = "loadscreen_mp_bigben2"; mp_blackbox = "loadscreen_mp_blackbox"
    mp_climate_3 = "loadscreen_mp_climate_3"; mp_clowntown3 = "loadscreen_mp_clowntown3"
    mp_comeback = "loadscreen_mp_comeback"; mp_dam = "loadscreen_mp_dam"
    mp_detroit = "loadscreen_mp_detroit"; mp_fracture = "loadscreen_mp_fracture"
    mp_greenband = "loadscreen_mp_greenband"; mp_highrise2 = "loadscreen_mp_highrise2"
    mp_instinct = "loadscreen_mp_instinct"; mp_torqued = "loadscreen_mp_torqued"
    mp_spark = "s1_loadscreen_mp_spark"; mp_terrace = "s1_loadscreen_mp_terrace"
    mp_urban = "s1_loadscreen_mp_urban"
    # PT-FIX-3 (9 Dec): the 14 maps ported after the first 12
    mp_prison = "loadscreen_mp_prison"; mp_kremlin = "loadscreen_mp_kremlin"
    mp_lab2 = "loadscreen_mp_lab2"; mp_lair = "loadscreen_mp_lair"
    mp_laser2 = "loadscreen_mp_laser2"; mp_levity = "loadscreen_mp_levity"
    mp_liberty = "loadscreen_mp_liberty"; mp_lost = "loadscreen_mp_lost"
    mp_perplex_1 = "loadscreen_mp_perplex_1"; mp_recovery = "loadscreen_mp_recovery"
    mp_sector17 = "loadscreen_mp_sector17"; mp_solar = "loadscreen_mp_solar"
    mp_venus = "loadscreen_mp_venus"; mp_seoul2 = "loadscreen_mp_seoul2"
    mp_refraction = "loadscreen_mp_refraction"
}
$voteMade = 0
foreach ($map in $awVote.Keys) {
    $srcMat = Join-Path $stage ("materials\" + $awVote[$map] + ".json")
    if (-not (Test-Path $srcMat)) { $missing += ("vote source " + $awVote[$map]); continue }
    $json = Get-Content $srcMat -Raw | ConvertFrom-Json
    # AWFIX: the card/vote image is 720x224 (3.2:1) like the stock previews, so the lobby card is
    # as wide as HMW's (the 16:9 loadscreen made it 195 px instead of 350 px). A map without a BC1
    # loadscreen keeps the loadscreen image (old behaviour).
    $previewImage = $null
    if ($awVote[$map] -like "loadscreen_mp_*" -and (Test-Path $py)) {
        $loadImage = Join-Path $stage ("images\" + $awVote[$map] + ".h1Image")
        $previewFile = Join-Path $stage "images\preview_$($map)_vote.tga"
        if (Test-Path $loadImage) {
            $out = & $py (Join-Path $repo "tools\zone\make-vote-preview.py") $loadImage $previewFile 2>&1
            if ($LASTEXITCODE -eq 0) { $previewImage = "preview_$($map)_vote" } else { "vote preview $map`: $out" }
        }
    }
    foreach ($name in @("preview_$($map)_vote", "loadscreen_$($map)_vote")) {
        $dst = Join-Path $stage "materials\$name.json"
        if ((Test-Path $dst) -and -not $Force) {
            $old = Get-Content $dst -Raw
            if (-not $previewImage -or $old -match [regex]::Escape('"image": "' + $previewImage + '"') -or $old -match [regex]::Escape('"image":  "' + $previewImage + '"')) { continue }
        }
        $json.name = $name
        if ($previewImage) { foreach ($t in @($json.textureTable)) { $t.image = $previewImage } }
        [IO.File]::WriteAllText($dst, ($json | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        $voteMade++
    }
}
"stage-loadscreens: $voteMade AW vote material(s) written"
"stage-loadscreens: $staged staged, $skipped already there, $($missing.Count) missing"
if ($missing.Count) { "missing: $($missing -join ', ')"; exit 1 }
