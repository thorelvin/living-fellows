-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local clock, inventoryReads, stockReads = 42, 0, 0
local mark, square, tobacco, igniter = {}, {}, {}, {}
local status = {}
local actors = {}
local function actor(id, smoker)
    local value = { id = id, smoker = smoker, square = square }
    actors[id] = { id = id, recruited = true, restored = true, state = { downtime = {} } }
    function value:hasTrait() return self.smoker end
    return value
end
getGameTime = function() return { getWorldAgeHours = function() return clock end } end
CharacterTrait = { SMOKER = {} }
SC.Registry = { byId = function(id) return actors[id] end }
SC.GameplayUtil = {
    idOf = function(value) return value.id end,
    nativeHealth = function(value) return value.health or 100 end,
    position = function(value) return value.x or 0, value.y or 0, 0 end,
    stableHash = function() return 113 end,
    characterStatValue = function() return 0 end,
    squareOf = function(value) return value.square end,
    call = function(value, method)
        if value and value[method] then return value[method](value), true end
        return nil, false
    end,
    nowMs = function() return 47000 end,
    actorState = function() return {} end,
}
SC.Vitals = { nicotineWithdrawal = function() return 0.35 end }
SC.BaseLife = {
    isInside = function(_, zone) return zone ~= "parking" end,
    isOutdoorSquare = function() return true end,
}
SC.BaseWork = {
    withdrawFromStorage = function() return true, "base_supply_taken" end,
}
SC.Logistics = {
    smokingSupplies = function(value)
        inventoryReads = inventoryReads + 1
        return tobacco, value.hasLight and igniter or nil
    end,
    findHabitSupply = function()
        stockReads = stockReads + 1
        return { storage = mark, item = igniter }, nil, "ready"
    end,
}
local starts = 0
SC.NativeActions = {
    startSmoke = function(_, item, light)
        assert(item == tobacco and light == igniter, "wrong native items")
        starts = starts + 1
        status = { active = true }
        return true
    end,
    smokeStatus = function() return status end,
    cancelSmoke = function()
        status.active = false
        return true, "cancelled", status
    end,
}
local H = SC.Habits
local commands = { recruited = true, order = "base_duty" }
local function calm(t)
    return { time = t, reflexTime = t, player = { danger = 0 } }
end

local north = actor("north", true)
local east = actor("east", true)
local other = actor("other", false)
local corpse = {}
H.noteKill(north, corpse, 3000)
H.noteKill(north, corpse, 4000)
H.noteKill(north, {}, 4000)
H.noteKill(north, {}, 5000)
H.observe(north, calm(35000), 35000)
assert(not H.canPauseInField(north, calm(35000), 35000), "duplicate death qualified three kills")
for i = 1, 4 do
    H.noteKill(north, {}, 5000 + i)
    H.noteKill(east, {}, 5000 + i)
end
H.observe(north, calm(1), 45000)
assert(not H.canPauseInField(north, calm(45000), 45000), "stale senses earned calm")
H.observe(north, calm(76000), 76000)
local fullScan = calm(76000)
fullScan.reflexTime = nil
H.observe(east, fullScan, 76000)
assert(H.canPauseInField(east, fullScan, 76000), "fresh complete scan needed a redundant reflex pass")
assert(H.canPauseInField(north, calm(76000), 76000), "actual fight did not qualify")
assert(not H.canPauseInField(other, calm(76000), 76000), "uninvolved companion got a break")
assert(not H.candidate(other, commands, calm(76000), 76000), "legacy non-smoker got habit")
assert(not H.candidate(north, {recruited = true, order = "guard"}, calm(76000), 76000), "guard got a break")
assert(not H.candidate(north, {recruited = true, order = "base_duty", expeditionMember = true},
    calm(76000), 76000), "deployed companion got a break")
assert(inventoryReads == 0 and stockReads == 0, "eligibility queried supplies")
north.hasLight, east.hasLight = true, true
local activity = assert(H.candidate(north, commands, calm(76000), 76000))
local second = assert(H.candidate(east, commands, calm(76000), 76000))
assert(activity.fight and second.fight)
assert(H.poll(north, activity, commands, calm(76000), 76000) == nil and starts == 1)
assert(H.poll(east, second, commands, calm(76001), 76001) == false and starts == 1,
    "two actors from the same fight took a break")
status.lit = true
assert(H.cancel(north, activity, "new_order"))
assert(actors.north.state.downtime.nextSmokeHour == clock + 0.5, "lit interruption lost its cooldown")
clock = clock + 4
local regular = assert(H.candidate(north, commands, calm(77000), 77000))
H.poll(north, regular, commands, calm(77000), 77000)
status = { active = false, lit = true, consumed = true }
assert(H.poll(north, regular, commands, calm(77001), 77001))
assert(actors.north.state.downtime.nextSmokeHour == clock + 4, "consumption did not advance cooldown")
assert(stockReads == 0, "with exact carried supplies the shelf was checked")
print("COMPANION_HABITS_PASS")
