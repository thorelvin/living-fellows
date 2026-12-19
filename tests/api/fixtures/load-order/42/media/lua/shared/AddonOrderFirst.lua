-- SPDX-License-Identifier: MIT
assert(not (LivingFellows and LivingFellows.Bootstrap), "an add-on's shared runs before LF's client")
AddonLoaderFixture = {}
local api = SC_ADDON_HARNESS_HAS_API and assert(require "LivingFellowsAPI") or nil
local lifefellows = require "SCNamespace"
assert(lifefellows == LivingFellows, "require must return the LF module that loaded first")
local result = require "AddonOrderReturn"
assert(result == require("ADDONORDERRETURN.lua"), "require must return the cached file result")
assert(result == AddonLoaderFixture.result and result.calls == 1, "require must run a file once")
assert(require("AddonOrderNil") == nil and require("AddonOrderNil") == nil
    and AddonLoaderFixture.nilCalls == 1, "a nil-return module must be cached")
if api then
    assert(api == require "LivingFellowsAPI.lua", "the shared API is cached")
    AddonLoaderFixture.handle = assert(api.addon {
        id = "fixture.load-order", name = "Load Order Fixture", version = "1.0.0", api = "1.0",
    })
    assert(AddonLoaderFixture.handle.isActive() == false, "registration creates an inactive handle before startup")
end
AddonLoaderFixture.shared = true
Events.OnInitGlobalModData.Add(function()
    assert(AddonLoaderFixture.server, "server scripts must run before the seal")
    assert(ModData.get(LivingFellows.Identity.worldSaveKey) == nil,
        "the shared add-on handler is registered before LF binds its world")
    AddonLoaderFixture.sharedInit = true
end)
