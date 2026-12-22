# Static attachment check: every weapon + attachment a player can pick in Create-a-Class, checked
# the way the game mounts it, without starting the game.
#
#   powershell -File tools\weapon-check\attach-check.ps1 [-Weapon h2_m4] [-Out <md>] [-Json <json>]
#
# Inputs
#   cac-kits.txt   the CAC's weapon -> kit -> attachment list, dumped from the game
#                  (dump-cac-kits.ps1; regenerate after a CAC/attachkits/def change)
#   repack.ps1     $DEF_RENAMES (model swaps applied when our zones are built) - the dumps still
#                  hold the old names, so the check applies the same swaps
#   hmw-workbench  -mcp: attachment_fit_report (def models, attachment models, required tag),
#                  load_model + get_tags (tags of a swapped model)
#
# Game rule emulated: the engine draws attachment X on the gun by attaching X's viewModels[0]
# (first person) / worldModels[0] (third person, lobby, CAC preview) to the gun model's
# `required_tag`. A missing tag = the attachment is not drawn (or drawn at the gun origin); a
# missing attachment model = nothing drawn. Attachments without models (xmag, fmj, grip ...) only
# change stats and are skipped.
#
# Exit code 1 when an error is found.
param(
    [string]$Weapon = "",
    [string]$Kits = (Join-Path $PSScriptRoot "cac-kits.txt"),
    [string]$Out = "F:\hmw-workspace\reports\attach-check.md",
    [string]$Matrix = "",
    [string]$Json = "",
    [string]$Workbench = "F:\hmw-workbench\build\bin\Release\hmw-workbench.exe"
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

# --- $DEF_RENAMES from repack.ps1 (parsed, not executed) ---------------------------------------
function Get-RepackTable([string]$name) {
    $path = Join-Path $repo "tools\zone\repack.ps1"
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
    $assign = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq "`$$name" }, $true)
    if (-not $assign) { return @{} }
    $sb = [scriptblock]::Create($assign.Right.Extent.Text)
    $sb.CheckRestrictedLanguage([string[]]@(), [string[]]@(), $false)   # a hashtable literal only
    return & $sb
}
$renames = @{}   # weapon_mp -> @{ old -> new }
$table = Get-RepackTable "DEF_RENAMES"
foreach ($zone in $table.Values) { foreach ($part in $zone.Values) { foreach ($w in $part.Keys) {
    if (-not $renames.ContainsKey($w)) { $renames[$w] = @{} }
    foreach ($old in $part[$w].Keys) { $renames[$w][$old.ToLower()] = $part[$w][$old] }
} } }

# --- load set: every xmodel the client can have loaded (same set as tools\zone-check\refs.ps1) ----
$game = if ($env:HMW_GAME_DIR) { $env:HMW_GAME_DIR } else { "F:\games\Call of Duty Modern Warfare Remastered" }
$loadFiles = @(Get-ChildItem -Path (Join-Path $game "asset_listing\h1") -Filter *.zone -ErrorAction SilentlyContinue)
$patchesText = Get-Content (Join-Path $repo "src\client\component\patches.cpp") -Raw
$m = [regex]::Match($patchesText, 'std::vector<std::string>\s+zones\s*\{(.*?)\};', 'Singleline')
$zoneNames = @([regex]::Matches($m.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) +
    @("hmw_pre_gfx", "hmw_files", "hmw_post_gfx", "hmw_common")
foreach ($z in $zoneNames) { $p = Join-Path $game "zone_source\$z.csv"; if (Test-Path $p) { $loadFiles += Get-Item $p } }
$loadFiles += @(Get-ChildItem -Path (Join-Path $game "zone_source") -Filter "mp_*_tr.csv" -ErrorAction SilentlyContinue)
$loaded = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($file in $loadFiles) {
    foreach ($l in [System.IO.File]::ReadLines($file.FullName)) {
        if ($l.StartsWith("xmodel,")) { [void]$loaded.Add($l.Substring(7).Trim().ToLower()) }
    }
}
if ($loaded.Count -eq 0) { throw "no load set found under $game (asset_listing\h1, zone_source)" }

# SIDE-ATTACH-FIX-2: the mwx_ model copies are build output (work\dump\q20_mwx, part
# `mwr_w1w3_models` of mwx_weapons). Before the zone is rebuilt they are not in the zone CSVs yet,
# so count the part source as loaded: the check then describes the zone the build will produce.
$partModels = New-Object 'System.Collections.Generic.HashSet[string]'
$q20 = Join-Path $repo "..\hmw-workspace\work\dump\q20_mwx\xmodel"
if (Test-Path $q20) {
    foreach ($f in Get-ChildItem $q20 -Filter *.xmb) { [void]$partModels.Add($f.BaseName.ToLower()) }
}

# SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the guns whose heartbeat sensor keeps the kit but draws no
# model - the client points them at a copy of the `heartbeat` attachment with the stat-only grip's
# empty model slots (src\client\component\stock_weapons.cpp, heartbeat_hidden_guns). A cell is "stat"
# there, like the grip itself. Keep this list in step with that table.
$heartbeatHidden = @('h1_aprsmg', 'h1_augsmg', 'h1_junlmg', 'h1_kam12', 'h1_m60e4', 'h1_rpd',
    'h1_skorpion', 'h2_mp7', 'h2_pm9')

# SIDE-ATTACH-FIX-2 (22 Dec, decision 9): the crossbow loses the heartbeat sensor completely (the
# client does not add the kit to its def, its stat cell is gone). cac-kits.txt predates the fix, so
# drop the kit from its dumped list here - the same rule as tools\attach-audit\audit.py
# (DROPPED_KITS); drop both once the CAC is dumped again.
$droppedKits = @{ 'iw5_exocrossbow' = @('heartbeat')
    # SIDE-ATTACH-FIX-2: the thermal kit left the two ported ARs (white ADS screen)
    'h2_cm901' = @('thermal'); 'h2_g36c' = @('thermal') }

# --- Q20 part 8: same-name assets (a same-name asset never replaces one loaded earlier) -----------
# Our zones may ship an asset under the same name as an HMW/MWR one; the engine keeps the first
# loaded copy (guides/zones.md), so such an asset has no effect unless it is *found first* (the
# resident AK-47 models). Warn, do not fail: the list is for review.
$sameNameTypes = @('xmodel', 'material', 'image', 'weapon')
$foreign = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($file in @(Get-ChildItem -Path (Join-Path $game "asset_listing\h1") -Filter *.zone -ErrorAction SilentlyContinue)) {
    foreach ($l in [System.IO.File]::ReadLines($file.FullName)) {
        $c = $l.IndexOf(',')
        if ($c -lt 1 -or -not ($sameNameTypes -contains $l.Substring(0, $c))) { continue }
        [void]$foreign.Add($l.Trim().ToLower())
    }
}
$sameName = New-Object System.Collections.Generic.List[string]
foreach ($file in @(Get-ChildItem -Path (Join-Path $game "zone_source") -Filter "mwx_*.csv" -ErrorAction SilentlyContinue)) {
    foreach ($l in [System.IO.File]::ReadLines($file.FullName)) {
        $t = $l.Trim().ToLower()
        if ($foreign.Contains($t)) { $sameName.Add("$($file.BaseName): $t") }
    }
}
if ($sameName.Count -gt 0) {
    $sameNameNote = $sameName
}


# --- workbench MCP --------------------------------------------------------------------------------
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $Workbench; $psi.Arguments = "-mcp"; $psi.WorkingDirectory = Split-Path $Workbench
$psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$wb = [System.Diagnostics.Process]::Start($psi)
$script:rpcId = 0
function Send-Wb($obj) {
    $wb.StandardInput.WriteLine(($obj | ConvertTo-Json -Depth 12 -Compress)); $wb.StandardInput.Flush()
    if ($null -eq $obj.id) { return $null }
    while ($true) {
        $line = $wb.StandardOutput.ReadLine()
        if ($null -eq $line) { throw "workbench closed" }
        $d = $line | ConvertFrom-Json
        if ($d.id -eq $obj.id) { return $d }
    }
}
function Invoke-Wb([string]$tool, [hashtable]$arguments) {
    $script:rpcId++
    $r = Send-Wb @{ jsonrpc = "2.0"; id = $script:rpcId; method = "tools/call"; params = @{ name = $tool; arguments = $arguments } }
    $text = ($r.result.content | ForEach-Object { $_.text }) -join ""
    try { return $text | ConvertFrom-Json } catch { return [pscustomobject]@{ error = $text } }
}
$null = Send-Wb @{ jsonrpc = "2.0"; id = 0; method = "initialize"; params = @{ protocolVersion = "2024-11-05"; capabilities = @{}; clientInfo = @{ name = "attach-check"; version = "1" } } }
$null = Send-Wb @{ jsonrpc = "2.0"; method = "notifications/initialized" }

$modelTags = @{}   # model -> string[] (or $null when it does not load)
function Get-ModelTags([string]$model) {
    $key = $model.ToLower()
    if ($modelTags.ContainsKey($key)) { return $modelTags[$key] }
    $loaded = Invoke-Wb "load_model" @{ model = $model }
    if ($loaded.error) { $modelTags[$key] = $null; return $null }
    $tags = Invoke-Wb "get_tags" @{ tags_only = $true }
    $modelTags[$key] = @($tags.tags | ForEach-Object { $_.name.ToLower() })
    return $modelTags[$key]
}

# --- the check ------------------------------------------------------------------------------------
$findings = New-Object System.Collections.Generic.List[object]
function Add-Finding($sev, $weapon, $attachment, $view, $message) {
    $findings.Add([pscustomobject]@{ sev = $sev; weapon = $weapon; attachment = $attachment; view = $view; message = $message })
}
$checked = 0; $mounts = 0; $weapons = 0
$visual = [ordered]@{}   # weapon -> attachments that draw a model (input for weapon-shots.ps1)
# Q20 2e: the full offer x mount matrix (reports\Q20-attach-matrix.md). Cell state per
# weapon + CAC kit reference: 'ok' (model mounts in that view), 'stat' (no model needed),
# or the failure reason. $kitOrder keeps the columns stable.
$matrixRows = [ordered]@{}
$kitOrder = New-Object System.Collections.Generic.List[string]
function Set-Cell([string]$weapon, [string]$kit, [string]$view, [string]$state) {
    if (-not $script:matrixRows.Contains($weapon)) { $script:matrixRows[$weapon] = @{} }
    if (-not $script:matrixRows[$weapon].ContainsKey($kit)) { $script:matrixRows[$weapon][$kit] = @{} }
    $script:matrixRows[$weapon][$kit][$view] = $state
    if (-not $script:kitOrder.Contains($kit)) { $script:kitOrder.Add($kit) }
}
$lines = Get-Content $Kits | Where-Object { $_.Trim() }
foreach ($line in $lines) {
    $f = $line.Split("|")
    $name = $f[2]
    if ($Weapon -and $name -ne $Weapon) { continue }
    $atts = @()
    $kitOf = @{}
    if ($f.Count -gt 3 -and $f[3]) {
        foreach ($kit in $f[3].Split(",")) {
            if ($kit -like "ERR:*") { Add-Finding "error" $name "" "" "CAC kit query failed: $kit"; continue }
            $ref = $kit.Split("=")[0]
            if ($droppedKits.ContainsKey($name) -and $droppedKits[$name] -contains $ref) { continue }
            foreach ($a in ($kit.Split("=")[1]).Split("+")) { if ($a) { $kitOf[$a] = $ref } }
            $atts += ($kit.Split("=")[1]).Split("+")
        }
    }
    $atts = @($atts | Where-Object { $_ } | Select-Object -Unique)
    if ($atts.Count -eq 0) { continue }   # launchers, melee, killstreak rows, guns without kits
    $weapons++
    $def = "${name}_mp"
    foreach ($world in @($false, $true)) {
        $view = if ($world) { "world" } else { "view" }
        $rep = Invoke-Wb "attachment_fit_report" @{ weapon = $def; world = $world; attachments = $atts }
        if ($rep.error) {
            # Q20 part 8: a model the workbench cannot read is an ERROR, not a skip - a dump
            # placeholder or a model without LOD0 surfaces is what the game draws as the red plane /
            # a missing gun (the AK-47 W8 plane, the AK-74u icon). Only "not found in the dumps"
            # stays a skip (the stock transient guns: runtime-tags.ps1 covers them in game).
            $text = [string]$rep.error
            if ($text -match 'no LOD0 surface|placeholder|trim_char|does not load|not a model|empty') {
                Add-Finding "error" $name "" $view "workbench cannot load the model: $text"
            }
            else {
                Add-Finding "skip" $name "" $view "not checked: $text"
            }
            continue
        }
        $gun = [string]$rep.gun_model
        $tags = @($rep.weapon_tags | ForEach-Object { $_.ToLower() })
        # gun model existence (resident or transient) is the refs lint's job (zone_check.py refs)
        if ($renames.ContainsKey($def) -and $renames[$def].ContainsKey($gun.ToLower())) {
            $gun = $renames[$def][$gun.ToLower()]
            $t = Get-ModelTags $gun
            if ($null -eq $t) { Add-Finding "error" $name "" $view "swapped model $gun (DEF_RENAMES) does not load"; continue }
            $tags = $t
        }
        # SIDE-ATTACH-FIX-2: the client points the def at the resident `mwx_` copy of the model when
        # mwx_weapons ships one (weapon.cpp use_mwx_models) - that copy is what the game draws, so
        # its tags are the ones that count (the tagged W1-W3 copies, the foregrip-rail heartbeat).
        $copy = "mwx_$($gun.ToLower())"
        if ($loaded.Contains($copy) -or $partModels.Contains($copy)) {
            $t = Get-ModelTags "mwx_$gun"
            if ($null -eq $t) { Add-Finding "error" $name "" $view "mwx_ copy mwx_$gun does not load"; continue }
            $gun = "mwx_$gun"
            $tags = $t
        }
        foreach ($a in $rep.attachments) {
            # the fit report returns every attachment of the def, not only the requested ones: a kit
            # the CAC does not offer for this gun must not appear in the matrix
            if (-not $kitOf.ContainsKey($a.name)) { continue }
            $checked++
            $kit = if ($kitOf.ContainsKey($a.name)) { $kitOf[$a.name] } else { $a.name }
            if (-not $a.view_model) {
                Set-Cell $name $kit $view "stat"
                if ($a.note -and $a.note -notmatch '^no (view|world) model$') { Add-Finding "error" $name $a.name $view $a.note }
                continue   # stat-only attachment (no model in the attachment asset)
            }
            # SIDE-ATTACH-FIX-2 (decision 9): the nine guns keep the heartbeat kit and its function but
            # the client gives it the grip's empty model slots - nothing is drawn, nothing to mount.
            if ($a.name -like "heartbeat*" -and $heartbeatHidden -contains $name) {
                Set-Cell $name $kit $view "stat"
                continue
            }
            $mounts++
            if (-not $world) { if (-not $visual.Contains($name)) { $visual[$name] = New-Object System.Collections.Generic.List[string] }; $visual[$name].Add($a.name) }
            if (-not $loaded.Contains($a.view_model.ToLower())) {
                Set-Cell $name $kit $view "no-model"
                Add-Finding "error" $name $a.name $view "attachment model $($a.view_model) is in no loaded zone (not drawn)"
                continue
            }
            if (-not $a.required_tag) { Set-Cell $name $kit $view "no-tag-decl"; Add-Finding "warn" $name $a.name $view "no required tag for $($a.view_model)"; continue }
            if ($a.required_tag -like "trim_char_*") {
                # x64-zt dump of an asset that was not loaded at dump time: a 2-bone stand-in with
                # gfx_missing_fx. A view model is what the player sees -> error (the AK-47 W8 plane,
                # the AK-74u icon). A world model can come from another zone at run time, so it is a
                # warning here and runtime-tags.ps1 decides in game.
                $sev = if ($world) { "warn" } else { "error" }
                Set-Cell $name $kit $view "placeholder"
                Add-Finding $sev $name $a.name $view "placeholder model $($a.view_model) (root bone $($a.required_tag)): the dump is a stand-in, the game may draw the red default"
                continue
            }
            if ($tags -notcontains $a.required_tag.ToLower()) {
                $near = ($a.nearest | Select-Object -First 3) -join ", "
                Set-Cell $name $kit $view "no-tag"
                Add-Finding "error" $name $a.name $view ("{0} has no {1} (model {2}){3}" -f $gun, $a.required_tag, $a.view_model,
                    $(if ($near) { "; nearest: $near" } else { "" }))
            }
            elseif (-not ($script:matrixRows.Contains($name) -and $script:matrixRows[$name].ContainsKey($kit) -and
                    $script:matrixRows[$name][$kit].ContainsKey($view) -and
                    $script:matrixRows[$name][$kit][$view] -notin @("stat", "ok"))) {
                Set-Cell $name $kit $view "ok"
            }
        }
    }
}
$wb.StandardInput.Close(); $null = $wb.WaitForExit(10000)

# --- report ---------------------------------------------------------------------------------------
# Q20 part 8: the same-name assets collected above (a warning each, capped)
if ($sameNameNote) {
    foreach ($s in ($sameNameNote | Sort-Object -Unique | Select-Object -First 20)) {
        Add-Finding "warn" "(zones)" "" "-" "same name as an HMW/MWR asset (does not replace it): $s"
    }
    if ($sameNameNote.Count -gt 20) {
        Add-Finding "warn" "(zones)" "" "-" "($($sameNameNote.Count - 20) more same-name asset(s), see the zone CSVs)"
    }
}
$errors = @($findings | Where-Object { $_.sev -eq "error" })
$warns = @($findings | Where-Object { $_.sev -eq "warn" })
$skips = @($findings | Where-Object { $_.sev -eq "skip" })
$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine("# Attachment check ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))")
[void]$md.AppendLine("")
[void]$md.AppendLine("$weapons weapon(s), $checked attachment check(s) (view + world), $mounts model mount(s); **$($errors.Count) error(s)**, $($warns.Count) warning(s), $($skips.Count) not checkable here (see runtime-tags.ps1).")
[void]$md.AppendLine("Source: ``tools\weapon-check\cac-kits.txt`` (dumped from the game's CAC), ``DEF_RENAMES`` applied.")
[void]$md.AppendLine("")
if ($findings.Count) {
    [void]$md.AppendLine("| sev | weapon | attachment | view | finding |")
    [void]$md.AppendLine("|---|---|---|---|---|")
    foreach ($x in ($findings | Sort-Object sev, weapon, attachment, view)) {
        [void]$md.AppendLine("| $($x.sev) | $($x.weapon) | $($x.attachment) | $($x.view) | $($x.message) |")
    }
}
[System.IO.File]::WriteAllText($Out, $md.ToString(), (New-Object System.Text.UTF8Encoding($false)))

# --- the matrix (Q20 2e, REPLY-Q20-merge item 3) --------------------------------------------------
# One row per CAC gun, one column per attachment family the CAC offers; the cell says whether the
# model mounts in first person (V), third person (W) or both. The family of a kit is its name with
# the MWR/HMW suffix trimmed, so `silencermwr` and `silencerar` share the column.
if ($Matrix) {
    $familyOf = {
        param([string]$k)
        $n = $k.ToLower() -replace '^(mwr|h2|iw6|iw5|aw|codol)', ''
        $n = $n -replace '(mwr|h2|iw6|iw5)$', ''
        switch -Regex ($n) {
            '^heartbeat' { return 'heartbeat' }
            '^silencer' { return 'silencer' }
            '^(fore)?grip' { return 'grip' }
            '^reflexvar' { return 'reflexvar' }
            '^(reflex|reddot|mars)' { return 'reflex' }
            '^holo' { return 'holo' }
            '^acog' { return 'acog' }
            '^thermal' { return 'thermal' }
            '^(gl|m203|glpre)' { return 'gl' }
            '^(sho|shotgun|masterkey)' { return 'underbarrel' }
            '^(longbarrel|varzoom|augscope|f2000scope)' { return 'longbarrel/zoom' }
            '^tacknife' { return '' }
            '^(xmag|fmj|fastfire|rof|stock|quickdraw|damage|range|akimbo)' { return 'stat-only' }
            default { return $n }
        }
    }
    $families = New-Object System.Collections.Generic.List[string]
    foreach ($k in $kitOrder) { $fam = & $familyOf $k; if ($fam -and -not $families.Contains($fam)) { $families.Add($fam) } }
    $families = @($families | Where-Object { $_ -ne 'stat-only' } | Sort-Object) + @('stat-only')
    $slotOf = @{}
    foreach ($line in $lines) { $f = $line.Split("|"); $slotOf[$f[2]] = $f[0] }
    $mx = New-Object System.Text.StringBuilder
    [void]$mx.AppendLine("# Attachment matrix - every CAC gun x the attachment families the CAC offers ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))")
    [void]$mx.AppendLine("")
    [void]$mx.AppendLine("Generated by ``tools\weapon-check\attach-check.ps1 -Matrix``: the CAC kit list from ``cac-kits.txt`` x")
    [void]$mx.AppendLine("``attachment_fit_report`` (the def's models, each attachment's view/world model and required tag) and the")
    [void]$mx.AppendLine("model's tag list from the workbench. Legend: **V+W** model mounts in first and third person,")
    [void]$mx.AppendLine("**V**/**W** only there, ``no-tag`` = offered but the model has no tag (the game draws it at the origin),")
    [void]$mx.AppendLine("``no-model`` = the attachment model is in no loaded zone, ``placeholder`` = the dump is a 2-bone stand-in,")
    [void]$mx.AppendLine("``stat`` = no model (stats only, nothing to mount), ``.`` = not offered for that gun.")
    [void]$mx.AppendLine("")
    [void]$mx.AppendLine("Exempt (no CAC kits, listed for completeness): crossbow/launchers/riot shield/melee - nothing mounts a")
    [void]$mx.AppendLine("model there; see the bottom list.")
    [void]$mx.AppendLine("")
    $head = "| gun | slot | " + (($families | ForEach-Object { $_ }) -join " | ") + " |"
    [void]$mx.AppendLine($head)
    [void]$mx.AppendLine("|---" * ($families.Count + 2) + "|")
    foreach ($w in ($matrixRows.Keys | Sort-Object)) {
        $cells = @()
        foreach ($fam in $families) {
            $kits = @($matrixRows[$w].Keys | Where-Object { (& $familyOf $_) -eq $fam })
            if ($kits.Count -eq 0) { $cells += "."; continue }
            $v = "no"; $wd = "no"; $why = "stat"
            foreach ($k in $kits) {
                $c = $matrixRows[$w][$k]
                if ($null -eq $c) { continue }
                foreach ($view in @('view', 'world')) {
                    $st = if ($c.ContainsKey($view)) { $c[$view] } else { "not-checked" }
                    if ($st -eq "ok" -or $st -eq "stat") { if ($view -eq 'view') { $v = "ok" } else { $wd = "ok" } }
                    else { $why = $st }
                }
            }
            if ($v -eq "ok" -and $wd -eq "ok") { $cells += "V+W" }
            elseif ($v -eq "ok") { $cells += "V" }
            elseif ($wd -eq "ok") { $cells += "W" }
            elseif ($why -eq "stat") { $cells += "stat" }
            else { $cells += $why }
        }
        [void]$mx.AppendLine("| $w | $($slotOf[$w]) | " + ($cells -join " | ") + " |")
    }
    [void]$mx.AppendLine("")
    [void]$mx.AppendLine("## Not checked (no CAC kits)")
    [void]$mx.AppendLine("")
    foreach ($line in $lines) {
        $f = $line.Split("|")
        if ($f.Count -le 3 -or -not $f[3]) { [void]$mx.AppendLine("- ``$($f[2])`` ($($f[0])): no attachment kit in the CAC (launcher / melee / killstreak / fixed weapon)") }
    }
    [System.IO.File]::WriteAllText($Matrix, $mx.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    "matrix: $($matrixRows.Count) gun(s) x $($families.Count) family(ies) -> $Matrix"
}

if ($Json) {
    $findings | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 $Json
    $visual | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 ([System.IO.Path]::ChangeExtension($Json, ".visual.json"))
}
"attach-check: $weapons weapon(s), $mounts mount(s), $($errors.Count) error(s), $($warns.Count) warning(s), $($skips.Count) skipped -> $Out"
if ($errors.Count) { exit 1 }
