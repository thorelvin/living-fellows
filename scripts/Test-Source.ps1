# SPDX-License-Identifier: MIT

[CmdletBinding()]
param(
    # Accepted for callers of the former combined gate. Source validation does
    # not compile or launch Java, the game, or an installer.
    [switch]$SkipNativeBridge,
    [int]$Jobs = 0,
    [ValidateSet('All', 'Metadata', 'Content')][string]$Scope = 'All'
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$Python = (Get-Command python.exe -ErrorAction Stop).Source
$parseErrors = @()
function Get-WindowsPowerShellProblems($Ast) {
    $requirements = $Ast.ScriptRequirements
    if ($requirements -and $requirements.RequiredPSVersion -and $requirements.RequiredPSVersion.Major -ge 6) {
        "1: requires PowerShell $($requirements.RequiredPSVersion); Windows PowerShell 5.1 must run it"
    }
    $param = $Ast.ParamBlock
    if ($param -and @($param.Attributes | Where-Object { $_.TypeName.Name -eq 'CmdletBinding' }).Count -gt 0) {
        foreach ($parameter in $param.Parameters) {
            if (-not $parameter.DefaultValue) { continue }
            $paths = $parameter.DefaultValue.FindAll({ param($node)
                $node -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $node.VariablePath.UserPath -in @('PSScriptRoot', 'PSCommandPath') }, $true)
            if (@($paths).Count -gt 0) {
                "$($parameter.Extent.StartLineNumber): `$PSScriptRoot is empty in a CmdletBinding parameter default under Windows PowerShell 5.1"
            }
        }
    }
    foreach ($member in $Ast.FindAll({ param($node)
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Member.Value -eq 'GetRelativePath' }, $true)) {
        "$($member.Extent.StartLineNumber): GetRelativePath is missing from .NET Framework"
    }
    foreach ($command in $Ast.FindAll({ param($node)
            $node -is [System.Management.Automation.Language.CommandAst] -and
            $node.GetCommandName() -eq 'Tee-Object' }, $true)) {
        $toVariable = @($command.CommandElements | Where-Object {
            $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -like 'Var*' }).Count -gt 0
        if (-not $toVariable) {
            "$($command.Extent.StartLineNumber): Tee-Object writes UTF-16 files in Windows PowerShell 5.1"
        }
    }
}
if ($Scope -ne 'Content') {
# Generated live runs can contain saves and junctions to external mods.
$scriptFiles = @(Get-ChildItem -LiteralPath $ProjectRoot -File -Filter '*.ps1')
foreach ($sourceDirectory in @('scripts', 'tests', 'tools', '.github')) {
    $sourcePath = Join-Path $ProjectRoot $sourceDirectory
    if (Test-Path -LiteralPath $sourcePath -PathType Container) {
        $scriptFiles += Get-ChildItem -LiteralPath $sourcePath -Recurse -File -Filter '*.ps1'
    }
}
$scriptFiles | ForEach-Object {
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $_.FullName, [ref]$null, [ref]$errors)
    foreach ($parseError in @($errors)) {
        $parseErrors += "$($_.FullName):$($parseError.Extent.StartLineNumber): $($parseError.Message)"
    }
    # Every script must also run in Windows PowerShell 5.1.
    foreach ($problem in @(Get-WindowsPowerShellProblems $ast)) {
        $parseErrors += "$($_.FullName):$($problem)"
    }
}
if ($parseErrors.Count -gt 0) {
    throw "PowerShell syntax failures:`n$($parseErrors -join "`n")"
}
}

$tests = @()
if ($Scope -ne 'Content') { $tests += 'tests\source\test_release_sync.py' }
if ($Scope -ne 'Metadata') { $tests += @(
    'tests\source\test_content_references.py',
    'tests\source\test_api_surface.py',
    'tests\source\test_text_rules.py',
    'tests\source\test_addon_folk_assets.py',
    'tests\source\test_engine_call_names.py',
    'tests\source\test_engine_call_names_fixtures.py',
    'tests\source\test_persona_audit.py',
    'tests\source\test_terminal_lock_assets.py',
    'tests\source\test_no_playtest_output.py',
    'tests\source\test_kahlua_headroom.py',
    'tests\source\test_config_contract.py',
    'tests\source\test_downtime_fields.py',
    'tests\source\test_folk_feedback.py',
    'tests\source\test_folk_registry.py',
    'tests\source\test_folk_contract.py',
    'tests\source\test_folk_contract_descriptor.py',
    'tests\source\test_folk_meeting.py',
    'tests\source\test_voice_registry.py',
    'tests\source\test_cleanup_checks.py',
    'tests\source\test_order_menu_labels.py',
    'tests\source\test_stock_order_registration.py',
    'tests\source\test_decision_priorities.py',
    'tests\source\test_decision_delegate_reasons.py',
    'tests\source\test_item_marks.py',
    'tests\source\test_job_types.py',
    'tests\source\test_job_kinds.py',
    'tests\source\test_job_retry.py',
    'tests\source\test_expedition_kinds.py',
    'tests\source\test_downtime_kinds.py',
    'tests\source\test_combat_action_types.py',
    'tests\source\test_native_dispatch_routes.py',
    'tests\source\test_native_work_kit.py',
    'tests\source\test_native_work_kit_fixtures.py',
    'tests\source\test_native_attack_stages.py',
    'tests\source\test_lifecycle_inventory.py',
    'tests\source\test_api_test_bench.py',
    'tests\source\test_combat_context.py',
    'tests\source\test_expedition_phases.py',
    'tests\source\test_expedition_car_states.py',
    # Source-only contracts that used to run only inside on-demand suites.
    'tests\core\test_core_static.py',
    'tests\core\voice_action_labels_test.py',
    'tests\gameplay\test_gameplay_static.py',
    'tests\ui\test_ui_contract.py',
    'tests\live\test_live_harness_static.py'
) }
foreach ($test in $tests) {
    & $Python -B (Join-Path $ProjectRoot $test)
    if ($LASTEXITCODE -ne 0) { throw "Source test failed: $test" }
}
function Test-ModuleLayerContract {
    # Export the resolved order used by the stock Lua harness runner.
    $GameRoot = Join-Path $ProjectRoot 'stock-game-path-placeholder'
    $Core = Join-Path $ProjectRoot 'tests/core'
    $Gameplay = Join-Path $ProjectRoot 'tests/gameplay'
    $UI = Join-Path $ProjectRoot 'tests/ui'
    $Essential = Join-Path $ProjectRoot 'tests/essential'
    $Shared = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/shared'
    $Client = Join-Path $ProjectRoot 'LivingFellows/42/media/lua/client'
    . (Join-Path $Essential 'Gameplay.ps1')
    $groups = foreach ($domain in @('Lifecycle', 'Behaviour', 'Cargo', 'Interface')) {
        foreach ($group in @(& { param($domainFile) . $domainFile } (Join-Path $Essential "$domain.ps1"))) {
            [pscustomobject]@{
                id = "$domain/$($group.Name)"
                resets = @($group.ResetLua | Where-Object { $_ })
                files = @($group.Files | ForEach-Object { [IO.Path]::GetFullPath($_) })
            }
        }
    }
    $OutputEncoding = New-Object Text.UTF8Encoding($false)
    $test = Join-Path $ProjectRoot 'tests/source/test_module_layers.py'
    ConvertTo-Json -InputObject @($groups) -Compress -Depth 4 | & $Python -B $test --groups-stdin
    if ($LASTEXITCODE -ne 0) { throw "Source test failed: $test" }
}
if ($Scope -ne 'Metadata') {
    Test-ModuleLayerContract
    & (Join-Path $ProjectRoot 'tests\source\Test-CustodyLoadOrder.ps1')
    & (Join-Path $ProjectRoot 'tests\source\Test-GameLoadOrder.ps1')
}
Write-Output "SOURCE_TEST_PASS scope=$Scope native=false game=false installer=false"
