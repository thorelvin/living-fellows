# SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [object]$VerifiedCompilation = $null,
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid'
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}
$ProjectRoot = [System.IO.Path]::GetFullPath($ProjectRoot)
$GameRoot = (Resolve-Path -LiteralPath $GameRoot -ErrorAction Stop).Path
. (Join-Path $PSScriptRoot 'ScTestRuntime.ps1')
if ($null -ne $VerifiedCompilation) {
    if (-not (Test-ScLuaCompilationReceipt $VerifiedCompilation $ProjectRoot $GameRoot)) {
        throw 'The shared Lua compilation receipt no longer matches the payload or runtime.'
    }
    Write-Output 'LUA_COMPILE_REUSED normal=true debug=true inputs=verified'
    return
}

# Packaging must use the same pinned game compiler that will load the mod.
& (Join-Path $ProjectRoot 'scripts\Test-PzRuntime.ps1') -GameRoot $GameRoot | Out-Null

$Jar = Join-Path $GameRoot 'projectzomboid.jar'
$GameJava = Join-Path $GameRoot 'jre64\bin\java.exe'
$Javac = & (Join-Path $ProjectRoot 'scripts\Resolve-TestJavac.ps1')
$Compiler = Join-Path $ProjectRoot 'tests\ui\ReflectLuaCompiler.java'
$LuaRoot = Join-Path $ProjectRoot 'LivingFellows\42\media\lua'
$LuaFiles = @(Get-ChildItem -LiteralPath $LuaRoot -Recurse -File -Filter '*.lua' |
    Sort-Object FullName | ForEach-Object FullName)
if ($LuaFiles.Count -eq 0) { throw "No payload Lua files found under $LuaRoot" }

$TemporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$BuildRoot = Join-Path $TemporaryRoot ('living-fellows-lua-compile-' +
    [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $BuildRoot -Force | Out-Null
try {
    & $Javac -d $BuildRoot $Compiler
    if ($LASTEXITCODE -ne 0) { throw 'Lua compiler harness Java compilation failed.' }

    & $GameJava -cp "$BuildRoot;$Jar" ReflectLuaCompiler --verify-debug-limit
    if ($LASTEXITCODE -ne 0) { throw 'Kahlua debug compiler fixture failed.' }

    # Hundreds of full paths exceed Windows' 32,767-character command line.
    # Java reads them from an argument file instead, so the command length no
    # longer grows with the file count (same quoting as Test-Project.ps1).
    $Utf8 = New-Object Text.UTF8Encoding($false)
    foreach ($Mode in @('normal', 'debug')) {
        $CompilerArgs = @('-cp', "$BuildRoot;$Jar", 'ReflectLuaCompiler')
        # PZ records cumulative local declarations in a fixed debug array. The
        # debug pass catches functions that compile normally but fail for debug players.
        if ($Mode -eq 'debug') { $CompilerArgs += '--debug-compile' }
        $CompilerArgs += $LuaFiles
        $ArgumentFile = Join-Path $BuildRoot "lua-$Mode.args"
        $QuotedArgs = @($CompilerArgs | ForEach-Object {
            '"' + $_.Replace('\', '\\').Replace('"', '\"') + '"'
        })
        [IO.File]::WriteAllLines($ArgumentFile, [string[]]$QuotedArgs, $Utf8)
        & $GameJava "@$ArgumentFile" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            if ($Mode -eq 'debug') { throw 'Payload Lua debug compilation failed.' }
            throw 'Payload Lua compilation failed.'
        }
    }
}
finally {
    $ResolvedBuildRoot = [System.IO.Path]::GetFullPath($BuildRoot)
    $TemporaryPrefix = $TemporaryRoot.TrimEnd('\') + '\'
    if (-not $ResolvedBuildRoot.StartsWith($TemporaryPrefix,
        [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing unsafe Lua compiler cleanup: $ResolvedBuildRoot"
    }
    Remove-Item -LiteralPath $ResolvedBuildRoot -Recurse -Force
}

Write-Output "LUA_COMPILE_PASS files=$($LuaFiles.Count) normal=true debug=true"
