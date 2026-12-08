-- SPDX-License-Identifier: MIT

-- Clearing a bandit camp: every known household hears of it and thinks
-- better of the player. Unknown or unfinished camps earn nothing.
local SC = LivingFellows
local World = SC.FactionWorld
local checks, hour = 0, 300
local listing, lookup, adjustments = {}, {}, {}

local function check(value, message)
    checks = checks + 1
    assert(value, "bandit rescue news check " .. tostring(checks) .. ": " .. tostring(message))
end

function getGameTime()
    return { getWorldAgeHours = function() return hour end }
end

SC.GameplayUtil = {
    call = function(target, name, ...)
        if target and type(target[name]) == "function" then return target[name](target, ...), true end
        return nil, false
    end,
    nowMs = function() return hour * 3600000 end,
}
SC.Factions = {
    list = function() return listing end,
    group = function(id) return lookup[id] end,
    adjustStanding = function(id, delta, reason)
        adjustments[#adjustments + 1] = { id = id, delta = delta, reason = reason }
        return true
    end,
}

local function group(id, archetype, discovered, lifecycle, oddball)
    local value = { id = id, name = id, archetype = archetype, discovered = discovered,
        lifecycle = lifecycle or "settled", oddball = oddball }
    listing[#listing + 1], lookup[id] = value, value
    return value
end

group("Foster household", "barricaded_household", true)
group("Fields household", "barricaded_household", true)
group("Hidden household", "barricaded_household", false)
group("Burned household", "barricaded_household", true, "destroyed")
group("Strange resident", "oddball_resident", true, "settled", {})
local camp = group("Rattlers", "bandit_camp", true, "settled")
local unknown = group("Unseen camp", "bandit_camp", false, "destroyed")

local function heard(id)
    for _, row in ipairs(adjustments) do
        if row.id == id then return row end
    end
end

check(not World.notePlayerAction(camp.id, "rescue") and heard("Foster household") == nil,
    "a camp that still stands earns no rescue standing")
check(not World.notePlayerAction(unknown.id, "rescue") and #adjustments == 0,
    "a camp nobody knew about earns no rescue standing")

camp.lifecycle = "destroyed"
local changed, count = World.notePlayerAction(camp.id, "rescue")
local foster, fields = heard("Foster household"), heard("Fields household")
check(changed and count == 2 and foster and fields and foster.delta == 20 and fields.delta == 20
        and foster.reason == "word_travels:rescue",
    "every known household gains twenty standing when the camp is cleared")
check(heard("Hidden household") == nil and heard("Burned household") == nil
        and heard("Strange resident") == nil and #adjustments == 2,
    "unknown, destroyed and Strange Folk groups hear nothing")

World.onGroupRemoved(camp.id)
local document = assert(World.export())
local messages = {}
for _, entry in ipairs(document.news or {}) do messages[entry.message] = entry.kind end
check(messages["Foster household heard that Rattlers is gone."] == "bandit_camp_cleared"
        and messages["Fields household heard that Rattlers is gone."] == "bandit_camp_cleared",
    "the news of the cleared camp outlives the camp's relation rows")
local rows = 0
for _, relation in pairs(document.relations or {}) do
    check(relation.leftId ~= camp.id and relation.rightId ~= camp.id,
        "the cleared camp keeps no relation rows")
    rows = rows + 1
end
check(rows == 0, "only relations between remaining groups are kept")

SC_TEST_REPORT = "BANDIT_RESCUE_NEWS_PASS checks=" .. checks
