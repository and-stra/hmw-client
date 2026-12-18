#Requires -Version 5.1
# crash-lib.ps1 - CF4-A: which crash dumps belong to THIS client. Several lanes share one minidumps
# folder, so a dump is matched by the "Process: <pid>" line that the client writes into info.txt.
# Dot-source it.

function Get-DumpInfo([string]$path)
{
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    for ($try = 0; $try -lt 5; $try++)
    {
        try
        {
            $zip = [IO.Compression.ZipFile]::OpenRead($path)
            try
            {
                $entry = $zip.GetEntry('info.txt')
                if (-not $entry) { return $null }
                $reader = [IO.StreamReader]::new($entry.Open())
                $text = $reader.ReadToEnd()
                $reader.Dispose()
            }
            finally { $zip.Dispose() }
            $procId = if ($text -match '(?m)^Process: (\d+)') { [int]$Matches[1] } else { 0 }
            $address = if ($text -match '(?m)^Address: (0x[0-9A-Fa-f]+)') { $Matches[1] } else { '' }
            $assets = @([regex]::Matches($text, '(?m)^  (\w+): 0x[0-9A-F]+  -> (\S+)') |
                ForEach-Object { $_.Groups[1].Value + '=' + $_.Groups[2].Value })
            return [pscustomobject]@{ name = (Split-Path -Leaf $path); process = $procId; address = $address
                assets = $assets; first_chance = ((Split-Path -Leaf $path) -match 'firstchance') }
        }
        catch { Start-Sleep -Seconds 1 }   # the client may still be writing the zip
    }
    return $null
}

# every dump of process $ProcessId that is not in $Before (file names)
function Get-OwnDumps([string]$GameDir, [int]$ProcessId, [string[]]$Before)
{
    $files = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' -ErrorAction SilentlyContinue |
        Where-Object { $Before -notcontains $_.Name } | Sort-Object LastWriteTime)
    return @($files | ForEach-Object { Get-DumpInfo $_.FullName } | Where-Object { $_ -and $_.process -eq $ProcessId })
}

# A crashed client keeps running while it writes the dump and shows its message box, so "has not
# exited" does not mean "alive". Returns $true when the client crashed or is gone.
function Test-ClientCrashed($Process, [string]$GameDir, [string[]]$Before, [scriptblock]$Ping)
{
    for ($i = 0; $i -lt 8; $i++)
    {
        if ($Process.HasExited) { return $true }
        if (@(Get-OwnDumps $GameDir $Process.Id $Before | Where-Object { -not $_.first_chance }).Count) { return $true }
        if (& $Ping) { return $false }
        Start-Sleep -Seconds 3
    }
    return $true   # 8 unanswered pings: hung
}
