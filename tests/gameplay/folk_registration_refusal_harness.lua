-- SPDX-License-Identifier: MIT

local O = LivingFellows.Oddballs
local definitions = SC_TEST_CAPTURED_LOCALS.SCOddballs.definitions
local function refused(id, field)
    assert(O.definition(id) == nil, "malformed stock definition registered: " .. id)
    local expected = id .. " folk_definition_invalid " .. field
    for _, message in ipairs(SC_TEST_FOLK_REGISTRATION_MESSAGES) do
        if string.find(message, expected, 1, true) then return end
    end
    error("missing stock refusal for " .. expected)
end

refused("window_spiffo_kevin", "inventedField")
refused("duelist_clem_sutter", "name")
assert(#definitions == 80, "a rejected stock definition stayed in the ambient pool")
assert(O.definition("gut_cloaked_red"), "stock validation removed an unrelated encounter")

-- The sealed add refusal has ample room, so the cap cannot mask a broken seal.
assert(O.seal() == true)
O.reset()
local ok, reason = O.add({
    id = "fixture.folk:late", name = "Late Sample",
    identity = { forename = "Late", surname = "Sample", gender = "female" },
    archetype = "oddball_resident", kind = "resident", rooms = { clothingstore = true },
}, {})
assert(ok == false and reason == "api_sealed" and O.definition("fixture.folk:late") == nil,
    "sealed registry accepted a new definition with capacity remaining")
SC_TEST_REPORT = "FOLK_REGISTRATION_REFUSAL_PASS stock=80 bad=unknown_field,wrong_type late=sealed"
