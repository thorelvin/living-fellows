# SPDX-License-Identifier: MIT
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProjectRoot,
    [Parameter(Mandatory)][string]$GameRoot
)
$ErrorActionPreference = 'Stop'
$python = (Get-Command python.exe -ErrorAction Stop).Source
$checker = Join-Path $ProjectRoot 'tests/source/test_api_surface.py'
$reference = Join-Path $ProjectRoot 'docs/api/reference.md'
& $python -B $checker --check-reference $reference
if ($LASTEXITCODE -ne 0) { throw 'API reference check failed.' }

function Get-AddonFiles([string]$Folder) {
    $root = (Resolve-Path -LiteralPath $Folder).Path.TrimEnd('\', '/')
    foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName) {
        $relative = $file.FullName.Substring($root.Length + 1)
        "$relative $((Get-FileHash -LiteralPath $file.FullName).Hash)"
    }
}

& (Join-Path $ProjectRoot 'scripts/Run-TestGroups.ps1') -Name 'api-notes' -GameRoot $GameRoot

# The frozen copy always runs: it proves that API 1.0 still works. An example
# that has changed since then runs as well and must pass the same checks.
function Get-ExampleRoots([string]$Name) {
    $example = Join-Path $ProjectRoot "addons/examples/$Name"
    $frozen = Join-Path $ProjectRoot "tests/api/fixtures/1.0/$Name"
    $frozen
    if (((Get-AddonFiles $frozen) -join "`n") -cne ((Get-AddonFiles $example) -join "`n")) { $example }
}

$kit = Join-Path $ProjectRoot 'scripts/Test-Addon.ps1'
foreach ($name in @('event-logger', 'voice-pack')) {
    $frozen = Join-Path $ProjectRoot "tests/api/fixtures/1.0/$name"
    $example = Join-Path $ProjectRoot "addons/examples/$name"
    & $kit -AddonRoot $frozen -GameRoot $GameRoot
    if ($LASTEXITCODE -ne 0) { throw "Frozen API 1.0 example failed: $name" }
    # Today's examples are exact copies of the fixtures. A later example can
    # evolve, in which case its current and frozen forms both run.
    if (((Get-AddonFiles $frozen) -join "`n") -cne ((Get-AddonFiles $example) -join "`n")) {
        & $kit -AddonRoot $example -GameRoot $GameRoot
        if ($LASTEXITCODE -ne 0) { throw "Current API example failed: $name" }
    }
}
$empty = Join-Path $ProjectRoot 'tests/api/fixtures/empty'
$emptyOutput = @(& $kit -AddonRoot $empty -GameRoot $GameRoot)
$emptyResult = $LASTEXITCODE
$emptyOutput | Write-Output
if ($emptyResult -ne 0) { throw 'Empty API 1.0 fixture failed.' }
foreach ($expected in @(
    'ADDON_KIT_SCENARIO_PASS events=0 tasks=0',
    'ADDON_KIT_REMOVAL_PASS',
    'ADDON_KIT_RESTORE_PASS',
    'VOICE_TEXT_PASS lines=0 twins=0 topics=0 errors=0 warnings=0',
    'ADDON_TEST_PASS static stock_kahlua text'
)) {
    if ($expected -cnotin $emptyOutput) { throw "Empty API 1.0 fixture did not report: $expected" }
}
Write-Output 'API_EMPTY_FIXTURE_PASS kit=1.0'
foreach ($root in @(Get-ExampleRoots 'perimeter-walk')) {
    $perimeterOutput = @(& $kit -AddonRoot $root -GameRoot $GameRoot)
    $perimeterResult = $LASTEXITCODE
    $perimeterOutput | Write-Output
    if ($perimeterResult -ne 0) { throw 'Perimeter example failed.' }
    foreach ($expected in @(
        'ADDON_KIT_SCENARIO_PASS events=1 tasks=0',
        'ADDON_KIT_LABELS_PASS jobs=1 activities=1',
        'ADDON_KIT_PERIMETER_PASS rounds=1 open_job=1',
        'ADDON_KIT_OPEN_JOB_REMOVAL_PASS',
        'ADDON_KIT_OPEN_JOB_REINSTALL_PASS',
        'VOICE_TEXT_PASS lines=6 twins=0 topics=3 errors=0 warnings=0',
        'ADDON_TEST_PASS static stock_kahlua text'
    )) {
        if ($expected -cnotin $perimeterOutput) { throw "Perimeter example did not report: $expected" }
    }
}
$searchRoot = Join-Path $ProjectRoot 'tests/api/fixtures/search-kit'
$searchOutput = @(& $kit -AddonRoot $searchRoot -GameRoot $GameRoot)
$searchResult = $LASTEXITCODE
$searchOutput | Write-Output
if ($searchResult -ne 0 -or 'ADDON_SEARCH_ITEMS_PASS exact=1' -cnotin $searchOutput) {
    throw 'API 1.0 Search fixture did not verify its exact stock item type.'
}
$searchCases = @(
    @{ Name = 'lynn-repair-shop'; Expected = @(
        'ADDON_KIT_FOLK_PASS definitions=1 choices=2 trades=1 recruited=1',
        'ADDON_KIT_FOLK_REMOVAL_PASS',
        'ADDON_KIT_FOLK_REINSTALL_PASS',
        'VOICE_TEXT_PASS lines=7 twins=0 topics=7 errors=0 warnings=0'
    ) },
    @{ Name = 'repair-supplies-search'; Expected = @(
        'ADDON_KIT_SEARCH_WORKFLOW_PASS categories=1 delivered=1',
        'ADDON_KIT_SEARCH_REMOVAL_PASS',
        'ADDON_KIT_SEARCH_REINSTALL_PASS',
        'ADDON_SEARCH_ITEMS_PASS exact=3'
    ) }
)
foreach ($case in $searchCases) {
    $name = $case.Name
    foreach ($root in @(Get-ExampleRoots $name)) {
        $caseOutput = @(& $kit -AddonRoot $root -GameRoot $GameRoot)
        $caseResult = $LASTEXITCODE
        $caseOutput | Write-Output
        if ($caseResult -ne 0) { throw "API 1.0 example failed: $name" }
        foreach ($expected in $case.Expected) {
            if ($expected -cnotin $caseOutput) { throw "$name did not report: $expected" }
        }
        if (-not ($caseOutput -cmatch '^VOICE_TEXT_PASS lines=[1-9][0-9]* .* errors=0 warnings=0$')) {
            throw "$name text must pass without warnings."
        }
        if ($name -eq 'lynn-repair-shop' -and -not ($caseOutput -cmatch '^ADDON_FOLK_ASSETS_PASS ')) {
            throw 'The Lynn example did not validate its installed items and outfit.'
        }
    }
}
$refusals = Join-Path $ProjectRoot 'tests/api/fixtures/kit-field-refusals'
$outputPath = [IO.Path]::GetTempFileName()
$errorPath = [IO.Path]::GetTempFileName()
try {
    $powerShell = (Get-Command powershell.exe -ErrorAction Stop).Source
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $kit),
        '-AddonRoot', ('"{0}"' -f $refusals), '-GameRoot', ('"{0}"' -f $GameRoot))
    $process = Start-Process -FilePath $powerShell -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru `
        -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
    $output = Get-Content -LiteralPath $outputPath -Encoding utf8
    $details = Get-Content -LiteralPath $errorPath -Raw -Encoding utf8
    $nativeLines = @($output -cmatch '^\[LivingFellows/api\] fixture\.field-paths: ')
    $output | Write-Output
    if ($process.ExitCode -ne 1 -or $nativeLines.Count -ne 6 -or
            $details -notmatch 'add-on refused registration or callback:') {
        throw "Expected a failed kit run that retained all six host diagnostics: $details"
    }
    foreach ($line in @(
        'name must use the local name format',
        'label must be nonblank printable text of at most 48 UTF-8 bytes',
        'restore must be a function',
        'items[2] must be nonblank text up to 160 bytes',
        'where.roomContains[2] must be nonblank room text up to 160 UTF-8 bytes'
    )) {
        if ("[LivingFellows/api] fixture.field-paths: $line" -cnotin $nativeLines) {
            throw "Kit did not preserve the native field refusal: $line"
        }
    }
    if (@($nativeLines -cmatch '^\[LivingFellows/api\] fixture\.field-paths: label ').Count -ne 2) {
        throw 'The job and downtime label must each emit one refusal.'
    }
    Write-Output 'API_KIT_FIELD_REFUSALS_PASS fields=6'
} finally {
    Remove-Item -LiteralPath $outputPath, $errorPath -Force
}
$translatedFixture = Join-Path $ProjectRoot 'tests/api/fixtures/kit-translated'
$translatedOutput = @(& $kit -AddonRoot $translatedFixture -GameRoot $GameRoot -PlainTextLanguage FR)
$translatedResult = $LASTEXITCODE
$translatedOutput | Write-Output
if ($translatedResult -ne 0 -or
        'ADDON_KIT_TRANSLATIONS_PASS locale=FR common=EN fallback=EN' -cnotin $translatedOutput -or
        'VOICE_TEXT_PASS lines=4 twins=1 topics=2 errors=0 warnings=1' -cnotin $translatedOutput -or
        -not ($translatedOutput -cmatch '^WARN missing_translation .*UI_LFKitFallback uses game fallback$')) {
    throw 'Translated kit fixture did not verify late locale, English fallback and locale warnings.'
}
Write-Output 'API_KIT_TRANSLATIONS_PASS locale=FR fallback=EN warnings=1'
Write-Output 'API_GATE_PASS stage=1.0 examples=5 search=2'

foreach ($name in @('hired-hand', 'zombie-pen', 'field-serum', 'hold-the-doorway')) {
    $example = Join-Path $ProjectRoot "addons/examples/$name"
    $frozen = Join-Path $ProjectRoot "tests/api/fixtures/1.0/$name"
    # The frozen copy always runs. An example that has improved since then runs as well.
    $roots = @($frozen)
    if (((Get-AddonFiles $frozen) -join "`n") -cne ((Get-AddonFiles $example) -join "`n")) { $roots += $example }
    foreach ($root in $roots) {
        $output = @(& $kit -AddonRoot $root -GameRoot $GameRoot)
        $result = $LASTEXITCODE
        $output | Write-Output
        if ($result -ne 0 -or 'ADDON_KIT_REMOVAL_PASS' -cnotin $output -or 'ADDON_KIT_RESTORE_PASS' -cnotin $output) {
            throw "API 1.0 example or removal round trip failed: $root"
        }
    }
}
# The installer and reinstaller must see the same three actions. The kit
# exercises the listeners with synthetic data, without starting a rescue.
foreach ($root in @(Get-ExampleRoots 'steady-hand')) {
    $steadyOutput = @(& $kit -AddonRoot $root -GameRoot $GameRoot)
    $steadyResult = $LASTEXITCODE
    $steadyOutput | Write-Output
    $steadyLines = @($steadyOutput | ForEach-Object { ([string]$_).TrimEnd() })
    $steadyReady = '[LivingFellows/api] example.steady 1.0.0: 0 lines, 2 listeners, 3 of 3 definitions ready'
    if ($steadyResult -ne 0 -or @($steadyOutput -ceq $steadyReady).Count -ne 2) {
        throw 'A Steady Hand did not register on installation and return.'
    }
    foreach ($expected in @(
        "example.steady`texample.steady:carry@label`tinteractions-label`t1`tOffer a lift`t0",
        "example.steady`texample.steady:assist@label`tinteractions-label`t1`tOffer an arm`t0",
        "example.steady`texample.steady:rest@label`tinteractions-label`t1`tRest here`t0",
        'ADDON_KIT_SCENARIO_PASS events=2 tasks=0',
        'ADDON_KIT_REMOVAL_PASS',
        'ADDON_KIT_RESTORE_PASS',
        'VOICE_TEXT_PASS lines=3 twins=0 topics=3 errors=0 warnings=0',
        'ADDON_TEST_PASS static stock_kahlua text'
    )) {
        if (@($steadyLines -ceq $expected).Count -ne 1) {
            throw "Unexpected A Steady Hand output for $expected"
        }
    }
}
Write-Output 'API_KIT_STEADY_HAND_PASS interactions=3 listeners=2'

$starter = Join-Path $ProjectRoot 'addons/templates/lua-starter'
$frozenStarter = Join-Path $ProjectRoot 'tests/api/fixtures/1.0/lua-starter'
if (((Get-AddonFiles $frozenStarter) -join "`n") -cne ((Get-AddonFiles $starter) -join "`n")) {
    throw 'The Lua starter differs from its frozen fixture.'
}
& $kit -AddonRoot $frozenStarter -GameRoot $GameRoot
if ($LASTEXITCODE -ne 0) { throw 'Lua starter example failed.' }

$refusal13 = Join-Path $ProjectRoot 'tests/api/fixtures/kit-fields13'
$outputPath = [IO.Path]::GetTempFileName()
$errorPath = [IO.Path]::GetTempFileName()
try {
    $powerShell = (Get-Command powershell.exe -ErrorAction Stop).Source
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $kit),
        '-AddonRoot', ('"{0}"' -f $refusal13), '-GameRoot', ('"{0}"' -f $GameRoot))
    $process = Start-Process -FilePath $powerShell -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru `
        -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
    $output = Get-Content -LiteralPath $outputPath -Encoding utf8
    $errors = Get-Content -LiteralPath $errorPath -Raw -Encoding utf8
    $output | Write-Output
    if ($process.ExitCode -ne 1 -or $errors -notmatch 'add-on refused registration or callback:') {
        throw 'API 1.0 field refusals did not fail the author kit.'
    }
    foreach ($message in @(
        'menu must be person or ground', 'tier must be idle or routine', 'start must be a function',
        'available must be a function', 'modDataKey must be a nonblank printable string',
        'callback must be a function'
    )) {
        if ("[LivingFellows/api] fixture.fields13: $message" -cnotin $output) {
            throw "API 1.0 field refusal lost its diagnostic: $message"
        }
    }
    Write-Output 'API_KIT_CALLBACK_FIELD_REFUSALS_PASS fields=6'
} finally {
    Remove-Item -LiteralPath $outputPath, $errorPath -Force
}

$stories = [ordered]@{
    'til-death-us-do-part' = 'dialogue=1 folk=0'
    'the-courier' = 'dialogue=1 folk=0'
    'the-turnoff' = 'dialogue=2 folk=0'
    'the-last-nurse' = 'dialogue=1 folk=0'
    'old-friends' = 'dialogue=0 folk=3'
}
foreach ($name in $stories.Keys) {
    foreach ($root in @(Get-ExampleRoots $name)) {
        $output = @(& $kit -AddonRoot $root -GameRoot $GameRoot)
        $result = $LASTEXITCODE
        $output | Write-Output
        if ($result -ne 0 -or 'ADDON_KIT_REMOVAL_PASS' -cnotin $output -or 'ADDON_KIT_RESTORE_PASS' -cnotin $output) {
            throw "API 1.0 example install, removal or return failed: $name"
        }
        if (@($output -cmatch "^ADDON_KIT_DEFINITIONS_PASS $($stories[$name]) ").Count -ne 2) {
            throw "API 1.0 example definitions did not validate on install and return: $name"
        }
        if ($name -ceq 'til-death-us-do-part') {
            $homeReady = '[LivingFellows/api] example.tildeath 1.0.0: 0 lines, 3 listeners, 4 of 4 definitions ready'
            $homeDefs = 'ADDON_KIT_DEFINITIONS_PASS dialogue=1 folk=0 groups=0 npcs=0 scenarios=1 quests=0'
            foreach ($expected in @($homeReady, $homeDefs)) {
                if (@($output -ceq $expected).Count -ne 2) {
                    throw "Expected on installation and return: $expected"
                }
            }
            $homeLines = @($output | ForEach-Object { ([string]$_).TrimEnd() })
            foreach ($expected in @(
                "example.tildeath`texample.tildeath:bedside@label`tinteractions-label`t1`tCheck in with Kate`t0",
                "example.tildeath`texample.tildeath:leave_together@label`tinteractions-label`t1`tOffer to help Kate leave`t0",
                "example.tildeath`texample.tildeath:home`tscenario-label`t1`tTil Death Us Do Part`t0",
                "example.tildeath`texample.tildeath:home`tscenario-description`t1`tYou play Bob Smith. Your wife Kate Smith broke her leg. Someone is trying the door.`t0",
                "example.tildeath`texample.tildeath:home.site`tscenario-label`t1`tUpstairs in north Muldraugh`t0",
                "example.tildeath`texample.tildeath:home.outfit.player`tscenario-outfit`t1`tBob Smith's denim shirt, black trousers and black shoes. Choose Bald Spot at character creation.`t0",
                "example.tildeath`texample.tildeath:home.outfit.partner`tscenario-outfit`t1`tKate Smith wears a white blouse, navy trousers and black shoes`t0",
                'ADDON_KIT_SCENARIO_PASS events=3 tasks=1',
                'ADDON_FOLK_ASSETS_PASS outfits=0 items=3'
            )) {
                if (@($homeLines -ceq $expected).Count -ne 1) {
                    throw "Expected once in Til Death Us Do Part: $expected"
                }
            }
            Write-Output 'API_KIT_HOME_STORY_PASS interactions=2 listeners=3 tasks=1'
        }
    }
}

$guideFixtures = Join-Path $ProjectRoot 'tests/api/fixtures/guide'
$guideCases = [ordered]@{
    'conversations' = 'dialogue=1 folk=0 groups=0 npcs=0 scenarios=0 quests=0'
    'placed-people' = 'dialogue=0 folk=1 groups=0 npcs=0 scenarios=0 quests=0'
    'stranger-talk' = $null
    'groups' = 'dialogue=0 folk=0 groups=1 npcs=0 scenarios=0 quests=0'
    'other-npcs' = 'dialogue=0 folk=0 groups=0 npcs=1 scenarios=0 quests=0'
    'story-starts' = 'dialogue=0 folk=0 groups=0 npcs=0 scenarios=1 quests=0'
    'quests' = 'dialogue=0 folk=0 groups=0 npcs=0 scenarios=0 quests=1'
    'encounters' = $null
}
foreach ($name in $guideCases.Keys) {
    $output = @(& $kit -AddonRoot (Join-Path $guideFixtures $name) -GameRoot $GameRoot)
    $result = $LASTEXITCODE
    $output | Write-Output
    if ($result -ne 0 -or 'ADDON_KIT_REMOVAL_PASS' -cnotin $output -or 'ADDON_KIT_RESTORE_PASS' -cnotin $output) {
        throw "API 1.0 fixture or removal round trip failed: $name"
    }
    if ($guideCases[$name] -and @($output -ceq "ADDON_KIT_DEFINITIONS_PASS $($guideCases[$name])").Count -ne 2) {
        throw "API 1.0 fixture did not validate its definitions on install and return: $name"
    }
    # He has no fixed place on the map, so the kit plays his choices instead of counting him.
    if ($name -ceq 'stranger-talk') {
        foreach ($expected in 'ADDON_KIT_FOLK_PASS definitions=1 choices=2 trades=1 recruited=1',
            'ADDON_KIT_FOLK_REMOVAL_PASS', 'ADDON_KIT_FOLK_REINSTALL_PASS', 'ADDON_FOLK_ASSETS_PASS outfits=1 items=3') {
            if (@($output -ceq $expected).Count -ne 1) { throw "Expected once in the stranger recipe: $expected" }
        }
    }
    if ($name -in 'groups', 'story-starts' -and -not ($output -cmatch '^ADDON_FOLK_ASSETS_PASS outfits=1 items=[1-9]')) {
        throw "API 1.0 fixture did not validate its installed assets: $name"
    }
}

# The kit names the add-on file behind a missing require and says what it could not play.
$output = @(& $kit -AddonRoot (Join-Path $guideFixtures 'missing-files') -GameRoot $GameRoot)
if ($LASTEXITCODE -ne 0) { throw 'The missing-files fixture failed the author kit.' }
$from = '(asked for by LFMissingFilesFixture.lua)'
foreach ($expected in @(
    "ADDON_REQUIRE_MISSING LFNoSuchFile $from",
    'ADDON_KIT_DEFINITIONS_PASS dialogue=0 folk=0 groups=0 npcs=0 scenarios=0 quests=0 notes=1'
)) {
    # Once on installation and once on return.
    if (@($output -ceq $expected).Count -ne 2) { throw "Expected on installation and return: $expected" }
}
if (@($output -cmatch '^ADDON_REQUIRE_').Count -ne 2) { throw 'The kit reported a file the add-on did not ask for.' }
if (@($output -cmatch '^ADDON_KIT_NOT_TESTED fixture\.missing-files: ').Count -ne 2) {
    throw 'The kit did not say what only a played save can test.'
}
Write-Output 'API_KIT_PLAIN_REPORT_PASS'

$outputPath = [IO.Path]::GetTempFileName()
$errorPath = [IO.Path]::GetTempFileName()
try {
    $powerShell = (Get-Command powershell.exe -ErrorAction Stop).Source
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $kit),
        '-AddonRoot', ('"{0}"' -f (Join-Path $guideFixtures 'field-refusals')), '-GameRoot', ('"{0}"' -f $GameRoot))
    $process = Start-Process -FilePath $powerShell -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru `
        -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
    $output = Get-Content -LiteralPath $outputPath -Encoding utf8
    $errors = Get-Content -LiteralPath $errorPath -Raw -Encoding utf8
    $output | Write-Output
    if ($process.ExitCode -ne 1 -or $errors -notmatch 'add-on refused registration or callback:') {
        throw 'API 1.0 field refusals did not fail the author kit.'
    }
    foreach ($field in @('nodes.greeting.choices[1].next', 'where.radius', 'skills.Carpentry', 'members[1].identity.gender',
        'modDataKey', 'people[1].how', 'entry.steps[1].done')) {
        $expected = '^\[LivingFellows/api\] fixture\.fields14: ' + [regex]::Escape($field) + ' '
        if (@($output -cmatch $expected).Count -ne 1) {
            throw "API 1.0 field refusal lost its exact diagnostic: $field"
        }
    }
    Write-Output 'API_KIT_GUIDE_FIELD_REFUSALS_PASS fields=7'

    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $kit),
        '-AddonRoot', ('"{0}"' -f (Join-Path $guideFixtures 'definition-seal-refusal')), '-GameRoot', ('"{0}"' -f $GameRoot))
    $process = Start-Process -FilePath $powerShell -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru `
        -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
    $errors = Get-Content -LiteralPath $errorPath -Raw -Encoding utf8
    $output = Get-Content -LiteralPath $outputPath -Encoding utf8
    $expectedFailure = 'add-on definition refused: fixture.seal-refusal targets over_limit'
    $expectedReason = 'targets over_limit (target_rule_limit_reached at name)'
    if ($process.ExitCode -ne 1 -or -not $errors.Contains($expectedFailure) -or
            -not ($output -like "*$expectedReason*")) {
        throw "Expected the author kit to name the world-start definition refusal (exit $($process.ExitCode)): $errors"
    }
    Write-Output 'API_KIT_DEFINITION_REFUSAL_PASS'
} finally {
    Remove-Item -LiteralPath $outputPath, $errorPath -Force
}
