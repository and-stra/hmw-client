# EXC-1: prove the exception filter with the debug-only `mwx_debug_crash main|worker`.
# One client per run: wait for the main menu, force the crash, then
#   worker - the process must exit and write exactly one dump (0xC0000005, no 0xC0000025)
#   main   - the client must come back to the main menu, exactly one dump
# Prints the new dump files and their info.txt exception lines.
param(
    [ValidateSet('main', 'worker')]
    [string]$Mode = 'worker',
    [int]$Runs = 1,
    [int]$Port = 27600,
    [string]$Label = '',
    [string]$ClientDir = $env:HMW_CLIENT_DIR,
    [string]$GameDir = $env:HMW_GAME_DIR
)

$ErrorActionPreference = 'Stop'
if (-not $GameDir) { $GameDir = $env:HMW_GAME_DIR }
if (-not $GameDir) { $GameDir = 'F:\games\Call of Duty Modern Warfare Remastered' }
if (-not $Label) { $Label = $Mode }

$exe = Join-Path $GameDir 'mwx.exe'
$dumpDir = Join-Path $GameDir 'minidumps'

function Rpc([int]$p, [string]$method, $params = @{}, [int]$timeout = 3) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$p/rpc" -Method Post -Body $body `
            -ContentType 'application/json' -TimeoutSec $timeout
    } catch {
        return $null
    }
}

$before = @(Get-ChildItem $dumpDir -Filter '*.zip' -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty Name)

for ($i = 1; $i -le $Runs; $i++) {
    $out = Join-Path $env:TEMP "exc11-$Label-$i-$(Get-Date -Format 'HHmmss').out.log"
    $err = Join-Path $env:TEMP "exc11-$Label-$i-$(Get-Date -Format 'HHmmss').err.log"
    $p = $Port + $i
    $process = Start-Process -FilePath $exe -ArgumentList @('-mwx-test', '-memoryfix', '-debugport', "$p",
        '+set', 'mwx_test_mode', '1') -WorkingDirectory $GameDir -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $menu = $false
    while ($watch.Elapsed.TotalSeconds -lt 180) {
        if ($process.HasExited) { break }
        $s = Rpc $p 'status'
        if ($s -and $s.result -and $s.result.main_menu) { $menu = $true; break }
        Start-Sleep -Milliseconds 500
    }

    $result = [ordered]@{ run = $i; mode = $Mode; menu = $menu; recovered = $false
        exited = $false; exit_code = $null; dumps = @(); codes = @() }

    if ($menu) {
        Rpc $p 'command' @{ command = "mwx_debug_crash $Mode" } 10 | Out-Null

        if ($Mode -eq 'worker') {
            $result.exited = $process.WaitForExit(60000)
            if ($result.exited) { $result.exit_code = ('0x{0:X8}' -f $process.ExitCode) }
        } else {
            # the recovery drops to the menu: status must answer main_menu again
            $rw = [Diagnostics.Stopwatch]::StartNew()
            Start-Sleep -Seconds 3
            while ($rw.Elapsed.TotalSeconds -lt 60) {
                if ($process.HasExited) { break }
                $s = Rpc $p 'status'
                if ($s -and $s.result -and $s.result.main_menu) { $result.recovered = $true; break }
                $result.last_status = if ($s) { ($s | ConvertTo-Json -Depth 4 -Compress) } else { "no answer" }
                Start-Sleep -Milliseconds 500
            }
        }
    }

    if (-not $process.HasExited) {
        Rpc $p 'command' @{ command = 'quit' } | Out-Null
        if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
    }

    $new = @(Get-ChildItem $dumpDir -Filter '*.zip' -ErrorAction SilentlyContinue |
        Where-Object { $before -notcontains $_.Name } | Sort-Object LastWriteTime)
    foreach ($zip in $new) {
        $result.dumps += $zip.Name
        try {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $z = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
            $entry = $z.Entries | Where-Object { $_.Name -eq 'info.txt' } | Select-Object -First 1
            if ($entry) {
                $reader = New-Object IO.StreamReader($entry.Open())
                $info = $reader.ReadToEnd()
                $reader.Close()
                $m = [regex]::Match($info, 'Exception:\s*(0x[0-9A-Fa-f]+)')
                $a = [regex]::Match($info, 'Address:\s*(0x[0-9A-Fa-f]+)')
                $frames = [regex]::Matches($info, '(?m)^  (\S.*)$') | ForEach-Object { $_.Groups[1].Value }
                $result.codes += "$($m.Groups[1].Value) at $($a.Groups[1].Value) top=$($frames | Select-Object -First 1)"
            }
            $z.Dispose()
        } catch { $result.codes += "unreadable: $($_.Exception.Message)" }
    }

    Write-Host ("{0} run {1}: menu={2} recovered={3} exited={4} ({5}) dumps={6}" -f $Label, $i,
        $menu, $result.recovered, $result.exited, $result.exit_code, $result.dumps.Count)
    if ($result.last_status) { Write-Host "    last status: $($result.last_status)" }
    foreach ($c in $result.codes) { Write-Host "    $c" }

    $before = @(Get-ChildItem $dumpDir -Filter '*.zip' -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name)
    Start-Sleep -Seconds 6
}
