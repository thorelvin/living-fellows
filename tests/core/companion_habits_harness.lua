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
SC.NativeHabitActions = {
    smokeStatus = function() return status end,
    cancelSmoke = function()
        status.active = false
        return true, "cancelled", status
    end,
}
SC_TEST_NATIVE_STARTERS.startSmoke = function(_, item, light)
    assert(item == tobacco and light == igniter, "wrong native items")
    starts = starts + 1
    status = { active = true }
    return true
end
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
-- Drinking uses a real, pure stock beverage and preserves partial receipts.
local saved = actors.north.state.downtime
saved.drinkingHabit = "dependent"
local drink = assert(H.candidate(north, commands, calm(78000), 78000))
assert(drink.kind == "drink_break", "dependent companion had no safe downtime candidate")
assert(not H.candidate(north, {recruited = true, order = "guard"}, calm(78000), 78000),
    "watch duty allowed drinking")
local soberStat = SC.GameplayUtil.characterStatValue
local intoxication = 10
SC.GameplayUtil.characterStatValue = function(value, stat)
    return stat == "INTOXICATION" and intoxication or soberStat(value, stat)
end
assert(H.isImpairedDriver(north) and not H.isImpairedDriver({ id = "player" }))
assert(not H.candidate(north, commands, calm(78000), 78000), "impaired companion took another drink")
intoxication = 0
assert(not H.isImpairedDriver(north))
local function bottle(amount, pure, toxic, kind, typeName)
    return {
        typeName = typeName or "Base.Whiskey",
        getFluidContainer = function()
            return {
                getAmount = function() return amount end,
                getPrimaryFluidAmount = function() return pure end,
                isPoisonous = function() return toxic end,
                getPrimaryFluid = function()
                    return { getFluidTypeString = function() return kind or "Whiskey" end }
                end,
            }
        end,
    }
end
SC.GameplayUtil.itemType = function(item) return item.typeName end
SC.NativeHabitActions.canOpenHabitDrink = function(_, item)
    local fluid = item:getFluidContainer()
    local fluidType = fluid:getPrimaryFluid():getFluidTypeString()
    return not fluid:isPoisonous() and fluid:getAmount() == fluid:getPrimaryFluidAmount(), fluidType
end
local whiskey = bottle(0.46, 0.46, false)
SC.Logistics.habitCarriedSupply = function(_, _, predicate)
    assert(not predicate(bottle(1, 0.8, false)), "mixed bottle admitted")
    assert(not predicate(bottle(1, 1, true)), "poisoned bottle admitted")
    assert(not predicate(bottle(1, 1, false, "Grenadine")), "unsupported beverage admitted")
    assert(not predicate(whiskey, { category = "medical" }), "medical whiskey selected")
    assert(predicate(whiskey), "pure stock whiskey rejected")
    return whiskey
end
local drinkStarts = 0
SC_TEST_NATIVE_STARTERS.startHabitDrink = function(_, item, cap)
    assert(item == whiskey and cap == 0.03, "wrong exact drink or serving")
    drinkStarts = drinkStarts + 1
    return true
end
SC.NativeHabitActions.habitDrinkStatus = function()
    return {active = true, consumedLiters = 0.015}
end
SC.NativeHabitActions.cancelHabitDrink = function()
    return true, "new_order", {active = false, consumedLiters = 0.015}
end
assert(H.poll(north, drink, commands, calm(78000), 78000) == nil and drinkStarts == 1)
assert(H.cancel(north, drink, "new_order") and saved.nextDrinkHour == clock + 8,
    "interrupted partial serving failed to settle")
assert(not H.candidate(north, commands, calm(78001), 78001), "an interrupted serving could replay")
print("COMPANION_HABITS_PASS smoking=true drinking=true")
