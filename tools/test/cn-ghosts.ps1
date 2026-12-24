# cn-ghosts - CLEAN-DAY: the Ghosts pilot (READY-GHOSTS-1 section 1), right after row 1.
#
#   powershell -File tools\test\cn-ghosts.ps1 [-Port 27294] [-Minutes 5]
#
# Copies GAME\hmw-usermaps\mp_strikezone\{ff,pak,arena} + the three loose scripts of branch
# ghosts-pilot into GAME\mwx\maps, then: fresh start, war + 8 bots for $Minutes, the four
# setviewpos views with a picture each, then dom and sd. Crash = dump path + the last zone line.
# Afterwards the map folder goes to work\ghosts\tested and the loose scripts come out again.
param(
    [int]$Port = 27294,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "F:\hmw-workspace\handoff\RESULT-GHOSTS-1.md",
    [int]$Minutes = 5,
    [string]$Shots = "F:\hmw-workspace\reports\CN\ghosts"
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent), $Shots | Out-Null

$src = "F:\hmw-workspace\work\ghosts\build\mp_strikezone\zone"
$mapDir = Join-Path $GameDir "hmw-usermaps\mp_strikezone"
$client = "F:\hmw-client-ghosts\data\mwx\maps"
$loose = @(
    @{ from = "$client\mp\mp_strikezone.gsc"; to = (Join-Path $GameDir "mwx\maps\mp\mp_strikezone.gsc") },
    @{ from = "$client\mp\mp_strikezone_fx.gsc"; to = (Join-Path $GameDir "mwx\maps\mp\mp_strikezone_fx.gsc") },
    @{ from = "$client\createfx\mp_strikezone_fx.gsc"; to = (Join-Path $GameDir "mwx\maps\createfx\mp_strikezone_fx.gsc") }
)

$log = New-Object System.Collections.Generic.List[string]
function Line($t) { $log.Add($t); Write-Host $t }
function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 12 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return $null }
}
function Menu { return (Rpc "ui_snapshot" @{} 20).result.menu }
function Shot([string]$name) { $p = Join-Path $Shots $name; Rpc "screenshot" @{ path = $p } 30 | Out-Null; return $p }
function Dismiss {
    $sn = (Rpc "ui_snapshot").result
    if ($sn.elements -and @($sn.elements | Where-Object { $_.id -eq "yes_button_id" }).Count -gt 0) { Rpc "ui_click" @{ id = "yes_button_id"; wait = $false } | Out-Null; Start-Sleep -Seconds 2 }
}
function Start-Match([string]$gt) {
    Rpc "command" @{ command = "g_gametype $gt" } | Out-Null
    Rpc "command" @{ command = "map mp_strikezone" } | Out-Null
    for ($i = 0; $i -lt 90; $i++) {
        Start-Sleep -Seconds 2
        $s = Rpc "status" @{} 5
        if ($s.result -and $s.result.in_game -and $s.result.map -eq "mp_strikezone") { return $true }
        if (-not $s.result) { return $false }  # process gone
    }
    return $false
}

# --- copy the pilot in --------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $mapDir, (Split-Path $loose[0].to), (Split-Path $loose[2].to) | Out-Null
foreach ($f in @("mp_strikezone.ff", "mp_strikezone.pak")) {
    Copy-Item (Join-Path $src $f) (Join-Path $mapDir $f) -Force
}
Copy-Item "F:\hmw-workspace\work\ghosts\mp_strikezone.arena" (Join-Path $mapDir "mp_strikezone.arena") -Force
foreach ($l in $loose) { Copy-Item $l.from $l.to -Force }
Line ("copied: " + ((Get-ChildItem $mapDir | ForEach-Object { "$($_.Name)=$($_.Length)" }) -join ", ") + " + 3 loose scripts")

# --- fresh start --------------------------------------------------------------------------------
$exe = Join-Path $GameDir "mwx.exe"
$proc = Start-Process -FilePath $exe -WorkingDirectory $GameDir -PassThru -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1")
$up = $false
for ($i = 0; $i -lt 240; $i++) { if ($proc.HasExited) { break }; $s = Rpc "status" @{} 3; if ($s.result -and $s.result.main_menu) { $up = $true; break }; Start-Sleep -Seconds 1 }
Line ("client up: $up (pid $($proc.Id))")
if (-not $up) { $log | Set-Content $Out -Encoding UTF8; throw "no main menu" }
Dismiss

# --- war, 8 bots, $Minutes ----------------------------------------------------------------------
$loaded = Start-Match "war"
Line ("war load: $loaded; menu now $(Menu)")
$result = @{ load = $loaded; bots = ""; moved = ""; missing = ""; views = @(); dom = $false; sd = $false; crash = "" }
if ($loaded) {
    Rpc "bots" @{ action = "add"; count = 8; team = "auto" } | Out-Null
    Start-Sleep -Seconds 10
    $p0 = @((Rpc "players" @{} 20).result.players)
    $bots0 = @($p0 | Where-Object { $_.bot } | ForEach-Object { "$($_.num):$($_.origin -join ',')" })
    $missing0 = (Rpc "status" @{} 10).result.missing_assets
    Start-Sleep -Seconds ($Minutes * 60)
    $p1 = @((Rpc "players" @{} 20).result.players)
    $bots1 = @($p1 | Where-Object { $_.bot } | ForEach-Object { "$($_.num):$($_.origin -join ',')" })
    $moved = @($bots1 | Where-Object { $bots0 -notcontains $_ }).Count
    $missing1 = (Rpc "status" @{} 10).result.missing_assets
    $score = (@($p1 | Where-Object { $_.bot } | ForEach-Object { $_.score }) | Measure-Object -Sum).Sum
    $result.bots = "$($bots1.Count) bot(s) after $Minutes min"
    $result.moved = "$moved of $($bots1.Count) at a new origin; bot score sum $score"
    $result.missing = "missing assets before/after: $missing0/$missing1"
    Line ("bots: " + $result.bots + "; " + $result.moved + "; " + $result.missing)
    $result.views += Shot "war-hud.png"
    # the four views
    $views = @(
        @{ name = "statue"; cmd = "setviewpos 912 960 64 180 0" },
        @{ name = "skywalk"; cmd = "setviewpos 592 448 240 90 0" },
        @{ name = "bar"; cmd = "setviewpos -944 664 240 0 0" },
        @{ name = "concourse"; cmd = "setviewpos 520 -24 64 270 0" }
    )
    foreach ($v in $views) {
        Rpc "command" @{ command = $v.cmd } | Out-Null
        Start-Sleep -Seconds 2
        $result.views += Shot ("view-" + $v.name + ".png")
    }
    # dom and sd
    $result.dom = Start-Match "dom"
    Line ("dom load: $($result.dom); menu $(Menu)")
    if ($result.dom) { $result.views += Shot "dom.png" }
    $result.sd = Start-Match "sd"
    Line ("sd load: $($result.sd); menu $(Menu)")
    if ($result.sd) { $result.views += Shot "sd.png" }
}

# --- crash? -------------------------------------------------------------------------------------
if ($proc.HasExited -or -not $result.load) {
    $d = Get-ChildItem (Join-Path $GameDir "minidumps") -Filter "*.dmp" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    $lt = Get-Content (Join-Path $GameDir "mwx-logs\load_times.log") -Tail 5
    $result.crash = "exited=$($proc.HasExited) code=$($proc.ExitCode) dump=$(if ($d) { $d.Name } else { 'none' }) last zone lines: " + (($lt | Select-String "start|done|error" | ForEach-Object { $_.Line.Trim() }) -join " | ")
    Line ("crash: " + $result.crash)
}

Rpc "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }

# --- out of the game folder again ---------------------------------------------------------------
$tested = "F:\hmw-workspace\work\ghosts\tested\mp_strikezone"
New-Item -ItemType Directory -Force -Path (Split-Path $tested) | Out-Null
Move-Item $mapDir $tested -Force
foreach ($l in $loose) { if (Test-Path $l.to) { Remove-Item $l.to -Force } }
Line ("moved out: $tested; loose scripts removed; menu folder gone: $(-not (Test-Path $mapDir))")

$lines = @(
    "# RESULT-GHOSTS-1 - the Ghosts pilot in the game (CLEAN-DAY, $(Get-Date -Format 'yyyy-MM-dd HH:mm'))",
    "",
    "- load (war): $($result.load)",
    "- bots: $($result.bots); $($result.moved)",
    "- $($result.missing)",
    "- dom: $($result.dom); sd: $($result.sd)",
    "- pictures: " + (($result.views | Where-Object { $_ }) -join ", "),
    "- crash: $(if ($result.crash) { $result.crash } else { 'none' })",
    "",
    "| view | picture |",
    "|---|---|",
    "| statue | $(Join-Path $Shots 'view-statue.png') |",
    "| skywalk | $(Join-Path $Shots 'view-skywalk.png') |",
    "| bar | $(Join-Path $Shots 'view-bar.png') |",
    "| concourse | $(Join-Path $Shots 'view-concourse.png') |",
    "",
    "After the test the map folder is in ``F:\hmw-workspace\work\ghosts\tested\mp_strikezone`` and the",
    "loose scripts are out of ``GAME\mwx\maps`` again, so the map is in no menu."
)
$lines | Set-Content -Path $Out -Encoding UTF8
Write-Host "wrote $Out"
