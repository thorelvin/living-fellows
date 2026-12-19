-- SPDX-License-Identifier: MIT
assert(AddonLoaderFixture.shared and LivingFellows.Bootstrap.isInstalled(),
    "all shared code and LF's client load ahead of the add-on's client")
AddonLoaderFixture.client = true
Events.OnInitGlobalModData.Add(function()
    assert(AddonLoaderFixture.sharedInit and ModData.get(LivingFellows.Identity.worldSaveKey),
        "the client add-on handler follows the LF init handler")
    AddonLoaderFixture.clientInit = true
end)
Events.OnGameStart.Add(function()
    assert(AddonLoaderFixture.clientInit and LivingFellows.Runtime.tasksRegistered(),
        "runtime starts after both init handlers, ahead of the add-on callback")
    AddonLoaderFixture.started = true
end)
