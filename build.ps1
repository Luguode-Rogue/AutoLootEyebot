# Run from PowerShell 7. Native failures must terminate packaging.
param([switch]$Package)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Push-Location $PSScriptRoot
try {
    if (!$env:F4SE_SRC) { throw 'Set F4SE_SRC to the SDK src directory.' }
    xmake f -y -p windows -a x64 -m releasedbg --runtimes=MT
    xmake -y -j 8 ALE_Batch
    $stage = Join-Path $PSScriptRoot 'build/package'
    $plugins = Join-Path $stage 'F4SE/Plugins'
    $docs = Join-Path $stage 'Docs/AutoLootEyebot'
    New-Item -ItemType Directory -Force -Path $plugins,$docs | Out-Null
    Copy-Item 'dist/F4SE/Plugins/ALE_Batch.dll' $plugins
    # Sanitize the static library's diagnostic filename in the package only.
    # Match a complete NUL-terminated string, retaining its address and size.
    $dll = Join-Path $plugins 'ALE_Batch.dll'
    $bytes = [IO.File]::ReadAllBytes($dll)
    $text = [Text.Encoding]::Latin1.GetString($bytes)
    foreach ($sep in @('/', '\')) {
        $leaf = "F4SE${sep}Interfaces.h"
        $path = "$PSScriptRoot\vendor\commonlibf4\include\$leaf"
        $old = [Text.Encoding]::Latin1.GetString([Text.Encoding]::UTF8.GetBytes($path))
        $text = $text.Replace("$old`0", $leaf.PadRight($old.Length + 1, [char]0))
    }
    if ($text.Contains($PSScriptRoot)) { throw 'Unredacted build directory in package DLL' }
    [IO.File]::WriteAllBytes($dll, [Text.Encoding]::Latin1.GetBytes($text))
    Copy-Item 'vendor/commonlibf4/LICENSE','vendor/commonlibf4/EXCEPTIONS' $docs
    Copy-Item 'README.md' $docs
    Copy-Item 'vendor/commonlibf4/lib/commonlib-shared/LICENSE' "$docs/CommonLib-Shared-LICENSE"
    Copy-Item 'vendor/commonlibf4/lib/commonlib-shared/EXCEPTIONS' "$docs/CommonLib-Shared-EXCEPTIONS"
    $pc = $env:PAPYRUS_COMPILER
    $imports = $env:PAPYRUS_IMPORTS
    if (!$pc -or !$imports) { throw 'Set PAPYRUS_COMPILER and PAPYRUS_IMPORTS.' }
    New-Item -ItemType Directory -Force -Path "$stage/Scripts" | Out-Null
    Push-Location '.'
    try {
        & "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /platform:x86 "/reference:$pc\PCompiler.dll" Compile.cs
        foreach ($script in 'ALE_Batch','ALE_Logistics','ALE_RemoteEffect') {
            & .\Compile.exe $pc "$PWD;$imports" $script
            # Replace only compiler metadata, before the assembler writes the PEX.
            $asm = [IO.File]::ReadAllText("$PWD/$script.pas")
            $asm = $asm -replace '(?m)^  \.source "[^"]*"', ('  .source "' + $script + '.psc"')
            $asm = $asm -replace '(?m)^  \.user "[^"]*"', '  .user "Luguode-Rogue"'
            $asm = $asm -replace '(?m)^  \.computer "[^"]*"', '  .computer "CommonLibF4"'
            [IO.File]::WriteAllText("$PWD/$script.pas", $asm)
            & "$pc\PapyrusAssembler.exe" $script
            Copy-Item "$script.pex" "$stage/Scripts"
        }
    } finally { Pop-Location }
    python -B plugin.py "$env:FO4_DATA/Fallout4.esm" $stage
    python -B mcm.py $stage
    if ($Package) {
        New-Item -ItemType Directory -Force -Path 'Packages' | Out-Null
        $archive = Join-Path $PSScriptRoot 'Packages/AutoLootEyebot-1.5.18-CommonLibF4-1.10.163.zip'
        Compress-Archive -Path "$stage/*" -DestinationPath $archive -Force
        Get-FileHash $archive
    } else {
        Write-Output "MO2 files: $stage"
    }
} finally { Pop-Location }
