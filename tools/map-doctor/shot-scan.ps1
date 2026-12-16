<#
shot-scan.ps1 - flag screenshots that show an asset fallback (red / magenta / black / flat /
checkerboard). Read-only; decodes with System.Drawing, no dependencies.

Why: the e2e matrix already saves a screenshot per map/mode (217 PNGs in the last run) and
nothing looks at them, so "present-but-wrong" art only reaches the user (CLEAN-FIX-3 C6/C7/
C10, image-4/7/11/12/13/14). This is the cheapest check that looks at pixels.

    powershell -NoProfile -ExecutionPolicy Bypass -File tools\map-doctor\shot-scan.ps1 `
        -Dir F:\hmw-workspace\reports\CLEAN-MATRIX-2

    -Fail      exit 1 when anything is flagged (gate a matrix run)
    -Out       tsv path (default <Dir>\shot-scan.tsv)
    -Red/-Magenta/-Black/-Flat   thresholds (fractions, defaults 0.02/0.01/0.90/0.35)

A flag is a candidate, not a verdict: a red flag on a night map's lava texture is fine, a red
flag on a menu panel is not. The tsv keeps the numbers so a human (or an LLM) can triage.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Dir,
    [string]$Out,
    [switch]$Fail,
    [double]$Red = 0.02,
    [double]$Magenta = 0.01,
    [double]$Black = 0.90,
    [double]$Flat = 0.35,
    [double]$Warm = 0.05,
    [double]$Dark = 0.60,   # column only: dark maps trip it, so it does not flag
    [int]$MinPixels = 200,
    # loading-screen frames are black by design; the matrix names them <map>-load-NN
    [string]$Ignore = '(lobby-card-|-load-\d+)'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

if (-not (Test-Path $Dir)) { throw "no such folder: $Dir" }
if (-not $Out) { $Out = Join-Path (Resolve-Path $Dir) 'shot-scan.tsv' }

if (-not ('ShotScan' -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public class ShotScan
{
    public double Red, Magenta, Black, Flat, Trans, Second, Warm, Dark;
    public int Dominant, Dominant2, Width, Height;

    public static ShotScan Scan(string path)
    {
        var result = new ShotScan();
        using (var source = new Bitmap(path))
        using (var bmp = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppArgb))
        {
            using (var g = Graphics.FromImage(bmp))
            {
                g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.Half;
                g.DrawImage(source, 0, 0, source.Width, source.Height);
            }
            result.Width = bmp.Width;
            result.Height = bmp.Height;

            var rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
            var data = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int step = Math.Max(1, Math.Min(bmp.Width, bmp.Height) / 400);
                int cols = Math.Max(1, bmp.Width / step);
                int rows = Math.Max(1, bmp.Height / step);
                var q = new int[cols * rows];
                int n = 0;
                long red = 0, magenta = 0, black = 0, warm = 0, dark = 0;
                var counts = new System.Collections.Generic.Dictionary<int, int>();

                for (int y = 0; y < rows; y++)
                {
                    IntPtr line = new IntPtr(data.Scan0.ToInt64() + (long)(y * step) * data.Stride);
                    var bytes = new byte[data.Stride];
                    Marshal.Copy(line, bytes, 0, data.Stride);
                    for (int x = 0; x < cols; x++)
                    {
                        int o = (x * step) * 4;
                        int b = bytes[o], gg = bytes[o + 1], r = bytes[o + 2];
                        int max = Math.Max(r, Math.Max(gg, b));
                        int min = Math.Min(r, Math.Min(gg, b));
                        if (r >= 200 && gg <= 70 && b <= 70) red++;
                        if (r >= 180 && b >= 180 && gg <= 80) magenta++;
                        if (max <= 12) black++;
                        if (max <= 40) dark++;
                        if (r >= 160 && (r - gg) >= 60 && (r - b) >= 90) warm++;
                        int key = ((r >> 5) << 6) | ((gg >> 5) << 3) | (b >> 5);
                        q[n++] = key;
                        int c;
                        counts.TryGetValue(key, out c);
                        counts[key] = c + 1;
                    }
                }

                long total = Math.Max(1, n);
                result.Red = (double)red / total;
                result.Magenta = (double)magenta / total;
                result.Black = (double)black / total;
                result.Warm = (double)warm / total;
                result.Dark = (double)dark / total;

                int best = 0, second = 0, bestKey = -1, secondKey = -1;
                foreach (var kv in counts)
                {
                    if (kv.Value > best) { second = best; secondKey = bestKey; best = kv.Value; bestKey = kv.Key; }
                    else if (kv.Value > second) { second = kv.Value; secondKey = kv.Key; }
                }
                result.Dominant = bestKey;
                result.Dominant2 = secondKey;
                result.Flat = (double)best / total;
                result.Second = (double)second / total;

                long changes = 0, pairs = 0;
                for (int y = 0; y < rows; y++)
                {
                    for (int x = 0; x < cols; x++)
                    {
                        int i = y * cols + x;
                        if (x + 1 < cols) { pairs++; if (q[i] != q[i + 1]) changes++; }
                        if (y + 1 < rows) { pairs++; if (q[i] != q[i + cols]) changes++; }
                    }
                }
                result.Trans = (double)changes / Math.Max(1, pairs);
            }
            finally { bmp.UnlockBits(data); }
        }
        return result;
    }
}
'@
}

function Colour([int]$key) {
    if ($key -lt 0) { return '' }
    $r = (($key -shr 6) -band 7) * 32
    $g = (($key -shr 3) -band 7) * 32
    $b = ($key -band 7) * 32
    return ('#{0:X2}{1:X2}{2:X2}' -f $r, $g, $b)
}

$files = Get-ChildItem -Path $Dir -Recurse -File -Include *.png, *.jpg, *.jpeg |
    Where-Object { $_.Name -ne 'contact-sheet.png' -and ($Ignore -eq '' -or $_.FullName -notmatch $Ignore) }
$rows = New-Object System.Collections.Generic.List[object]
$flagged = 0

foreach ($file in $files) {
    try { $s = [ShotScan]::Scan($file.FullName) }
    catch { Write-Warning ("skip {0}: {1}" -f $file.Name, $_.Exception.Message); continue }
    if ($s.Width * $s.Height -lt $MinPixels) { continue }

    $flags = New-Object System.Collections.Generic.List[string]
    if ($s.Red -ge $Red) { $flags.Add('RED') }
    if ($s.Magenta -ge $Magenta) { $flags.Add('MAGENTA') }
    if ($s.Black -ge $Black) { $flags.Add('BLACK') }
    if ($s.Warm -ge $Warm) { $flags.Add('WARM') }
    $dom = [int]$s.Dominant
    $dr = (($dom -shr 6) -band 7) * 32; $dg = (($dom -shr 3) -band 7) * 32; $db = ($dom -band 7) * 32
    $saturated = ([Math]::Max($dr, [Math]::Max($dg, $db)) -ge 150) -and
                 (([Math]::Max($dr, [Math]::Max($dg, $db)) - [Math]::Min($dr, [Math]::Min($dg, $db))) -ge 80)
    if ($s.Flat -ge $Flat -and $saturated) { $flags.Add('FLAT') }
    if ($s.Trans -ge 0.30 -and $s.Flat -ge 0.20 -and $s.Second -ge 0.20) { $flags.Add('CHECKER') }

    $row = [pscustomobject]@{
        file     = $file.FullName.Substring((Resolve-Path $Dir).Path.Length).TrimStart('\')
        size     = '{0}x{1}' -f $s.Width, $s.Height
        flags    = ($flags -join ',')
        red      = [Math]::Round($s.Red, 4)
        magenta  = [Math]::Round($s.Magenta, 4)
        black    = [Math]::Round($s.Black, 4)
        warm     = [Math]::Round($s.Warm, 4)
        dark     = [Math]::Round($s.Dark, 4)
        flat     = [Math]::Round($s.Flat, 3)
        trans    = [Math]::Round($s.Trans, 3)
        dominant = (Colour $dom)
    }
    $rows.Add($row)
    if ($flags.Count -gt 0) {
        $flagged++
        '{0,-44} {1}' -f $row.file, ($flags -join ',')
    }
}

$rows | Export-Csv -Path $Out -NoTypeInformation -Delimiter "`t" -Encoding UTF8
"scanned {0} image(s), flagged {1} -> {2}" -f $rows.Count, $flagged, $Out
if ($Fail -and $flagged -gt 0) { exit 1 }
