#requires -Version 5.1
<#
.SYNOPSIS
Check a local JMS bundle against a trusted portable ZIP, then start one edition.
.DESCRIPTION
Close JMS first. Use the SHA256 from the trusted release or build receipt.
The ZIP must contain one top-level folder. Keep each version in a separate,
user-controlled local directory. The launcher never extracts or installs it.
An Early build requires both JMS_TEST_PROFILE_BUILD flags. Its native runner
owns a sibling directory named <Bundle>-EarlyProfile. Original uses the
normal JMS profile. Choose another bundle with its own ZIP and digest to
switch versions. Use -VerifyOnly to check the launch plan without starting JMS.
.EXAMPLE
.\Start-JmsWindowsEdition.ps1 -Edition Early -Bundle D:\JMS\Early -PortableZip D:\JMS\Early.zip -Sha256 $earlyDigest
.EXAMPLE
.\Start-JmsWindowsEdition.ps1 -Edition Original -Bundle D:\JMS\Original -PortableZip D:\JMS\Original.zip -Sha256 $originalDigest
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Original', 'Early')][string]$Edition,
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$PortableZip,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-Fa-f]{64}\z')][string]$Sha256,
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Windows is required.' }
Add-Type -AssemblyName System.IO.Compression

function Assert-JmsLocalPath([string]$Path) {
    if ($Path -notmatch '^[a-z]:\\[^\\]' -or $Path.Substring(3) -match '[:*?"<>|\x00-\x1F]|[. ](\\|$)' -or
        [IO.Path]::GetFullPath($Path) -cne $Path -or [IO.DriveInfo]::new($Path.Substring(0, 3)).DriveType -ne 'Fixed') {
        throw 'Use an absolute path on a fixed local drive.'
    }
    $current = $Path.Substring(0, 3)
    foreach ($part in $Path.Substring(3).Split('\')) {
        $current = [IO.Path]::Combine($current, $part)
        if ([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Linked paths are not allowed.'
        }
    }
}

function Get-JmsDigest([IO.Stream]$Stream) {
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($algorithm.ComputeHash($Stream)).Replace('-', '') }
    finally { $algorithm.Dispose() }
}

function Confirm-JmsPayload([IO.Compression.ZipArchive]$Archive, [Collections.Generic.List[IO.Stream]]$Locks) {
    $files = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    $directories = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $root = $null
    foreach ($entry in $Archive.Entries) {
        $name = $entry.FullName.Replace('/', '\')
        $components = $name.Split('\', 2)
        if ($components.Count -ne 2 -or $name -match '(^|\\)\\|[:*?"<>|\x00-\x1F]|[. ](\\|$)') {
            throw 'Unsafe portable ZIP entry.'
        }
        if (!$root) { $root = $components[0] }
        if ($components[0] -cne $root) { throw 'Expected one portable ZIP root.' }
        $relative = $components[1]
        if (!$relative) { continue }
        if (!$name.EndsWith('\')) { $files.Add($relative, $entry) }
        $dir = [IO.Path]::GetDirectoryName($relative)
        while ($dir -and $directories.Add($dir)) { $dir = [IO.Path]::GetDirectoryName($dir) }
    }
    foreach ($required in 'jms.exe', 'flutter_windows.dll', 'sqlite3.dll', 'data\app.so') {
        if (!$files.ContainsKey($required)) { throw "Missing ZIP payload: $required" }
    }

    # Never use archive paths as filesystem or execution targets. Hold the
    # verified files open without write/delete sharing through process creation.
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Bundle)
    while ($pending.Count) {
        foreach ($path in [IO.Directory]::EnumerateFileSystemEntries($pending.Pop())) {
            $relative = $path.Substring($Bundle.Length + 1)
            $attributes = [IO.File]::GetAttributes($path)
            if ($attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked entry: $relative" }
            if ($attributes -band [IO.FileAttributes]::Directory) {
                if (!$directories.Contains($relative)) { throw "Unexpected directory: $relative" }
                $pending.Push($path)
                continue
            }
            if (!$files.ContainsKey($relative)) {
                # Inno Setup places its own uninstaller beside the release files.
                if ($Edition -eq 'Original' -and $relative -match '\Aunins[0-9]{3}\.(exe|dat|msg)\z') { continue }
                throw "Unexpected file: $relative"
            }
            $actual = [IO.File]::OpenRead($path)
            $Locks.Add($actual)
            $expected = $files[$relative].Open()
            try {
                if ($actual.Length -ne $files[$relative].Length -or
                    (Get-JmsDigest $actual) -ne (Get-JmsDigest $expected)) {
                    throw "Bundle differs from ZIP: $relative"
                }
            } finally { $expected.Dispose() }
            [void]$files.Remove($relative)
        }
    }
    if ($files.Count) { throw 'Bundle is missing portable ZIP files.' }
}

$Bundle = $Bundle.Replace('/', '\').TrimEnd('\')
$PortableZip = $PortableZip.Replace('/', '\')
Assert-JmsLocalPath $Bundle
Assert-JmsLocalPath $PortableZip

$locks = [Collections.Generic.List[IO.Stream]]::new()
$source = [IO.File]::OpenRead($PortableZip)
try {
    if ((Get-JmsDigest $source) -ne $Sha256) { throw 'Portable ZIP SHA256 mismatch.' }
    $source.Position = 0
    $archive = [IO.Compression.ZipArchive]::new($source, [IO.Compression.ZipArchiveMode]::Read, $true)
    try { Confirm-JmsPayload $archive $locks }
    finally { $archive.Dispose() }

    $exe = [IO.Path]::Combine($Bundle, 'jms.exe')
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    if ($info.ProductName -cne 'JMS' -or $info.InternalName -cne 'com.jim608.jms' -or
        $info.OriginalFilename -cne 'jms.exe' -or $info.CompanyName -cne 'Jim608' -or $info.IsDebug) {
        throw 'Expected the JMS Windows release runner.'
    }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $exe
    $start.WorkingDirectory = $Bundle
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['PATH'] = [Environment]::SystemDirectory
    if ($Edition -eq 'Early') {
        if (!$info.IsSpecialBuild -or $info.SpecialBuild -cne 'JMS_TEST_PROFILE_BUILD=ON') {
            throw 'Early requires the isolated Windows runner.'
        }
        $start.Arguments = '--profile-dir "' + $Bundle + '-EarlyProfile"'
    } elseif ($info.IsSpecialBuild -or $info.SpecialBuild) {
        throw 'Original requires a regular Windows runner.'
    }
    if ($VerifyOnly) {
        return [pscustomobject]@{
            Edition = $Edition
            Executable = $start.FileName
            Arguments = $start.Arguments
            Version = $info.ProductVersion
            VerifiedFiles = $locks.Count
        }
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Launch JMS from a non-elevated PowerShell window.'
    }
    if ([Diagnostics.Process]::GetProcessesByName('jms').Length) { throw 'Close JMS before switching editions.' }
    [Diagnostics.Process]::Start($start).Dispose()
} finally {
    foreach ($stream in $locks) { $stream.Dispose() }
    $source.Dispose()
}
