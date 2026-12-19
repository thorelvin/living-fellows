-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local effects = 0
print = function() effects = effects + 1 end
isClient = function() effects = effects + 1 return false end
Host.bindAtSeal("fixture", function() effects = effects + 1 end)
assert(Host.seal() and effects == 0 and #Host.ordered() == 0 and not Host.hasAddons(),
    "sealing with zero add-ons must skip network checks, logging and binding")
local handle, reason = API.addon({ id = "late.test", name = "Late test", version = "1.0", api = "1.0" })
assert(handle == nil and reason == "api_sealed", "empty seal still closes collection")
SC_TEST_REPORT = "API_EMPTY_PASS"
