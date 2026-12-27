-- SPDX-License-Identifier: MIT
-- Minimal native boundaries for the stock Kahlua author-kit scenarios.
local SC = LivingFellows
local World = {}
SC_ADDON_KIT_WORLD_TOOLS = World

function World.open()
    local restore, records, nextId = {}, {}, 0
    local world = { hour = 80, tile = { x = 100, y = 100, z = 0 }, spoken = {} }
    local tile, utility = world.tile, SC.GameplayUtil
    local room = { getName = function() return tile.room end }
    function tile:getRoom() return self.room and room or nil end
    function tile:getX() return self.x end
    function tile:getY() return self.y end
    function tile:getZ() return self.z end

    function world.replace(owner, name, value)
        restore[#restore + 1] = { owner, name, owner[name] }
        owner[name] = value
    end

    function world.item(kind, tag)
        nextId = nextId + 1
        local value = { __class = "InventoryItem", kind = kind, nativeId = nextId, data = {} }
        function value:getID() return self.nativeId end
        function value:getActualWeight() return 1 end
        function value:getFullType() return self.kind end
        function value:getCondition() return 8 end
        function value:getContainer() return self.container end
        function value:getWorldItem() return nil end
        function value:getModData() return self.data end
        if tag then
            function value:getTags()
                return { iterator = function()
                    local pending = true
                    return {
                        hasNext = function() return pending end,
                        next = function() pending = false return tag end,
                    }
                end }
            end
        end
        return value
    end

    function world.container()
        local value = { items = {} }
        function value:getItems() return self.items end
        function value:getCapacityWeight() return #self.items end
        function value:getEffectiveCapacity() return 100 end
        function value:hasRoomFor() return #self.items < 100 end
        function value:AddItem(item)
            if type(item) == "string" then item = world.item(item) end
            self.items[#self.items + 1] = item
            item.container = self
            return item
        end
        function value:Remove(item)
            for index, candidate in ipairs(self.items) do
                if candidate == item then
                    table.remove(self.items, index)
                    item.container = nil
                    return true
                end
            end
            return false
        end
        -- What an add-on reads to see whether the player carries something.
        function value:getItemCount(kind)
            local total = 0
            for _, item in ipairs(self.items) do if item.kind == kind then total = total + 1 end end
            return total
        end
        value.getItemCountRecurse = value.getItemCount
        function value:containsTypeRecurse(kind) return self:getItemCount(kind) > 0 end
        value.containsType = value.containsTypeRecurse
        return value
    end

    function world.actor(id, recruited, factionId)
        local actor = { __class = "IsoPlayer", id = id, x = tile.x, y = tile.y, z = tile.z,
            square = tile, data = { SC_Id = id }, inventory = world.container() }
        function actor:getX() return self.x end
        function actor:getY() return self.y end
        function actor:getZ() return self.z end
        function actor:getInventory() return self.inventory end
        function actor:getModData() return self.data end
        function actor:getCurrentSquare() return self.square end
        function actor:isDead() return false end
        local levels = {}
        function actor:getPerkLevel(perk) return levels[perk] or 0 end
        function actor:setPerkLevelDebug(perk, level) levels[perk] = level end
        function actor:getXp() return { setXPToLevel = function() end, getXP = function() return 0 end } end
        local record = { id = id, actor = actor, recruited = recruited == true, factionId = factionId }
        records[id] = record
        return record
    end

    world.player = world.actor("kit-player", false).actor
    world.player.x = tile.x + 1
    local originalById, originalIdOf, originalActive = SC.Registry.byId, SC.Registry.idOf, SC.Registry.isActive
    world.replace(SC.Registry, "byId", function(id) return records[id] or originalById(id) end)
    world.replace(SC.Registry, "idOf", function(actor)
        if type(actor) == "table" and records[actor.id] and records[actor.id].actor == actor then return actor.id end
        return originalIdOf(actor)
    end)
    world.replace(SC.Registry, "isActive", function(actor, id)
        if records[id] then return records[id].actor == actor end
        return originalActive(actor, id)
    end)
    world.replace(utility, "gridSquare", function() return tile end)
    world.replace(utility, "isClearActorSpawnSquare", function(square) return square == tile end)
    world.replace(utility, "canSee", function() return not world.hidden end)
    world.replace(utility, "say", function(actor, line)
        world.spoken[#world.spoken + 1] = { actor = actor, line = line }
        return true
    end)
    world.replace(_G, "getSpecificPlayer", function(index)
        if index == 0 then return world.player end
        if index == 1 then return world.slot end
    end)
    world.replace(_G, "getGameTime", function()
        local function hourOfDay() return world.hour % 24 end
        return { getWorldAgeHours = function() return world.hour end,
            getHour = hourOfDay, getTimeOfDay = hourOfDay }
    end)
    world.replace(_G, "InventoryItemFactory", { CreateItem = world.item })

    function world.close()
        for index = #restore, 1, -1 do
            local patch = restore[index]
            patch[1][patch[2]] = patch[3]
        end
    end

    return world
end
