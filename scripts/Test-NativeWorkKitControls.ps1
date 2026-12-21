# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$GameRoot = 'C:\Program Files (x86)\Steam\steamapps\common\ProjectZomboid',
    [string]$OutputRoot = '',
    [string]$ScratchRoot = ''
)

$ErrorActionPreference = 'Stop'
if (!$ProjectRoot) { $ProjectRoot = Split-Path -Parent $PSScriptRoot }
$ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).Path
$stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
if (!$OutputRoot) { $OutputRoot = Join-Path $ProjectRoot ('build/native-work-kit/runs/' + $stamp) }
if (!$ScratchRoot) { $ScratchRoot = Join-Path $ProjectRoot 'build/native-work-kit/tmp' }
$OutputRoot = [IO.Path]::GetFullPath($OutputRoot)
$ScratchRoot = [IO.Path]::GetFullPath($ScratchRoot)
$scratch = Join-Path $ScratchRoot ('k4-' + $stamp)
New-Item -ItemType Directory -Path $OutputRoot, $scratch -Force | Out-Null

. (Join-Path $ProjectRoot 'tests/essential/NativeWorkKit.ps1')
$groups = @(Get-ScNativeWorkKitGroups -ProjectRoot $ProjectRoot)
$hostPath = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client/SCNativeActions.lua'
$hostHash = (Get-FileHash -LiteralPath $hostPath -Algorithm SHA256).Hash
$lineFeed = [string][char]10
$crlf = [string][char]13 + $lineFeed
$source = [IO.File]::ReadAllText($hostPath).Replace($crlf, $lineFeed)
$utf8 = New-Object Text.UTF8Encoding($false)

$java = Join-Path $GameRoot 'jre64/bin/java.exe'
$classpath = $scratch + [IO.Path]::PathSeparator + (Join-Path $GameRoot 'projectzomboid.jar')
$mutations = @(
    @{
        Case = 'invoke'
        Needle = 'return SC.Call.method(object, name, ...)'
        Replacement = 'return SC.Call.value(object, name, ...)'
        Expected = 'NATIVE_WORK_KIT_INVOKE_RESULT_ORDER'
    },
    @{
        Case = 'prepare'
        Needle = @'
        if not moved then
            restoreWorkInventory(actor, record)
            return nil, sourceOrReason
        end
'@
        Replacement = @'
        if not moved then
            return nil, sourceOrReason
        end
'@
        Expected = 'NATIVE_WORK_KIT_PREPARE_ROLLBACK'
    },
    @{
        Case = 'restore'
        Needle = '                    invoke(inventory, "AddItem", transfer.item)'
        Replacement = '                    -- Reverted: omit restoration to the source actor.'
        Expected = 'NATIVE_WORK_KIT_RESTORE_FAILED_RETURN_KEEPS_ITEM'
    },
    @{
        Case = 'queue'
        Needle = @'
    if not retained then
        removeRejectedVisual(queue, timedAction)
        restoreWorkInventory(actor, record)
        return false, "native " .. tostring(kind) .. " action did not enter the queue"
    end
'@
        Replacement = @'
    if false then
        removeRejectedVisual(queue, timedAction)
        restoreWorkInventory(actor, record)
        return false, "native " .. tostring(kind) .. " action did not enter the queue"
    end
'@
        Expected = 'NATIVE_WORK_KIT_QUEUE_EXACT_RETENTION'
    },
    @{
        Case = 'water'
        Needle = 'amount = math.min(math.max(0, tonumber(amount) or 0), remaining, room())'
        Replacement = 'amount = math.min(math.max(0, tonumber(amount) or 0), remaining)'
        Expected = 'NATIVE_WORK_KIT_WATER_RECHECK_ROOM'
    }
)

function Invoke-KitGroups([object[]]$Selected, [string]$Label, [string]$ReplacementPath = '') {
    $lines = foreach ($group in $Selected) {
        "--group $($group.Name)"
        $replaced = 0
        foreach ($file in $group.Files) {
            if ($ReplacementPath -and [IO.Path]::GetFullPath($file) -eq [IO.Path]::GetFullPath($hostPath)) {
                $ReplacementPath
                $replaced += 1
            } else {
                $file
            }
        }
        if ($ReplacementPath -and $replaced -ne 1) {
            throw "Expected one native host input in $($group.Name)."
        }
    }
    $list = Join-Path $scratch ($Label + '.groups')
    [IO.File]::WriteAllLines($list, [string[]]$lines, $utf8)
    $log = Join-Path $OutputRoot ($Label + '.log')
    Push-Location -LiteralPath $GameRoot
    $priorErrorPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $java -Xmx256m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC -cp $classpath KahluaTestRunner --groups $list > $log 2>&1
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $priorErrorPreference
        Pop-Location
    }
}

$priorTemp = $env:TEMP
$priorTmp = $env:TMP
try {
    $env:TEMP = $ScratchRoot
    $env:TMP = $ScratchRoot
    $javac = & (Join-Path $ProjectRoot 'scripts/Resolve-TestJavac.ps1')
    & $javac -d $scratch (Join-Path $ProjectRoot 'tests/gameplay/KahluaTestRunner.java')
    if ($LASTEXITCODE -ne 0) { throw 'The stock Kahlua harness did not compile.' }

    $cleanCode = Invoke-KitGroups -Selected $groups -Label 'clean'
    $cleanLog = Join-Path $OutputRoot 'clean.log'
    if ($cleanCode -ne 0) {
        Get-Content -LiteralPath $cleanLog -Tail 24
        throw "Clean native work kit groups failed ($cleanCode)."
    }
    foreach ($mutation in $mutations) {
        $passMarker = "NATIVE_WORK_KIT_CASE_PASS $($mutation.Case) checks="
        if (!(Select-String -LiteralPath $cleanLog -SimpleMatch -Pattern $passMarker -Quiet)) {
            throw "The clean run did not exercise $($mutation.Case)."
        }

        $needle = $mutation.Needle.Replace($crlf, $lineFeed)
        $replacement = $mutation.Replacement.Replace($crlf, $lineFeed)
        if ([regex]::Matches($source, [regex]::Escape($needle)).Count -ne 1) {
            throw "The $($mutation.Case) control did not match exactly one implementation."
        }
        $mutatedPath = Join-Path $scratch ($mutation.Case + '-SCNativeActions.lua')
        [IO.File]::WriteAllText($mutatedPath, $source.Replace($needle, $replacement), $utf8)
        $name = 'native-work-kit-' + $mutation.Case
        $group = @($groups | Where-Object { $_.Name -ceq $name })
        if ($group.Count -ne 1) { throw "Expected one fixture group $name." }
        $label = $mutation.Case + '-revert'
        $exit = Invoke-KitGroups -Selected $group -Label $label -ReplacementPath $mutatedPath
        $log = Join-Path $OutputRoot ($label + '.log')
        $failurePrefix = "java.lang.AssertionError: [$name]"
        if ($exit -eq 0 -or
                !(Select-String -LiteralPath $log -SimpleMatch -Pattern $failurePrefix -Quiet) -or
                !(Select-String -LiteralPath $log -SimpleMatch -Pattern $mutation.Expected -Quiet)) {
            Get-Content -LiteralPath $log -Tail 24
            throw "The $($mutation.Case) control did not fail at $($mutation.Expected)."
        }
        Write-Output "NATIVE_WORK_KIT_CONTROL_PASS case=$($mutation.Case) detected=$($mutation.Expected)"
    }
    if ((Get-FileHash -LiteralPath $hostPath -Algorithm SHA256).Hash -cne $hostHash) {
        throw 'The source native host changed during the controls.'
    }
    Write-Output "NATIVE_WORK_KIT_CONTROLS_PASS clean=$($groups.Count) controls=$($mutations.Count) sha256=$hostHash log=$OutputRoot"
} finally {
    $env:TEMP = $priorTemp
    $env:TMP = $priorTmp
}
