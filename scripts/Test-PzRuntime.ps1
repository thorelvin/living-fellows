# SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [switch]$PassThru,
    # Intake only: identify a staged runtime without enabling the native bridge.
    [switch]$IncludeStaged
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $ProjectRoot 'tests\core\pz-runtime.json'
$runtime = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$builds = @($runtime.builds)
$expectedJavaMajor = [int]$runtime.javaMajor
$javaRelativePath = [string]$runtime.javaRelativePath
if ($builds.Count -eq 0 -or $expectedJavaMajor -le 0 -or [string]::IsNullOrWhiteSpace($javaRelativePath)) {
    throw "Pinned Project Zomboid runtime catalog is invalid: $manifestPath"
}
foreach ($build in $builds) {
    if ([string]$build.gameVersion -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:-RC[1-9][0-9]*)?$' -or
        [string]$build.projectZomboidJarSha256 -cnotmatch '^[0-9A-F]{64}$' -or
        [long]$build.projectZomboidJarBytes -le 0 -or [int]$build.worldVersion -le 0 -or
        $build.modFileStorage -cnotin @('legacy-lua', 'mod-storage') -or $build.verified -isnot [bool]) {
        throw "Invalid Project Zomboid runtime catalog row: $($build.gameVersion) in $manifestPath"
    }
}
if (@($builds.gameVersion | Sort-Object -Unique).Count -ne $builds.Count -or
    @($builds.projectZomboidJarSha256 | Sort-Object -Unique).Count -ne $builds.Count) {
    throw "Project Zomboid runtime catalog has duplicate build versions or JAR hashes: $manifestPath"
}
$verifiedBuilds = @($builds | Where-Object verified)
if ($runtime.gameVersion -cnotin $verifiedBuilds.gameVersion) {
    throw 'The primary release runtime must be a verified build in the Project Zomboid catalog.'
}

$resolvedGameRoot = (Resolve-Path -LiteralPath $GameRoot -ErrorAction Stop).Path
$jar = Join-Path $resolvedGameRoot 'projectzomboid.jar'
$gameJava = Join-Path $resolvedGameRoot $javaRelativePath
if (-not (Test-Path -LiteralPath $jar -PathType Leaf)) {
    throw "Pinned Project Zomboid JAR not found: $jar"
}
if (-not (Test-Path -LiteralPath $gameJava -PathType Leaf)) {
    throw "Pinned Project Zomboid Java runtime not found: $gameJava"
}
$javaRelease = Join-Path (Split-Path -Parent (Split-Path -Parent $gameJava)) 'release'
$javaVersion = if (Test-Path -LiteralPath $javaRelease -PathType Leaf) {
    [regex]::Match((Get-Content -LiteralPath $javaRelease -Raw), '(?m)^JAVA_VERSION="(\d+)(?:[.\-"]|$)')
} else { $null }
if (-not $javaVersion -or -not $javaVersion.Success -or
    [int]$javaVersion.Groups[1].Value -ne $expectedJavaMajor) {
    throw "Project Zomboid requires the pinned Java $expectedJavaMajor runtime."
}

$actualBytes = (Get-Item -LiteralPath $jar).Length
$actualHash = (Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash.ToUpperInvariant()
$detectedBuild = $builds | Where-Object {
    [long]$_.projectZomboidJarBytes -eq $actualBytes -and $_.projectZomboidJarSha256 -ceq $actualHash
} | Select-Object -First 1
if (-not $detectedBuild) {
    $versions = $builds.gameVersion -join ', '
    throw "Project Zomboid JAR does not match a pinned build ($versions). Received $actualBytes bytes with SHA-256 $actualHash."
}
if (-not $detectedBuild.verified -and -not $IncludeStaged) {
    throw "Project Zomboid $($detectedBuild.gameVersion) is staged for compatibility testing and is not a verified build."
}
if ($PassThru) { return $detectedBuild }
$receipt = if ($detectedBuild.verified) { 'PZ_RUNTIME_PASS' } else { 'PZ_RUNTIME_STAGED' }
Write-Output "$receipt version=$($detectedBuild.gameVersion) world-version=$($detectedBuild.worldVersion) java=$expectedJavaMajor jar-sha256=$actualHash bytes=$actualBytes"
