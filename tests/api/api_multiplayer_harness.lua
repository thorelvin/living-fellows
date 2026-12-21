-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
isClient = function() return false end
isServer = function() return true end
SC.State = { active = true }

local handle = assert(API.addon({ id = "server.test", name = "Server test", version = "1.0", api = "1.0" }))
local bindings = 0
Host.bindAtSeal("fixture", function() bindings = bindings + 1 end)
Host.bindFolk(function() bindings = bindings + 1 return true end)
assert(handle.folk.define {
    name = "server-folk",
    identity = { forename = "Rowan", surname = "Vale", gender = "female" },
    appearance = { outfit = "Tourist" },
    where = { roadside = true }, moves = "roadside",
})
assert(Host.seal() and bindings == 0 and #API.addons() == 1 and #Host.ordered() == 1
    and not handle.isActive(), "multiplayer keeps registration without binding an add-on")
SC_TEST_REPORT = "API_MULTIPLAYER_PASS"
