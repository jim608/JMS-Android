#requires -Version 5.1
# Synthetic offline tests. Build PE version resources only, never start a runner.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$runner = [IO.Path]::GetDirectoryName($PSScriptRoot)
$launcher = [IO.Path]::GetFullPath((Join-Path $runner '..\..\scripts\Start-JmsWindowsEdition.ps1'))
$programs = [Environment]::GetFolderPath('ProgramFilesX86')
$kits = Join-Path $programs 'Windows Kits\10'
$rc = Get-ChildItem -Path "$kits\bin\*\x64\rc.exe" | Sort-Object FullName -Descending | Select-Object -First 1
$include = Join-Path "$kits\Include" $rc.Directory.Parent.Name
$link = Get-ChildItem -Path "$programs\Microsoft Visual Studio\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\link.exe" |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$rc -or !$link) { throw 'Install Windows SDK and Visual Studio x64 build tools to run the resource fixtures.' }

function New-JmsFixture([int]$Mode) {
    $bundle = Join-Path $fixture "Synthetic JMS $Mode"
    $resource = Join-Path $fixture "$Mode.res"
    $zip = Join-Path $fixture "$Mode.zip"
    [void][IO.Directory]::CreateDirectory("$bundle\data")
    & $rc.FullName /nologo /x /I "$include\um" /I "$include\shared" /I $runner /d "JMS_TEST_PROFILE_BUILD=$Mode" /fo $resource "$runner\Runner.rc"
    if ($LASTEXITCODE) { throw 'Runner.rc fixture compilation failed.' }
    & $link.FullName /nologo /dll /noentry /machine:x64 "/out:$bundle\jms.exe" $resource
    if ($LASTEXITCODE) { throw 'Resource-only fixture linking failed.' }
    foreach ($name in 'data\app.so', 'flutter_windows.dll', 'sqlite3.dll') {
        [IO.File]::WriteAllText("$bundle\$name", 'synthetic')
    }
    [IO.Compression.ZipFile]::CreateFromDirectory($bundle, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    return @{
        Bundle = $bundle
        PortableZip = $zip
        Sha256 = (Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant()
        VerifyOnly = $true
    }
}

function Assert-JmsRejected([scriptblock]$Check, [string]$Reason) {
    try { & $Check }
    catch {
        if (!$_.Exception.Message.Contains($Reason)) { throw }
        return
    }
    throw "Expected rejection: $Reason"
}

$fixtureName = 'launcher-' + [guid]::NewGuid().ToString('N')
$fixture = Join-Path $PSScriptRoot $fixtureName
[void][IO.Directory]::CreateDirectory($fixture)
try {
    $normal = New-JmsFixture 0
    $early = New-JmsFixture 1
    $mainPlan = & $launcher -Edition Original @normal
    $testPlan = & $launcher -Edition Early @early
    if ($mainPlan.Arguments -or $mainPlan.Executable -cne "$($normal.Bundle)\jms.exe") { throw 'Original launch' }
    if ($testPlan.Arguments -cne ('--profile-dir "' + $early.Bundle + '-EarlyProfile"') -or
        $testPlan.Executable -cne "$($early.Bundle)\jms.exe") { throw 'Isolated launch' }
    if ($mainPlan.Version -cne $testPlan.Version -or $testPlan.VerifiedFiles -ne 4) { throw 'Version or inventory' }
    if ([IO.Directory]::Exists($early.Bundle + '-EarlyProfile')) { throw 'Verification created a profile.' }
    Assert-JmsRejected { & $launcher -Edition Early @normal } 'isolated Windows runner'
    Assert-JmsRejected { & $launcher -Edition Original @early } 'regular Windows runner'
    $bad = $early.Clone()
    $bad.Sha256 = '0' * 64
    Assert-JmsRejected { & $launcher -Edition Early @bad } 'SHA256 mismatch'
    foreach ($path in '.\relative', '\\invalid.example\share', 'D:\JMS\..\JMS', 'D:\JMS:stream') {
        $bad = $early.Clone()
        $bad.Bundle = $path
        Assert-JmsRejected { & $launcher -Edition Early @bad } 'absolute path'
    }
    $junction = Join-Path $fixture 'alias'
    [void](New-Item -ItemType Junction -Path $junction -Target $early.Bundle)
    try {
        $aliasInput = $early.Clone()
        $aliasInput.Bundle = $junction
        Assert-JmsRejected { & $launcher -Edition Early @aliasInput } 'Linked paths'
    } finally { [IO.Directory]::Delete($junction) }

    [IO.File]::WriteAllText("$($normal.Bundle)\unins000.dat", 'setup')
    [void](& $launcher -Edition Original @normal)
    [IO.File]::WriteAllText("$($normal.Bundle)\rogue.dll", 'extra')
    Assert-JmsRejected { & $launcher -Edition Original @normal } 'Unexpected file'
    [IO.File]::WriteAllText("$($early.Bundle)\data\app.so", 'different')
    Assert-JmsRejected { & $launcher -Edition Early @early } 'Bundle differs'
    [IO.File]::Delete("$($early.Bundle)\data\app.so")
    Assert-JmsRejected { & $launcher -Edition Early @early } 'missing portable ZIP files'
    Write-Output 'Passed offline Windows edition launch plans, PE flags, paths and payload checks.'
} finally {
    $target = Get-Item -LiteralPath $fixture -Force
    if ($target.Parent.FullName -cne $PSScriptRoot -or $target.Name -cne $fixtureName -or
        ($target.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected fixture directory.' }
    Remove-Item -LiteralPath $target.FullName -Recurse -Force
}
