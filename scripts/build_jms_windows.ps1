param(
    [string]$SourceCommit = '',
    [string]$Version = '',
    [int]$BuildNumber = 0,
    [string]$PrivateConfig = '',
    [string]$NativeMaterials = '',
    [switch]$PortableOnly
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $projectRoot

$versionMatch = [regex]::Match((Get-Content -LiteralPath 'pubspec.yaml' -Raw), '(?m)^version:\s*([^\s+]+)\+(\d+)\s*$')
if (-not $versionMatch.Success) { throw 'pubspec.yaml must declare versionName+versionCode' }
if (-not $Version) { $Version = $versionMatch.Groups[1].Value }
if ($Version -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:-[a-zA-Z0-9.-]+)?$') { throw 'Invalid version' }
$versionCode = [int]$versionMatch.Groups[2].Value
if ($BuildNumber -gt 0) { $versionCode = $BuildNumber }
if ($versionCode -lt 1 -or $versionCode -gt 65535) { throw 'Windows build number must be 1..65535' }
$flutterPath = Join-Path $projectRoot '.jms-tools\flutter\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutterPath)) { throw 'Pinned Flutter SDK is missing' }
$enginePath = Join-Path (Split-Path -Parent $flutterPath) 'cache/artifacts/engine/windows-x64-release'
$engineLicense = Join-Path $enginePath 'license.windows_flutter.md'
if (-not (Test-Path -LiteralPath $engineLicense -PathType Leaf)) {
    throw 'The pinned Flutter SDK is missing the Windows x64 release engine license'
}

if ($SourceCommit -ne '') {
    if ($SourceCommit -cnotmatch '^[a-f0-9]{40}$') { throw 'SourceCommit must be a full lowercase Git SHA-1' }
    $pythonPath = Join-Path $projectRoot '.jms-tools\python\Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $pythonPath)) { throw 'Snapshot verifier Python is missing' }
    & rtk proxy $pythonPath 'scripts/verify_jms_snapshot.py' --commit $SourceCommit
    if ($LASTEXITCODE -ne 0) { throw 'Source snapshot does not match the current worktree' }
    $sourceId = $SourceCommit.Substring(0, 12)
} else {
    $hashInputs = Get-ChildItem -LiteralPath lib,assets,windows,third_party/screen_brightness_windows,third_party/fvp -File -Recurse |
        Where-Object { $_.FullName -notmatch '[\\/]flutter[\\/]ephemeral[\\/]' } |
        Sort-Object FullName | Get-FileHash -Algorithm SHA256
    $fingerprint = ($hashInputs.Hash -join '') + (Get-FileHash pubspec.lock -Algorithm SHA256).Hash
    $digest = [System.Security.Cryptography.SHA256]::Create()
    try { $sourceId = 'local-' + ([BitConverter]::ToString($digest.ComputeHash([Text.Encoding]::UTF8.GetBytes($fingerprint))).Replace('-', '').Substring(0,12).ToLowerInvariant()) }
    finally { $digest.Dispose() }
}
$buildId = "JMS-$version-windows-$sourceId"
$artifactDir = Join-Path $projectRoot "artifacts\windows\$version"
$bundleDir = Join-Path $projectRoot 'build\windows\x64\runner\Release'
$stageDir = Join-Path $artifactDir "JMS-Windows-$version-x64"
$zipPath = Join-Path $artifactDir "JMS-Windows-$version-x64-portable.zip"
$setupBase = "JMS-Windows-$version-x64-setup"
$setupPath = Join-Path $artifactDir "$setupBase.exe"
if ((Test-Path -LiteralPath $zipPath) -or (Test-Path -LiteralPath $stageDir) -or (Test-Path -LiteralPath $setupPath)) {
    throw 'Windows artifact for this version already exists; refusing to overwrite it'
}

$vswherePath = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswherePath)) {
    throw 'Visual Studio with the Desktop development with C++ workload is required'
}
$visualStudio = & $vswherePath -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($visualStudio)) {
    throw 'Visual Studio C++ x64 tools are missing'
}

$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$privateDefines = @()
if ($PrivateConfig) {
    $privateSettings = Get-Content -LiteralPath $PrivateConfig -Raw | ConvertFrom-Json
    foreach ($setting in $privateSettings.PSObject.Properties) {
        if ($setting.Name -notin @('JMS_SEERR_SOURCE', 'JMS_LEGACY_SEERR_SOURCE')) {
            throw 'Unsupported private build configuration key'
        }
        $uri = $null
        if ($setting.Value -isnot [string] -or
            -not [Uri]::TryCreate($setting.Value, [UriKind]::Absolute, [ref]$uri) -or
            $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
            throw 'Private service configuration requires an HTTPS URL without credentials, query or fragment'
        }
    }
    $privateDefines = @("--dart-define-from-file=$((Resolve-Path -LiteralPath $PrivateConfig).Path)")
}
& rtk proxy $flutterPath pub get --enforce-lockfile
if ($LASTEXITCODE -ne 0) { throw 'Dependency lock validation failed' }
$packageConfigPath = (Resolve-Path -LiteralPath '.dart_tool/package_config.json').Path
$packageConfig = Get-Content -LiteralPath $packageConfigPath -Raw | ConvertFrom-Json
$sqlitePackage = @($packageConfig.packages | Where-Object { $_.name -ceq 'sqlite3' })
if ($sqlitePackage.Count -ne 1 -or -not $sqlitePackage[0].rootUri) {
    throw 'The locked sqlite3 Dart package is missing'
}
$sqlitePackageUri = [Uri]::new([Uri]::new($packageConfigPath), [string]$sqlitePackage[0].rootUri)
$sqliteAssetHashes = Join-Path $sqlitePackageUri.LocalPath 'lib/src/hook/asset_hashes.dart'
if (-not $sqlitePackageUri.IsFile -or -not (Test-Path -LiteralPath $sqliteAssetHashes -PathType Leaf)) {
    throw 'The locked sqlite3 Dart package is missing its native asset pins'
}
$sqlitePin = [regex]::Match((Get-Content -LiteralPath $sqliteAssetHashes -Raw),
    "(?m)^[ \t]*'sqlite3\.x64\.windows\.dll':[ \t]*'([a-f0-9]{64})',[ \t]*\r?$")
if (-not $sqlitePin.Success) { throw 'The locked sqlite3 package has no Windows x64 native asset pin' }

. (Join-Path $PSScriptRoot 'jms_windows_rust_flags.ps1')
if (-not $NativeMaterials) { throw 'Hash-pinned Windows native materials are required' }
if (-not (Test-Path -LiteralPath $NativeMaterials -PathType Container)) { throw 'Windows native materials directory is missing' }
$NativeMaterials = (Resolve-Path -LiteralPath $NativeMaterials).ProviderPath
$previousNativeMaterials = $env:JMS_WINDOWS_NATIVE_MATERIALS
$previousRustFlags = $env:CARGO_ENCODED_RUSTFLAGS
try {
    $env:JMS_WINDOWS_NATIVE_MATERIALS = $NativeMaterials
    $env:CARGO_ENCODED_RUSTFLAGS = Get-JmsWindowsRustFlags -ProjectRoot $projectRoot
    & rtk proxy $flutterPath build windows --release --no-pub "--build-name=$version" "--build-number=$versionCode" "--dart-define=JMS_BUILD_ID=$buildId" "--dart-define=JMS_SOURCE_COMMIT=$SourceCommit" @privateDefines
    if ($LASTEXITCODE -ne 0) { throw 'Windows x64 build failed' }
} finally {
    $env:JMS_WINDOWS_NATIVE_MATERIALS = $previousNativeMaterials
    $env:CARGO_ENCODED_RUSTFLAGS = $previousRustFlags
}

foreach ($required in @('jms.exe', 'flutter_windows.dll', 'sqlite3.dll', 'data\flutter_assets')) {
    if (-not (Test-Path -LiteralPath (Join-Path $bundleDir $required))) {
        throw "Windows build bundle is incomplete: $required"
    }
}
$sqliteHash = (Get-FileHash -LiteralPath (Join-Path $bundleDir 'sqlite3.dll') -Algorithm SHA256).Hash
if ($sqliteHash.ToLowerInvariant() -cne $sqlitePin.Groups[1].Value) {
    throw 'Windows sqlite3.dll does not match the locked sqlite3 package'
}
$engineHash = (Get-FileHash -LiteralPath (Join-Path $enginePath 'flutter_windows.dll') -Algorithm SHA256).Hash
$bundleEngineHash = (Get-FileHash -LiteralPath (Join-Path $bundleDir 'flutter_windows.dll') -Algorithm SHA256).Hash
if ($bundleEngineHash -cne $engineHash) { throw 'Windows Flutter engine does not match the pinned SDK' }

& rtk proxy (Join-Path $projectRoot '.jms-tools/python/Scripts/python.exe') 'scripts/jms_windows_bundle.py' --bundle $bundleDir
if ($LASTEXITCODE -ne 0) {
    throw 'Windows release AOT validation failed. Preserve and correct generated debug artifacts before packaging.'
}

$excludedLibraries = Get-ChildItem -LiteralPath $bundleDir -File -Recurse |
    Where-Object { $_.Name -match '^(mdk(?:-.*)?|fvp_plugin|ffmpeg-\d+|libass)\.dll$' }
if ($excludedLibraries) {
    throw 'Excluded MDK SDK libraries remain in the Windows bundle. Preserve and regenerate the Windows build directory before packaging.'
}
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
Get-ChildItem -LiteralPath $bundleDir -Force | Copy-Item -Destination $stageDir -Recurse
& rtk proxy (Join-Path $projectRoot '.jms-tools/python/Scripts/python.exe') 'scripts/stage_jms_windows_native.py' --materials $NativeMaterials --destination $stageDir
if ($LASTEXITCODE -ne 0) { throw 'Windows native material verification failed' }
Copy-Item -LiteralPath (Join-Path $projectRoot 'LICENSE') -Destination (Join-Path $stageDir 'LICENSE')
$licenseDir = Join-Path $stageDir 'licenses'
New-Item -ItemType Directory -Path $licenseDir -Force | Out-Null
Copy-Item -LiteralPath $engineLicense -Destination (Join-Path $licenseDir 'flutter-windows-engine-LICENSE.md')
Copy-Item -LiteralPath (Join-Path $projectRoot 'third_party\fvp\LICENSE') -Destination (Join-Path $licenseDir 'fvp-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $projectRoot 'third_party\screen_brightness_windows\LICENSE') -Destination (Join-Path $licenseDir 'screen_brightness_windows-LICENSE.txt')

$buildInfo = [ordered]@{
    application = 'JMS'
    version = $version
    versionCode = $versionCode
    buildId = $buildId
    platform = 'windows-x64'
    sourceCommit = $SourceCommit
    signing = 'unsigned'
    privateConfiguration = [bool]$PrivateConfig
    rustSourcePathPolicy = 'canonical-build-roots-v1'
}
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stageDir 'JMS_BUILD_INFO.json') -Encoding UTF8
Compress-Archive -LiteralPath $stageDir -DestinationPath $zipPath -CompressionLevel Optimal

if (-not $PortableOnly) {
    $iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)
    if (-not $iscc) {
        foreach ($candidate in @((Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'), 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe', 'C:\Program Files\Inno Setup 6\ISCC.exe')) {
            if (Test-Path -LiteralPath $candidate) { $iscc = $candidate; break }
        }
    }
    if (-not $iscc) { throw "Portable ZIP is ready at $zipPath; Inno Setup 6 is required for the installer" }
    & rtk proxy $iscc "/DJMS_VERSION=$version" "/DJMS_VERSION_CODE=$versionCode" "/DJMS_BUNDLE=$stageDir" "/O$artifactDir" "/F$setupBase" 'windows/windows_setup.iss'
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $setupPath)) { throw 'Inno Setup installer build failed' }
    $expectedPeVersion = [version]"$($version.Split('-')[0]).$versionCode"
    $setupVersion = (Get-Item -LiteralPath $setupPath).VersionInfo
    if ($setupVersion.FileVersionRaw -ne $expectedPeVersion -or $setupVersion.ProductVersionRaw -ne $expectedPeVersion) {
        throw "Installer numeric version must match the Windows build version $expectedPeVersion"
    }
}

$outputs = @($zipPath)
if (-not $PortableOnly) { $outputs += $setupPath }
$hashes = foreach ($output in $outputs) {
    [ordered]@{
        file = (Split-Path -Leaf $output)
        size = (Get-Item -LiteralPath $output).Length
        sha256 = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}
([ordered]@{ build = $buildInfo; outputs = @($hashes) } | ConvertTo-Json -Depth 5) |
    Set-Content -LiteralPath (Join-Path $artifactDir 'build-manifest.json') -Encoding UTF8
Write-Output "Build ID: $buildId"
$hashes | Format-Table -AutoSize
