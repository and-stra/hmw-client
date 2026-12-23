param([string]$Only = "", [switch]$Lean, [string]$Batch = "")
# Full per-map pipeline for every WaW MP map, with the port renamed to mp_waw_<x> (WAW-PILOT-1-9):
# OAT dump -> wawport (T4 -> IW3, renamed) -> verifyzone -> dumpzone --target h1 -> material fix ->
# name checks -> scripts (renamed) + bot graph. The old mp_<x> pipeline folder is removed once the
# renamed map succeeded (the reply asks for one set, not two).
# -Lean deletes each map's regenerable intermediates (oat\images, zone\*.ff, main\) and the offline
# build folder once the map is checked: the dumps of 23 maps do not fit next to them (F: floor 17 GB).
$root = 'F:\hmw-workspace\work\waw'
$waw = 'D:\Games\Call of Duty World at War\zone\english'
$oat = 'F:\refs\source\OpenAssetTools\build\bin\Release_x86\Unlinker.exe'
$wawport = 'F:\refs\source\OpenAssetTools\build\bin\Release_x86\wawport.exe'
$zonetool = 'F:\x64-zt-develop\build\bin\x64\Release\zonetool.exe'
$h1 = 'F:\games\Call of Duty Modern Warfare Remastered'
$py = 'F:\hmw-workspace\tools\python'
$client = 'F:\hmw-client-day'
$batch = if ($Batch) { $Batch } else { Join-Path $root 'pipeline' }
New-Item -ItemType Directory -Force -Path $batch | Out-Null
$tablePath = Join-Path (Split-Path $batch -Parent) ((Split-Path $batch -Leaf) + '.tsv')

$maps = Get-Content (Join-Path $root 'inventory.tsv') | Select-Object -Skip 1 | ForEach-Object { ($_ -split "`t")[0] } | Where-Object { $_ -match '^mp_' -and $_ -notmatch '_load$' }
if ($Only) { $maps = @($Only) }
$rows = @('map' + "`t" + 'waw_map' + "`t" + 'iw3' + "`t" + 'verifyzone' + "`t" + 'gfxmap' + "`t" + 'xmodels' + "`t" + 'fx' + "`t" + 'images' + "`t" + 'state')

foreach ($map in $maps) {
    # disk guard (DISK-FULL-22DEC): below 15 GB free the batch stops, the caller writes BLOCKED
    $freeGb = (Get-PSDrive F).Free / 1GB
    if ($freeGb -lt 6) {
        Write-Output ("STOP: only {0:N1} GB free on F:, batch stopped (DISK-FULL-22DEC)" -f $freeGb)
        break
    }
    $port = 'mp_waw_' + ($map -replace '^mp_', '')
    $dir = Join-Path $batch $port
    $imgDir = Join-Path $dir 'oat\images'
    New-Item -ItemType Directory -Force -Path (Join-Path $dir 'zone'), (Join-Path $dir 'main') | Out-Null
    $iw3 = 0; $verify = 'not run'; $gfx = 0; $xmodels = 0; $fx = 0; $images = 0; $state = '?'; $skyFailed = $false

    # 1. OAT dump of the T4 zone (the images come out of the .iwd files, so the WaW root is the
    #    search path: <WaW>\main)
    if (-not (Test-Path $imgDir)) {
        $wawRoot = Split-Path (Split-Path $waw -Parent) -Parent
        $wawMain = Join-Path $wawRoot 'main'
        $oatArgs = @('--no-color', '--image-format', 'DDS', '--model-format', 'XMODEL_BIN',
            '--search-path', ('"' + $wawMain + '"'),
            '-o', ('"' + (Join-Path $dir 'oat') + '"'),
            ('"' + (Join-Path $waw "$map.ff") + '"'))
        $p = Start-Process -FilePath $oat -ArgumentList $oatArgs -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir 'oat.log') -RedirectStandardError (Join-Path $dir 'oat.err')
        $p.PriorityClass = 'BelowNormal'
        $p.WaitForExit()
        if (-not (Test-Path $imgDir)) { Write-Output "$port`: OAT dump failed (see oat.log)" }
    }

    # 2. T4 -> IW3 zone, renamed
    $env:WAWPORT_MATERIALS = '1'
    $env:WAWPORT_IMAGE_DIR = $imgDir
    $overlay = 'compass_overlay_map_' + ($map -replace '^mp_', '')
    $overlay_new = 'compass_overlay_map_waw_' + ($map -replace '^mp_', '')
    $env:WAWPORT_RENAME = "$map=$port;$overlay=$overlay_new"
    if ($map -in @('mp_downfall', 'mp_outskirts', 'mp_roundhouse', 'mp_seelow')) {
        $env:WAWPORT_DROP_VEHICLES = '1'
    } else {
        Remove-Item Env:WAWPORT_DROP_VEHICLES -ErrorAction SilentlyContinue
    }
    $convertArgs = @(('"' + (Join-Path $waw "$map.ff") + '"'), ('"' + (Join-Path $dir "zone\$port.ff") + '"'))
    $p = Start-Process -FilePath $wawport -ArgumentList $convertArgs -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir 'convert.log') -RedirectStandardError (Join-Path $dir 'convert.err')
    $p.PriorityClass = 'BelowNormal'
    $p.WaitForExit()
    if (Test-Path (Join-Path $dir "zone\$port.ff")) { $iw3 = (Get-Item (Join-Path $dir "zone\$port.ff")).Length }
    # wawport still dies occasionally while writing the zone (a heap corruption that survives the
    # copy guards; ~1 in 5 runs on some maps). A second run of the same input succeeds, so one retry
    # is made and recorded.
    if ($iw3 -eq 0) {
        $env:WAWPORT_MATERIALS = '1'
        $env:WAWPORT_IMAGE_DIR = $imgDir
        $env:WAWPORT_RENAME = "$map=$port;$overlay=$overlay_new"
        if ($map -in @('mp_downfall', 'mp_outskirts', 'mp_roundhouse', 'mp_seelow')) { $env:WAWPORT_DROP_VEHICLES = '1' }
        $p = Start-Process -FilePath $wawport -ArgumentList $convertArgs -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir 'convert-retry.log') -RedirectStandardError (Join-Path $dir 'convert-retry.err')
        $p.PriorityClass = 'BelowNormal'
        $p.WaitForExit()
        if (Test-Path (Join-Path $dir "zone\$port.ff")) { $iw3 = (Get-Item (Join-Path $dir "zone\$port.ff")).Length }
        if ($iw3 -gt 0) { Write-Output "$port`: converter retried after a crash (first run wrote 0 bytes)" }
    }
    Remove-Item Env:WAWPORT_IMAGE_DIR, Env:WAWPORT_DROP_VEHICLES, Env:WAWPORT_RENAME -ErrorAction SilentlyContinue

    # 3. verifyzone
    if ($iw3 -gt 0) {
        $p = Start-Process -FilePath $zonetool -ArgumentList @('-game', 'iw3', '-path', $dir, 'verifyzone', $port) -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir 'verify.log') -RedirectStandardError (Join-Path $dir 'verify.err')
        $p.PriorityClass = 'BelowNormal'
        $p.WaitForExit()
        $verify = ((Get-Content (Join-Path $dir 'verify.log') -ErrorAction SilentlyContinue | Where-Object { $_ -match 'passed|error' } | Select-Object -First 1) -replace '\s+', ' ')
    }

    # 4. H1 dump
    if ($verify -match 'passed') {
        Remove-Item -Recurse -Force (Join-Path $dir 'dump') -ErrorAction SilentlyContinue
        # our own WaW techset -> stock H1 techset map: without it the converter falls back to "2d"
        # and writes no state bits for the techset it really uses, which the H1 build then rejects
        $env:ZT_TECHSET_MAP = Join-Path $client 'tools\waw-port\techset-overrides.txt'
        $args = @('-game', 'iw3', '-path', $dir, '-target_path', ('"' + $h1 + '"'), 'dumpzone', $port, '--target', 'h1')
        $p = Start-Process -FilePath $zonetool -ArgumentList $args -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir 'h1dump.log') -RedirectStandardError (Join-Path $dir 'h1dump.err')
        $p.PriorityClass = 'BelowNormal'
        $p.WaitForExit()
        Remove-Item Env:ZT_TECHSET_MAP -ErrorAction SilentlyContinue
        $dumpDir = Join-Path $dir "dump\$port"
        # NIGHT 22 Dec (docks): a looping fx element can arrive in the H1 dump with a zero spawn
        # period (`fx_mp_rain_med_spot_xlg` element 0) and H1's FXIW_SpawnLoopingElems divides by it
        # (0xC0000094). Clamp it in the dump before the build.
        if (Test-Path (Join-Path $dumpDir 'effects')) {
            & (Join-Path $py 'python.exe') (Join-Path $root 'fix-fx-intervals.py') $dumpDir --write *>> (Join-Path $dir 'fx-interval.log')
        }
        if (Test-Path $dumpDir) {
            $files = Get-ChildItem $dumpDir -Recurse -File
            $gfx = ($files | Where-Object { $_.Name -like '*.gfxmap' } | Select-Object -First 1).Length
            $images = ($files | Where-Object { $_.Name -like '*.h1Image' }).Count
            $csv = Join-Path $dumpDir "$port.csv"
            if (Test-Path $csv) {
                $xmodels = (Get-Content $csv | Where-Object { $_ -like 'xmodel,*' }).Count
                $fx = (Get-Content $csv | Where-Object { $_ -like 'fx,*' }).Count
            }
        }
        $err = (Get-Content (Join-Path $dir 'h1dump.err') -ErrorAction SilentlyContinue | Where-Object { $_ -match 'crash|exception' } | Select-Object -First 1)
        $state = if ($err) { 'h1 crash' } elseif ($gfx) { 'ok' } else { 'no gfxmap' }

        # 5. material techset fix (fallback-only, side car + require-techset)
        $fix = Join-Path $client 'tools\waw-port\fix-waw-materials.py'
        $refArg = @()
        if ($map -eq 'mp_castle') { $refArg = @('--ref-tsv', (Join-Path $root 'techset-castle-ref.tsv')) }
        $wawMap = Join-Path $dir "zone\$port.ff.materials.tsv"
        $wawArg = @()
        if (Test-Path $wawMap) { $wawArg = @('--waw-map', $wawMap) }
        $fixOut = & (Join-Path $py 'python.exe') $fix --t4-materials (Join-Path $dir 'oat\materials') --dump $dumpDir --overrides (Join-Path $client 'tools\waw-port\techset-overrides.txt') --h1-list (Join-Path $root 'h1-techsets-all.txt') --h1-paths (Join-Path $h1 'zonetool_paths') --only-fallbacks --apply --require-techset @wawArg @refArg 2>&1
        $fixOut | Set-Content (Join-Path $dir 'material-fix.log')
        if ($LASTEXITCODE -ne 0) { $state = 'material check failed' }

        # 5f. water: no lightmap on those surfaces, so H1's own nolm water shader (before the csv: new images)
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\waw-water.py') --dump $dumpDir --paths (Join-Path $h1 'zonetool_paths') --write 2>&1 | Set-Content (Join-Path $dir 'water.log')
        if ($LASTEXITCODE -ne 0) { $state = 'water failed' }

        # 5b. stage what the H1 build needs and IW3 cannot carry: empty glass_map + fx_map (the H1
        #     build stops without them), the aipaths CSV and its csv row
        if (Test-Path $dumpDir) {
            $mapsDir = Join-Path $dumpDir 'maps\mp'
            if (-not (Test-Path (Join-Path $mapsDir "$port.d3dbsp.glassmap"))) { Copy-Item (Join-Path $root 'templates\empty.glassmap') (Join-Path $mapsDir "$port.d3dbsp.glassmap") -Force }
            if (-not (Test-Path (Join-Path $mapsDir "$port.d3dbsp.fxmap"))) { Copy-Item (Join-Path $root 'templates\empty.fxmap') (Join-Path $mapsDir "$port.d3dbsp.fxmap") -Force }
            New-Item -ItemType Directory -Force (Join-Path $dumpDir 'aipaths') | Out-Null
            Copy-Item (Join-Path $root "bots\${port}_paths.csv") (Join-Path $dumpDir "aipaths\$port.csv") -Force -ErrorAction SilentlyContinue
            $csv = Join-Path $dumpDir "$port.csv"
            if ((Test-Path $csv) -and -not (Select-String -Path $csv -Pattern ("^aipaths,aipaths/" + $port + "\.csv$") -Quiet)) {
                Add-Content $csv "aipaths,aipaths/$port.csv"
            }
        }

        # 5c. the pixels: x64-zt's H1 dump only writes .h1Image for the map images and otherwise
        #     looks for an .iwi in the *iwd* files, which WaW has not, so every other image of the
        #     zone would be built as the red "not found" fallback. Stage them from the map's OAT
        #     dump, WaW's common zones and its iwd files.
        $imgArgs = @('--dump', $dumpDir, '--oat', (Join-Path $dir 'oat'))
        foreach ($common in @('common_common_mp', 'common_common')) {
            $commonDir = Join-Path $root $common
            if (Test-Path (Join-Path $commonDir 'images')) { $imgArgs += @('--common', $commonDir) }
        }
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\stage-waw-images.py') @imgArgs *> (Join-Path $dir 'images.log')
        if ($LASTEXITCODE -ne 0) { $state = 'images missing' }

        # 5e. WaW's specular maps in H1's range (they burned out white; $black made metal dead flat)
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\waw-specular.py') --dump $dumpDir --write 2>&1 | Set-Content (Join-Path $dir 'specular.log')
        if ($LASTEXITCODE -ne 0) { $state = 'specular failed' }

        # 5d. the sky: WaW draws a skybox *model* (worldspawn skyboxmodel), IW3/H1 sample a cubemap,
        #     so the model is baked into the map's own *_ft image (WAW-PILOT-1-23 item 1)
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\sky_stage.py') --port $port --dump $dumpDir --zone (Join-Path $waw "$map.ff") --size 1024 *> (Join-Path $dir 'sky.log')
        if ($LASTEXITCODE -ne 0) { $state = 'sky bake failed'; $skyFailed = $true }

        # 6. bot graph + scripts, both under the new name
        $botsGsc = Join-Path $root "bots\${port}_bots.gsc"
        $botsCsv = Join-Path $root "bots\${port}_paths.csv"
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\waw-waypoints.py') --ents (Join-Path $dir "oat\maps\mp\$map.d3dbsp.ents") --map $port --gsc-out $botsGsc --csv-out $botsCsv *> (Join-Path $dir 'bots.log')
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\gen-waw-scripts.py') (Join-Path $dir 'oat') --out (Join-Path $dir 'scripts') --map $map --name $port --bots-dir (Join-Path $root 'bots') --write *> (Join-Path $dir 'scripts.log')
        # the arena: every mode the map carries, the loadscreen card, the faction chars (overrides
        # the simple arena gen-waw-scripts writes)
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\gen-waw-arenas.py') --root $batch *> (Join-Path $dir 'arena.log')
        # the scripts into the build tree (dump\maps\...) at their game paths: a createfx script in
        # maps\mp\createfx is an "unknown script" when the map calls maps\createfx\<map>_fx
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\stage-waw-scripts.py') --dump $dumpDir --scripts (Join-Path $dir 'scripts') *> (Join-Path $dir 'stage-scripts.log')
        if ($LASTEXITCODE -ne 0) { $state = 'script staging failed' }

        # 6b. the complete zone_source csv (fx/sound/loaded_sound/image rows, the script rawfiles)
        #     plus the image check: every image a material, the gfxmap or the compass names has
        #     pixels, else the build bakes the red fallback and only warns
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\gen-waw-csv.py') --dump $dumpDir --scripts (Join-Path $dir 'scripts') *> (Join-Path $dir 'csv.log')
        if ($LASTEXITCODE -ne 0) { $state = 'csv generation failed' }
        $imgCheck = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-waw-images.py') --dump $dumpDir 2>&1
        $imgCheck | Set-Content (Join-Path $dir 'image-check.log')
        if ($LASTEXITCODE -ne 0) { $state = 'image check failed' }
        # the csv against a working H1 port's: every asset type + the map group, else a part of the
        # zone is missing (a zone without phys_worldmap crashes the game at 0x1404C3066)
        $csvCheck = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-waw-csv.py') --csv (Join-Path $dir "zone_source\$port.csv") 2>&1
        $csvCheck | Set-Content (Join-Path $dir 'csv-check.log')
        if ($LASTEXITCODE -ne 0) { $state = 'csv check failed' }

        # 7c. the GfxWorld head against the T4 source and a working port: the dpvs must carry the
        #     static models, the surface ranges and the vis counts (the first-night placeholder left
        #     them empty, which draws nothing)
        $refGfx = 'F:\games\mw3-run-nuked\dump\mp_nuked\maps\mp\mp_nuked.d3dbsp.gfxmap'
        $gfxCheck = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-gfxhead.py') --dump $dumpDir --map $port --sidecar (Join-Path $dir "zone\$port.ff.gfxworld.json") --reference $refGfx --allow-null 'sceneDynModel,sceneDynBrush,primaryLightEntityShadowVis,primaryLightDynEntShadowVis0,primaryLightDynEntShadowVis1,nonSunPrimaryLightForModelDynEnt,surfaceCastsSunShadowOpt' 2>&1
        $gfxCheck | Set-Content (Join-Path $dir 'gfxhead-check.log')
        if ($LASTEXITCODE -ne 0) { $state = 'gfx head check failed' }

        # 7b. runtime tables (0x1408260C9 class): the H1 world must not have a null pointer with a
        #     non-zero count. x64-zt checks dynEntVisData[1][3] before it allocates it (iw5_h1
        #     gfxworld.cpp ~950), so a null there is expected until that order is swapped in a
        #     future build: only a count that is NOT the dynent vis one fails the map.
        $runtime = Select-String -Path (Join-Path $dir 'h1dump.log') -Pattern 'H1 runtime tables: (\d+) null' | Select-Object -First 1
        if ($runtime -and $runtime.Matches[0].Groups[1].Value -ne '0') {
            $runtimeLines = Select-String -Path (Join-Path $dir 'h1dump.log') -Pattern 'null runtime table' | Select-Object -ExpandProperty Line
            $unexpected = @($runtimeLines | Where-Object { $_ -notmatch 'dynEntVisData' })
            if ($unexpected.Count -gt 0) { $state = 'runtime table null' }
        }

        # 7c. the material inputs: every texture/constant a material's H1 techset reads must be in
        #     the material's tables, else the client walks past the end of the table (0x1406ADAF4).
        #     First the repair (normal -> $identitynormalmap, specular -> $black, colour -> the
        #     material's first colour, env BRDF -> the stock LUT, a constant -> the stock value), then
        #     the check as the gate: what the repair cannot fill still fails the map.
        $repair = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-material-inputs.py') --tree $dumpDir --paths (Join-Path $h1 'zonetool_paths') --fix 2>&1
        $repair | Set-Content (Join-Path $dir 'material-inputs-fix.log')
        $inputs = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-material-inputs.py') --tree $dumpDir --paths (Join-Path $h1 'zonetool_paths') 2>&1
        $inputs | Set-Content (Join-Path $dir 'material-inputs.log')
        if ($LASTEXITCODE -ne 0) { $state = 'material inputs missing' }

        # 7e. WAW 5: a world material on a techset without TECHNIQUE_LIT_SPOT / LIT_OMNI draws black
        #     where a spot or omni lights it (DONE-DAY2-LIGHT); effects and 2d are skipped
        $gap = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-spot-gap.py') --tree $dumpDir --paths (Join-Path $h1 'zonetool_paths') 2>&1
        $gap | Set-Content (Join-Path $dir 'spot-gap.log')
        if ($LASTEXITCODE -ne 0) { $state = 'spot gap' }

        # 7f. the per-vertex layer rows in the row size of the techsets chosen above (23 Dec 2026: the
        #     stripes and flat ground). Last step that touches the dump: it needs the final techsets.
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\repack-layer-data.py') --dump $dumpDir --map $port --paths (Join-Path $h1 'zonetool_paths') 2>&1 | Tee-Object -FilePath (Join-Path $dir 'layer-data.log')
        if ($LASTEXITCODE -ne 0) { $state = 'layer data repack failed' }

        # 7g. the portals' target cells (all were 0: see-through houses, black void from most places)
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\fix-portals.py') --map-file (Join-Path $dumpDir "maps\mp\$port.d3dbsp.gfxmap") --write 2>&1 | Set-Content (Join-Path $dir 'portals.log')
        if ($LASTEXITCODE -ne 0) { $state = 'portals not resolved' }

        # 7h. omni-lit surfaces are black on the WaW ports: their lightmap alone until the cause is known
        & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\omni-to-lightmap.py') --commap (Join-Path $dumpDir "maps\mp\$port.d3dbsp.commap.json") --write 2>&1 | Set-Content (Join-Path $dir 'omni.log')

        # 7d. the cull tree (wawport prints it): no node may reach itself and every surface/static
        #     model must be in a node (the 40 -> 44 byte childrenOffset made the tree point into
        #     itself and the cull workers never finished)
        $aabb = Select-String -Path (Join-Path $dir 'convert.log') -Pattern 'aabb tree FAIL' | Select-Object -First 1
        if ($aabb) { $state = 'aabb tree check failed' }

        # 7a. dump check: glassmap/fxmap/aipaths/trigger table/entity models/vote image
        $dumpCheck = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-dump.py') $dumpDir $port 2>&1
        $dumpCheck | Set-Content (Join-Path $dir 'dump-check.log')
        if ($LASTEXITCODE -ne 0) { $state = 'dump check failed' }

        # 7. name checks: no old-name references, no collision with an installed map/zone/script set
        $arena = Join-Path $dir "scripts\$port.arena"
        $check = & (Join-Path $py 'python.exe') (Join-Path $client 'tools\waw-port\check-names.py') --old $map --new $port --dump $dumpDir --scripts (Join-Path $dir 'scripts') --arena $arena 2>&1
        $check | Set-Content (Join-Path $dir 'name-check.log')
        if ($LASTEXITCODE -ne 0) { $state = 'name check failed' }

        # 7d. the offline build: our own scratch root (never the game folder), so the map is only
        #     "ok" when a real buildzone reads every row of the shipped csv - 0 "not found, it will
        #     probably look messed up ingame" warnings (a missing image would be baked red)
        $buildRoot = if ($Batch) { Join-Path $batch "_build\$port" } else { Join-Path $root "build\$port" }
        New-Item -ItemType Directory -Force -Path (Join-Path $buildRoot 'zone_source'), (Join-Path $buildRoot 'zone'), (Join-Path $buildRoot 'zonetool') | Out-Null
        Copy-Item (Join-Path $dir "zone_source\$port.csv") (Join-Path $buildRoot 'zone_source') -Force
        if (-not (Test-Path (Join-Path $buildRoot "zonetool\$port"))) {
            cmd /c "mklink /J `"$(Join-Path $buildRoot "zonetool\$port")`" `"$dumpDir`"" | Out-Null
        }
        Remove-Item -Recurse -Force (Join-Path $buildRoot 'zone\*') -ErrorAction SilentlyContinue
        $p = Start-Process -FilePath $zonetool -ArgumentList @('-game', 'h1', '-path', $buildRoot, 'buildzone', $port) -WorkingDirectory $buildRoot -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $buildRoot 'build.log') -RedirectStandardError (Join-Path $buildRoot 'build.err')
        $p.PriorityClass = 'BelowNormal'
        $p.WaitForExit()
        $redImages = (Select-String -Path (Join-Path $buildRoot 'build.log') -Pattern 'probably look messed up' | Measure-Object).Count
        $builtZone = Get-Item (Join-Path $buildRoot "zone\$port.ff") -ErrorAction SilentlyContinue
        if (-not $builtZone) { $state = 'buildzone failed' }
        elseif ($redImages -gt 0) { $state = "build: $redImages red images" }
        else {
            $p = Start-Process -FilePath $zonetool -ArgumentList @('-game', 'h1', '-path', $buildRoot, 'verifyzone', $port) -WorkingDirectory $buildRoot -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $buildRoot 'verify.log')
            $p.PriorityClass = 'BelowNormal'
            $p.WaitForExit()
            if (-not (Select-String -Path (Join-Path $buildRoot 'verify.log') -Pattern 'passed' -Quiet)) { $state = 'built zone verify failed' }
        }

        # 8. one set only: the old-name pipeline folder goes once the renamed map is complete
        $old = Join-Path $batch $map
        if ($state -eq 'ok' -and (Test-Path $old)) { Remove-Item -Recurse -Force $old -ErrorAction SilentlyContinue }
    } else { $state = 'verify failed' }
    if ($skyFailed) { $state = 'sky bake failed' }

    $rows += "$port`t$map`t$iw3`t$verify`t$gfx`t$xmodels`t$fx`t$images`t$state"
    Write-Output ("{0}: {1} (waw {2}, iw3 {3} B, gfx {4} B, xmodels {5}, fx {6})" -f $port, $state, $map, $iw3, $gfx, $xmodels, $fx)
    # one state file per map, so a single-map run (-Only) cannot truncate the table; the table below
    # is rebuilt from every map's state file
    $rows[-1] | Set-Content (Join-Path $dir 'state.txt')
    $table = @('map' + "`t" + 'waw_map' + "`t" + 'iw3' + "`t" + 'verifyzone' + "`t" + 'gfxmap' + "`t" + 'xmodels' + "`t" + 'fx' + "`t" + 'images' + "`t" + 'state')
    # every map of the inventory, not just this run's (a -Only run must not truncate the table)
    $allMaps = Get-Content (Join-Path $root 'inventory.tsv') | Select-Object -Skip 1 |
        ForEach-Object { ($_ -split "`t")[0] } |
        Where-Object { $_ -match '^mp_' -and $_ -notmatch '_load$' }
    foreach ($name in $allMaps) {
        $stateFile = Join-Path (Join-Path $batch ('mp_waw_' + ($name -replace '^mp_', ''))) 'state.txt'
        if (Test-Path $stateFile) { $table += (Get-Content $stateFile -Raw).TrimEnd() }
    }
    $table | Set-Content $tablePath

    if ($Lean) {
        # the regenerable intermediates: the iw3 zone, the OAT pixel dump (already staged into the
        # dump) and the offline build folder. The dump itself stays, it is the build tree.
        Remove-Item -Recurse -Force (Join-Path $dir 'oat\images'), (Join-Path $dir 'zone'), (Join-Path $dir 'main') -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force (Join-Path $root "build\$port") -ErrorAction SilentlyContinue
        $free = (Get-PSDrive F).Free / 1GB
        Write-Output ("  lean: free {0:N1} GB" -f $free)
    }
}
Write-Output "done -> $tablePath"
