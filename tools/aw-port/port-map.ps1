# Port one Advanced Warfare MP map to MWX (Q6 pipeline, mp_greenband as the reference).
#
#   powershell -File tools\aw-port\port-map.ps1 -Map mp_dam
#   ... -SkipDump        # the AW dump already exists in $AW\dump\<map>
#   ... -SkipBuild       # only re-deploy what is already built
#   ... -NoDeploy        # stop after the build
#
# Steps (docs\guides\aw-maps.md, "Q6 pipeline"):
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
    [string]$GameDir = '',
    [string]$AwDir = '',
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

function Say($text) { Write-Host "[port] $text" }

function Invoke-DumpMap {
    $awTool = Join-Path $AwDir 'zonetool.exe'
    if (-not (Test-Path $awTool)) { throw "missing $awTool (copy the x64-zt release into the AW folder)" }
    $log = Join-Path $logDir "aw-dump-$Map.log"
    # Read the tool's stdout line by line (not "size unchanged for 150 s": converting the map's
    # gfx_world can run for minutes without writing a byte and killed mp_dam's dump mid-zone).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $awTool
    $psi.Arguments = '-unbuffered-io'
    $psi.WorkingDirectory = $AwDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    "started $($p.Id): dumpmap h1 $Map" | Out-File $log -Encoding UTF8
    Start-Sleep -Seconds 80          # the tool drops commands sent before "initialization complete"
    $p.StandardInput.WriteLine("dumpmap h1 $Map")
    $p.StandardInput.Flush()
    $deadline = (Get-Date).AddMinutes($DumpTimeoutMinutes)
    $done = $false
    while ((Get-Date) -lt $deadline -and -not $done) {
        $line = $p.StandardOutput.ReadLine()
        if ($null -eq $line) { if ($p.HasExited) { break }; Start-Sleep -Milliseconds 200; continue }
        Add-Content -Path $log -Value $line
        if ($line -match "Map `"$Map`" dumped") { $done = $true }
    }
    if (-not $p.HasExited) { try { $p.Kill() } catch {} }
    ($errTask.Result) | Out-File "$log.err" -Encoding UTF8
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

function Invoke-ZoneTool([string]$argumentLine, [string]$logName) {
    # one string, not a string[]: PowerShell splats an array argument into the remaining positional
    # parameters at some call sites (buildzone "$($Map)_load" bound as two arguments and failed).
    $log = Join-Path $logDir "aw-$logName.log"
    $p = Start-Process -FilePath $tool -ArgumentList $argumentLine -WorkingDirectory $GameDir -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    if (-not $p.WaitForExit(3600 * 1000)) { try { $p.Kill() } catch {}; throw "x64zt $argumentLine timed out ($log)" }
    $text = (Get-Content $log -Tail 30 -ErrorAction SilentlyContinue) -join "`n"
    if ($text -match 'could not be found') { throw "x64zt $argumentLine failed: $($text -replace '\s+', ' ')" }
    return $text
}

# --- 4. the H1 map script (written before the build; the AW original is kept aside) -------------
function Format-Node($o) { "( {0}, {1}, {2} )" -f [Math]::Round([double]$o[0], 1), [Math]::Round([double]$o[1], 1), [Math]::Round([double]$o[2], 1) }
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
        $start = @(@($cx, $cy - $dy * 0.9, $top + 800), @($cx, $cy + $dy * 0.9, $top + 800))
        $loop = @(@($cx - $dx * 0.5, $cy - $dy * 0.5, $top + 600), @($cx + $dx * 0.5, $cy - $dy * 0.5, $top + 600),
                  @($cx + $dx * 0.5, $cy + $dy * 0.5, $top + 600), @($cx - $dx * 0.5, $cy + $dy * 0.5, $top + 600))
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
    $leave = @(@((2 * $center[0] - $start[0][0]), (2 * $center[1] - $start[0][1]), $start[0][2]))
    $crash = @(@($center[0], $center[1], $loop[0][2]))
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
    $lines.Add('// MWX: H1 map script (generated by tools\aw-port\port-map.ps1, see docs\guides\aw-maps.md).')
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
    $lines.Add([char]9 + 'maps\mp\_load::main();')
    $lines.Add([char]9 + "maps\mp\_compass::setupminimap( `"compass_map_$Map`" );")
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
    # no BOM: the GSC compiler rejects a UTF-8 BOM ("bad token" at 1:1)
    [System.IO.File]::WriteAllText($gsc, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    Say "map script: $($clips.Count) patch clips from the AW main()"
}

# --- 7. the loadscreen zone --------------------------------------------------------------------
function Write-LoadZone {
    $load = Join-Path $source '..' "$($Map)_load"
    $load = [System.IO.Path]::GetFullPath($load)
    $reference = Join-Path $GameDir 'dump\mp_spark_load'      # a dumped community _load zone (templates)
    if (-not (Test-Path $reference)) { Write-Warning "no $reference - skipping the loadscreen zone"; return }
    $images = Get-ChildItem (Join-Path $source 'images') -Filter "*loadscreen*$Map*.h1Image" -ErrorAction SilentlyContinue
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
    if ($NoDeploy) { return }
    Copy-Item (Join-Path $GameDir "zone\$($Map)_load.ff") $usermap -Force
    Remove-Item (Join-Path $GameDir "zone\$($Map)_load.ff") -Force
    Say "loadscreen zone: $Map`_load.ff"
}

# --- run ---------------------------------------------------------------------------------------
if (-not $SkipDump -and -not (Test-Path $dump)) { Invoke-DumpMap }
if (-not (Test-Path $dump)) { throw "no dump at $dump (use -SkipDump only when it exists)" }

Say "copy source -> $source"
New-Item -ItemType Directory -Force -Path $source | Out-Null
robocopy $dump $source /E /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null

$csv = Join-Path $GameDir "zone_source\$Map.csv"
if (-not (Test-Path $csv)) {
    Invoke-ZoneToolConsole "generatecsv $Map" $csv "generatecsv-$Map"
    if (-not (Test-Path $csv)) { throw "generatecsv wrote no $csv" }
}
Say "csv: $((Get-Content $csv).Count) rows"

if (-not $SkipBuild) {
    Write-MapScript
    Invoke-ZoneTool "buildzone $Map" "build-$Map" | Out-Null
    $ff = Join-Path $GameDir "zone\$Map.ff"
    if (-not (Test-Path $ff)) { throw "build wrote no $ff" }
    Say "built: $([Math]::Round((Get-Item $ff).Length/1MB,1)) MB ff"
}

if ($NoDeploy) { return }

# 6. deploy as a usermap - the zone MUST leave GAME\zone (a zone there counts as a stock map and
# usermap_exists() returns false, so the AW tab never lists it)
New-Item -ItemType Directory -Force -Path $usermap | Out-Null
foreach ($ext in @('ff', 'pak')) {
    $src = Join-Path $GameDir "zone\$Map.$ext"
    if (Test-Path $src) { Copy-Item $src (Join-Path $usermap "$Map.$ext") -Force; Remove-Item $src -Force }
}
$arena = Join-Path $usermap "$Map.arena"
if (-not (Test-Path $arena)) {
    @(
        '{',
        "    map         `"$Map`"",
        "    longname    `"$Map`"",
        '    gametype    "dm war dom conf sd hp sr twar infect ball"',
        '    description "Advanced Warfare"',
        "    mapimage    `"loadscreen_mp_$($Map -replace '^mp_', '')`"",
        '    mapoverlay  "compass_overlay_map_blank"',
        '    allieschar  "marines"',
        '    axischar    "opfor"',
        '    environment "urban"',
        '    mappack     "0"',
        '}'
    ) | Set-Content -Path $arena -Encoding UTF8
}
Write-LoadZone
Say "deployed to ${usermap}: $((Get-ChildItem $usermap | ForEach-Object { $_.Name }) -join ', ')"
Say "map selection card: copy $(Join-Path $source 'images') loadscreen image (renamed) + a material to work\stage\mwx_ui, then tools\zone\repack.ps1 -Zone mwx_ui -NoDump"



