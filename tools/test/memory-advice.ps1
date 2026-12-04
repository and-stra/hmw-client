# QUEUE-19 Mb: run the three -memory-advice-test cases with the q19-mem build.
# Each case starts the client once, reads the [memory] line and checks for the warning box.
$ErrorActionPreference = 'Stop'
$game = 'F:\games\Call of Duty Modern Warfare Remastered'
$log = Join-Path $game 'mwx-logs\load_times.log'
$flag = Join-Path $game 'players2\mwx-pagefile-warned'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class MbWin {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string n);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
}
'@

$cases = @(
    @{ name = 'fixed-16GB'; value = '16,C:\pagefile.sys 1024 2048'; expect = 'warning' },
    @{ name = 'system-managed'; value = '16,?:\pagefile.sys'; expect = 'ok' },
    @{ name = 'none'; value = '16,'; expect = 'warning' }
)

function Run-Case($value) {
    if (Test-Path $flag) {
        $archive = 'F:\archive\2026-12-04_q19-mem\players2'
        New-Item -ItemType Directory -Force -Path $archive | Out-Null
        Move-Item $flag (Join-Path $archive ("mwx-pagefile-warned-" + [DateTime]::Now.Ticks)) -Force
    }
    $before = (Get-Content $log -ErrorAction SilentlyContinue | Measure-Object -Line).Lines
    $clientArgs = @('-debugport', '27707', '+set', 'mwx_test_mode', '1', '+set', 'r_mode', '-1',
              '+set', 'r_customwidth', '800', '+set', 'r_customheight', '450',
              ("-memory-advice-test=`"" + $value + "`""), '-mwx-test')
    $p = Start-Process -FilePath (Join-Path $game 'mwx.exe') -ArgumentList $clientArgs -WorkingDirectory $game -PassThru
    Start-Sleep -Seconds 35
    $box = [MbWin]::FindWindow('#32770', 'Modern Warfare Remastered - memory')
    $line = (Get-Content $log | Select-Object -Skip $before | Where-Object { $_ -match '\[memory\]' } | Select-Object -Last 1)
    if ($box -ne [IntPtr]::Zero) {
        [MbWin]::PostMessage($box, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
        Start-Sleep -Milliseconds 800
    }
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Seconds 2
    [pscustomobject]@{ case = $value; box = ($box -ne [IntPtr]::Zero); line = $line }
}

$results = foreach ($case in $cases) { Run-Case $case.value }
$results | ForEach-Object { "case [{0}] box={1}`n  {2}" -f $_.case, $_.box, $_.line }

