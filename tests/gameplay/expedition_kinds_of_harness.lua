-- SPDX-License-Identifier: MIT
local Kinds = assert(LivingFellows.ExpeditionKinds)
local kindCases = {
    { "scout" }, { "search" }, { "wood" }, { "fuel" }, { "home" },
    { "fishing" }, { "fish" }, { "forage" }, { "trap_line" },
    { "" }, { false }, {},
}
local categoryCases = {
    { "fish" }, { "forage" }, { "trap_line" }, { "ammunition" }, { "clothing" },
    { "construction" }, { "container" }, { "crafting" }, { "farming" }, { "food" },
    { "literature" }, { "medicine" }, { "tools" }, { "useful" }, { "water" },
    { "weapon" }, { "fresh_food" }, { "road" }, { "unknown" }, { false }, {},
}
local requestedKind = { fish = "fishing", forage = "forage", trap_line = "trap_line" }
local ordinaryKind = { scout = "scout", wood = "wood", fuel = "fuel", home = "home" }
local blocks = { "wood", "fuel", "home", "forage", "trapLine" }
local fixtureBlock = {}
local checks = 0

local function check(found, expected)
    checks = checks + 1
    assert((found and found.id or nil) == expected, "classifier row " .. checks
        .. " expected " .. tostring(expected) .. " got " .. tostring(found and found.id))
end

for _, kindCase in ipairs(kindCases) do
    for _, categoryCase in ipairs(categoryCases) do
        local primary, category = kindCase[1], categoryCase[1]
        local expected = primary == "search" and (requestedKind[category] or "search") or ordinaryKind[primary]
        for mask = 0, 31 do
            local request = { category = category }
            local plan = { kind = primary, request = request, tripType = Kinds.byId("fuel") }
            local itinerary = { kind = primary, search = { request = request }, tripType = Kinds.byId("fuel") }
            for index, block in ipairs(blocks) do
                if math.floor(mask / 2 ^ (index - 1)) % 2 == 1 then
                    plan[block], itinerary[block] = fixtureBlock, fixtureBlock
                end
            end
            check(Kinds.fromPlan(plan), expected)
            check(Kinds.of(plan), expected)
            check(Kinds.of(itinerary), expected)
            -- Stray request fields cannot override the shape that owns classification.
            plan.search, itinerary.request = { request = { category = "medicine" } }, { category = "medicine" }
            check(Kinds.fromPlan(plan), expected)
            check(Kinds.of(itinerary), expected)
        end
    end
end
check(Kinds.of({}, "scout"), "scout")
check(Kinds.of({ kind = false }, "scout"), nil)
check(Kinds.of({ kind = "other" }, "scout"), nil)
check(Kinds.of(nil, "scout"), nil)
check(Kinds.of({ kind = "search", search = {}, request = { category = "forage" } }), "search")
check(Kinds.of({ kind = "search", search = false, request = false }), "search")
check(Kinds.forActive({ kind = "search", tripType = Kinds.byId("wood") }), "wood")

assert(Kinds.requiresFreeDeliveryBeforeValidation({ kind = "scout", forage = {} }))
assert(Kinds.requiresFreeDeliveryBeforeValidation({ trapLine = {} }))
assert(not Kinds.requiresFreeDeliveryBeforeValidation({ forage = false, fuel = {} }))
assert(not Kinds.requiresFreeDeliveryBeforeValidation(nil))
assert(Kinds.allowsEarlyReturn({ forage = false }, "forage_dark"))
assert(Kinds.allowsEarlyReturn({ trapLine = {} }, "trap_line_camp_changed"))
assert(not Kinds.allowsEarlyReturn({ trapLine = {} }, "forage_dark"))

local scout = { kind = "wood", tripType = Kinds.byId("wood"),
    wood = { pendingCarReturnReason = "called_off_nearby" } }
assert(Kinds.cancelPending(scout) and Kinds.cancelPending(scout, "called_off_nearby"))
assert(not Kinds.cancelPending(scout, "radio_return"))
assert(Kinds.cancelPending({ fuel = { cleanupRequested = true } }))
assert(not Kinds.cancelPending({ fuel = { cleanupRequested = true } }, "called_off_nearby"))
assert(Kinds.cancelPending({ trapLine = { pendingReturn = true } }))

local site = { kind = "search", forage = { site = { label = "Wild patch" } },
    trapLine = {}, destination = { x = 7, y = 11 }, mapTarget = { label = "Mapped site" } }
assert(Kinds.plannedSiteFor(site) == "Wild patch")
site.forage = nil
assert(Kinds.plannedSiteFor(site) == "Trap line 7, 11")
site.trapLine, site.search = nil, { request = { category = "fish" } }
site.tripType = Kinds.byId("fishing")
assert(Kinds.plannedSiteFor(site) == "Mapped site")
site.mapTarget = nil
assert(Kinds.plannedSiteFor(site) == "Fishing bank 7, 11")
assert(Kinds.hasRadioStatus({ kind = "scout" }))
assert(Kinds.hasRadioStatus({ wood = {} }))
assert(not Kinds.hasRadioStatus({ kind = "search" }))
assert(Kinds.trapLineForRadio({ trapLine = site }) == site)

SC_TEST_REPORT = "EXPEDITION_KINDS_OF_PASS checks=" .. checks
