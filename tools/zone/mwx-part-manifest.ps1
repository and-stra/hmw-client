# Q20 2e: rebuild the q20_mwx part manifest with its surface rows and make sure every LOD surface
# file is in the part source.
#
# The repack builds a part from its manifest (work\dump\q20_mwx\q20_mwx.csv). A manifest with only
# `xmodel` rows builds the models without their surfaces: the game then draws the missing-model
# plane (the h2 guns, 7 Dec). Every .xmb carries its surface names as strings; a name that has a
# matching .xsb in one of the dumps is a surface of the model -> copy the file and list it as
# `xmodelsurfs,<name>`. Name-based, no pattern guessing (the `_lodvm100` and hash names both work).
param(
    [string]$DumpRoot = "F:\hmw-workspace\work\dump",
    [string]$Dst = "F:\hmw-workspace\work\dump\q20_mwx"
)
$ErrorActionPreference = "Stop"
$dstSurf = Join-Path $Dst 'xsurface'
New-Item -ItemType Directory -Force -Path $dstSurf | Out-Null

# index every .xsb in the dumps once
$index = @{}
foreach ($dir in @(Get-ChildItem $DumpRoot -Directory | ForEach-Object { Join-Path $_.FullName 'xsurface' }) +
        @((Join-Path $DumpRoot 'weapon_models\xsurface')) + @('F:\games\Call of Duty Modern Warfare Remastered\dump\weapon_models\xsurface')) {
    if (-not (Test-Path $dir)) { continue }
    foreach ($f in Get-ChildItem $dir -Filter *.xsb) {
        if (-not $index.ContainsKey($f.BaseName)) { $index[$f.BaseName] = $f.FullName }
    }
}
$rows = New-Object System.Collections.Generic.List[string]
$copied = 0
$missing = New-Object System.Collections.Generic.List[string]
foreach ($file in (Get-ChildItem (Join-Path $Dst 'xmodel') -Filter *.xmb | Sort-Object Name)) {
    $rows.Add("xmodel,$($file.BaseName)")
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($file.FullName))
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($m in [regex]::Matches($text, '[A-Za-z0-9_]{6,}')) {
        $name = $m.Value
        if ($found.Contains($name)) { continue }
        if ($index.ContainsKey($name)) {
            $found.Add($name)
            $rows.Add("xmodelsurfs,$name")
            $target = Join-Path $dstSurf "$name.xsb"
            if (-not (Test-Path $target)) { Copy-Item $index[$name] $target; $copied++ }
        }
    }
    if ($found.Count -eq 0) { $missing.Add($file.BaseName) }
}
Set-Content (Join-Path $Dst 'q20_mwx.csv') -Value $rows -Encoding ASCII
"manifest: $($rows.Count) rows ($((@($rows | Where-Object { $_ -like 'xmodel,*' })).Count) models, $((@($rows | Where-Object { $_ -like 'xmodelsurfs,*' })).Count) surfaces), $copied surface file(s) copied"
if ($missing.Count) { "model(s) with no surface file found:"; $missing | ForEach-Object { "  $_" } }