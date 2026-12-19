#Requires -Version 5.1
<#
    flat-scan.ps1 - find world areas of one single colour in match shots (CLEAN-FIX-5 item 8).

        powershell -File tools\test\flat-scan.ps1 -Path F:\hmw-workspace\reports\shots\cf5\before

    A prop without its textures is drawn in one colour: every 16x16 cell inside it has almost no
    variation. Textured surfaces have noise, the sky is bright. A cell is flat when each colour channel
    varies by at most -Spread and the mean brightness is below -MaxLuma; connected flat cells form an
    area, an area of at least -MinCells cells is reported. The HUD corners are left out.
    This is a hint for a person, not a pass/fail gate: deep shadow can be flat too. The hard check for
    the cause is tools\zone\check-techset-overlap.py. Exit code 1 = at least one area.
#>
param([Parameter(Mandatory = $true)][string[]]$Path, [int]$MinCells = 30, [int]$Spread = 4, [int]$MaxLuma = 135, [string]$Out = '')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Collections.Generic; using System.Drawing; using System.Drawing.Imaging;
using System.Runtime.InteropServices;
public static class FlatScan {
    public static List<string> Scan(string file, int minCells, int spread, int maxLuma) {
        using (var bmp = new Bitmap(file)) {
            int w = bmp.Width, h = bmp.Height, cell = 16, cw = w / cell, ch = h / cell;
            var data = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var b = new byte[data.Stride * h]; Marshal.Copy(data.Scan0, b, 0, b.Length); int stride = data.Stride; bmp.UnlockBits(data);
            var flat = new bool[cw * ch]; var luma = new double[cw * ch];
            for (int cy = 0; cy < ch; cy++) for (int cx = 0; cx < cw; cx++) {
                double fx = (cx + 0.5) / cw, fy = (cy + 0.5) / ch;
                if ((fx < 0.22 && fy < 0.32) || fy > 0.82 || (fx > 0.8 && fy > 0.55)) continue;   // minimap, score, ammo
                int[] lo = { 255, 255, 255 }, hi = { 0, 0, 0 }; double sum = 0;
                for (int y = cy * cell; y < (cy + 1) * cell; y++) for (int x = cx * cell; x < (cx + 1) * cell; x++)
                    for (int k = 0; k < 3; k++) { int v = b[y * stride + x * 4 + k]; if (v < lo[k]) lo[k] = v; if (v > hi[k]) hi[k] = v; sum += v; }
                luma[cy * cw + cx] = sum / (cell * cell * 3);
                flat[cy * cw + cx] = hi[0] - lo[0] <= spread && hi[1] - lo[1] <= spread && hi[2] - lo[2] <= spread && luma[cy * cw + cx] < maxLuma;
            }
            var seen = new bool[cw * ch]; var found = new List<string>();
            for (int i = 0; i < flat.Length; i++) {
                if (!flat[i] || seen[i]) continue;
                var todo = new Stack<int>(); todo.Push(i); seen[i] = true; int n = 0, x0 = cw, x1 = 0, y0 = ch, y1 = 0; double sum = 0;
                while (todo.Count > 0) {
                    int c = todo.Pop(), x = c % cw, y = c / cw; n++; sum += luma[c];
                    x0 = Math.Min(x0, x); x1 = Math.Max(x1, x); y0 = Math.Min(y0, y); y1 = Math.Max(y1, y);
                    int[] dx = { 1, -1, 0, 0 }, dy = { 0, 0, 1, -1 };
                    for (int k = 0; k < 4; k++) { int nx = x + dx[k], ny = y + dy[k], m = ny * cw + nx;
                        if (nx < 0 || ny < 0 || nx >= cw || ny >= ch || seen[m] || !flat[m] || Math.Abs(luma[m] - luma[c]) > 6) continue;
                        seen[m] = true; todo.Push(m); }
                }
                if (n >= minCells) found.Add(string.Format("{0} cells {1}x{2}@{3},{4} luma {5:0}", n, (x1 - x0 + 1) * cell, (y1 - y0 + 1) * cell, x0 * cell, y0 * cell, sum / n));
            }
            return found;
        }
    }
}
'@
$files = @($Path | ForEach-Object { if (Test-Path $_ -PathType Container) { Get-ChildItem $_ -Recurse -Filter *.png } else { Get-Item $_ } })
$bad = 0; $rows = @()
foreach ($f in $files) {
    $found = [FlatScan]::Scan($f.FullName, $MinCells, $Spread, $MaxLuma)
    if ($found.Count) { $bad++; Write-Host ("{0}: {1}" -f $f.Name, ($found -join '; ')) }
    $rows += [pscustomobject]@{ file = $f.FullName; areas = @($found) }
}
if ($Out) { ConvertTo-Json $rows -Depth 4 | Set-Content $Out -Encoding UTF8 }
Write-Host ("{0} file(s), {1} with flat areas" -f $files.Count, $bad)
if ($bad) { exit 1 }
