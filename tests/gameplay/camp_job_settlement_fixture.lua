-- SPDX-License-Identifier: MIT
-- Only the engine boundary is faked. Job owners, claims and save restoration
-- are the same modules that run in the game.
local F = { cases = {} }
CampJobSettlement = F
SC_TEST_LOCAL_CAPTURES = {
    ["SCBaseLife.lua"] = "jobScore",
    ["SCPreserve.lua"] = "tag",
    ["SCChefWork.lua"] = "recordSupply",
    ["SCFloorSort.lua"] = "eligible mark",
    ["SCVehicleUnload.lua"] = "acceptsCargo mark",
}

local panel = {}
function panel:derive(name) return setmetatable({ Type = name }, { __index = self }) end
ISPanel, ISScrollingListBox = panel, panel:derive("ISScrollingListBox")
UIFont = UIFont or { Small = 1 }
Keyboard = Keyboard or {}
function getText(key) return key end

function F.case(kind, name, options, setup)
    F.cases[#F.cases + 1] = { kind = kind, name = name, options = options, setup = setup }
end

local function keys(values)
    local result = {}
    for key in pairs(values) do result[#result + 1] = key end
    table.sort(result)
    return result
end
F.keys = keys

local function containerAt(kind, parent)
    local box = { items = {}, kind = kind, parent = parent }
    function box:getType() return self.kind end
    function box:getParent() return self.parent end
    function box:getSourceGrid() return self.parent:getSquare() end
    function box:getItems() return self.items end
    function box:getCapacity() return 50 end
    function box:getCapacityWeight() return #self.items end
    function box:getContentsWeight() return #self.items end
    function box:getEffectiveCapacity() return 50 end
    function box:hasRoomFor() return true end
    function box:isPowered() return true end
    function box:isExplored() return true end
    function box:AddItem(item)
        if item.container == self then return item end
        if item.container then item.container:Remove(item) end
        self.items[#self.items + 1] = item
        item.container = self
        return item
    end
    function box:Remove(item)
        for index, value in ipairs(self.items) do
            if value == item then
                table.remove(self.items, index)
                item.container = nil
                return
            end
        end
    end
    function box:contains(item)
        for _, value in ipairs(self.items) do if value == item then return true end end
        return false
    end
    function box:getItemWithID(id)
        for _, item in ipairs(self.items) do if item:getID() == id then return item end end
    end
    return box
end

local function worldSquare(x, y, z)
    local square = { x = x, y = y, z = z, objects = {}, ground = {} }
    function square:getX() return self.x end
    function square:getY() return self.y end
    function square:getZ() return self.z end
    function square:getObjects() return self.objects end
    function square:getWorldObjects() return self.ground end
    function square:getSpecialObjects() return self.objects end
    function square:isFree() return true end
    function square:isOutside() return false end
    function square:haveElectricity() return true end
    function square:isSomethingTo() return false end
    function square:isBlockedTo() return false end
    function square:AddWorldInventoryItem(item)
        if item.container then item.container:Remove(item) end
        local world = { item = item, square = self }
        function world:getItem() return self.item end
        function world:getSquare() return self.square end
        function world:removeFromWorld()
            for index, object in ipairs(self.square.ground) do
                if object == self then table.remove(self.square.ground, index) break end
            end
            self.item.world = nil
        end
        world.removeFromSquare = world.removeFromWorld
        self.ground[#self.ground + 1] = world
        item.world = world
        return world
    end
    return square
end

local function actorAt(id, square)
    local actor = { __class = "IsoPlayer", id = id, square = square, data = { SC_Id = id } }
    actor.inventory = containerAt("inventory", actor)
    function actor:getSquare() return self.square end
    actor.getCurrentSquare = actor.getSquare
    function actor:getX() return self.square.x + 0.5 end
    function actor:getY() return self.square.y + 0.5 end
    function actor:getZ() return self.square.z end
    function actor:getInventory() return self.inventory end
    function actor:getModData() return self.data end
    function actor:isDead() return self.dead == true end
    function actor:getVehicle() return nil end
    function actor:getCharacterActions() return {} end
    function actor:getMaxWeight() return 50 end
    function actor:getMaxWeightBase() return 50 end
    return actor
end

function F.new(case)
    local SC = LivingFellows
    local Life, U = SC.BaseLife, SC.GameplayUtil
    local options = case.options
    local overrides, squares, records, actors, items, watched = {}, {}, {}, {}, {}, {}
    local nextObject, nextItem = 0, 0
    local ctx = {
        SC = SC, life = Life, worker = "worker", successor = "successor",
        actors = actors, items = items, marks = watched,
    }
    function ctx.override(owner, key, replacement)
        overrides[#overrides + 1] = { owner, key, owner[key] }
        owner[key] = replacement
    end
    function ctx.cleanup()
        for index = #overrides, 1, -1 do
            local row = overrides[index]
            row[1][row[2]] = row[3]
        end
    end
    function ctx.square(x, y, z)
        x, y, z = x or 100, y or 100, z or 0
        local key = x .. ":" .. y .. ":" .. z
        if not squares[key] then squares[key] = worldSquare(x, y, z) end
        return squares[key]
    end
    ctx.override(U, "gridSquare", function(x, y, z)
        return squares[x .. ":" .. y .. ":" .. z]
    end)
    ctx.override(_G, "getGameTime", function()
        return { getWorldAgeHours = function() return ctx.hour end, getHour = function() return 12 end }
    end)
    ctx.hour = 24
    SC_TEST_CLOCK = 100000
    ctx.player = actorAt("player", ctx.square())
    ctx.override(_G, "getSpecificPlayer", function() return ctx.player end)
    ctx.override(_G, "getPlayer", function() return ctx.player end)
    ctx.override(SC, "Registry", {
        byId = function(id) return records[id] end,
        idOf = function(actor) return actor and actor.id end,
        idByActor = function(actor) return actor and actor.id end,
        recordFor = function(actor) return actor and records[actor.id] end,
        living = function()
            local result = {}
            for _, id in ipairs(keys(records)) do result[#result + 1] = records[id].actor end
            return result
        end,
    })
    -- The harness loads the full camp snapshot synchronously. The surrounding
    -- world has no queued actors or inventory to hydrate after restore.
    ctx.override(SC, "Persistence", { restoreStatus = function() return true end })
    function ctx.gone(id)
        actors[id].dead = true
        records[id] = nil
        assert(SC.Lifecycle.isGone(id), "test worker still has a live identity")
    end
    function ctx.inventory(id) return assert(actors[id], id):getInventory() end
    Fluid = Fluid or { CowMilk = "CowMilk", SheepMilk = "SheepMilk" }
    function ctx.object(name, kind, square)
        nextObject = nextObject + 1
        square = square or ctx.square(95 + (nextObject - 1) % 12, 95 + math.floor((nextObject - 1) / 12), 0)
        local object = { name = name, square = square, data = {}, index = #square.objects }
        local box = kind and containerAt(kind, object)
        function object:getName() return self.name end
        object.getObjectName = object.getName
        function object:getSquare() return self.square end
        function object:getObjectIndex() return self.index end
        function object:getX() return self.square.x end
        function object:getY() return self.square.y end
        function object:getZ() return self.square.z end
        function object:getModData() return self.data end
        if kind == "barrel" then
            local fluid = { amount = 0 }
            function fluid:getAmount() return self.amount end
            function fluid:getCapacity() return 50 end
            function fluid:isInputLocked() return false end
            function fluid:canAddFluid() return true end
            function object:getFluidContainer() return fluid end
        end
        function object:getContainer() return box end
        function object:getContainerCount() return box and 1 or 0 end
        function object:getContainerByIndex(index) if index == 0 then return box end end
        square.objects[#square.objects + 1] = object
        return object, box
    end
    local storages = {}
    function ctx.storage(category, object)
        if not object and storages[category] then
            local row = storages[category]
            return row, Life.resolveContainer(row)
        end
        object = object or ctx.object("Crate", (category == "milk" or category == "manure") and "barrel" or "crate")
        local accepted, row = Life.registerStorage(object, category)
        assert(accepted, "register " .. category .. ": " .. tostring(row))
        storages[category] = row
        return row, object:getContainer()
    end
    function ctx.zone(kind, square, name)
        square = square or ctx.square()
        local first, last = square, square
        if kind == "parking" then
            first = ctx.square(square.x - 2, square.y - 2, square.z)
            last = ctx.square(square.x + 2, square.y + 3, square.z)
        elseif kind == "log_yard" or kind == "lumber" then
            square.isOutside = function() return true end
        end
        local started, reason = Life.beginZone(kind, first)
        assert(started, reason)
        local finished, zone = Life.finishZone(last, name or kind)
        assert(finished, zone)
        return zone
    end
    function ctx.item(fullType, data, container)
        nextItem = nextItem + 1
        data = data or {}
        data.LF_ItemStableId = data.LF_ItemStableId or "lf-item:settlement-" .. tostring(nextItem)
        local item = { __class = "InventoryItem", fullType = fullType, data = data, nativeId = nextItem + 1000 }
        function item:getID() return self.nativeId end
        function item:getFullType() return self.fullType end
        function item:getType() return self.fullType:match("[^.]+$") end
        function item:getModData() return self.data end
        function item:getContainer() return self.container end
        function item:getWorldItem() return self.world end
        function item:getCondition() return 10 end
        function item:getConditionMax() return 10 end
        function item:getWeight() return 1 end
        item.getActualWeight = item.getWeight
        function item:isBroken() return false end
        function item:isFavorite() return false end
        items[#items + 1] = item
        if container then container:AddItem(item) end
        for _, mark in ipairs(keys(data)) do
            if mark ~= "LF_ItemStableId" then ctx.markHolder(item, mark) end
        end
        return item
    end
    function ctx.markHolder(item, mark, isLive)
        watched[item] = watched[item] or {}
        watched[item][mark] = isLive or function(value)
            local id = type(value) == "table" and (value.jobId or value.id) or value
            return type(id) == "string" and Life.job(id) ~= nil
        end
    end
    local function resident(id, role, duty)
        local actor = actorAt(id, ctx.square())
        actors[id] = actor
        records[id] = { id = id, actor = actor, recruited = true, state = {} }
        assert(Life.restoreResident(id, {
            present = true, value = { baseId = ctx.base.id, role = role, duty = duty },
        }))
    end
    Life.reset()
    local okay, base = Life.create(ctx.square(), "Settlement test camp")
    assert(okay, base)
    ctx.base = base
    local role = options.role or "generalist"
    resident(ctx.worker, role, true)
    resident(ctx.successor, role, not options.soleWorker)
    for _, otherRole in ipairs(keys(Life.ROLES)) do
        if otherRole ~= role then resident(otherRole, otherRole, true) end
    end
    for _, category in ipairs(keys(Life.STORAGE_CATEGORIES)) do ctx.storage(category) end
    return ctx
end
