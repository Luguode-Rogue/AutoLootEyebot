$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$game = 'E:\Fallout 4_v1.10.163.0_'
$tools = 'E:\SteamLibrary\steamapps\common\Fallout 4\Papyrus Compiler'
$python = 'python'
$library = (Get-Item "$root\mods\*Papyrus Common Library*\Scripts\Source\User").FullName
$eden = (Get-Item "$root\mods\*Garden of Eden Papyrus*\Scripts\Source\User").FullName
$vanilla = "$root\_phase1_papyrus_probe\import"
$mcm = (Get-Item "$root\mods\*Mod Configuration Menu 1.39*\Scripts\Source\User").FullName
$imports = "$game\Scripts\Source;$library;$eden;$mcm;$vanilla;$PSScriptRoot"
$output = "$PSScriptRoot\dist"
New-Item -ItemType Directory -Force -Path "$output\Scripts" | Out-Null
Push-Location $PSScriptRoot
try {
    & "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /platform:x86 "/reference:$tools\PCompiler.dll" Compile.cs
    if ($LASTEXITCODE) { throw "Compiler host build failed" }
    & .\native\build.cmd
    if ($LASTEXITCODE) { throw "F4SE batch build failed ($LASTEXITCODE)" }
    foreach ($script in 'ALE_Batch', 'ALE_Logistics', 'ALE_RemoteEffect') {
        & .\Compile.exe $tools $imports $script
        if ($LASTEXITCODE) { throw "$script compilation failed ($LASTEXITCODE)" }
        & "$tools\PapyrusAssembler.exe" $script
        if ($LASTEXITCODE) { throw "$script assembly failed ($LASTEXITCODE)" }
        Copy-Item -LiteralPath "$script.pex" -Destination "$output\Scripts"
    }
    & $python -B "$PSScriptRoot\plugin.py" "$game\Data\Fallout4.esm" "$output"
    if ($LASTEXITCODE) { throw "ESP generation failed ($LASTEXITCODE)" }
    & $python -B "$PSScriptRoot\mcm.py" "$output"
    if ($LASTEXITCODE) { throw "MCM generation failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}

