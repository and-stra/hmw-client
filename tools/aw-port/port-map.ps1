# Port one Advanced Warfare MP map to MWX (Q6 pipeline, mp_greenband as the reference).
#
#   powershell -File tools\aw-port\port-map.ps1 -Map mp_dam
#   ... -SkipDump        # the AW dump already exists in $AW\dump\<map>
#   ... -SkipBuild       # only re-deploy what is already built
#   ... -NoDeploy        # stop after the build
#
# Steps (docs\subsystems\ports\aw-maps.md, "Q6 pipeline"):
#   1. dumpmap h1 <map> in the AW install (x64-zt), wait for the folder to go quiet
#   2. copy the dump to GAME\zonetool\<map> (the build source)
#   3. x64zt generatecsv <map> -> GAME\zone_source\<map>.csv
#   4. write the H1 map GSC (FX + _load + compass + the AW main()'s patch clips)
#   5. x64zt buildzone <map> (no dash on the command!)
#   6. deploy <map>.ff/.pak to GAME\hmw-usermaps\<map> and remove them from GAME\zone
#   7. build <map>_load (the loadscreen: $levelbriefing/$levelbriefingcrossfade + the image)
#
# The map selection thumbnail needs the image+material in our mwx_ui zone (stage
# work\stage\mwx_ui\images|materials, then tools\zone\repack.ps1 -Zone mwx_ui -NoDump); this
# script prints what to copy there.
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [switch]$SkipDump,
    [switch]$SkipBuild,
    [switch]$NoDeploy,
    [switch]$NoCache,   # x64-zt -no_cache: the build cache can serve a rawfile the source has since replaced

    [string]$GameDir = '',
    [string]$AwDir = '',
    [string]$ClosureList = '',
    [int]$MaxImageSize = 0,
    [int]$DumpTimeoutMinutes = 60
)

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
if (Test-Path $pathsFile) {
    $paths = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if (-not $GameDir -and $paths.games.mwr_hmw) { $GameDir = $paths.games.mwr_hmw }
    if (-not $AwDir -and $paths.games.aw) { $AwDir = $paths.games.aw }
}
if (-not $GameDir) { throw 'no game dir (paths.json games.mwr_hmw or -GameDir)' }
if (-not $AwDir) { throw 'no AW dir (paths.json games.aw or -AwDir)' }

$tool = Join-Path $GameDir 'x64zt.exe'
$dump = Join-Path $AwDir "dump\$Map"
$source = Join-Path $GameDir "zonetool\$Map"
$usermap = Join-Path $GameDir "hmw-usermaps\$Map"
$logDir = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
# everything stays on F: (AGENTS.md) - no %TEMP% work dirs
$tempRoot = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tmp'

function Say($text) { Write-Host "[port] $text" }

function Invoke-DumpMap {
    $awTool = Join-Path $AwDir 'zonetool.exe'
    if (-not (Test-Path $awTool)) { throw "missing $awTool (copy the x64-zt release into the AW folder)" }
    $log = Join-Path $logDir "aw-dump-$Map.log"
    # Our x64-zt (8 Dec, F:\x64-zt build-s1: games h1 + s1, fixed S1 worldVertFormat order) is the
    # command-line tool: it reads the AW zones directly, no game start and no stdin console.
    $p = Start-Process -FilePath $awTool -ArgumentList "-game s1 dumpmap $Map --target h1" -WorkingDirectory $AwDir `
        -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle   # without the cached handle ExitCode stays empty after the exit
    if (-not $p.WaitForExit($DumpTimeoutMinutes * 60 * 1000)) { try { $p.Kill() } catch {}; throw "dumpmap $Map timed out ($log)" }
    if ($p.ExitCode -ne 0 -or -not (Select-String -Path $log -Pattern "Map `"$Map`" dumped" -Quiet)) { throw "dumpmap $Map exit $($p.ExitCode) ($log)" }
    if (-not (Test-Path $dump)) { throw "dumpmap produced no $dump (log $log)" }
    Say "dump: $((Get-ChildItem $dump -Recurse -File).Count) files, $([Math]::Round((Get-ChildItem $dump -Recurse -File | Measure-Object Length -Sum).Sum/1GB,2)) GB"
}

# generatecsv only works in the tool's console (unlike buildzone, it ignores the command-line form):
# start it, wait for "initialization complete", send the command, wait for the CSV to appear.
function Invoke-ZoneToolConsole([string]$command, [string]$expectFile, [string]$logName) {
    $log = Join-Path $logDir "aw-$logName.log"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $tool
    $psi.Arguments = '-unbuffered-io'
    $psi.WorkingDirectory = $GameDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    "started $($p.Id): $command (init wait 75 s)" | Out-File $log -Encoding UTF8
    Start-Sleep -Seconds 75
    $p.StandardInput.WriteLine($command)
    $p.StandardInput.Flush()
    "sent: $command" | Out-File $log -Append -Encoding UTF8
    $deadline = (Get-Date).AddMinutes(20)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
        if ($p.HasExited) { break }
        if (Test-Path $expectFile) { Start-Sleep -Seconds 3; break }
    }
    if (-not $p.HasExited) { $p.Kill() }
    ("--- stdout tail ---`n" + (($outTask.Result -split "`n" | Select-Object -Last 30) -join "`n") + `
        "`n--- stderr tail ---`n" + (($errTask.Result -split "`n" | Select-Object -Last 10) -join "`n")) | Out-File $log -Append -Encoding UTF8
}

function Invoke-ZoneTool([string]$argumentLine, [string]$logName, [string]$WorkingDirectory = '') {
    # one string, not a string[]: PowerShell splats an array argument into the remaining positional
    # parameters at some call sites (buildzone "$($Map)_load" bound as two arguments and failed).
    # -WorkingDirectory: x64zt writes its output relative to the process working directory, so a
    # caller that wants the dump somewhere else must move the tool, not the shell (Push-Location
    # does nothing to Start-Process -WorkingDirectory, AW-REBUILD-FIX step 2).
    $wd = if ($WorkingDirectory) { $WorkingDirectory } else { $GameDir }
    $log = Join-Path $logDir "aw-$logName.log"
    $p = Start-Process -FilePath $tool -ArgumentList $argumentLine -WorkingDirectory $wd -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    if (-not $p.WaitForExit(3600 * 1000)) { try { $p.Kill() } catch {}; throw "x64zt $argumentLine timed out ($log)" }
    $text = (Get-Content $log -Tail 30 -ErrorAction SilentlyContinue) -join "`n"
    if ($text -match 'could not be found') { throw "x64zt $argumentLine failed: $($text -replace '\s+', ' ')" }
    return $text
}

# PT-FIX-3 follow-up item 3: every output of the port is checked before it is deployed. A 0-byte
# .pak (mp_liberty, 9 Dec: the build wrote an empty pak and the client died with `Disc read error`)
# or a zone that does not verify is a hard stop, not a deploy.
function Assert-ZoneOutput([string]$zoneName, [string]$label, [switch]$NoPak) {
    $ff = Join-Path $GameDir "zone\$zoneName.ff"
    if (-not (Test-Path $ff)) { throw "$label`: build wrote no $zoneName.ff" }
    $ffLen = (Get-Item $ff).Length
    if ($ffLen -le 0) { throw "$label`: $zoneName.ff is empty" }
    if (-not $NoPak) {
        $pak = Join-Path $GameDir "zone\$zoneName.pak"
        if (-not (Test-Path $pak)) { throw "$label`: build wrote no $zoneName.pak (streamed images would fail at load)" }
        $pakLen = (Get-Item $pak).Length
        if ($pakLen -le 0) { throw "$label`: $zoneName.pak is empty (Disc read error at load)" }
        Say "checked: $zoneName.ff $([Math]::Round($ffLen/1MB,1)) MB + pak $([Math]::Round($pakLen/1MB,1)) MB"
    }
    else { Say "checked: $zoneName.ff $([Math]::Round($ffLen/1MB,1)) MB" }
    $verify = Invoke-ZoneTool "verifyzone $zoneName" "verify-$zoneName"
    if ($verify -notmatch 'passed') { throw "$label`: verifyzone $zoneName failed: $(($verify -replace '\s+', ' ').Trim())" }
    $listing = Join-Path $GameDir "asset_listing\h1\$zoneName.zone"
    if (Test-Path $listing) { Remove-Item $listing -Force }
    Invoke-ZoneTool "listzone $zoneName" "list-$zoneName" | Out-Null
    if (-not (Test-Path $listing) -or (Get-Item $listing).Length -le 0) { throw "$label`: listzone $zoneName wrote no asset list" }
    Say "verified: $zoneName (verifyzone passed, $((Get-Content $listing | Measure-Object).Count) listed assets)"

    # AW-REBUILD: a CSV row the build cannot resolve is dropped SILENTLY (no error in the log, the
    # zone simply lacks the asset; mp_sector17 12 Dec: 62 appended closure rows never reached the
    # zone). Every closure-type row of the CSV must be in the built zone, either with data or as the
    # reference stub the build writes for an asset the source does not carry ("type,,name") -
    # otherwise fail here. The stubs are listed so the caller can see what could not be shipped.
    $csvFile = Join-Path $GameDir "zone_source\$zoneName.csv"
    if (Test-Path $csvFile) {
        $listed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($line in [IO.File]::ReadLines($listing)) { if ($line) { [void]$listed.Add($line.Trim()) } }
        $dropped = New-Object System.Collections.Generic.List[string]
        $stubs = New-Object System.Collections.Generic.List[string]
        foreach ($line in [IO.File]::ReadLines($csvFile)) {
            $row = $line.Trim()
            if ($row -notmatch '^(xmodel|fx|material|image|sound|rawfile),') { continue }
            if ($listed.Contains($row)) { continue }
            $parts = $row -split ',', 2
            if ($listed.Contains("$($parts[0]),,$($parts[1])")) { $stubs.Add($row); continue }
            $dropped.Add($row)
        }
        if ($stubs.Count) { Say "reference-only rows (no data in the source, shipped as a name reference): $($stubs.Count): $(($stubs | Select-Object -First 6) -join ', ')" }
        if ($dropped.Count) {
            $head = ($dropped | Select-Object -First 8) -join ', '
            throw "$label`: the build dropped $($dropped.Count) CSV row(s) that are not in $zoneName.zone: $head$(if ($dropped.Count -gt 8) { ', ...' })"
        }
    }
}

# --- 4. the H1 map script (written before the build; the AW original is kept aside) -------------
# InvariantCulture: on a German Windows "-f" writes 27883,6 - a GSC syntax error that kept the whole map
# script from loading (no minimap, heli nodes, FX; 8 Dec)
function Format-Node($o) { [string]::Format([Globalization.CultureInfo]::InvariantCulture, "( {0}, {1}, {2} )", [Math]::Round([double]$o[0], 1), [Math]::Round([double]$o[1], 1), [Math]::Round([double]$o[2], 1)) }
function Format-NodeArray($list) { '[' + (($list | ForEach-Object { Format-Node $_ }) -join ', ') + ']' }

# the node origins for mwx_heli_path: the AW chopper path when the map has one, else a rectangle
# derived from the entity bounds (the "fallback to bounds" of the plan)
function Get-HeliNodes([string]$ents) {
    $py = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tools\python\python.exe'
    $data = $null
    if (Test-Path $ents) {
        $json = & $py (Join-Path $PSScriptRoot 'extract_map_data.py') $ents | ConvertFrom-Json
        $data = $json
    }
    $start = @(); $loop = @()
    if ($data -and $data.heli.start.Count -gt 0) {
        $start = $data.heli.start
        $loop = $data.heli.loop
        Say "heli path: AW chopper path ($($start.Count) start, $($loop.Count) loop)"
    } elseif ($data -and $data.bounds) {
        $b = $data.bounds
        $cx = ($b[0] + $b[3]) / 2; $cy = ($b[1] + $b[4]) / 2; $top = $b[5]
        $dx = ($b[3] - $b[0]) / 2; $dy = ($b[4] - $b[1]) / 2
        # parentheses: PowerShell binds the comma before - and *, so "a, b - c" fails (8 Dec)
        $start = @(@($cx, ($cy - $dy * 0.9), ($top + 800)), @($cx, ($cy + $dy * 0.9), ($top + 800)))
        $loop = @(@(($cx - $dx * 0.5), ($cy - $dy * 0.5), ($top + 600)), @(($cx + $dx * 0.5), ($cy - $dy * 0.5), ($top + 600)),
                  @(($cx + $dx * 0.5), ($cy + $dy * 0.5), ($top + 600)), @(($cx - $dx * 0.5), ($cy + $dy * 0.5), ($top + 600)))
        $center = @($cx, $cy, $top)
        Say "heli path: bounds fallback (no AW chopper path)"
    } else {
        Write-Warning 'no map ents / bounds - no heli nodes'
        return $null
    }
    $all = @($start) + @($loop)
    $cx = ($all | ForEach-Object { [double]$_[0] } | Measure-Object -Average).Average
    $cy = ($all | ForEach-Object { [double]$_[1] } | Measure-Object -Average).Average
    $center = @($cx, $cy, $loop[0][2])
    $leave = ,@((2 * $center[0] - $start[0][0]), (2 * $center[1] - $start[0][1]), $start[0][2])   # unary comma: @(@(x)) flattens to 3 nodes
    $crash = ,@($center[0], $center[1], $loop[0][2])
    return @{ start = $start; loop = $loop; leave = $leave; crash = $crash }
}

function Write-MapScript {
    $gsc = Join-Path $source "maps\mp\$Map.gsc"
    if (-not (Test-Path $gsc)) { Write-Warning "no $gsc - the CSV will not ship a map script"; return }
    $original = Join-Path (Split-Path -Parent $repo) "hmw-workspace\work\aw-gsc\$Map.gsc"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $original) | Out-Null
    if (-not (Test-Path $original)) { Copy-Item $gsc $original }
    $text = Get-Content $original -Raw
    $clips = [regex]::Matches($text, 'spawnpatchclip\s*\(\s*"([^"]+)"\s*,\s*\(\s*([^)]+?)\s*\)\s*,\s*\(\s*([^)]+?)\s*\)\s*\)')
    $heli = Get-HeliNodes (Join-Path $source "maps\mp\$Map.d3dbsp.ents")
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('// MWX: H1 map script (generated by tools\aw-port\port-map.ps1, see docs\subsystems\ports\aw-maps.md).')
    $lines.Add("// The AW main() is AW-only; the original is in work\aw-gsc\$Map.gsc. What the map needs in H1:")
    $lines.Add('// the FX tables, the H1 heli nodes (_helicopter::init asserts on them), the AW mode tags,')
    $lines.Add('// _load (spawn logic + gametype), the compass, and the runtime clips the AW main() spawned.')
    $lines.Add('// The helpers are inlined: a usermap zone rawfile cannot `#include mwx\...` (the include only')
    $lines.Add('// resolves for scripts loaded through the mod script path, not for the map zone rawfile).')
    $lines.Add('')
    $lines.Add('main()')
    $lines.Add('{')
    if (Test-Path (Join-Path $source "maps\createfx\${Map}_fx.gsc")) {
        $lines.Add([char]9 + "maps\createfx\${Map}_fx::main();")
    }
    if (Test-Path (Join-Path $source "maps\mp\${Map}_fx.gsc")) {
        $lines.Add([char]9 + "maps\mp\${Map}_fx::main();")
    }
    if ($heli) {
        $lines.Add([char]9 + ('mwx_heli_path( {0}, {1}, {2}, {3} );' -f (Format-NodeArray $heli.start), (Format-NodeArray $heli.loop), (Format-NodeArray $heli.leave), (Format-NodeArray $heli.crash)))
    }
    $lines.Add([char]9 + 'mwx_mode_tags();')
    $lines.Add([char]9 + 'maps\mp\_load::main();')
    # the factions come from the arena (allieschar/axischar below): the engine's in-match
    # getmapcustom() reads the 128-slot list, so no game["allies"] lines here (10 Dec).
    # the minimap material: AW names it compass_map_<loadname> except when the map was renamed
    # (mp_fracture ships compass_map_mp_cargoship2), so take the map's own json when the source has
    # one and fall back to the only compass_map_*.json of the dump otherwise
    $compassName = "compass_map_$Map"
    $compassAll = @(Get-ChildItem (Join-Path $source 'materials') -Recurse -File -Filter 'compass_map_*.json' -ErrorAction SilentlyContinue | Sort-Object Name)
    $compassHit = @($compassAll | Where-Object { $_.BaseName -eq $compassName } | Select-Object -First 1)
    if (-not $compassHit.Count) { $compassHit = @($compassAll | Select-Object -First 1) }
    if ($compassHit.Count) { $compassName = $compassHit[0].BaseName }
    $lines.Add([char]9 + "maps\mp\_compass::setupminimap( `"$compassName`" );")
    $lines.Add('')
    $lines.Add([char]9 + 'if ( !isdefined( level.airstrikeoverrides ) )')
    $lines.Add([char]9 + [char]9 + 'level.airstrikeoverrides = spawnstruct();')
    $lines.Add([char]9 + 'level.airstrikeoverrides.spawnheight = 2500;')
    $lines.Add('')
    if ($clips.Count -gt 0) {
        $lines.Add([char]9 + 'level thread mwx_patchclips();')
    }
    $lines.Add('}')
    if ($clips.Count -gt 0) {
        $lines.Add('')
        $lines.Add('mwx_patchclips()')
        $lines.Add('{')
        $lines.Add([char]9 + 'wait 0.05;')
        foreach ($c in $clips) {
            $lines.Add([char]9 + "maps\mp\_utility::spawnpatchclip( `"$($c.Groups[1].Value)`", ( $($c.Groups[2].Value) ), ( $($c.Groups[3].Value) ) );")
        }
        $lines.Add('}')
    }
    foreach ($helper in @('heli_path.gsc', 'mode_tags.gsc')) {
        $path = Join-Path (Join-Path $repo 'data\mwx\scripts') $helper
        if (-not (Test-Path $path)) { throw "missing helper $path" }
        $lines.Add('')
        foreach ($line in (Get-Content $path)) { $lines.Add($line) }
    }
    # AW fx/art scripts call helpers in the map script (mp_lab2_fx: maps\mp\mp_lab2::RotateMeshes).
    # The port's main() is minimal, so an unresolved call is a link error - and a script error during
    # the map load pulls the UI zones in and deadlocks the load (mp_lab2, 9 Dec). Emit an empty stub
    # for every helper the AW scripts reference.
    $defined = @('main', 'mwx_patchclips', 'mwx_heli_path', 'mwx_heli_nodes', 'mwx_mode_tags')
    $refs = @{}
    Get-ChildItem (Join-Path $source 'maps') -Recurse -Filter '*.gsc' -ErrorAction SilentlyContinue | ForEach-Object {
        $body = Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $body) { return }
        foreach ($m in [regex]::Matches($body, ('maps\\mp\\' + [regex]::Escape($Map) + '::([A-Za-z_][A-Za-z0-9_]*)'))) {
            $refs[$m.Groups[1].Value] = $true
        }
    }
    foreach ($name in ($refs.Keys | Sort-Object)) {
        if ($defined -contains $name) { continue }
        $lines.Add('')
        $lines.Add("// MWX: stub for the AW fx/art scripts (maps\mp\${Map}::$name)")
        $lines.Add("$name()")
        $lines.Add('{')
        $lines.Add('}')
    }
    # no BOM: the GSC compiler rejects a UTF-8 BOM ("bad token" at 1:1)
    [System.IO.File]::WriteAllText($gsc, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    # a syntax error does not stop the match, it silently drops the whole map script (8 Dec: decimal
    # commas from the German locale, all 12 maps without minimap/FX/heli nodes) - refuse to build it
    $bad = [regex]::Matches(($lines -join "`n"), '\(\s*-?\d+(?:\.\d+)?(?:\s*,\s*-?\d+(?:\.\d+)?){3,}\s*\)|\d,\d')
    if ($bad.Count -gt 0) { throw "map script ${gsc}: malformed numbers/vectors, e.g. '$($bad[0].Value)'" }
    Say "map script: $($clips.Count) patch clips from the AW main()"
}

# --- 7. the loadscreen zone --------------------------------------------------------------------
function Write-LoadZone {
    $load = Join-Path (Split-Path -Parent $source) "$($Map)_load"   # PS 5.1 Join-Path: two positionals only
    $load = [System.IO.Path]::GetFullPath($load)
    $reference = Join-Path $GameDir 'dump\mp_spark_load'      # a dumped community _load zone (templates)
    if (-not (Test-Path $reference)) { Write-Warning "no $reference - skipping the loadscreen zone"; return }
    $images = Get-ChildItem (Join-Path $source 'images') -Filter "*loadscreen*$Map*.h1Image" -ErrorAction SilentlyContinue
    if (-not $images) {
        # AW names a few loadscreens differently (mp_lab2 ships s1_loadscreen_mp_lab): fall back to
        # the only loadscreen image the dump carries
        $images = @(Get-ChildItem (Join-Path $source 'images') -Filter '*loadscreen*.h1Image' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch 'compass' })
    }
    if (-not $images) { Write-Warning "no loadscreen image in the dump - skipping the loadscreen zone"; return }
    New-Item -ItemType Directory -Force -Path "$load\images", "$load\materials", "$load\techsets" | Out-Null
    $imageName = "loadscreen_mp_$($Map -replace '^mp_', '')"
    Copy-Item $images[0].FullName (Join-Path "$load\images" "$imageName.h1Image") -Force
    $py = (Get-Content $pathsFile -Raw | ConvertFrom-Json).tools.python
    if (-not $py) { $py = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tools\python\python.exe' }
    & $py (Join-Path $PSScriptRoot 'rename_image.py') (Join-Path "$load\images" "$imageName.h1Image") $imageName
    foreach ($n in @('$levelbriefing', '$levelbriefingcrossfade')) {
        $c = Get-Content (Join-Path $reference "materials\$n.json") -Raw
        $c = $c -replace '"image": "[^"]+"', "`"image`": `"$imageName`""
        Set-Content -Path (Join-Path "$load\materials" "$n.json") -Value $c -Encoding UTF8 -NoNewline
    }
    Get-ChildItem (Join-Path $reference 'techsets') -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring((Join-Path $reference 'techsets').Length).TrimStart('\')
        $dst = Join-Path "$load\techsets" $rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
        Copy-Item $_.FullName $dst -Force
    }
    @('techset,,2d', 'material,,$victorybackdrop', 'material,,$defeatbackdrop', "image,$imageName",
        'material,$levelbriefing', 'material,$levelbriefingcrossfade') |
        Set-Content -Path (Join-Path $GameDir "zone_source\$($Map)_load.csv") -Encoding UTF8
    Invoke-ZoneTool "buildzone $($Map)_load" "build-$($Map)_load" | Out-Null
    Assert-ZoneOutput "$($Map)_load" 'loadscreen' -NoPak
    if ($NoDeploy) { return }
    Copy-Item (Join-Path $GameDir "zone\$($Map)_load.ff") $usermap -Force
    Remove-Item (Join-Path $GameDir "zone\$($Map)_load.ff") -Force
    Say "loadscreen zone: $Map`_load.ff"
}

# --- run ---------------------------------------------------------------------------------------
if (-not $SkipDump -and -not (Test-Path $dump) -and -not (Test-Path $source)) { Invoke-DumpMap }
if (Test-Path $dump) {
    # move, not copy (8 Dec): a map dump is ~4 GB and F: holds all 30 maps
    Say "move source -> $source"
    New-Item -ItemType Directory -Force -Path $source | Out-Null
    robocopy $dump $source /E /MOVE /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
}
if (-not (Test-Path $source)) { throw "no dump at $dump and no build source at $source" }

$csv = Join-Path $GameDir "zone_source\$Map.csv"
if (-not (Test-Path $csv)) {
    Invoke-ZoneTool "generatecsv $Map" "generatecsv-$Map" | Out-Null   # our x64-zt takes it on the command line
    if (-not (Test-Path $csv)) { throw "generatecsv wrote no $csv" }
}
# generatecsv skips the rumble rawfiles the map's FX/scriptables use; H1 then fails the load with
# "Could not load rumble info file [rumble/steady_rumble]" (torqued, 8 Dec)
$rows = @(Get-Content $csv)
foreach ($dir in @('rumble', 'rumble_graph')) {
    $root = Join-Path $source $dir
    if (-not (Test-Path $root)) { continue }
    foreach ($f in Get-ChildItem $root -Recurse -File) {
        $row = 'rawfile,' + ($dir + '/' + $f.FullName.Substring($root.Length).TrimStart('\')).Replace('\', '/')
        if ($rows -notcontains $row) { Add-Content -Path $csv -Value $row; Say "csv += $row" }
    }
}
Say "csv: $((Get-Content $csv).Count) rows"

# AW-CLOSURE-1: generatecsv only lists what the level itself references, so the models/fx/sounds
# the map's scripts spawn (turrets, destructible _dest models, vehicles, killstreak props, water/
# bubble fx) and everything they reference never reach the zone. check-map.ps1's closure check
# writes them to work\aw-closure\<map>.txt (A = the AW zone + its dump, B = our zone, C = the
# startup/H1 common zones, minus tools\aw-port\closure-exclusions.txt); append them after
# generatecsv like the rumble rows. The runtime-fallback section of that file is evidence only.
$closureFile = if ($ClosureList) { $ClosureList } else { Join-Path (Split-Path -Parent $repo) "hmw-workspace\work\aw-closure\$Map.txt" }
if (Test-Path $closureFile) {
    $rows = @(Get-Content $csv)
    $added = 0
    foreach ($line in [IO.File]::ReadLines($closureFile)) {
        $row = $line.Trim()
        if ($row -like '# runtime*') { break }
        if (-not $row -or $row.StartsWith('#')) { continue }
        if ($row -notmatch '^(xmodel|fx|material|image|sound|rawfile),') { continue }
        if ($rows -notcontains $row) {
            Add-Content -Path $csv -Value $row
            $rows += $row
            $added++
        }
    }
    Say "csv += $added closure rows ($closureFile)"
}
else { Write-Warning "no closure list at $closureFile - run check-map.ps1 -Map $Map first (the port then ships only what generatecsv found)" }

# AW copies of models that H1/HMW already load (viewmodel_base_viewhands, viewmodel_knife,
# weapon_parabolic_knife, tag_origin, fx shards): the map zone loads last, so its copy replaced the
# stock model, and a render worker read a null material in the remote killstreak views (torqued,
# 8 Dec). Without the file the build writes a name reference and the game keeps its stock model.
$stockModels = @{}
foreach ($z in @('common_mp', 'hmw_patch_common_mp', 'hmw_patch_code_post_gfx_mp', 'hmw_smg')) {
    $dir = Join-Path $GameDir "dump\$z\xmodel"
    if (Test-Path $dir) { Get-ChildItem $dir -Filter *.xmb | ForEach-Object { $stockModels[$_.BaseName] = $true } }
}
$aside = Join-Path (Split-Path -Parent $source) "$($Map)_stock_overrides\xmodel"
$moved = 0
foreach ($f in @(Get-ChildItem (Join-Path $source 'xmodel') -Filter *.xmb -ErrorAction SilentlyContinue)) {
    if ($stockModels.ContainsKey($f.BaseName)) {
        New-Item -ItemType Directory -Force -Path $aside | Out-Null
        Move-Item $f.FullName (Join-Path $aside $f.Name) -Force
        $moved++
    }
}
if ($moved) { Say "stock models kept: $moved AW copies moved to $aside" }

# The AW "care_package" script_models (HMW's _airdrop reads them for the crate collision) use the AW
# pod model, which H1 does not have: the entity got the default model (tag_origin, 1 surface) with
# the lighting indices of the 3-surface pod, and a render worker crashed on the null material of
# surface 2 (torqued, every streak that showed the far map, 8 Dec). Use HMW's crate model and drop
# the AW lighting indices.
$entsFile = Join-Path $source "maps\mp\$Map.d3dbsp.ents"
if (Test-Path $entsFile) {
    $ents = [IO.File]::ReadAllText($entsFile)
    $fixed = [regex]::Replace($ents, '\{[^{}]*"targetname" "care_package"[^{}]*\}', {
        param($m)
        $b = $m.Value -replace '"model" "[^"]*"', '"model" "com_plasticcase_friendly"'
        $b -replace '"ltindices" "[^"]*"\r?\n', ''
    })
    if ($fixed -ne $ents) {
        [IO.File]::WriteAllText($entsFile, $fixed)
        Say "care_package entities: model com_plasticcase_friendly"
    }
    $known = @{}
    foreach ($n in $stockModels.Keys) { $known[$n] = $true }
    Get-ChildItem (Join-Path $source 'xmodel') -Filter *.xmb -ErrorAction SilentlyContinue | ForEach-Object { $known[$_.BaseName] = $true }
    # a model the client loads anyway (startup zones + H1/HMW common zones) needs no copy in the map
    # zone - the entity stays. Without this the flag entities went with prop_flag_neutral/com_cellphone_on
    # when GAME\dump\common_mp was gone (dom lost, 12 Dec).
    $loadedZones = @('common', 'common_mp', 'common_core_mp', 'common_depot_mp', 'common_bots_mp', 'common_wet_mp',
        'code_post_gfx', 'code_post_gfx_mp', 'ui', 'ui_mp', 'patch_common_mp', 'patch_common_core_mp', 'patch_common_depot_mp',
        'patch_code_post_gfx_mp', 'patch_ui_mp', 'techsets_common_mp', 'techsets_common_core_mp', 'techsets_common_depot_mp',
        'hmw_patch_common_mp', 'hmw_patch_code_post_gfx_mp', 'hmw_patch_ui_mp', 'hmw_pre_gfx', 'hmw_files', 'hmw_post_gfx',
        'hmw_common', 'hmw_killstreak', 'hmw_shotgun', 'hmw_rangers', 'hmw_ar1', 'hmw_smg', 'hmw_dlc_killstreaks',
        'hmw_nightshade', 'hmw_attachments', 'hmw_dlc_factions', 'mwx_ui', 'mwx_gameplay', 'mwx_attachments',
        'mwx_mw2_rifles', 'mwx_mw2_smg_lmg_sniper', 'mwx_mw2_secondaries', 'mwx_weapons', 'mwx_factions')
    foreach ($z in $loadedZones) {
        $file = Join-Path $GameDir "asset_listing\h1\$z.zone"
        if (-not (Test-Path $file)) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            if ($line -notmatch '^xmodel,') { continue }
            $n = $line.Substring(7)
            if ($n.StartsWith(',')) { $n = $n.Substring(1) }
            if ($n) { $known[$n] = $true }
        }
    }
    $missing = @([regex]::Matches($fixed, '"model" "([A-Za-z][^"]*)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique |
        Where-Object { -not $known.ContainsKey($_) -and $_ -ne 'com_plasticcase_friendly' })
    if ($missing.Count) { Write-Warning "entity models with no model in the build: $($missing -join ', ')" }

    # An AW entity model we do not have (9 Dec, user): use a stock equivalent when there is one,
    # otherwise remove the entity - the port's minimal H1 script references no props by targetname,
    # so a removed prop costs nothing, while a missing model breaks the map's model precache.
    $replaceModel = @{
        'vehicle_drop_pod'               = 'com_plasticcase_friendly' # HMW's _airdrop crate
        'orbital_carepackage_pod_01_ai'  = 'com_plasticcase_friendly'
    }
    $changed = $false
    foreach ($m in $missing) {
        if ($replaceModel.ContainsKey($m)) {
            $to = $replaceModel[$m]
            $fixed = [regex]::Replace($fixed, ('\{[^{}]*"model" "' + [regex]::Escape($m) + '"[^{}]*\}'), { param($b) $b.Value -replace ('"model" "' + [regex]::Escape($m) + '"'), ('"model" "' + $to + '"') })
            $changed = $true
            Say "entity model $m -> $to"
        }
        else {
            $fixed = [regex]::Replace($fixed, ('\{[^{}]*"model" "' + [regex]::Escape($m) + '"[^{}]*\}'), '')
            $changed = $true
            Say "entity model ${m}: no equivalent, entity removed"
        }
    }
    if ($changed) {
        [IO.File]::WriteAllText($entsFile, $fixed)
    }

    # SIDE-FIX-3 (22 Dec): the spawn list H1 reads (x64zt h1 map_ents::parse_spawn_list). The AW
    # converters write none, and the hand-written list kept AW's mp_cha_spawn_* classnames, which
    # H1 has no mode for. tools\zone\spawnlist.py keeps the H1 set (mp_dm_spawn, mp_dom_spawn,
    # mp_twar_spawn, ...) and renames the modes H1 has under another name.
    Say 'spawn list: H1 classnames'
    $spawnPy = ''
    $pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
    if (Test-Path $pathsFile) { $spawnPy = (Get-Content $pathsFile -Raw | ConvertFrom-Json).tools.python }
    if (-not $spawnPy) { $spawnPy = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tools\python\python.exe' }
    & $spawnPy (Join-Path (Split-Path -Parent $PSScriptRoot) 'zone\spawnlist.py') $entsFile 2>&1 |
        ForEach-Object { "   $_" }
    if ($LASTEXITCODE -ne 0) { throw 'tools\zone\spawnlist.py failed' }
}

# AW misc_turret weapons (mp_dam: turret_minigun_mp, mp_refraction: refraction_turret_mp) are not H1
# weapons: the server drops to the menu with 'Bad weaponinfo "<name>". It likely needs to be precached
# in script.' Use Backlot's SAW turret (user's choice, 8 Dec): swap the entity keys and build the
# turret's weapon, model, anims, icon and sounds from mp_backlot into the map.
$awTurrets = @{ 'turret_minigun_mp' = $true; 'refraction_turret_mp' = $true }
if ((Test-Path $entsFile) -and ([IO.File]::ReadAllText($entsFile) -match '"weaponinfo" "([^"]+)"') -and $awTurrets.ContainsKey($Matches[1])) {
    $ents = [IO.File]::ReadAllText($entsFile)
    $ents = [regex]::Replace($ents, '\{[^{}]*"classname" "misc_turret"[^{}]*\}', {
        param($m)
        $b = $m.Value -replace '"weaponinfo" "[^"]*"', '"weaponinfo" "saw_bipod_crouch_mp"'
        $b = $b -replace '"model" "[^"]*"', '"model" "weapon_saw_MG_setup"'
        $b -replace '"ltindices" "[^"]*"\r?\n', ''
    })
    [IO.File]::WriteAllText($entsFile, $ents)
    $turretAssets = @(
        'weapon saw_bipod_crouch_mp', 'xmodel weapon_saw_mg_setup',
        'xmodelsurfs wpn_h1_turret_m249_lod0100', 'xmodelsurfs wpn_h1_turret_m249_lod1100', 'xmodelsurfs wpn_h1_turret_m249_lod2100',
        'xanim h1_wpn_turret_m249saw_idle', 'xanim h1_wpn_turret_m249saw_fire', 'image h1_weaponicons_m249saw_mounted',
        'sound weap_m249saw_turret_fire_plr', 'sound weap_m249saw_turret_fire_npc_mid', 'sound weap_m249saw_turret_fire_npc_far',
        'sound h1_wep_M249_trt_fire_lp', 'sound h1_wep_M249_trt_fire_tl', 'sound weap_special_turret',
        'sound weap_m249saw_fire_npc', 'sound weap_saw_fire_npc_far', 'sound weap_saw_fire_npc_tail')
    $work = Join-Path $tempRoot 'aw-port-turret'
    if (Test-Path $work) { Remove-Item -Recurse -Force $work }
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    foreach ($a in $turretAssets) {
        $p = Start-Process -FilePath $tool -ArgumentList "-game h1 -path `"$GameDir`" dumpasset $a mp_backlot" -WorkingDirectory $work `
            -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $work 'dump.log') -RedirectStandardError (Join-Path $work 'dump.err')
        $p.WaitForExit()
        if (-not (Select-String -Path (Join-Path $work 'dump.log') -Pattern 'dumped to' -Quiet)) { throw "turret: dumpasset $a mp_backlot failed" }
        $row = $a -replace ' ', ','
        if (@(Get-Content $csv) -notcontains $row) { Add-Content -Path $csv -Value $row }
    }
    Copy-Item (Join-Path $work 'dump\assets\*') $source -Recurse -Force
    Remove-Item -Recurse -Force $work
    Say "misc_turret: Backlot SAW turret (saw_bipod_crouch_mp), $($turretAssets.Count) assets from mp_backlot"
}

if (-not $SkipBuild) {
    # AW-REBUILD: the 1024 px image cap (x64-zt -max_image_size on the h1 build path, 854d17ff)
    $imageCap = if ($MaxImageSize -gt 0) { " -max_image_size $MaxImageSize" } else { '' }
    $toolInfo = Get-Item $tool
    Say "x64zt: $($toolInfo.LastWriteTime.ToString('yyyy-MM-dd HH:mm')) $($toolInfo.Length) bytes"
    Write-MapScript
    # HMW's hmw_patch_common_mp ships rawfile maps/mp/mp_bigben2.gsc as an EMPTY stub. It loads before
    # the map zone and wins, the client compiles nothing and the engine runs an empty default script
    # (no minimap/FX/heli nodes, no error logged; 8 Dec). The client reads loose files first, so a map
    # whose script name HMW already ships gets our script as data\mwx\maps\mp\<map>.gsc (deployed to
    # GAME\mwx by the client build's mirror; copied here too so the map works right away).
    # an existing loose copy (from an earlier port) wins over the zone at load time, so refresh it too:
    # mp_urban/mp_terrace kept a stale copy of the AW original map script and failed to link
    # (mp_terrace: `unknown script maps/mp/_water`, 13 Dec)
    $looseExists = (Test-Path (Join-Path $repo "data\mwx\maps\mp\$Map.gsc")) -or (Test-Path (Join-Path $GameDir "mwx\maps\mp\$Map.gsc"))
    if ((Test-Path (Join-Path $GameDir "dump\hmw_patch_common_mp\maps\mp\$Map.gsc")) -or $looseExists) {
        $gscSrc = Join-Path $source "maps\mp\$Map.gsc"
        foreach ($dir in @((Join-Path $repo 'data\mwx\maps\mp'), (Join-Path $GameDir 'mwx\maps\mp'))) {
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Copy-Item $gscSrc (Join-Path $dir "$Map.gsc") -Force
        }
        Say "map script shadowed by HMW's zone: loose copy in data\mwx\maps\mp\$Map.gsc"
    }
    $cacheFlag = if ($NoCache) { ' -no_cache' } else { '' }
    # AW scripts `#include maps\mp\_utility`, which no H1/HMW zone ships (checked: no zone lists it):
    # the map script then fails to compile with a link error (mp_lab2: "unknown script
    # maps/mp/gametypes/common_bomb_gameobject" while linking setupholograms, 13 Dec). The ported
    # scripts use no function from it, so drop the include from the scripts we ship.
    Get-ChildItem (Join-Path $source 'maps') -Recurse -Filter '*.gsc' -ErrorAction SilentlyContinue | ForEach-Object {
        $text = [IO.File]::ReadAllText($_.FullName)
        if ($text -match '(?m)^\s*#include\s+maps\\mp\\_utility\s*;') {
            $stripped = [regex]::Replace($text, '(?m)^\s*#include\s+maps\\mp\\_utility\s*;\r?\n', '')
            [IO.File]::WriteAllText($_.FullName, $stripped)
            Say "include dropped: maps\mp\_utility ($($_.Directory.Name)\$($_.Name))"
        }
    }
    # AW-LAST: mp_lab2_fx's hologram loop is map-event art (removed by decision, 12 Dec) and its
    # spawnfx/triggerFX helpers are defined only in H1's common_bomb_gameobject, which no loaded zone
    # ships: the unresolved reference failed the whole mp_lab2_fx link, so lab2's map script (and
    # mwx_mode_tags) never ran (koth then aborted in setupradios). Drop the loop from the shipped
    # script; a lab2 rebuild keeps the fix.
    $lab2Fx = Join-Path $source 'maps\mp\mp_lab2_fx.gsc'
    if ($Map -eq 'mp_lab2' -and (Test-Path $lab2Fx)) {
        $text = [IO.File]::ReadAllText($lab2Fx)
        $text = [regex]::Replace($text, '(?m)^\s*thread\s+setupHolograms\(\)\s*;\s*\r?\n', '')
        $text = [regex]::Replace($text, '(?ms)^setupHolograms\(\)\s*\{.*?^\}\r?\n', "// setupHolograms dropped: spawnfx/triggerFX live in H1's common_bomb_gameobject (not loaded), map-event art removed`r`n")
        [IO.File]::WriteAllText($lab2Fx, $text)
        Say 'lab2_fx: hologram loop dropped (spawnfx/triggerFX unresolved)'
    }
    Invoke-ZoneTool "buildzone $Map$imageCap$cacheFlag" "build-$Map" | Out-Null
    $ff = Join-Path $GameDir "zone\$Map.ff"
    if (-not (Test-Path $ff)) { throw "build wrote no $ff" }
    Say "built: $([Math]::Round((Get-Item $ff).Length/1MB,1)) MB ff$(if ($MaxImageSize) { " (images capped at $MaxImageSize)" })"
    # AW-REBUILD: prove the cap ran. The build logs one "Limited image" line per capped image; with
    # 0 lines the map must not carry an image over the cap, so the largest streamed image of the
    # source is compared with the same image in the built zone (a capped image is much smaller).
    if ($MaxImageSize -gt 0) {
        $buildLog = Join-Path $logDir "aw-build-$Map.log"
        $limited = 0
        if (Test-Path $buildLog) { $limited = @(Select-String -Path $buildLog -Pattern 'Limited image' -SimpleMatch).Count }
        Say "image cap $MaxImageSize`: $limited image(s) limited"
        if ($limited -eq 0) {
            $streams = Join-Path $source 'streamed_images'
            $biggest = $null; $biggestBytes = 0
            if (Test-Path $streams) {
                $groups = @{}
                foreach ($f in Get-ChildItem $streams -File -Filter '*.pixels') {
                    $n = $f.BaseName -replace '_stream\d+$', ''
                    $groups[$n] = [int64]$groups[$n] + $f.Length
                }
                foreach ($k in $groups.Keys) { if ($groups[$k] -gt $biggestBytes) { $biggestBytes = $groups[$k]; $biggest = $k } }
            }
            if (-not $biggest) { Say 'image cap: no streamed image in the source - nothing to prove' }
            else {
                $probe = Join-Path $tempRoot "aw-cap-probe-$Map"
                if (Test-Path $probe) { Remove-Item -Recurse -Force $probe }
                New-Item -ItemType Directory -Force -Path $probe | Out-Null
                # the probe dump must land in $probe: give x64zt $probe as its working directory (a
                # Push-Location around Start-Process changed nothing and the dump went to GAME\dump,
                # so builtBytes was 0 and every cap "proved")
                Invoke-ZoneTool "dumpasset image $biggest `"$ff`"" "capprobe-$Map" $probe | Out-Null
                $dumped = @(Get-ChildItem $probe -Recurse -File -Filter ($biggest + '_stream*.pixels') -ErrorAction SilentlyContinue)
                $builtBytes = [int64](($dumped | ForEach-Object { $_.Length } | Measure-Object -Sum).Sum)
                if (-not $dumped.Count -or $builtBytes -le 0) {
                    throw "image cap $MaxImageSize unproven: the probe dump of $biggest wrote no .pixels under $probe"
                }
                Remove-Item -Recurse -Force $probe -ErrorAction SilentlyContinue
                if ($builtBytes -ge $biggestBytes) {
                    throw "image cap $MaxImageSize did not apply: 0 images limited and the largest image $biggest is $builtBytes bytes in the zone (source $biggestBytes)"
                }
                Say "image cap proven: $biggest $biggestBytes -> $builtBytes bytes (largest source image, now within the cap)"
            }
        }
    }
    Assert-ZoneOutput $Map 'map'
}

if ($NoDeploy) { return }

# 6. deploy as a usermap - the zone MUST leave GAME\zone (a zone there counts as a stock map and
# usermap_exists() returns false, so the AW tab never lists it)
New-Item -ItemType Directory -Force -Path $usermap | Out-Null
foreach ($ext in @('ff', 'pak')) {
    $src = Join-Path $GameDir "zone\$Map.$ext"
    if (Test-Path $src) { Copy-Item $src (Join-Path $usermap "$Map.$ext") -Force; Remove-Item $src -Force }
}
# Texts are AW's own localize keys; the client supplies them (src/client/component/aw_map_strings.cpp),
# so the menus and the loading screen show "Atlas Gorge", not "mp_dam". A new map needs its two strings there.
$key = ($Map -replace '^mp_', '').ToUpperInvariant()
$arena = Join-Path $usermap "$Map.arena"
# D0: the arena lists only the modes mwx implements (data\mwx\ui_scripts\gamemodes\__init__.lua
# Standard + Party). koth only when the map ships >= 2 hq_hardpoint radios OR >= 2 hp zone centres
# (mwx_mode_tags() spawns a radio + trigger_radius on each centre then, A1); hp/sd/sab/dom/ph need
# entities, everything else needs none.
$modes = @('dm', 'war', 'sd', 'dom', 'conf', 'sab', 'hp', 'dz',
    'infect', 'gun', 'slasher', 'rpg', 'oic', 'aon', 'cranked', 'sharpshooter', 'reinforce',
    'srescue', 'mugger', 'arena', 'gunfight', 'gridiron', 'hunted', 'ph', 'mprops', 'sas')
$entsFile = Join-Path $source "maps\mp\$Map.d3dbsp.ents"
if (Test-Path $entsFile) {
    $entsText = [IO.File]::ReadAllText($entsFile)
    $radios = ([regex]::Matches($entsText, '"targetname"\s+"hq_hardpoint"')).Count
    $centres = ([regex]::Matches($entsText, '"targetname"\s+"hp_zone_center"')).Count
    if ($radios -ge 2 -or $centres -ge 2) {
        $modes = @('dm', 'war', 'sd', 'dom', 'conf', 'sab', 'koth', 'hp', 'dz') + $modes[8..($modes.Count - 1)]
    }
}
$modeLine = '    gametype    "' + ($modes -join ' ') + '"'
if (-not (Test-Path $arena) -or (Select-String -Path $arena -Pattern "longname\s+`"$Map`"" -Quiet)) {
    @(
        '{',
        "    map         `"$Map`"",
        "    longname    `"MPUI_$key`"",
        $modeLine,
        "    description `"MPUI_DESC_MAP_$key`"",
        "    mapimage    `"loadscreen_mp_$($Map -replace '^mp_', '')`"",
        '    mapoverlay  "compass_overlay_map_blank"',
        # X19 (10 Dec): the AW factions; the client adds their mp/factiontable.csv rows (atlas =
        # delta, sentinel = gign) so the emblem/head icon/materials resolve.
        '    allieschar  "atlas"',
        '    axischar    "sentinel"',
        '    environment "urban"',
        '    mappack     "0"',
        '}'
    ) | Set-Content -Path $arena -Encoding ASCII
}
Write-LoadZone
Say "deployed to ${usermap}: $((Get-ChildItem $usermap | ForEach-Object { $_.Name }) -join ', ')"
Say "map selection card: copy $(Join-Path $source 'images') loadscreen image (renamed) + a material to work\stage\mwx_ui, then tools\zone\repack.ps1 -Zone mwx_ui -NoDump"






