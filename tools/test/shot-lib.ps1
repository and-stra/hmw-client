$script:win32_ready = $false
function Initialize-Win32 {
    if ($script:win32_ready) { return }
    Add-Type -AssemblyName System.Drawing
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class MwxWin32 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hWnd, ref POINT point);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@
    [MwxWin32]::SetProcessDPIAware() | Out-Null
    $script:win32_ready = $true
}

function Get-GameWindowHandle {
    # the process this run started (-Exe may be e.g. mwx-w1.exe), else any mwx*.exe with a window
    $procs = @()
    if ($env:MWX_SHOT_PID) { $procs = @(Get-Process -Id $env:MWX_SHOT_PID -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }) }
    if ($procs.Count -eq 0) { $procs = @(Get-Process -Name 'mwx*' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }) }
    if ($procs.Count -eq 0) { return [IntPtr]::Zero }
    return $procs[0].MainWindowHandle
}

function Test-BitmapEmpty($bmp) {
    # a driver that refuses PrintWindow often leaves a uniform black image
    $stepX = [Math]::Max(1, [int]($bmp.Width / 8))
    $stepY = [Math]::Max(1, [int]($bmp.Height / 8))
    for ($y = 0; $y -lt $bmp.Height; $y += $stepY) {
        for ($x = 0; $x -lt $bmp.Width; $x += $stepX) {
            $c = $bmp.GetPixel($x, $y)
            if ($c.R -gt 8 -or $c.G -gt 8 -or $c.B -gt 8) { return $false }
        }
    }
    return $true
}

function Save-WindowShot([string]$path) {
    # SHOT-1: PrintWindow returns the title bar but a black D3D11 client area (the swapchain is
    # not a GDI surface), so capture the client area from the screen with the window in front.
    Initialize-Win32
    $handle = Get-GameWindowHandle
    if ($handle -eq [IntPtr]::Zero) { throw "external screenshot: no game window" }

    [MwxWin32]::ShowWindow($handle, 9) | Out-Null                    # SW_RESTORE
    [MwxWin32]::SetForegroundWindow($handle) | Out-Null
    [MwxWin32]::SetWindowPos($handle, [IntPtr](-1), 0, 0, 0, 0, 0x0001 -bor 0x0002) | Out-Null  # TOPMOST, NOMOVE|NOSIZE
    Start-Sleep -Milliseconds 400

    $rect = [MwxWin32+RECT]::new()
    if (-not [MwxWin32]::GetClientRect($handle, [ref]$rect)) { throw "external screenshot: GetClientRect failed" }
    $origin = [MwxWin32+POINT]::new()
    [MwxWin32]::ClientToScreen($handle, [ref]$origin) | Out-Null
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) { throw "external screenshot: empty client rect" }

    $bitmap = New-Object System.Drawing.Bitmap $width, $height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($origin.X, $origin.Y, 0, 0, $bitmap.Size)
    if (Test-BitmapEmpty $bitmap) {
        $hdc = $graphics.GetHdc()
        $printed = [MwxWin32]::PrintWindow($handle, $hdc, 2)
        $graphics.ReleaseHdc($hdc)
        if (-not $printed) { $graphics.CopyFromScreen($origin.X, $origin.Y, 0, 0, $bitmap.Size) }
    }
    $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose()
    $bitmap.Dispose()
    [MwxWin32]::SetWindowPos($handle, [IntPtr](-2), 0, 0, 0, 0, 0x0001 -bor 0x0002) | Out-Null  # NOTOPMOST
    return $path
}

