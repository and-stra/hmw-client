# PT-FIX-3: measure the material pool on the "before" zone set (mwx branch: pre-PT-FIX item 0).
# Swaps the 7 zones that item 0 / the drop changed for their backups, measures, and restores.
param([string]$Out = 'F:\hmw-workspace\reports\PTFIX3-pool-before.tsv')
$ErrorActionPreference = 'Stop'
$z = 'F:\games\Call of Duty Modern Warfare Remastered\mwx\zone'
$stamp = '20261209-mwxbefore'
$swaps = @(
    @{ name = 'mwx_killstreaks';          ff = 'mwx_killstreaks.ff.bak-20261208-170844'; pak = 'mwx_killstreaks.pak.bak-20261208-170844' },
    @{ name = 'mwx_weapons';              ff = 'mwx_weapons.ff.bak-20261208-170947';     pak = 'mwx_weapons.pak.bak-20261208-170947' },
    @{ name = 'mwx_attachments';          ff = 'mwx_attachments.ff.bak-20261209-041727'; pak = '' },
    @{ name = 'mwx_factions';             ff = 'mwx_factions.ff.bak-20261209-041749';    pak = '' },
    @{ name = 'mwx_mw2_rifles';           ff = 'mwx_mw2_rifles.ff.bak-20261209-041825'; pak = 'mwx_mw2_rifles.pak.bak-20261209-041825' },
    @{ name = 'mwx_mw2_secondaries';      ff = 'mwx_mw2_secondaries.ff.bak-20261209-041911'; pak = 'mwx_mw2_secondaries.pak.bak-20261209-041911' },
    @{ name = 'mwx_mw2_smg_lmg_sniper';   ff = 'mwx_mw2_smg_lmg_sniper.ff.bak-20261209-041846'; pak = 'mwx_mw2_smg_lmg_sniper.pak.bak-20261209-041846' }
)
foreach ($s in $swaps) {
    foreach ($ext in 'ff', 'pak') {
        $cur = Join-Path $z "$($s.name).$ext"
        if (-not (Test-Path $cur)) { continue }
        Copy-Item $cur "$cur.bak-$stamp" -Force
        $src = if ($ext -eq 'ff') { $s.ff } else { $s.pak }
        if ($src -and (Test-Path (Join-Path $z $src))) {
            Copy-Item (Join-Path $z $src) $cur -Force
            Write-Host "[before] $($s.name).$ext <- $src"
        }
    }
}
try {
    & powershell -NoProfile -ExecutionPolicy Bypass -File 'F:\hmw-client-pt\bin\pool-measure.ps1' `
        -Maps 'mp_crash,mp_strike,mp_backlot' -Out $Out
}
finally {
    foreach ($s in $swaps) {
        foreach ($ext in 'ff', 'pak') {
            $cur = Join-Path $z "$($s.name).$ext"
            $bak = "$cur.bak-$stamp"
            if (Test-Path $bak) { Copy-Item $bak $cur -Force; Write-Host "[before] restored $($s.name).$ext" }
        }
    }
}
