#Requires -Version 5.1
<#
    shot-scan.ps1 - flag large placeholder areas in a rendered screenshot (AW-FINAL P1).

        powershell -File tools\test\shot-scan.ps1 -Path F:\hmw-workspace\reports\shots\awrebuild\gb-flag-a.png
        powershell -File tools\test\shot-scan.ps1 -Path reports\shots\awrebuild -Out F:\hmw-workspace\work\aw-rebuild\scan.json

    What it looks for (the engine's default-asset fallbacks):
      red      a large area of (nearly) pure red      - the default material colour
      magenta  a large area of pure magenta           - the default/missing image colour
      blue     a large area of pure blue              - the second default colour of a few systems
      checker  a large two-tone checkerboard pattern  - the default (missing) image texture

    A cell (16x16 px) is flagged when >= 50 % of its pixels are one of the colours (>= 75 % for the
    checker). Adjacent flagged cells form a region; a region is reported when it covers at least
    -MinPixels pixels (default 2000, ~0.14 % of a 1600x900 frame). Small red HUD icons and a red
    minimap dot stay below that.

    Exit 1 when a file has at least one region, 0 when all are clean. Prints one line per file.
    -Out writes the result as JSON (file, flags with colour, bbox, pixels).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string[]]$Path,
    [string]$Out = '',
    [int]$MinPixels = 2000,
    [int]$Cell = 16
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# everything stays on F: (AGENTS.md) - System.Drawing needs no temp dir, but keep the env sane
$env:TEMP = 'F:\hmw-workspace\tmp'
$env:TMP = $env:TEMP

$ColorKind = @{ 0 = 'red'; 1 = 'magenta'; 2 = 'blue'; 3 = 'checker' }

function Get-Files([string[]]$paths) {
    $files = New-Object System.Collections.Generic.List[string]
    foreach ($p in $paths) {
        if (Test-Path $p -PathType Container) {
            Get-ChildItem $p -Filter *.png -File | ForEach-Object { $files.Add($_.FullName) }
        }
        elseif (Test-Path $p) { $files.Add((Resolve-Path $p).Path) }
        else { throw "no such file or folder: $p" }
    }
    return $files
}

# region = the 4-connected set of flagged cells; returns bbox + the pixel count of the flagged pixels
function Get-Regions([bool[]]$flags, [int]$cw, [int]$ch, [int[]]$pixelCount) {
    $seen = [bool[]]::new($cw * $ch)
    $regions = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $flags.Length; $i++) {
        if (-not $flags[$i] -or $seen[$i]) { continue }
        $stack = New-Object System.Collections.Generic.Stack[int]
        $stack.Push($i); $seen[$i] = $true
        $x0 = $i % $cw; $x1 = $x0; $y0 = [int][math]::Floor($i / $cw); $y1 = $y0; $px = 0
        while ($stack.Count) {
            $c = $stack.Pop()
            $x = $c % $cw; $y = [int][math]::Floor($c / $cw)
            $px += $pixelCount[$c]
            if ($x -lt $x0) { $x0 = $x }; if ($x -gt $x1) { $x1 = $x }
            if ($y -lt $y0) { $y0 = $y }; if ($y -gt $y1) { $y1 = $y }
            foreach ($n in @(($c - 1), ($c + 1), ($c - $cw), ($c + $cw))) {
                if ($n -lt 0 -or $n -ge $flags.Length -or $seen[$n] -or -not $flags[$n]) { continue }
                # no wrap across the row edges
                $nx = $n % $cw
                if ([math]::Abs($nx - $x) -gt 1) { continue }
                $seen[$n] = $true
                $stack.Push($n)
            }
        }
        $regions.Add([pscustomobject]@{ x0 = $x0 * $script:cellPx; y0 = $y0 * $script:cellPx; x1 = ($x1 + 1) * $script:cellPx - 1; y1 = ($y1 + 1) * $script:cellPx - 1; pixels = $px })
    }
    return $regions
}

function Scan-File([string]$file) {
    $img = [System.Drawing.Bitmap]::FromFile($file)
    try {
        $w = $img.Width; $h = $img.Height
        $bmp = [System.Drawing.Bitmap]::new($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.DrawImage($img, 0, 0, $w, $h)
        $g.Dispose()
        $rect = [System.Drawing.Rectangle]::new(0, 0, $w, $h)
        $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $stride = $data.Stride
        $bytes = [byte[]]::new($stride * $h)
        [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
        $bmp.UnlockBits($data)

        $cw = [int][math]::Ceiling($w / $script:cellPx); $ch = [int][math]::Ceiling($h / $script:cellPx)
        $counts = @{}
        foreach ($k in 0..3) { $counts[$k] = [int[]]::new($cw * $ch) }
        $total = [int[]]::new($cw * $ch)
        $dark = [int[]]::new($cw * $ch)
        $bright = [int[]]::new($cw * $ch)
        $mid = [int[]]::new($cw * $ch)

        # frame statistics (every 4th pixel): a locked screen or a dead renderer gives a near-black or
        # flat frame that the colour scan alone would pass as clean (Claude, 12 Dec)
        $sum = 0.0; $sumSq = 0.0; $n = 0
        for ($y = 0; $y -lt $h; $y += 4) {
            $row = $y * $stride
            for ($x = 0; $x -lt $w; $x += 4) {
                $o = $row + $x * 4
                $lum = 0.299 * $bytes[$o + 2] + 0.587 * $bytes[$o + 1] + 0.114 * $bytes[$o]
                $sum += $lum; $sumSq += $lum * $lum; $n++
            }
        }
        $mean = if ($n) { $sum / $n } else { 0 }
        $std = if ($n) { [math]::Sqrt([math]::Max(0, $sumSq / $n - $mean * $mean)) } else { 0 }

        for ($y = 0; $y -lt $h; $y++) {
            $row = $y * $stride
            $cy = [int][math]::Floor($y / $script:cellPx) * $cw
            for ($x = 0; $x -lt $w; $x++) {
                $o = $row + $x * 4
                $b = $bytes[$o]; $gr = $bytes[$o + 1]; $r = $bytes[$o + 2]
                $c = $cy + [int][math]::Floor($x / $script:cellPx)
                $total[$c]++
                if ($r -ge 245 -and $gr -le 20 -and $b -le 20) { $counts[0][$c]++ }
                elseif ($r -ge 245 -and $b -ge 245 -and $gr -le 20) { $counts[1][$c]++ }
                elseif ($b -ge 245 -and $r -le 20 -and $gr -le 20) { $counts[2][$c]++ }
                $lum = 0.299 * $r + 0.587 * $gr + 0.114 * $b
                if ($lum -lt 64) { $dark[$c]++ } elseif ($lum -gt 192) { $bright[$c]++ } else { $mid[$c]++ }
            }
        }

        # checkerboard (the default/missing image): a cell is two-tone (both a dark and a bright
        # cluster, almost nothing in between) and alternates in BOTH axes, whatever the tile size
        # (1 px or 8 px blocks). Only two-tone cells pay for the transition count.
        $checker = [int[]]::new($cw * $ch)
        for ($cyi = 0; $cyi -lt $ch; $cyi++) {
            for ($cxi = 0; $cxi -lt $cw; $cxi++) {
                $c = $cyi * $cw + $cxi
                if ($total[$c] -eq 0) { continue }
                if ($dark[$c] / $total[$c] -lt 0.25 -or $bright[$c] / $total[$c] -lt 0.25) { continue }
                if ($mid[$c] / $total[$c] -gt 0.1) { continue }
                $x0 = $cxi * $script:cellPx; $y0 = $cyi * $script:cellPx
                $x1 = [math]::Min($w - 2, $x0 + $script:cellPx - 1); $y1 = [math]::Min($h - 2, $y0 + $script:cellPx - 1)
                $ht = 0; $vt = 0; $n = 0
                for ($y = $y0; $y -le $y1; $y++) {
                    $row = $y * $stride
                    for ($x = $x0; $x -le $x1; $x++) {
                        $o = $row + $x * 4
                        $l0 = 0.299 * $bytes[$o + 2] + 0.587 * $bytes[$o + 1] + 0.114 * $bytes[$o]
                        $o1 = $o + 4
                        $l1 = 0.299 * $bytes[$o1 + 2] + 0.587 * $bytes[$o1 + 1] + 0.114 * $bytes[$o1]
                        $o2 = $o + $stride
                        $l2 = 0.299 * $bytes[$o2 + 2] + 0.587 * $bytes[$o2 + 1] + 0.114 * $bytes[$o2]
                        if ([math]::Abs($l0 - $l1) -gt 100) { $ht++ }
                        if ([math]::Abs($l0 - $l2) -gt 100) { $vt++ }
                        $n++
                    }
                }
                if ($n -gt 0 -and $ht / $n -ge 0.1 -and $vt / $n -ge 0.1) { $checker[$c] = $total[$c] }
            }
        }

        $flags = New-Object System.Collections.Generic.List[object]
        # a dead/locked frame: nothing rendered, or a flat single colour
        if ($mean -lt 10) {
            $flags.Add([pscustomobject]@{ kind = 'near-black'; x = 0; y = 0; w = $w; h = $h; pixels = $w * $h })
        }
        elseif ($std -lt 8) {
            $flags.Add([pscustomobject]@{ kind = 'uniform'; x = 0; y = 0; w = $w; h = $h; pixels = $w * $h })
        }
        foreach ($k in 0..2) {
            $cellFlags = [bool[]]::new($cw * $ch)
            $pix = [int[]]::new($cw * $ch)
            $any = $false
            for ($i = 0; $i -lt $cellFlags.Length; $i++) {
                if ($total[$i] -gt 0 -and $counts[$k][$i] / $total[$i] -ge 0.5) { $cellFlags[$i] = $true; $pix[$i] = $counts[$k][$i]; $any = $true }
            }
            if ($any) {
                foreach ($r in (Get-Regions $cellFlags $cw $ch $pix)) {
                    if ($r.pixels -ge $MinPixels) { $flags.Add([pscustomobject]@{ kind = $ColorKind[$k]; x = $r.x0; y = $r.y0; w = $r.x1 - $r.x0 + 1; h = $r.y1 - $r.y0 + 1; pixels = $r.pixels }) }
                }
            }
        }
        # checker cells: two-tone cells whose pattern alternates in both axes
        $cellFlags = [bool[]]::new($cw * $ch)
        $pix = [int[]]::new($cw * $ch)
        $any = $false
        for ($i = 0; $i -lt $cellFlags.Length; $i++) {
            if ($checker[$i] -gt 0) { $cellFlags[$i] = $true; $pix[$i] = $checker[$i]; $any = $true }
        }
        if ($any) {
            foreach ($r in (Get-Regions $cellFlags $cw $ch $pix)) {
                if ($r.pixels -ge $MinPixels) { $flags.Add([pscustomobject]@{ kind = 'checker'; x = $r.x0; y = $r.y0; w = $r.x1 - $r.x0 + 1; h = $r.y1 - $r.y0 + 1; pixels = $r.pixels }) }
            }
        }
        return [pscustomobject]@{ file = $file; width = $w; height = $h; mean_luma = [math]::Round($mean, 1); stddev = [math]::Round($std, 1); flags = $flags.ToArray() }
    }
    finally {
        if ($bmp) { $bmp.Dispose() }
        $img.Dispose()
    }
}

$script:cellPx = $Cell
$results = New-Object System.Collections.Generic.List[object]
$bad = 0
foreach ($f in (Get-Files $Path)) {
    $r = Scan-File $f
    $results.Add($r)
    if ($r.flags.Count) {
        $bad++
        $list = ($r.flags | ForEach-Object { "$($_.kind) $($_.w)x$($_.h)@$($_.x),$($_.y) ($($_.pixels)px)" }) -join '; '
        Write-Host ("{0}: {1} flag(s): {2}" -f [IO.Path]::GetFileName($f), $r.flags.Count, $list)
    }
    else {
        Write-Host ("{0}: clean ({1}x{2}, mean luma {3}, stddev {4})" -f [IO.Path]::GetFileName($f), $r.width, $r.height, $r.mean_luma, $r.stddev)
    }
}
if ($Out) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
    $results | ConvertTo-Json -Depth 5 | Set-Content -Path $Out -Encoding UTF8
}
Write-Host ("{0} file(s), {1} with flags" -f $results.Count, $bad)
if ($bad) { exit 1 }



