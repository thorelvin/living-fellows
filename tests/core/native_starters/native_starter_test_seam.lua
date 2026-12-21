-- SPDX-License-Identifier: MIT
-- Keep policy doubles and real starter traces usable as the native bodies
-- move. The tests address a method by its existing starter name.
local owners = {
    startExpeditionFuel = "ExpeditionFuel",
    startVehicleRefuel = "VehicleRefuel",
    startGeneratorService = "GeneratorServices",
    startGeneratorRefuel = "GeneratorRefuel",
    startTireInflation = "VehicleUpkeep",
    startVehicleAreaApproach = "VehicleUpkeep",
    startVehicleWash = "VehicleUpkeep",
    startVehicleWashFill = "VehicleUpkeep",
    startFarmFluidDeposit = "FarmStorage",
    startMedicKitTransfer = "MedicKit",
    startFarmManure = "ManureWork",
    startTrapping = "TrapperWork",
    startForaging = "Forage",
    startAnimal = "AnimalWork",
    startFarm = "FarmWork",
    startCleaningFluidTransfer = "CleaningSupplies",
    startCleanBlood = "CleaningSupplies",
    startTrapCraft = "TrapCraftWork",
    startCampCraft = "TrapCraftWork",
    startRecipeReading = "TrapCraftWork",
    startLogStack = "LogYard",
    startLogUnstack = "LogYard",
}
local pending = {}

local function owner(starter)
    assert(type(starter) == "string" and starter:match("^start[A-Z]%w*$"), "expected a native starter")
    return LivingFellows and LivingFellows[owners[starter] or "NativeActions"]
end

local function set(_, starter, replacement)
    assert(replacement == nil or type(replacement) == "function", "expected a starter function")
    local actions = owner(starter)
    if actions then
        actions[starter] = replacement
    elseif owners[starter] then
        pending[starter] = replacement or false
    elseif replacement then
        local sc = assert(LivingFellows, "fixture namespace must exist before replacing native actions")
        sc.NativeActions = { [starter] = replacement }
    end
end

local function replace(actions)
    local sc = assert(LivingFellows, "fixture namespace must exist before replacing native actions")
    sc.NativeActions = actions
    for starter in pairs(owners) do
        if actions and actions[starter] then
            set(nil, starter, actions[starter])
            actions[starter] = nil
        end
    end
    return actions
end

local function apply(ownerName)
    local actions = assert(LivingFellows[ownerName], "fixture owner did not load: " .. ownerName)
    for starter, replacement in pairs(pending) do
        if owners[starter] == ownerName then
            actions[starter] = replacement or nil
            pending[starter] = nil
        end
    end
end

SC_TEST_NATIVE_STARTERS = setmetatable({ replace = replace, apply = apply }, {
    __index = function(_, starter)
        local actions = owner(starter)
        return actions and actions[starter]
    end,
    __newindex = set,
})
