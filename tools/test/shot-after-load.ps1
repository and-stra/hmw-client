# highlight one weapon, wait until its vm transient zone is done in load_times.log, screenshot
param([string[]]$Refs, [string]$Cat = 'Secondary', [string]$OutDir, [int]$Port = 27270, [int]$Max = 90)
$sp = $PSScriptRoot
. "$sp\shot-lib.ps1"
$env:MWX_SHOT_PID = Get-Content "$sp\w1pid.txt"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$log = 'F:\games\Call of Duty Modern Warfare Remastered\mwx-logs\load_times.log'
foreach ($ref in $Refs) {
    $base = $ref -replace '^(h1|h2)_', ''
    $before = (Get-Content $log).Count
    $code = "Cac.NotifyVirtualLobby('weapon_highlighted', '0_' .. Cac.GetVLOptionsString('$Cat', '$ref')); return 1"
    $b = @{ method = 'lua_eval'; params = @{ code = $code } } | ConvertTo-Json -Compress
    Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $b -ContentType 'application/json' | Out-Null
    $t0 = Get-Date; $ok = $false
    while (((Get-Date) - $t0).TotalSeconds -lt $Max) {
        $new = Get-Content $log | Select-Object -Skip $before
        if ($new -match "done\s+mp_vm_${base}_") { $ok = $true; break }
        Start-Sleep 1
    }
    Start-Sleep 3
    Save-WindowShot (Join-Path $OutDir "$ref.png") | Out-Null
    "{0,-18} vm loaded={1} after {2:N0}s" -f $ref, $ok, ((Get-Date) - $t0).TotalSeconds
}
