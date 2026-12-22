#Requires -Version 5.1
<#
    fit-attach-tags.ps1 - the attachment mount tag fits of SIDE-ATTACH-FIX-2 (22 Dec 2026), applied to
    the `mwx_` copies of the gun models in the zone build source (work\dump\q20_mwx, part
    `mwr_w1w3_models` of mwx_weapons). Same pattern as hmw-workbench\tools\fit-crossbow-tags.ps1: a
    fixed list of hmw-workbench MCP calls, so the zone build never depends on a hand edit.

    The copies themselves come from tools\zone\gen-fix-models.py (copy + rename the dump model); this
    script then adds/moves the tags:

      heartbeat (user, 22 Dec; ATTACH-PROPOSAL decision 9)
        h1_febsmg (wpn_h1_smg_mac10_patch_vm/npc_camo)  + tag_heartbeat at tag_foregrip_rail
        h1_saw    (wpn_h1_lmg_m249_vm/npc_camo)         + tag_heartbeat at tag_foregrip_rail
      thermal (SIDE-ATTACH-FIX-2 item 2: the sensor floated above the receiver)
        h2_mp5  (vm_h2_mp5, npc_h2_mp5)                 tag_thermal_scope -> the optic rail
        h2_pm9  (wpn_iw5_pp90_vm, wpn_iw5_pp90_npc)     tag_thermal_scope -> the optic rail
        The rail position is the model's own holo/acog tag (the same mount the other optics use).
      acog (SIDE-ATTACH-FIX-2 item 4: the fix was a hand edit, on the wrong model)
        h2_aac  (wpn_iw6_aac_vm)                        + tag_acog at tag_acog_2

    Idempotent: add_tag on an existing tag is skipped, move_tag is absolute. Run it, then
    tools\zone\mwx-part-manifest.ps1 (surface rows) and the zone build.
#>
param([string]$Exe = 'F:\hmw-workbench\build\bin\Release\hmw-workbench.exe')
$ErrorActionPreference = 'Stop'

$calls = @(
    # --- heartbeat: on the foregrip rail (the tag exists on both gun models) ---------------------
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_h1_smg_mac10_patch_vm_camo' } }
    @{ name = 'add_tag'; arguments = @{ parent = 'j_gun'; copy_from = 'tag_foregrip_rail'; tag = 'tag_heartbeat' } }
    @{ name = 'save_model'; arguments = @{} }
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_h1_smg_mac10_patch_npc_camo' } }
    @{ name = 'add_tag'; arguments = @{ parent = 'tag_weapon'; copy_from = 'tag_foregrip_rail'; tag = 'tag_heartbeat' } }
    @{ name = 'save_model'; arguments = @{} }
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_h1_lmg_m249_vm_camo' } }
    @{ name = 'add_tag'; arguments = @{ parent = 'j_gun'; copy_from = 'tag_foregrip_rail'; tag = 'tag_heartbeat' } }
    @{ name = 'save_model'; arguments = @{} }
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_h1_lmg_m249_npc_camo' } }
    @{ name = 'add_tag'; arguments = @{ parent = 'tag_weapon'; copy_from = 'tag_foregrip_rail'; tag = 'tag_heartbeat' } }
    @{ name = 'save_model'; arguments = @{} }

    # --- thermal: down onto the optic rail ------------------------------------------------------
    # h2_mp5: rail tags tag_acog (2.78 0.02 7.25), tag_holo (2.85 0.02 7.30), tag_reflex
    # (2.90 0.02 7.32); the thermal tag sat at (2.10 0.04 7.73), 0.4 above the rail -> the sensor
    # floated. Same for the world model.
    @{ name = 'load_model'; arguments = @{ model = 'mwx_vm_h2_mp5' } }
    @{ name = 'move_tag'; arguments = @{ tag = 'tag_thermal_scope'; pos = @(2.85, 0.02, 7.30) } }
    @{ name = 'save_model'; arguments = @{} }
    @{ name = 'load_model'; arguments = @{ model = 'mwx_npc_h2_mp5' } }
    @{ name = 'move_tag'; arguments = @{ tag = 'tag_thermal_scope'; pos = @(-8.35, 0.03, 3.68) } }
    @{ name = 'save_model'; arguments = @{} }

    # h2_pm9 (PP90): rail tags tag_acog (1.60 0 3.49), tag_holo (1.64 0 3.57), tag_reflex
    # (1.89 0 3.59); the thermal tag sat at (0.98 0 4.03).
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_iw5_pp90_vm' } }
    @{ name = 'move_tag'; arguments = @{ tag = 'tag_thermal_scope'; pos = @(1.64, 0.0, 3.57) } }
    @{ name = 'save_model'; arguments = @{} }
    @{ name = 'load_model'; arguments = @{ model = 'mwx_wpn_iw5_pp90_npc' } }
    @{ name = 'move_tag'; arguments = @{ tag = 'tag_thermal_scope'; pos = @(-8.32, 0.0, 3.63) } }
    @{ name = 'save_model'; arguments = @{} }

    # --- acog on the AAC: no tag edit needed ----------------------------------------------------
    # The hand edit of ATTACH-FIT-1 went to mwx_npc_iw6_aac (it added a second tag_acog_2 next to
    # the tag_acog the model already had; the 1P model was the one without it). The copies
    # gen-fix-models.py now stages from the dumps carry tag_acog on both models, so the acog mounts
    # and the .bak of the hand edit could be restored - nothing to add here.
)

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = (Resolve-Path $Exe).Path
$psi.Arguments = '-mcp'
$psi.WorkingDirectory = Split-Path $psi.FileName
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$p = [System.Diagnostics.Process]::Start($psi)

function Send($obj)
{
    $line = $obj | ConvertTo-Json -Depth 10 -Compress
    $p.StandardInput.WriteLine($line)
    $p.StandardInput.Flush()
    if ($null -eq $obj.id) { return $null }
    while ($true)
    {
        $out = $p.StandardOutput.ReadLine()
        if ($null -eq $out) { throw 'workbench closed the pipe' }
        $doc = $out | ConvertFrom-Json
        if ($doc.id -eq $obj.id) { return $doc }
    }
}

$null = Send @{ jsonrpc = '2.0'; id = 0; method = 'initialize'; params = @{ protocolVersion = '2024-11-05'; capabilities = @{}; clientInfo = @{ name = 'fit-attach-tags'; version = '1' } } }
$null = Send @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
$id = 1
$failed = 0
foreach ($c in $calls)
{
    $r = Send @{ jsonrpc = '2.0'; id = $id; method = 'tools/call'; params = $c }
    $id++
    $text = if ($r.result.content) { ($r.result.content | ForEach-Object { $_.text }) -join ' ' } else { ($r | ConvertTo-Json -Depth 6 -Compress) }
    $err = [bool]$r.result.isError -or [bool]$r.error
    # idempotent: a tag that is already there is not a failure
    if ($err -and $text -match 'already exists') { $err = $false }
    if ($err) { $failed++ }
    "{0,-10} {1} {2}" -f $c.name, ($(if ($err) { 'ERROR' } else { 'ok' })), ($text -replace '\s+', ' ').Substring(0, [Math]::Min(160, ($text -replace '\s+', ' ').Length))
}
$p.StandardInput.Close()
$p.WaitForExit(10000) | Out-Null
if ($failed) { throw "$failed workbench call(s) failed" }
