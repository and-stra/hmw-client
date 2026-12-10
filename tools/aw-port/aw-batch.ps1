# Port a list of AW maps one after the other with port-map.ps1 (8 Dec, all 30 AW MP maps).
#   powershell -File tools\aw-port\aw-batch.ps1 -Maps mp_dam,mp_detroit [-Log F:\hmw-workspace\logs\aw-batch.log]
# Per map: dump (our x64-zt, S1 -> H1), build, deploy to GAME\hmw-usermaps\<map>. The ~4 GB build
# source GAME\zonetool\<map> stays (deleting needs the user's yes); the batch goes on after a failed
# map and stops when F: has less than -MinFreeGB.
param(
    [Parameter(Mandatory = $true)][string[]]$Maps,
    [string]$Log = "F:\hmw-workspace\logs\aw-batch.log",
    [int]$MinFreeGB = 8,
    [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered"
)
$Maps = @($Maps | ForEach-Object { $_.Split(",") } | Where-Object { $_ })
foreach ($map in $Maps) {
    $free = [Math]::Round((Get-PSDrive F).Free / 1GB, 1)
    if ($free -lt $MinFreeGB) { "$(Get-Date -Format HH:mm) STOP free $free GB < $MinFreeGB" | Add-Content $Log; break }
    "$(Get-Date -Format HH:mm) start $map (free $free GB)" | Add-Content $Log
    $mapLog = "F:\hmw-workspace\logs\aw2-port-$map.log"
    # a child process: an in-process "& script *>&1 | Out-File" swallowed a terminating error (8 Dec)
    powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "port-map.ps1") -Map $map *> $mapLog
    $ok = ($LASTEXITCODE -eq 0) -and (Test-Path (Join-Path $GameDir "hmw-usermaps\$map\$map.ff"))
    $built = if ($ok) { (Get-Item (Join-Path $GameDir "hmw-usermaps\$map\$map.ff")).LastWriteTime -gt (Get-Date).AddHours(-3) } else { $false }
    if ($ok -and $built) {
        "$(Get-Date -Format HH:mm) OK $map (source kept: zonetool\$map, regenerable)" | Add-Content $Log
    } else {
        "$(Get-Date -Format HH:mm) FAIL $map ($mapLog): $((Get-Content $mapLog -Tail 3) -join ' | ')" | Add-Content $Log
    }
}
"$(Get-Date -Format HH:mm) batch done" | Add-Content $Log
