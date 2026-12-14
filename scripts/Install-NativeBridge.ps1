# SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [string]$BridgeRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'LivingFellowsDev\NativeBridge'),
    [string]$ConfigBackupRoot,
    [string]$PrebuiltBridgeJar = '',
    [ValidateSet('', 'native-config-stage', 'native-config-replace',
        'native-jar-replace', 'native-manifest-write')]
    [string]$FailAfter = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'StandaloneEnvironment.ps1')
$Owner = $LivingFellowsBridgeOwner
$WrapperMain = $LivingFellowsWrapperMain
$OriginalMain = 'zombie/gameStates/MainScreenState'
$PzoMain = 'com/pzoptimizer/PZOEntrypoint'
$AgentMain = 'livingfellows.bridge.SCBootstrapAgent'
$AgentArgument = '-javaagent:LivingFellowsBridge.jar'
$ExpectedProtocol = '42.22-isocompanion-41'
$ExpectedCompiledGame = '42.23.0'
$ExpectedGameBuilds = @('42.23.0')
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Normalize-Path([string]$Path) {
    return [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
}

function Test-SamePath([string]$Left, [string]$Right) {
    if ([string]::IsNullOrWhiteSpace($Left) -or [string]::IsNullOrWhiteSpace($Right)) {
        return $false
    }
    return (Normalize-Path $Left).Equals((Normalize-Path $Right),
        [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-HashOrEmpty([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Get-TextHash([string]$Text) {
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    try { return [System.BitConverter]::ToString($hasher.ComputeHash($utf8NoBom.GetBytes($Text))).Replace('-', '').ToLowerInvariant() }
    finally { $hasher.Dispose() }
}

function Normalize-MainClass([string]$Name) { return $Name.Replace('.', '/') }
function Test-PzoMain([string]$Name) { return (Normalize-MainClass $Name) -eq $PzoMain }
function Test-HostMain([string]$Name) {
    $name = Normalize-MainClass $Name
    return $name -eq $OriginalMain -or $name -eq $PzoMain
}
function Test-BridgeAgentArgument([string]$Argument) {
    $argument = $Argument.Trim('"')
    if ($argument -notmatch '^-javaagent:(.+?)(?:=.*)?$') { return $false }
    return [System.IO.Path]::GetFileName($matches[1].Trim('"').Replace('/', '\')) `
        -ieq 'LivingFellowsBridge.jar'
}
function Assert-PzoClasspath($Configuration) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $entrypointFound = $false
    $loaderFound = $false
    foreach ($entry in @($Configuration.classpath | Select-Object -First 128)) {
        if ([string]::IsNullOrWhiteSpace([string]$entry)) { continue }
        $path = if ([System.IO.Path]::IsPathRooted([string]$entry)) { [string]$entry }
            else { Join-Path $GameRoot ([string]$entry) }
        if (Test-Path -LiteralPath $path -PathType Container) {
            if (Test-Path -LiteralPath (Join-Path $path 'com\pzoptimizer\PZOEntrypoint.class') -PathType Leaf) { $entrypointFound = $true }
            if (Test-Path -LiteralPath (Join-Path $path 'com\pzoptimizer\JavaModLoader.class') -PathType Leaf) { $loaderFound = $true }
        } elseif ([System.IO.Path]::GetExtension($path) -ieq '.jar' -and
            (Test-Path -LiteralPath $path -PathType Leaf)) {
            $archive = $null
            try {
                $archive = [System.IO.Compression.ZipFile]::OpenRead($path)
                if ($archive.GetEntry('com/pzoptimizer/PZOEntrypoint.class')) { $entrypointFound = $true }
                if ($archive.GetEntry('com/pzoptimizer/JavaModLoader.class')) { $loaderFound = $true }
            } catch { } finally { if ($archive) { $archive.Dispose() } }
        }
    }
    if (-not $entrypointFound -or -not $loaderFound) {
        throw 'PZO launcher is configured but its PZOEntrypoint or JavaModLoader class is missing from the launcher classpath; repair PZO before installing Living Fellows.'
    }
}

function Invoke-Fault([string]$Boundary) {
    if ($FailAfter -eq $Boundary) {
        throw "Injected native installer failure after $Boundary"
    }
}

function Get-BridgeMetadata([string]$JarPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($JarPath)
    try {
        $entryNames = @($archive.Entries | ForEach-Object { $_.FullName })
        foreach ($required in @(
            'livingfellows/bridge/SCNativeCompanion.class',
            'livingfellows/bridge/SCBridge.class',
            'livingfellows/bridge/SCBootstrap.class',
            'livingfellows/bridge/SCLauncher.class',
            'livingfellows/bridge/Main.class'
        )) {
            if ($entryNames -notcontains $required) {
                throw "Native bridge JAR is missing $required"
            }
        }
        if ($entryNames | Where-Object { $_ -match '^zombie/' }) {
            throw 'Native bridge JAR contains forbidden Project Zomboid classes.'
        }
        $manifestEntry = $archive.GetEntry('META-INF/MANIFEST.MF')
        if ($null -eq $manifestEntry) { throw 'Native bridge JAR has no manifest.' }
        $stream = $manifestEntry.Open()
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        try { $manifestText = $reader.ReadToEnd() }
        finally { $reader.Dispose(); $stream.Dispose() }
        $fields = @{}
        $mainSection = ($manifestText -split '\r?\n\r?\n', 2)[0] -replace '\r?\n ', ''
        foreach ($line in ($mainSection -split '\r?\n')) {
            if ($line -match '^([^:]+):\s*(.*)$') {
                if ($fields.ContainsKey($matches[1])) { throw "Duplicate native bridge manifest attribute: $($matches[1])" }
                $fields[$matches[1]] = $matches[2].Trim()
            }
        }
        return [ordered]@{
            protocol = [string]$fields['SC-Bridge-Protocol']
            compiledGame = [string]$fields['SC-Compiled-Game-Version']
            verifiedGameBuilds = [string]$fields['SC-Verified-Game-Builds']
            premainClass = [string]$fields['Premain-Class']
            hasAgent = $entryNames -contains 'livingfellows/bridge/SCBootstrapAgent.class'
        }
    }
    finally { $archive.Dispose() }
}

if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}
$ProjectRoot = Normalize-Path $ProjectRoot
$GameRoot = Normalize-Path $GameRoot
$BridgeRoot = Normalize-Path $BridgeRoot
$gameExecutable = Join-Path $GameRoot 'ProjectZomboid64.exe'
if ((Test-Path -LiteralPath $gameExecutable -PathType Leaf) -and
    (Get-Process -Name 'ProjectZomboid*' -ErrorAction SilentlyContinue)) {
    throw ('Project Zomboid is still running. Close it and wait until ProjectZomboid64.exe ' +
        'has gone from Task Manager (saving can take a minute), then run this again.')
}
$configPath = Join-Path $GameRoot 'ProjectZomboid64.json'
if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
    throw "ProjectZomboid64.json was not found at $configPath"
}
if ([string]::IsNullOrWhiteSpace($ConfigBackupRoot)) {
    $ConfigBackupRoot = Join-Path $ProjectRoot 'build\game-config-backups'
}
$ConfigBackupRoot = Normalize-Path $ConfigBackupRoot

$manifestPath = Join-Path $BridgeRoot 'install-manifest.json'
$targetJar = Join-Path $BridgeRoot $LivingFellowsBridgeJar
$legacyJar = Join-Path $BridgeRoot $LivingFellowsLegacyBridgeJar
$targetJarArgument = $targetJar.Replace('\', '/')
$legacyJarArgument = $legacyJar.Replace('\', '/')
$launcherJarArgument = $LivingFellowsBridgeJar
$launcherJar = Join-Path $GameRoot $launcherJarArgument
if (Test-SamePath $targetJar $launcherJar) {
    throw 'BridgeRoot must be separate from GameRoot so the stored bridge and launcher JAR have distinct paths.'
}
function Test-BridgeClasspathEntry([string]$Entry) {
    $normalized = $Entry.Replace('\', '/')
    return $normalized.Equals($targetJarArgument,
        [System.StringComparison]::OrdinalIgnoreCase) -or
        $normalized.Equals($legacyJarArgument, [System.StringComparison]::OrdinalIgnoreCase) -or
        $normalized.Equals($launcherJarArgument,
            [System.StringComparison]::OrdinalIgnoreCase)
}
$configText = Get-Content -LiteralPath $configPath -Raw -Encoding utf8
$configHashAtStart = Get-HashOrEmpty $configPath
$config = $configText | ConvertFrom-Json
if ($null -eq $config.classpath) { throw 'ProjectZomboid64.json has no classpath array.' }

$existingManifest = $null
$existingBridgeJar = $targetJar
if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
    $existingManifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding utf8 | ConvertFrom-Json
    $existingLayout = Get-LivingFellowsNativeLayout ([string]$existingManifest.owner)
    if (-not $existingLayout) {
        throw "Refusing to update a native bridge owned by $($existingManifest.owner)"
    }
    $existingBridgeJar = Join-Path $BridgeRoot $existingLayout.jar
}
$renamingStoredJar = -not (Test-SamePath $existingBridgeJar $targetJar)
$isWrapper = (Normalize-MainClass ([string]$config.mainClass)) -in @($WrapperMain, $LivingFellowsLegacyWrapperMain)

if ($isWrapper -and $null -eq $existingManifest) {
    throw "SCLauncher is active but its owned manifest is missing at $manifestPath. Restore ProjectZomboid64.json from a known-good backup before reinstalling; the wrapper must never be inferred as the original launcher."
}
if (-not (Test-HostMain ([string]$config.mainClass)) -and -not $isWrapper) {
    throw "Refusing to replace an unknown Project Zomboid mainClass: $($config.mainClass)"
}
$launchMode = if (Test-PzoMain ([string]$config.mainClass)) { 'pzo-loader' } else { 'wrapper' }
$classpathMatches = @($config.classpath | Where-Object { Test-BridgeClasspathEntry ([string]$_) })
$agentMatches = @($config.vmArgs | Where-Object { Test-BridgeAgentArgument ([string]$_) })
if ($launchMode -eq 'pzo-loader') { Assert-PzoClasspath $config }
$recoveredGameReinstall = $false
$migratedExternalLauncher = $false
$preserveLauncherEdits = $false
if ($existingManifest) {
    $ownedBridgeRoot = if ([string]::IsNullOrWhiteSpace([string]$existingManifest.bridgeRoot)) {
        Split-Path -Parent ([string]$existingManifest.bridgeJar)
    } else { [string]$existingManifest.bridgeRoot }
    $manifestMismatch = -not (Test-SamePath ([string]$existingManifest.gameRoot) $GameRoot) `
        -or -not (Test-SamePath ([string]$existingManifest.gameConfig) $configPath) `
        -or -not (Test-SamePath $ownedBridgeRoot $BridgeRoot) `
        -or -not (Test-SamePath ([string]$existingManifest.bridgeJar) $existingBridgeJar) `
        -or [string]$existingManifest.wrapperMainClass -cne $existingLayout.wrapper
    if ($manifestMismatch) {
        throw 'Existing native bridge manifest does not own this normalized game/config/bridge path set.'
    }
    if ($renamingStoredJar -and (Test-Path -LiteralPath $targetJar)) {
        throw "Refusing to replace an existing native bridge at the new path: $targetJar"
    }
    if (@($classpathMatches | Where-Object {
        ([string]$_).Replace('\', '/') -ine $launcherJarArgument -and
        ([string]$_).Replace('\', '/') -ine $existingBridgeJar.Replace('\', '/')
    }).Count -gt 0) {
        throw 'Launcher contains a native bridge path outside the owned generation.'
    }
    $previousMode = if ($existingManifest.launchMode) { [string]$existingManifest.launchMode } else { 'wrapper' }
    if ($previousMode -notin @('wrapper', 'agent', 'pzo-loader')) { throw 'Unknown owned native bridge launch mode; refusing update.' }
    $activeOwnedLauncher = $false
    if ((Normalize-MainClass ([string]$config.mainClass)) -ceq $existingLayout.wrapper -and $previousMode -eq 'wrapper') {
        if ($classpathMatches.Count -ne 1 -or $agentMatches.Count -ne 0) {
            throw 'SCLauncher classpath or bootstrap agent ownership is missing or duplicated; refusing update.'
        }
        $activeOwnedLauncher = $true
    } elseif ((Test-HostMain ([string]$config.mainClass)) -and
        $classpathMatches.Count -eq 0 -and $agentMatches.Count -eq 0) {
        # A game reinstall or another launcher's clean install can replace the
        # JSON while our verified LocalAppData ownership record remains.
        $recoveredGameReinstall = $true
    } elseif ($launchMode -eq 'pzo-loader' -and $previousMode -eq 'agent') {
        if ($classpathMatches.Count -ne 1 -or $agentMatches.Count -ne 1 -or
            [string]$agentMatches[0] -cne $AgentArgument -or
            [string]$existingManifest.launcherAgentArgument -cne $AgentArgument -or
            -not (Test-PzoMain ([string]$existingManifest.installedMainClass)) -or
            -not (Test-PzoMain ([string]$existingManifest.originalMainClass))) {
            throw 'PZO bootstrap agent or classpath ownership is missing, changed or duplicated; refusing update.'
        }
        $activeOwnedLauncher = $true
    } elseif ($launchMode -eq 'pzo-loader' -and $previousMode -eq 'pzo-loader') {
        if ($classpathMatches.Count -ne 1 -or $agentMatches.Count -ne 0 -or
            [string]$existingManifest.launcherAgentArgument -ne '' -or
            -not (Test-PzoMain ([string]$existingManifest.installedMainClass)) -or
            -not (Test-PzoMain ([string]$existingManifest.originalMainClass))) {
            throw 'PZO loader or classpath ownership is missing, changed or duplicated; refusing update.'
        }
        $activeOwnedLauncher = $true
    } elseif ($launchMode -eq 'pzo-loader' -and $previousMode -eq 'wrapper' -and
        $classpathMatches.Count -eq 1 -and $agentMatches.Count -eq 0) {
        # PZO preserves existing classpath entries when it replaces the main.
        # Adopt that current PZO configuration as the new uninstall baseline,
        # removing only our verified old wrapper's classpath entry.
        $recoveredGameReinstall = $true
        $migratedExternalLauncher = $true
    } else {
        throw 'Owned native bridge manifest exists but the launcher is not clean or its bootstrap agent/classpath ownership is ambiguous; refusing recovery.'
    }
    if ($activeOwnedLauncher) {
        $recordedInstalledConfigHash = [string]$existingManifest.installedConfigSha256
        if ([string]::IsNullOrWhiteSpace($recordedInstalledConfigHash)) {
            throw 'Owned native bridge manifest has no installedConfigSha256; refusing update before mutation.'
        }
        $preserveLauncherEdits = [bool]$existingManifest.preserveLauncherEdits -or
            -not $recordedInstalledConfigHash.Equals($configHashAtStart,
                [System.StringComparison]::OrdinalIgnoreCase)
    }
    if (-not (Test-Path -LiteralPath $existingBridgeJar -PathType Leaf)) {
        throw "Owned native bridge JAR is missing: $existingBridgeJar"
    }
    $currentJarHash = Get-HashOrEmpty $existingBridgeJar
    if ([string]$existingManifest.bridgeSha256 -ne $currentJarHash) {
        throw 'Owned native bridge JAR hash no longer matches its manifest; refusing update.'
    }
    if ($existingManifest.launcherJar) {
        if (-not (Test-SamePath ([string]$existingManifest.launcherJar) $launcherJar) -or
            [string]::IsNullOrWhiteSpace([string]$existingManifest.launcherJarSha256)) {
            throw 'Existing launcher JAR ownership does not match this game root.'
        }
        if ((Test-Path -LiteralPath $launcherJar -PathType Leaf) -and
            (Get-HashOrEmpty $launcherJar) -ne [string]$existingManifest.launcherJarSha256) {
            throw 'Owned game-local launcher JAR changed; refusing update.'
        }
    } elseif (Test-Path -LiteralPath $launcherJar) {
        throw "Unmanaged game-local launcher JAR already exists: $launcherJar"
    }
    if (-not (Test-HostMain ([string]$existingManifest.originalMainClass))) {
        throw 'Owned manifest does not preserve the true original launcher main class.'
    }
    $originalBackup = [string]$existingManifest.originalConfigBackup
    if (-not (Test-Path -LiteralPath $originalBackup -PathType Leaf)) {
        throw "Original successful-install launcher backup is missing: $originalBackup"
    }
    if ($existingManifest.originalConfigSha256) {
        if ((Get-HashOrEmpty $originalBackup) -ne [string]$existingManifest.originalConfigSha256) {
            throw 'Original successful-install launcher backup hash changed; refusing update.'
        }
    }
    if ($recoveredGameReinstall) {
        if ([string]::IsNullOrWhiteSpace([string]$existingManifest.originalConfigSha256)) {
            throw 'Owned native bridge manifest has no verified original launcher; refusing reinstall recovery.'
        }
        $oldOriginal = Get-Content -LiteralPath $originalBackup -Raw -Encoding utf8 |
            ConvertFrom-Json
        if (-not (Test-HostMain ([string]$oldOriginal.mainClass)) -or
            (Normalize-MainClass ([string]$oldOriginal.mainClass)) -ne
                (Normalize-MainClass ([string]$existingManifest.originalMainClass))) {
            throw 'Original successful-install launcher backup is not the verified original launcher; refusing reinstall recovery.'
        }
    }
}
elseif (Test-Path -LiteralPath $launcherJar) {
    throw "Unmanaged game-local launcher JAR already exists: $launcherJar"
}
elseif ($classpathMatches.Count -ne 0 -or $agentMatches.Count -ne 0) {
    throw 'Unmanaged native bridge classpath or bootstrap agent entry exists; refusing installation.'
}

$buildOutput = $null
if ([string]::IsNullOrWhiteSpace($PrebuiltBridgeJar)) {
    $builder = Join-Path $ProjectRoot 'scripts\Build-NativeBridge.ps1'
    $buildOutput = & $builder -ProjectRoot $ProjectRoot -InstallIntoPayload
    $builtJar = Join-Path $ProjectRoot 'build\native-bridge\LivingFellowsBridge.jar'
    if (-not (Test-Path -LiteralPath $builtJar -PathType Leaf)) {
        throw 'Native bridge build did not produce the expected JAR.'
    }
} else {
    $builtJar = Normalize-Path $PrebuiltBridgeJar
    if (-not (Test-Path -LiteralPath $builtJar -PathType Leaf)) {
        throw "Prebuilt native bridge JAR was not found: $builtJar"
    }
    $buildOutput = "NATIVE_BRIDGE_PREBUILT_PASS jar=$builtJar sha256=$(Get-HashOrEmpty $builtJar)"
}
$metadata = Get-BridgeMetadata $builtJar
$expectedBuildList = $ExpectedGameBuilds -join ','
if ($metadata.protocol -cne $ExpectedProtocol -or
    $metadata.compiledGame -cne $ExpectedCompiledGame -or
    $metadata.verifiedGameBuilds -cne $expectedBuildList) {
    throw "Native bridge metadata mismatch. Expected protocol=$ExpectedProtocol compiledGame=$ExpectedCompiledGame verifiedBuilds=$expectedBuildList; received protocol=$($metadata.protocol) compiledGame=$($metadata.compiledGame) verifiedBuilds=$($metadata.verifiedGameBuilds)."
}
if ($launchMode -eq 'pzo-loader' -and (-not $metadata.hasAgent -or $metadata.premainClass -cne $AgentMain)) {
    throw 'Native bridge JAR has no compatible bootstrap entry for PZO; use the matching current Living Fellows package.'
}
$gameJar = Join-Path $GameRoot 'projectzomboid.jar'
$gameJava = Join-Path $GameRoot 'jre64\bin\java.exe'
if (-not (Test-Path -LiteralPath $gameJar -PathType Leaf) -or
    -not (Test-Path -LiteralPath $gameJava -PathType Leaf)) {
    throw "Cannot verify Project Zomboid $ExpectedCompiledGame. Repair the Steam game installation before installing Living Fellows."
}
$probePreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $probeOutput = @(& $gameJava '-XX:-UsePerfData' '-Djava.awt.headless=true' `
        -cp "$builtJar;$gameJar" $WrapperMain.Replace('/', '.') '--sc-bridge-game-version' 2>&1)
    $probeExit = $LASTEXITCODE
} finally { $ErrorActionPreference = $probePreference }
$versionLine = @($probeOutput | ForEach-Object { [string]$_ } |
    Where-Object { $_ -match '^SC_BRIDGE_GAME_VERSION=' })
if ($probeExit -ne 0 -or $versionLine.Count -ne 1) {
    throw "Cannot verify Project Zomboid $ExpectedCompiledGame. Repair the Steam game installation before installing Living Fellows."
}
$gameVersion = $versionLine[0].Substring('SC_BRIDGE_GAME_VERSION='.Length)
if ($gameVersion -cne $ExpectedCompiledGame) {
    throw "Living Fellows requires Project Zomboid $ExpectedCompiledGame Stable. Detected $gameVersion."
}

New-Item -ItemType Directory -Path $BridgeRoot, $ConfigBackupRoot -Force | Out-Null

$migratedBaselineText = ''
$baseline = $config
if ($migratedExternalLauncher) {
    $baseline = $configText | ConvertFrom-Json
    $baseline.classpath = @($baseline.classpath | Where-Object { -not (Test-BridgeClasspathEntry ([string]$_)) })
    $migratedBaselineText = $baseline | ConvertTo-Json -Depth 100
}
$backupPath = if ($existingManifest -and -not $recoveredGameReinstall) {
    [string]$existingManifest.originalConfigBackup
} else {
    $suffix = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N')).Substring(0, 8)
    Join-Path $ConfigBackupRoot ("ProjectZomboid64.before-LivingFellows.$suffix.json")
}
$originalMainClass = if ($existingManifest -and -not $recoveredGameReinstall) {
    [string]$existingManifest.originalMainClass
} else { [string]$baseline.mainClass }
$originalClasspath = if ($existingManifest -and -not $recoveredGameReinstall) {
    @($existingManifest.originalClasspath)
} else { @($baseline.classpath) }
$originalConfigHash = if ($migratedExternalLauncher) {
    Get-TextHash $migratedBaselineText
} elseif ($existingManifest -and -not $recoveredGameReinstall -and $existingManifest.originalConfigSha256) {
    [string]$existingManifest.originalConfigSha256
} elseif ($existingManifest -and -not $recoveredGameReinstall) {
    Get-HashOrEmpty $backupPath
} else {
    Get-HashOrEmpty $configPath
}

$reuseCurrentConfig = $existingManifest -and -not $recoveredGameReinstall -and
    $previousMode -eq $launchMode -and
    ($launchMode -ne 'wrapper' -or $config.mainClass -ceq $WrapperMain) -and
    $classpathMatches.Count -eq 1 -and
    ([string]$classpathMatches[0]).Replace('\', '/').Equals($launcherJarArgument,
        [System.StringComparison]::OrdinalIgnoreCase)
if (-not $reuseCurrentConfig) {
    $newClasspath = @($config.classpath | Where-Object {
        -not (Test-BridgeClasspathEntry ([string]$_))
    })
    $newClasspath += $launcherJarArgument
    if ($launchMode -eq 'wrapper') { $config.mainClass = $WrapperMain }
    else {
        # ProjectZomboid64.exe embeds the JVM without loading jli.dll. A Java
        # agent here prevents the VM from starting, before console.txt exists.
        # PZO loads the standalone JAR's Premain-Class through JavaModLoader.
        $config.vmArgs = @($config.vmArgs | Where-Object { -not (Test-BridgeAgentArgument ([string]$_)) })
    }
    $config.classpath = @($newClasspath)
}

$transactionRoot = Join-Path $BridgeRoot ('.install-transaction.' + [guid]::NewGuid().ToString('N'))
$priorRoot = Join-Path $transactionRoot 'prior'
$stagedRoot = Join-Path $transactionRoot 'staged'
New-Item -ItemType Directory -Path $priorRoot, $stagedRoot -Force | Out-Null
$priorConfig = Join-Path $priorRoot 'ProjectZomboid64.json'
$priorJar = Join-Path $priorRoot 'stored-bridge.jar'
$priorLauncherJar = Join-Path $priorRoot $launcherJarArgument
$priorManifest = Join-Path $priorRoot 'install-manifest.json'
$stagedConfig = Join-Path $stagedRoot 'ProjectZomboid64.json'
$stagedJar = Join-Path $stagedRoot 'stored-bridge.jar'
$stagedLauncherJar = Join-Path $stagedRoot $launcherJarArgument
$stagedManifest = Join-Path $stagedRoot 'install-manifest.json'
Copy-Item -LiteralPath $configPath -Destination $priorConfig
$priorJarExisted = Test-Path -LiteralPath $existingBridgeJar -PathType Leaf
$priorLauncherJarExisted = Test-Path -LiteralPath $launcherJar -PathType Leaf
$priorManifestExisted = Test-Path -LiteralPath $manifestPath -PathType Leaf
$priorBackupExisted = Test-Path -LiteralPath $backupPath -PathType Leaf
if ($priorJarExisted) { Copy-Item -LiteralPath $existingBridgeJar -Destination $priorJar }
if ($priorLauncherJarExisted) {
    Copy-Item -LiteralPath $launcherJar -Destination $priorLauncherJar
}
if ($priorManifestExisted) { Copy-Item -LiteralPath $manifestPath -Destination $priorManifest }
$priorConfigHash = Get-HashOrEmpty $priorConfig
$priorJarHash = Get-HashOrEmpty $priorJar
$priorLauncherJarHash = Get-HashOrEmpty $priorLauncherJar
$priorManifestHash = Get-HashOrEmpty $priorManifest

if ($reuseCurrentConfig) {
    Copy-Item -LiteralPath $priorConfig -Destination $stagedConfig
} else {
    [System.IO.File]::WriteAllText($stagedConfig, ($config | ConvertTo-Json -Depth 100), $utf8NoBom)
}
Get-Content -LiteralPath $stagedConfig -Raw -Encoding utf8 | ConvertFrom-Json | Out-Null
Copy-Item -LiteralPath $builtJar -Destination $stagedJar
Copy-Item -LiteralPath $builtJar -Destination $stagedLauncherJar
$stagedJarHash = Get-HashOrEmpty $stagedJar
$installedConfigHash = Get-HashOrEmpty $stagedConfig
$manifest = [ordered]@{
    schemaVersion = 4
    owner = $Owner
    installedAtUtc = if ($existingManifest -and -not $recoveredGameReinstall) { [string]$existingManifest.installedAtUtc } else { [DateTime]::UtcNow.ToString('o') }
    updatedAtUtc = [DateTime]::UtcNow.ToString('o')
    projectRoot = $ProjectRoot
    gameRoot = $GameRoot
    gameConfig = $configPath
    installedConfigSha256 = $installedConfigHash
    preserveLauncherEdits = $preserveLauncherEdits
    bridgeRoot = $BridgeRoot
    bridgeJar = $targetJar
    bridgeSha256 = $stagedJarHash
    launcherJar = $launcherJar
    launcherJarSha256 = $stagedJarHash
    launcherClasspathEntry = $launcherJarArgument
    bridgeProtocol = $ExpectedProtocol
    compiledGameVersion = $ExpectedCompiledGame
    verifiedGameBuilds = $ExpectedGameBuilds
    wrapperMainClass = $WrapperMain
    launchMode = $launchMode
    installedMainClass = [string]$config.mainClass
    launcherAgentArgument = ''
    originalMainClass = $originalMainClass
    originalClasspath = @($originalClasspath)
    originalConfigBackup = $backupPath
    originalConfigSha256 = $originalConfigHash
}
[System.IO.File]::WriteAllText($stagedManifest,
    ($manifest | ConvertTo-Json -Depth 12), $utf8NoBom)
Get-Content -LiteralPath $stagedManifest -Raw -Encoding utf8 | ConvertFrom-Json | Out-Null

$committed = $false
$configPublished = $false
try {
    Invoke-Fault 'native-config-stage'
    if ((Get-HashOrEmpty $configPath) -ne $configHashAtStart) {
        throw 'Launcher configuration changed during install; refusing to overwrite it.'
    }
    if (-not $priorBackupExisted) {
        if ($migratedExternalLauncher) {
            [System.IO.File]::WriteAllText($backupPath, $migratedBaselineText, $utf8NoBom)
        } else { Copy-Item -LiteralPath $priorConfig -Destination $backupPath }
        if ((Get-HashOrEmpty $backupPath) -ne $originalConfigHash) {
            throw 'Original launcher backup verification failed.'
        }
    }
    if (-not $reuseCurrentConfig) {
        $configPublished = $true
        Copy-Item -LiteralPath $stagedConfig -Destination $configPath -Force
    }
    Invoke-Fault 'native-config-replace'
    Copy-Item -LiteralPath $stagedJar -Destination $targetJar -Force
    Copy-Item -LiteralPath $stagedLauncherJar -Destination $launcherJar -Force
    if ($renamingStoredJar) { Remove-Item -LiteralPath $existingBridgeJar -Force }
    Invoke-Fault 'native-jar-replace'
    Copy-Item -LiteralPath $stagedManifest -Destination $manifestPath -Force
    Invoke-Fault 'native-manifest-write'

    if ((Get-HashOrEmpty $configPath) -ne $installedConfigHash -or
        (Get-HashOrEmpty $targetJar) -ne $stagedJarHash -or
        ($renamingStoredJar -and (Test-Path -LiteralPath $existingBridgeJar)) -or
        (Get-HashOrEmpty $launcherJar) -ne $stagedJarHash -or
        (Get-HashOrEmpty $manifestPath) -ne (Get-HashOrEmpty $stagedManifest)) {
        throw 'Native bridge install postcondition hash mismatch.'
    }
    $committed = $true
}
catch {
    $trigger = $_
    $rollbackFailures = @()
    try { if ($configPublished) { Copy-Item -LiteralPath $priorConfig -Destination $configPath -Force } }
    catch { $rollbackFailures += "config restore: $($_.Exception.Message)" }
    try {
        if ($priorJarExisted) { Copy-Item -LiteralPath $priorJar -Destination $existingBridgeJar -Force }
        if (($renamingStoredJar -or -not $priorJarExisted) -and (Test-Path -LiteralPath $targetJar)) {
            Remove-Item -LiteralPath $targetJar -Force
        }
    } catch { $rollbackFailures += "JAR restore: $($_.Exception.Message)" }
    try {
        if ($priorLauncherJarExisted) {
            Copy-Item -LiteralPath $priorLauncherJar -Destination $launcherJar -Force
        } elseif (Test-Path -LiteralPath $launcherJar) {
            Remove-Item -LiteralPath $launcherJar -Force
        }
    } catch { $rollbackFailures += "game-local JAR restore: $($_.Exception.Message)" }
    try {
        if ($priorManifestExisted) { Copy-Item -LiteralPath $priorManifest -Destination $manifestPath -Force }
        elseif (Test-Path -LiteralPath $manifestPath) { Remove-Item -LiteralPath $manifestPath -Force }
    } catch { $rollbackFailures += "manifest restore: $($_.Exception.Message)" }
    try {
        if (-not $priorBackupExisted -and (Test-Path -LiteralPath $backupPath)) {
            Remove-Item -LiteralPath $backupPath -Force
        }
    } catch { $rollbackFailures += "backup restore: $($_.Exception.Message)" }

    if ($configPublished -and (Get-HashOrEmpty $configPath) -ne $priorConfigHash) {
        $rollbackFailures += 'config rollback hash mismatch'
    }
    if ($priorJarExisted -ne (Test-Path -LiteralPath $existingBridgeJar -PathType Leaf) -or
        ($priorJarExisted -and (Get-HashOrEmpty $existingBridgeJar) -ne $priorJarHash) -or
        ($renamingStoredJar -and (Test-Path -LiteralPath $targetJar))) {
        $rollbackFailures += 'JAR rollback presence/hash mismatch'
    }
    if ($priorLauncherJarExisted -ne (Test-Path -LiteralPath $launcherJar -PathType Leaf) -or
        ($priorLauncherJarExisted -and
            (Get-HashOrEmpty $launcherJar) -ne $priorLauncherJarHash)) {
        $rollbackFailures += 'game-local JAR rollback presence/hash mismatch'
    }
    if ($priorManifestExisted -ne (Test-Path -LiteralPath $manifestPath -PathType Leaf) -or
        ($priorManifestExisted -and (Get-HashOrEmpty $manifestPath) -ne $priorManifestHash)) {
        $rollbackFailures += 'manifest rollback presence/hash mismatch'
    }
    if ($rollbackFailures.Count -gt 0) {
        $message = $trigger.Exception.Message + ' Rollback failures: ' + ($rollbackFailures -join '; ')
        throw [System.InvalidOperationException]::new($message, $trigger.Exception)
    }
    throw $trigger
}
finally {
    if (Test-Path -LiteralPath $transactionRoot) {
        try { Remove-Item -LiteralPath $transactionRoot -Recurse -Force }
        catch { Write-Warning "Could not remove native installer staging directory: $($_.Exception.Message)" }
    }
}

if (-not $committed) { throw 'Native bridge transaction did not commit.' }
Write-Output "NATIVE_BRIDGE_INSTALL_PASS config=$configPath jar=$targetJar backup=$backupPath"
Write-Output $buildOutput
