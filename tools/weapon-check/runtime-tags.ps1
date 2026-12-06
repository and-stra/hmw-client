# Game-side half of the attachment check: for every "has no <tag>" error of attach-check.ps1,
# give the gun in a running match (so its transient models stream in) and read the parts of the
# model the GAME has loaded (getnumparts/getpartname). Confirms or clears each static finding -
# the dumps can hold stale copies or x64-zt placeholders, the game cannot.
#
# Needs a client started with -mwx-test, in a match with a spawned host (gsc_eval). One match per
# process (gsc_eval rule, backlog N15).
#
#   powershell -File tools\weapon-check\runtime-tags.ps1 [-Json F:\hmw-workspace\reports\attach-check.json]
#   powershell -File tools\weapon-check\runtime-tags.ps1 -Check "h2_aac_mp:wpn_iw6_aac_vm:tag_acog"
param(
    [string]$Json = "F:\hmw-workspace\reports\attach-check.json",
    [string[]]$Check = @(),
    [string]$Out = "F:\hmw-workspace\reports\attach-runtime.md",
    [int]$Port = 27099
)
$ErrorActionPreference = "Stop"

function Invoke-Rpc([string]$method, $params, [int]$timeout = 60) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 6
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
}

# weapon_mp -> model -> tags to look for
$jobs = @{}
function Add-Job($weapon, $model, $tag) {
    if (-not $jobs.ContainsKey($weapon)) { $jobs[$weapon] = @{} }
    if (-not $jobs[$weapon].ContainsKey($model)) { $jobs[$weapon][$model] = New-Object System.Collections.Generic.List[string] }
    if (-not $jobs[$weapon][$model].Contains($tag)) { $jobs[$weapon][$model].Add($tag) }
}
foreach ($c in $Check) { $p = $c.Split(":"); Add-Job $p[0] $p[1] $p[2] }
if (-not $Check -and (Test-Path $Json)) {
    foreach ($f in (Get-Content $Json -Raw | ConvertFrom-Json)) {
        if ($f.sev -ne "error") { continue }
        $m = [regex]::Match($f.message, '^(\S+) has no (\S+) ')
        if ($m.Success) { Add-Job "$($f.weapon)_mp" $m.Groups[1].Value $m.Groups[2].Value }
    }
}
if ($jobs.Count -eq 0) { "runtime-tags: nothing to check"; exit 0 }

$rows = New-Object System.Collections.Generic.List[object]
foreach ($weapon in ($jobs.Keys | Sort-Object)) {
    $models = $jobs[$weapon]
    # give + switch so the transient vm/wm zones stream in, then list each model's parts
    $code = 'p = level.players[0]; p giveweapon("' + $weapon + '"); p switchtoweapon("' + $weapon + '"); wait 4; s = "";'
    foreach ($model in $models.Keys) {
        $code += ' n = getnumparts("' + $model + '"); s = s + "' + $model + '=" + n + ":";' +
            ' for (i = 0; i < n; i++) s = s + getpartname("' + $model + '", i) + ",";' +
            ' s = s + "|";'
    }
    $code += ' p takeweapon("' + $weapon + '"); mwx_result(s);'
    $r = Invoke-Rpc "gsc_eval" @{ code = $code } 90
    if (-not $r.result.ok) { $rows.Add([pscustomobject]@{ weapon = $weapon; model = ""; tag = ""; result = "gsc error: $($r | ConvertTo-Json -Compress -Depth 5)" }); continue }
    foreach ($part in ([string]$r.result.result).Split("|")) {
        if (-not $part) { continue }
        $eq = $part.IndexOf("=")
        $model = $part.Substring(0, $eq)
        $rest = $part.Substring($eq + 1)
        $count = [int]$rest.Substring(0, $rest.IndexOf(":"))
        $parts = @($rest.Substring($rest.IndexOf(":") + 1).Split(",") | Where-Object { $_ } | ForEach-Object { $_.ToLower() })
        foreach ($tag in $models[$model]) {
            $state = if ($count -eq 0) { "model not loaded" } elseif ($parts -contains $tag.ToLower()) { "OK (tag present in game)" } elseif ($parts -contains "trim_char_f_1_1") { "PLACEHOLDER model in game" } else { "MISSING in game" }
            $rows.Add([pscustomobject]@{ weapon = $weapon; model = $model; tag = $tag; result = $state })
        }
    }
}
$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine("# Attachment tags in the running game ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))")
[void]$md.AppendLine("")
[void]$md.AppendLine("| weapon | model | tag | result |")
[void]$md.AppendLine("|---|---|---|---|")
foreach ($x in $rows) { [void]$md.AppendLine("| $($x.weapon) | $($x.model) | $($x.tag) | $($x.result) |") }
[System.IO.File]::WriteAllText($Out, $md.ToString(), (New-Object System.Text.UTF8Encoding($false)))
$bad = @($rows | Where-Object { $_.result -notlike "OK*" })
"runtime-tags: $($rows.Count) check(s), $($bad.Count) not OK -> $Out"
if ($bad.Count) { exit 1 }
