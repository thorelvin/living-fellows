-- SPDX-License-Identifier: MIT
-- Camp crops are shared: whoever harvests one earns vanilla's harvest XP once,
-- and a crop a companion sows is recorded as the player's.
local SC = LivingFellows
local FarmWork = SC.FarmWork
local checks = 0
local function check(value, reason)
    checks = checks + 1
    assert(value, "farm XP sharing " .. checks .. ": " .. reason)
end

local previousSystem, previousPlayer = SFarmingSystem, getSpecificPlayer
local plants, awards = {}, {}
SFarmingSystem = { instance = {} }
function SFarmingSystem.instance:getLuaObjectAt(x, y, z) return plants[x .. "," .. y .. "," .. z] end
function SFarmingSystem.instance:gainXp(player, plant)
    awards[#awards + 1] = { player = player, health = plant.health, badCare = plant.badCare }
end
local player = { getPlayerNum = function() return 0 end }
local companion = { getPlayerNum = function() return 3 end }
getSpecificPlayer = function(index) return index == 0 and player or nil end

local function plantAt(fields)
    local plant = { owner = nil, health = 80, badCare = false, hasVegetable = true, state = "seeded", saves = 0 }
    function plant:saveData() self.saves = self.saves + 1 end
    for key, value in pairs(fields or {}) do plant[key] = value end
    plants["10,20,0"] = plant
    return plant
end

-- In Build 42.23.0 single-player, ISHarvestPlantAction:complete grants the
-- planter XP before SFarmingSystem:harvest clears hasVegetable.
local function harvestAction(character, harvests)
    local action = { character = character, plant = { x = 10, y = 20, z = 0 } }
    function action:complete()
        local plant = SFarmingSystem.instance:getLuaObjectAt(10, 20, 0)
        if plant then
            if self.character:getPlayerNum() == plant.owner then
                SFarmingSystem.instance:gainXp(self.character, plant)
            end
            if harvests ~= false then plant.hasVegetable = false; plant.health = 0 end
        end
        return true
    end
    return action
end

local function harvest(character, fields, harvests)
    awards = {}
    local plant = fields == false and nil or plantAt(fields)
    if fields == false then plants["10,20,0"] = nil end
    local action = harvestAction(character, harvests)
    check(FarmWork.shareHarvestXp(character, action) == true, "harvest wrapper installs")
    check(action:complete() == true, "stock complete result is returned")
    return awards, plant
end

local given = harvest(companion, { owner = 0 })
check(#given == 1 and given[1].player == companion and given[1].health == 80 and given[1].badCare == false,
    "a companion harvesting the player's crop earns vanilla XP once, from the crop before harvest")
given = harvest(companion, { owner = 3 })
check(#given == 1 and given[1].player == companion,
    "a crop a companion sowed keeps vanilla's single award")
given = harvest(player, { owner = 0 })
check(#given == 1 and given[1].player == player, "the player's own crop keeps vanilla's single award")
given = harvest(companion, { owner = 0, badCare = true, health = 40 })
check(#given == 1 and given[1].badCare == true and given[1].health == 40,
    "neglect lowers the shared award exactly as vanilla's formula does")
given = harvest(companion, { owner = nil })
check(#given == 0, "a crop nobody in this game planted gives no XP, as in vanilla")
given = harvest(companion, { owner = 0 }, false)
check(#given == 0, "a harvest that did not happen gives no XP")
given = harvest(companion, { owner = 0, hasVegetable = false })
check(#given == 0, "a crop with nothing to harvest gives no XP")
given = harvest(companion, false)
check(#given == 0, "a missing plant gives no XP")

-- Stock ISSeedActionNew:complete: seeds a plowed plot and records the sower.
local function sowAction(character)
    local action = { character = character, plant = { x = 10, y = 20, z = 0 } }
    function action:complete()
        local plant = SFarmingSystem.instance:getLuaObjectAt(10, 20, 0)
        if plant and plant.state == "plow" then
            plant.state = "seeded"
            plant.owner = self.character:getPlayerNum()
        end
        return true
    end
    return action
end
local plot = plantAt({ state = "plow", hasVegetable = false })
local sow = sowAction(companion)
check(FarmWork.recordCampSowing(companion, sow) == true and sow:complete() == true
        and plot.owner == 0 and plot.saves == 1,
    "a crop a companion sows is recorded and saved as the player's")
awards = {}
local playerHarvest = harvestAction(player)
plot.hasVegetable = true
playerHarvest:complete()
check(#awards == 1 and awards[1].player == player,
    "the player then earns vanilla's own XP for harvesting it")
local occupied = plantAt({ state = "seeded", owner = 0 })
sow = sowAction(companion)
FarmWork.recordCampSowing(companion, sow)
sow:complete()
check(occupied.owner == 0 and occupied.saves == 0, "a plot the stock action did not sow is left alone")
local own = plantAt({ state = "plow" })
sow = sowAction(player)
FarmWork.recordCampSowing(player, sow)
sow:complete()
check(own.owner == 0 and own.saves == 0, "the player's own sowing needs no change")
check(FarmWork.shareHarvestXp(companion, {}) == false and FarmWork.recordCampSowing(companion, {}) == false,
    "an action without complete() is not wrapped")

SFarmingSystem, getSpecificPlayer = previousSystem, previousPlayer
SC_TEST_REPORT = "FARM_XP_SHARING_PASS checks=" .. checks
print(SC_TEST_REPORT)
