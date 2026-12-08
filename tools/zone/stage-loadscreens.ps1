# Stage the MAP SELECT / loading screen images (and their materials) into work\stage\mwx_ui, the
# source of the repack.ps1 part `loadscreens` (mwx_ui). Reads tools\zone\loadscreens.txt.
#
#   powershell -File tools\zone\stage-loadscreens.ps1            # stage everything that is missing
#   powershell -File tools\zone\stage-loadscreens.ps1 -Force     # restage all listed images
#   powershell -File tools\zone\stage-loadscreens.ps1 -Only loadscreen_mp_plaza2ab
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
$only = @($Only | ForEach-Object { $_.Split(",") } | Where-Object { $_ })

New-Item -ItemType Directory -Force -Path (Join-Path $stage "images"), (Join-Path $stage "materials") | Out-Null

function Find-Dump([string]$pattern) {
    $hit = Get-ChildItem -Path (Join-Path $dumpRoot "*\images\$pattern") -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}

$staged = 0; $skipped = 0; $missing = @()
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $image, $zone = $line.Split("=")
    if ($only.Count -and $image -notin $only) { continue }
    $img = Join-Path $stage "images\$image.h1Image"
    $mat = Join-Path $stage "materials\$image.json"
    if (-not $Force -and (Test-Path $img) -and (Test-Path $mat)) { $skipped++; continue }

    # 1. the dumps (a usermap dump carries its own loadscreen)
    $src = Find-Dump "$image.h1Image"
    $matSrc = Get-ChildItem -Path (Join-Path $dumpRoot "*\materials\$image.json") -ErrorAction SilentlyContinue | Select-Object -First 1
    $matSrc = if ($matSrc) { $matSrc.FullName } else { $null }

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
    if ($matSrc) { Copy-Item $matSrc $mat -Force }
    $staged++
    "staged $image"
}
# F11 (7 Dec): the AW ports have no map-vote previews (MWR/MW3 maps have preview_/loadscreen_<map>_vote
# in hmw_nightshade), so the vote screen drew a checkerboard. Each is a copy of the map's loadscreen
# material under the vote name (same image, the way the stock vote materials reuse their image).
$awVote = [ordered]@{
    mp_greenband = "loadscreen_mp_greenband"; mp_spark = "s1_loadscreen_mp_spark"; mp_terrace = "s1_loadscreen_mp_terrace"
    mp_torqued = "s1_loadscreen_mp_torqued_dlc"; mp_urban = "s1_loadscreen_mp_urban"
}
$voteMade = 0
foreach ($map in $awVote.Keys) {
    $srcMat = Join-Path $stage ("materials\" + $awVote[$map] + ".json")
    if (-not (Test-Path $srcMat)) { $missing += ("vote source " + $awVote[$map]); continue }
    $json = Get-Content $srcMat -Raw | ConvertFrom-Json
    foreach ($name in @("preview_$($map)_vote", "loadscreen_$($map)_vote")) {
        $dst = Join-Path $stage "materials\$name.json"
        if ((Test-Path $dst) -and -not $Force) { continue }
        $json.name = $name
        [IO.File]::WriteAllText($dst, ($json | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
        $voteMade++
    }
}
"stage-loadscreens: $voteMade AW vote material(s) written"
"stage-loadscreens: $staged staged, $skipped already there, $($missing.Count) missing"
if ($missing.Count) { "missing: $($missing -join ', ')"; exit 1 }
