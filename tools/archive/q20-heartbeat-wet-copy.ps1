# Q20 2e: create the `mwx_` copies of the fitted `_wet_camo` models (the rain-map variants) and stage
# them into the zone source. Same rule as work\q20-heartbeat-copy.ps1: the .xmb name lives at offset
# 688, the longer name is safe (verified in Q20 2b).
param(
    [string]$DumpRoot = "F:\hmw-workspace\work\dump",
    [string]$Dst = "F:\hmw-workspace\work\dump\q20_mwx",
    [string]$Stage = "F:\games\Call of Duty Modern Warfare Remastered\zonetool\mwx_weapons\xmodel"
)
$ErrorActionPreference = "Stop"
$models = @(
    'wpn_h1_asl_m14_vm_wet_camo', 'wpn_h1_asl_g3_vm_wet_camo',
    'wpn_h1_asl_bos14_vm_wet_camo', 'wpn_h1_asl_cq300_base_vm_wet_camo',
    'wpn_h1_sni_m40a3_vm_wet_camo', 'wpn_h1_sni_tac330_vm_wet_camo',
    'wpn_h1_asl_m14_npc_wet_camo', 'wpn_h1_asl_bos14_npc_wet_camo',
    'wpn_h1_asl_cq300_base_npc_wet_camo', 'wpn_h1_sni_m40a3_npc_wet_camo',
    'wpn_h1_sni_tac330_npc_wet_camo'
)
New-Item -ItemType Directory -Force -Path (Join-Path $Dst 'xmodel') | Out-Null
if (Test-Path $Stage) { New-Item -ItemType Directory -Force -Path $Stage | Out-Null }
$done = 0
foreach ($m in $models) {
    $src = Get-ChildItem -Path (Join-Path $DumpRoot "*\xmodel\$m.xmb") -ErrorAction SilentlyContinue |
        Where-Object { $_.DirectoryName -notlike "*q20_mwx*" } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $src) { "missing $m"; continue }
    $new = "mwx_$m"
    $bytes = [IO.File]::ReadAllBytes($src.FullName)
    $needle = [Text.Encoding]::ASCII.GetBytes($m)
    $pos = -1
    for ($i = 0; $i -le $bytes.Length - $needle.Length; $i++) {
        $ok = $true
        for ($j = 0; $j -lt $needle.Length; $j++) { if ($bytes[$i + $j] -ne $needle[$j]) { $ok = $false; break } }
        if ($ok -and $bytes[$i + $needle.Length] -eq 0) { $pos = $i; break }
    }
    if ($pos -ne 688) { "unexpected name offset $pos in $m"; continue }
    $out = New-Object System.Collections.Generic.List[byte]
    $out.AddRange([byte[]]$bytes[0..($pos - 1)])
    $out.AddRange([Text.Encoding]::ASCII.GetBytes($new))
    $out.AddRange([byte[]]$bytes[($pos + $needle.Length)..($bytes.Length - 1)])
    $target = Join-Path $Dst "xmodel\$new.xmb"
    [IO.File]::WriteAllBytes($target, $out.ToArray())
    if (Test-Path $Stage) { Copy-Item $target (Join-Path $Stage "$new.xmb") -Force }
    "copied $m -> $new (from $($src.DirectoryName))"
    $done++
}
# refresh the manifest of the q20_mwx part
$rows = Get-ChildItem (Join-Path $Dst 'xmodel') -Filter *.xmb | Sort-Object Name | ForEach-Object { "xmodel,$($_.BaseName)" }
Set-Content (Join-Path $Dst 'q20_mwx.csv') -Value $rows -Encoding ASCII
"copied $done wet model(s); q20_mwx now $($rows.Count) model(s)"
