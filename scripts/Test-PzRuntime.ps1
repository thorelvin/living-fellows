# SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ManifestPath = Join-Path $ProjectRoot 'tests\core\pz-runtime.json'
if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
    throw "Pinned Project Zomboid runtime manifest is missing: $ManifestPath"
}

$Runtime = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
$ExpectedJavaMajor = [int]$Runtime.javaMajor
$JavaRelativePath = [string]$Runtime.javaRelativePath
$Builds = @($Runtime, $Runtime.releaseCandidate)
foreach ($Build in $Builds) {
    if ([string]::IsNullOrWhiteSpace([string]$Build.gameVersion) -or
        [string]$Build.projectZomboidJarSha256 -notmatch '^[0-9A-F]{64}$' -or
        [long]$Build.projectZomboidJarBytes -le 0 -or $ExpectedJavaMajor -le 0 -or
        [string]::IsNullOrWhiteSpace($JavaRelativePath)) {
        throw "Pinned Project Zomboid runtime manifest is invalid: $ManifestPath"
    }
}

$ResolvedGameRoot = (Resolve-Path -LiteralPath $GameRoot -ErrorAction Stop).Path
$Jar = Join-Path $ResolvedGameRoot 'projectzomboid.jar'
$GameJava = Join-Path $ResolvedGameRoot $JavaRelativePath
if (-not (Test-Path -LiteralPath $Jar -PathType Leaf)) {
    throw "Pinned Project Zomboid JAR not found: $Jar"
}
if (-not (Test-Path -LiteralPath $GameJava -PathType Leaf)) {
    throw "Pinned Project Zomboid Java runtime not found: $GameJava"
}
$JavaRelease = Join-Path (Split-Path -Parent (Split-Path -Parent $GameJava)) 'release'
$JavaVersion = if (Test-Path -LiteralPath $JavaRelease -PathType Leaf) {
    [regex]::Match((Get-Content -LiteralPath $JavaRelease -Raw), '(?m)^JAVA_VERSION="(\d+)(?:[.\-"]|$)')
} else { $null }
if (-not $JavaVersion -or -not $JavaVersion.Success -or
    [int]$JavaVersion.Groups[1].Value -ne $ExpectedJavaMajor) {
    throw "Project Zomboid requires the pinned Java $ExpectedJavaMajor runtime."
}

$ActualBytes = (Get-Item -LiteralPath $Jar).Length
$ActualHash = (Get-FileHash -LiteralPath $Jar -Algorithm SHA256).Hash.ToUpperInvariant()
$DetectedBuild = $Builds | Where-Object {
    [long]$_.projectZomboidJarBytes -eq $ActualBytes -and $_.projectZomboidJarSha256 -eq $ActualHash
} | Select-Object -First 1
if (-not $DetectedBuild) {
    $versions = $Builds.gameVersion -join ', '
    throw "Project Zomboid JAR does not match a pinned build ($versions). Received $ActualBytes bytes with SHA-256 $ActualHash. Review and repin tests/core/pz-runtime.json before releasing against a new game build."
}

$Namespace = Get-Content -LiteralPath (Join-Path $ProjectRoot `
    'LivingFellows\42\media\lua\shared\SCNamespace.lua') -Raw
$Installer = Get-Content -LiteralPath (Join-Path $ProjectRoot `
    'scripts\Install-NativeBridge.ps1') -Raw
$NamespaceMatch = [regex]::Match($Namespace, 'gameVersion\s*=\s*"([^"]+)"')
$InstallerMatch = [regex]::Match($Installer, "\`$ExpectedCompiledGame\s*=\s*'([^']+)'")
$NamespaceRcMatch = [regex]::Match($Namespace, 'rcGameVersion\s*=\s*"([^"]+)"')
$InstallerRcMatch = [regex]::Match($Installer, "\`$ExpectedRcGame\s*=\s*'([^']+)'")
if ($NamespaceMatch.Groups[1].Value -ne $Runtime.gameVersion -or
    $InstallerMatch.Groups[1].Value -ne $Runtime.gameVersion -or
    $NamespaceRcMatch.Groups[1].Value -ne $Runtime.releaseCandidate.gameVersion -or
    $InstallerRcMatch.Groups[1].Value -ne $Runtime.releaseCandidate.gameVersion) {
    throw 'SC.Identity and Install-NativeBridge game versions must agree with the pinned runtime manifest.'
}

if ($PassThru) {
    return $DetectedBuild
}
Write-Output "PZ_RUNTIME_PASS version=$($DetectedBuild.gameVersion) java=$ExpectedJavaMajor jar-sha256=$ActualHash bytes=$ActualBytes"
