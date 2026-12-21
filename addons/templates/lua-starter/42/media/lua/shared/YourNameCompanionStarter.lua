-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API then return end

local lf, reason = API.addon {
    id = "yourname.companion-starter",
    name = "Companion Starter",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[Companion Starter] " .. tostring(reason))
    return
end

lf.events.on("companion.recruited", function(event)
    local companion = lf.companions.get(event.companion)
    if companion then print("[Companion Starter] " .. companion.name .. " joined") end
end)
