# SPDX-License-Identifier: MIT
# Add observational groups without changing the original stock fixtures.
$peopleBaselineCases = @{
    'behaviour.radio-operator' = 'radio'
    'production-spawn' = 'production'
    'first-meeting-and-safe-arrival' = 'safety'
    'behaviour.folk-farewells' = 'grief'
    'nickname-diary' = 'diary'
    'runtime-final-death' = 'death'
    'actor-ownership' = 'retirement'
}

function Add-ScPeopleBaseline([hashtable]$Group) {
    $Group
    $case = $peopleBaselineCases[$Group.Name]
    if (!$case) { return }
    $root = Join-Path $Core 'people_baselines'
    @{
        Name = "people-baseline-$case"
        Extended = $true
        Golden = (Join-Path $root "$case.golden.txt")
        Files = @((Join-Path $root 'people_baseline_observers.lua')) + @($Group.Files)
    }
}
