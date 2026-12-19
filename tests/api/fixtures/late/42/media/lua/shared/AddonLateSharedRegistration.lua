-- SPDX-License-Identifier: MIT
AddonLateRegistration = {}

function AddonLateRegistration.attempt(id)
    if not SC_ADDON_HARNESS_HAS_API then return "pending_api" end
    local api = assert(require "LivingFellowsAPI")
    local handle, reason = api.addon {
        id = id, name = "Late Fixture", version = "1.0.0", api = "1.0",
    }
    assert(handle == nil and reason == "api_sealed", id .. " world-init registration must fail")
    return reason
end

Events.OnInitGlobalModData.Add(function()
    AddonLateRegistration.shared = AddonLateRegistration.attempt("fixture.late-shared")
end)
