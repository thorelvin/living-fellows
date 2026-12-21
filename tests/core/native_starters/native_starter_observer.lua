-- SPDX-License-Identifier: MIT
-- K0 test-only observations for existing action fixtures. No production
-- callbacks are replaced: wrappers delegate to the exact function they observe.
local SC = LivingFellows
local selection = assert(SC_TEST_K0_CASE)
local calls, active = {}, nil
local slots = setmetatable({}, { __mode = "k" })
local actionRows = setmetatable({}, { __mode = "k" })
local actorRows = setmetatable({}, { __mode = "k" })

local function result(...)
    return { n = select("#", ...), ... }
end

local function inRow(row, operation, ...)
    local previous = active
    active = row
    local outcome = result(pcall(operation, ...))
    active = previous
    if not outcome[1] then error(outcome[2], 0) end
    return unpack(outcome, 2, outcome.n)
end

local function atom(row, value)
    local kind = type(value)
    if kind == "table" or kind == "userdata" then
        local found = row.objects[value]
        if not found then
            row.nextObject = row.nextObject + 1
            found = "@" .. row.nextObject
            row.objects[value] = found
        end
        return found
    end
    if kind == "function" then return "<function>" end
    return tostring(value):gsub("[\r\n\t]", " "):gsub("table: 0x[%da-fA-F]+", "table")
end

local function note(label, ...)
    if not active then return end
    local fields = { label }
    for index = 1, select("#", ...) do
        fields[#fields + 1] = atom(active, (select(index, ...)))
    end
    active.events[#active.events + 1] = table.concat(fields, " ")
end

local function wrap(object, key, callback, phase)
    if type(object) ~= "table" or type(object[key]) ~= "function" then return end
    local fields = slots[object]
    if not fields then fields = {} slots[object] = fields end
    local slot = phase or key
    if fields[slot] == object[key] then return end
    local original = object[key]
    local wrapped = function(...) return callback(original, ...) end
    fields[slot] = wrapped
    object[key] = wrapped
end

local function methods(object, prefix, names)
    for _, name in ipairs(names) do
        wrap(object, name, function(original, self, ...)
            note(prefix .. name, self, ...)
            return original(self, ...)
        end)
    end
end

local function inventory(object)
    methods(object, "container.", { "Remove", "AddItem", "addItem", "setDirty" })
end

local function watchObject(object)
    if type(object) ~= "table" then return end
    wrap(object, "getContainer", function(original, self, ...)
        local output = result(original(self, ...))
        if active then inventory(output[1]) end
        return unpack(output, 1, output.n)
    end)
    wrap(object, "getFluidContainer", function(original, self, ...)
        local output = result(original(self, ...))
        if active then
            methods(output[1], "fluid.", { "adjustAmount", "addFluid", "removeFluid", "transferFrom" })
        end
        return unpack(output, 1, output.n)
    end)
    methods(object, "object.", {
        "setActivated", "setConnected", "setFuel", "setCondition", "setBloodIntensity",
        "setContainerContentAmount", "transmitPartModData", "setJobDelta", "setUsedDelta",
        "setStitched", "setBandaged", "setAlcoholLevel", "setHaveGlass", "setHaveBullet",
        "syncItemFields", "Use", "UseAndSync",
    })
end

local function watchActor(actor)
    if type(actor) ~= "table" then return end
    wrap(actor, "getInventory", function(original, self, ...)
        local output = result(original(self, ...))
        if active then inventory(output[1]) end
        return unpack(output, 1, output.n)
    end)
    methods(actor, "actor.", {
        "setPrimaryHandItem", "setSecondaryHandItem", "faceLocation", "faceThisObject",
        "setMoving", "setIsAiming", "reportEvent", "playSound", "stopOrTriggerSound",
        "setWornItem", "removeWornItem", "setHutch", "clearVariable", "setVariable",
    })
end

local function actionName(action)
    return type(action) == "table" and (action.Type or action.actionName or action.kind) or nil
end

local function watchAction(action, row)
    if type(action) ~= "table" then return end
    actionRows[action] = row
    for _, name in ipairs({
        "isValid", "waitToStart", "start", "update", "complete", "perform", "stop", "forceStop",
        "setActionAnim", "setAnimVariable", "setOverrideHandModels", "animEvent", "transferFluid",
        "milk", "transferItem", "performRecipe", "begin", "stopSound",
    }) do
        wrap(action, name, function(original, self, ...)
            local owned = actionRows[self]
            if not owned then return original(self, ...) end
            return inRow(owned, function(...)
                note("action." .. name, actionName(self) or "timed", ...)
                return original(self, ...)
            end, ...)
        end, "queued:" .. name)
    end
    for _, key in ipairs({ "item", "tool", "vehicle", "part", "pump", "generator", "fluid", "trap", "object" }) do
        watchObject(action[key])
    end
end

local function watchQueue()
    local queue = ISTimedActionQueue
    wrap(queue, "getTimedActionQueue", function(original, actor, ...)
        note("queue.lookup", actor)
        return original(actor, ...)
    end)
    for _, key in ipairs({ "add", "addAfter", "removeFromQueue" }) do
        wrap(queue, key, function(original, action, ...)
            local row = active or actionRows[action]
            if row then
                note("queue." .. key, actionName(action) or "timed")
                if key == "add" then row.queued = true end
                watchAction(action, row)
            end
            return original(action, ...)
        end)
    end
end

local constructorSets = {
    startClothing = { "ISWearClothing", "ISUnequipAction", "ISBaseTimedAction" },
    startTrapping = { "ISBuildAction", "ISAddBaitAction", "ISCheckTrapAction", "ISKillAnimalInInventory",
        "ISDropAnimalCorpseAndThen", "ISButcherAnimal" },
    startForaging = { "ISBaseTimedAction" },
    startExpeditionFuel = { "ISTakeFuel", "ISRefuelFromGasPump", "ISAddGasolineToVehicle", "ISAddFuel",
        "ISActivateGenerator", "ISPlugGenerator", "ISFluidContainer", "ISFluidTransferAction" },
    startVehicleRefuel = { "ISAddGasolineToVehicle" },
    startGeneratorService = { "ISActivateGenerator", "ISPlugGenerator", "ISFixGenerator" },
    startGeneratorRefuel = { "ISAddFuel" },
    startVehicleAreaApproach = { "ISPathFindAction" },
    startAnimal = { "ISFluidContainer", "ISFluidTransferAction", "ISInventoryTransferAction", "ISMilkAnimal",
        "ISShearAnimal", "ISPetAnimal", "ISHutchGrabEgg", "ISToggleHutchDoor", "ISToggleHutchEggHatchDoor",
        "ISHutchCleanFloor", "ISHutchCleanNest" },
    startCleaningFluidTransfer = { "ISTakeWaterAction", "ISFluidContainer", "ISFluidTransferAction" },
    startOwnedFirstAid = { "ISStitch", "ISDisinfect", "ISRemoveBullet", "ISRemoveGlass",
        "ISCleanBurn", "ISPlantainCataplasm", "ISComfreyCataplasm", "ISGarlicCataplasm" },
}

local function watchHandcraft(name, output)
    if not selection.observeHandcraft then return end
    if name == "HandcraftLogic" then
        methods(output, "craft.", {
            "setContainers", "setRecipe", "setTargetVariableInputRatio", "setManualSelectInputs",
            "clearManualInputs", "setManualInputsFor", "canPerformCurrentRecipe",
            "performCurrentRecipe", "getCreatedOutputItems",
        })
        wrap(output, "getRecipeData", function(original, ...)
            local data = result(original(...))
            methods(data[1], "craft.data.", { "luaCallOnCreate", "processDestroyAndUsedItems", "getAllConsumedItems" })
            return unpack(data, 1, data.n)
        end)
    elseif name == "ItemContainer" then
        wrap(output, "getItems", function(original, ...)
            local list = result(original(...))
            methods(list[1], "native.floor.", { "add", "remove" })
            return unpack(list, 1, list.n)
        end)
    end
end

local function watchConstructors(starter)
    local constructors = selection.constructors and selection.constructors[starter] or constructorSets[starter] or {}
    for _, name in ipairs(constructors) do
        local class = _G[name]
        for _, key in ipairs({ "new", "pathToVehicleArea" }) do
            wrap(class, key, function(original, delegate, ...)
                if selection.observeHandcraft and (name == "HandcraftLogic" or name == "ItemContainer") then
                    note("native." .. name .. "." .. key, delegate, ...)
                else
                    note("native." .. name .. "." .. key, ...)
                end
                local output = result(original(delegate, ...))
                if active then
                    watchObject(output[1])
                    watchHandcraft(name, output[1])
                    methods(output[1], "native.callback.", {
                        "isValid", "start", "update", "complete", "perform", "performRecipe",
                        "transferFluid", "milk",
                    })
                end
                return unpack(output, 1, output.n)
            end)
        end
    end
end

local function watchReceipts(value)
    if not selection.observeReceipts then return end
    for _, key in ipairs({
        "valid", "validate", "commit", "observe", "onAttempt", "onResult", "publish",
        "milkGuard", "milkCommit", "beforeCommit", "performEffect",
    }) do
        wrap(value, key, function(original, ...)
            note("intent." .. key, ...)
            return original(...)
        end)
    end
end

local function prepare(starter, actor, ...)
    watchQueue()
    watchConstructors(starter)
    watchActor(actor)
    for index = 1, select("#", ...) do
        local value = select(index, ...)
        watchObject(value)
        watchReceipts(value)
        if type(value) == "table" then
            for _, key in ipairs({ "item", "tool", "vehicle", "part", "pump", "generator", "bucket", "object", "trap" }) do
                watchObject(value[key])
            end
        end
    end
end

local function newRow(starter)
    return { starter = starter, events = {}, objects = {}, nextObject = 0 }
end

local function rowFor(starter)
    if active and active.starter == starter and not active.invoked then return active end
    return newRow(starter)
end

for _, name in ipairs(selection.starters) do
    local native = assert(SC_TEST_NATIVE_STARTERS[name], "no real starter " .. name)
    SC_TEST_NATIVE_STARTERS[name] = function(actor, ...)
        local row = rowFor(name)
        row.invoked = true
        calls[#calls + 1] = row
        return inRow(row, function(...)
            prepare(name, actor, ...)
            note("starter.enter", actor, ...)
            local outcome = result(native(actor, ...))
            if name == "startOwnedFirstAid" and type(outcome[3]) == "table" then
                watchAction(outcome[3], row)
            end
            if row.queued then actorRows[actor] = row end
            note("starter.return", outcome[1], outcome[2])
            return unpack(outcome, 1, outcome.n)
        end, ...)
    end
end

-- Clinical stock construction is owned by the procedure adapter. Keep
-- the row pending until that adapter reaches the actual LF starter.
if SC.NativeProcedures and type(SC.NativeProcedures.start) == "function" then
    for _, starter in ipairs(selection.starters) do
        if starter == "startOwnedFirstAid" then
            local original = SC.NativeProcedures.start
            SC.NativeProcedures.start = function(actor, ...)
                local row = newRow(starter)
                return inRow(row, function(...)
                    prepare(starter, actor, ...)
                    note("clinical.adapter", actor, ...)
                    return original(actor, ...)
                end, ...)
            end
        end
    end
end

local followups = {
    finishWork = true, cancelWork = true,
    commitClothingVisual = { startClothing = true }, clearVisual = { startClothing = true },
    firstAidStatus = { startOwnedFirstAid = true }, cancelFirstAid = { startOwnedFirstAid = true },
}
for method, starters in pairs(selection.followups or {}) do
    followups[method] = {}
    for _, starter in ipairs(starters) do followups[method][starter] = true end
end
for method, eligible in pairs(followups) do
    wrap(SC_TEST_NATIVE_STARTERS, method, function(original, actor, ...)
        local row = actorRows[actor]
        if not row or (eligible ~= true and eligible[row.starter] ~= true) then return original(actor, ...) end
        return inRow(row, function(...)
            watchQueue()
            watchConstructors(row.starter)
            note("owner." .. method, ...)
            local output = result(original(actor, ...))
            note("owner.return", output[1], output[2])
            if output[1] == true and (method == "finishWork" or method == "cancelWork" or method == "clearVisual") then
                actorRows[actor] = nil
            end
            return unpack(output, 1, output.n)
        end, ...)
    end)
end

SC_TEST_K0_TRACE = function()
    local counts, verified, rows = {}, {}, { "starter\tinvocation\tordered_calls" }
    for _, row in ipairs(calls) do
        counts[row.starter] = (counts[row.starter] or 0) + 1
        if row.queued then verified[row.starter] = true end
        rows[#rows + 1] = table.concat({
            row.starter, counts[row.starter], table.concat(row.events, " > "),
        }, "\t")
    end
    for _, name in ipairs(selection.starters) do
        assert(verified[name], "fixture never queued the real " .. name)
    end
    return table.concat(rows, "\n"), #rows - 1
end
