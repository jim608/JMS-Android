#Requires -Version 7.0
<#
.SYNOPSIS
Build a history or subtitle library for a local Windows x64 experiment.
.EXAMPLE
pwsh -NoProfile -File scripts/build_jms_history_local.ps1
.EXAMPLE
pwsh -NoProfile -File scripts/build_jms_history_local.ps1 -Module subtitles
Use the printed '--dart-define'
only for local Flutter runs or tests. Omit it to use the Dart implementation.
#>
[CmdletBinding()]
param(
    [string]$OutputRoot = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'JMS-history-local-1229'),
    [ValidateSet('history', 'subtitles')][string]$Module = 'history'
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'This local build requires Windows and an installed MSVC Rust toolchain.' }
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath
$crate = if ($Module -eq 'subtitles') { 'jms_subtitles' } else { 'jms_history' }
$define = if ($Module -eq 'subtitles') { 'JMS_SUBTITLE_RUST_LIBRARY' } else { 'JMS_HISTORY_RUST_LIBRARY' }
$manifest = Join-Path $project "native/$crate/Cargo.toml"
. (Join-Path $PSScriptRoot 'jms_windows_rust_flags.ps1')

# Use a fresh directory so a stale DLL cannot pass verification or be overwritten.
# Disallow repository paths and junctions, including when the destination is new.
if ($OutputRoot -notmatch '^[A-Za-z]:[\\/]' -or $OutputRoot.Substring(2) -match '[:\r\n]') {
    throw 'OutputRoot must be an absolute local directory.'
}
$root = [IO.DirectoryInfo]::new([IO.Path]::GetFullPath($OutputRoot))
if (-not $root.Parent -or [IO.DriveInfo]::new($root.Root.Name).DriveType -eq 'Network') {
    throw 'Choose a local output directory below a drive root.'
}
for ($dir = $root; $null -ne $dir; $dir = $dir.Parent) {
    if ($dir.FullName -eq $project -or (Test-Path -LiteralPath (Join-Path $dir.FullName '.git'))) {
        throw 'OutputRoot must be outside all repositories.'
    }
    if ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'OutputRoot cannot cross a symbolic link or junction.'
    }
}
$target = Join-Path $root.FullName ([guid]::NewGuid().ToString('N'))
$triple = 'x86_64-pc-windows-msvc'
$oldFlags = $env:CARGO_ENCODED_RUSTFLAGS
$oldAutoInstall = $env:RUSTUP_AUTO_INSTALL
Push-Location -LiteralPath $project
try {
    $env:RUSTUP_AUTO_INSTALL = '0'
    $env:CARGO_ENCODED_RUSTFLAGS = Get-JmsWindowsRustFlags -ProjectRoot $project
    & rtk proxy cargo build --manifest-path $manifest --target $triple --target-dir $target --release --locked --offline
    if ($LASTEXITCODE -ne 0) { throw 'Offline build failed. Check the installed target and locked crate cache.' }
} finally {
    $env:CARGO_ENCODED_RUSTFLAGS = $oldFlags
    $env:RUSTUP_AUTO_INSTALL = $oldAutoInstall
    Pop-Location
}

# Check the PE export table without loading or running the generated library.
$dll = Join-Path $target "$triple/release/${crate}.dll"
$stream = [IO.File]::OpenRead($dll)
try {
    $pe = [System.Reflection.PortableExecutable.PEReader]::new($stream)
    try {
        $headers = $pe.PEHeaders
        $exports = $headers.PEHeader.ExportTableDirectory
        if (-not $headers.IsDll -or $headers.CoffHeader.Machine -ne 'Amd64' -or $exports.Size -lt 40) {
            throw 'Expected an x64 DLL with named exports.'
        }
        $directory = $pe.GetSectionData($exports.RelativeVirtualAddress).GetReader()
        $directory.Offset = 24 # IMAGE_EXPORT_DIRECTORY.NumberOfNames
        $count = $directory.ReadInt32()
        $directory.Offset = 32 # IMAGE_EXPORT_DIRECTORY.AddressOfNames
        $names = $pe.GetSectionData($directory.ReadInt32()).GetReader()
        $symbol = if ($Module -eq 'subtitles') { 'jms_srt_index_v1' } else { 'jms_history_page_v1' }
        $found = $false
        for ($i = 0; $i -lt $count; $i++) {
            $name = $pe.GetSectionData($names.ReadInt32()).GetReader()
            if ($name.RemainingBytes -gt $symbol.Length -and $name.ReadUTF8($symbol.Length) -ceq $symbol -and $name.ReadByte() -eq 0) {
                $found = $true
                break
            }
        }
        if (-not $found) { throw "Expected exported function $symbol." }
    } finally {
        $pe.Dispose()
    }
} finally {
    $stream.Dispose()
}

$hash = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Output "SHA256 $hash  $dll"
Write-Output ("'--dart-define=$define={0}'" -f $dll.Replace("'", "''"))
