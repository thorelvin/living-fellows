-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local U = SC.GameplayUtil

local function removeExact(items, target)
    for index, item in ipairs(items) do
        if item == target then
            table.remove(items, index)
            return
        end
    end
end

local function inventory(items)
    return {
        items = items or {},
        getItems = function(self) return self.items end,
        Remove = function(self, item) removeExact(self.items, item) end,
        AddItem = function(self, item)
            self.items[#self.items + 1] = item
            return item
        end,
    }
end

local function squareWithFloor()
    return {
        worldItems = {},
        getWorldObjects = function(self) return self.worldItems end,
        removeWorldObject = function(self, worldItem)
            removeExact(self.worldItems, worldItem)
        end,
        AddWorldInventoryItem = function(self, item)
            local worldItem = {
                item = item,
                square = self,
                getItem = function(object) return object.item end,
                getSquare = function(object) return object.square end,
                setSquare = function(object, square) object.square = square end,
            }
            self.worldItems[#self.worldItems + 1] = worldItem
            item.worldItem = worldItem
            return item
        end,
    }
end

local function itemWithWorldLink()
    return {
        getWorldItem = function(self) return self.worldItem end,
        setWorldItem = function(self, worldItem) self.worldItem = worldItem end,
    }
end

do
    local cargo, floor = itemWithWorldLink(), squareWithFloor()
    local bag = inventory({ cargo })
    cargo.getWorldItem = function() return nil end
    local dropped, wrapper = U.dropItem(bag, floor, cargo, 0.5, 0.5, 0, true)
    assert(dropped and wrapper == floor.worldItems[1] and wrapper:getItem() == cargo
        and #floor.worldItems == 1 and #bag.items == 0,
        "a missing wrapper link after placement must not put a second copy back in the bag")
    local refused = itemWithWorldLink()
    bag = inventory({ refused })
    floor.AddWorldInventoryItem = function() return nil end
    assert(not U.dropItem(bag, floor, refused, 0.5, 0.5, 0, true)
        and #bag.items == 1 and bag.items[1] == refused and #floor.worldItems == 1,
        "verified absence after a refused drop restores the original item")
    local unreadable = itemWithWorldLink()
    bag = inventory({ unreadable })
    bag.Remove = function(self)
        self.getItems = function() return nil end
    end
    floor = squareWithFloor()
    assert(not U.dropItem(bag, floor, unreadable, 0.5, 0.5, 0, true)
        and bag.items[1] == unreadable and #floor.worldItems == 0,
        "an unreadable pack cannot authorize a floor transfer")
end

do
    local outgoing, incoming, grounded = {}, {}, itemWithWorldLink()
    local supplies = inventory({ outgoing })
    local held = inventory({ incoming })
    local free = inventory({ grounded })
    local floor = squareWithFloor()
    local dropped, worldItem = U.dropItem(free, floor, grounded)
    assert(dropped and worldItem == grounded.worldItem, "ordinary floor drop succeeds before handover")

    local root = inventory()
    local actor = { getInventory = function() return root end }
    held.getContainingItem = function()
        return { getContainer = function() return root end }
    end
    local previousExpedition = SC.Expedition
    local active = { homeRelease = { actors = { actor } } }
    SC.Expedition = { current = function() return active end }

    local ok, reason = U.transferItemVerified(supplies, held, outgoing)
    assert(not ok and reason == "home_finish_busy",
        "registered HomeTrip guard blocks transfer into a held backpack")
    ok, reason = U.transferItemVerified(held, supplies, incoming)
    assert(not ok and reason == "home_finish_busy",
        "registered HomeTrip guard blocks transfer out of a held backpack")
    ok, reason = U.dropItem(held, floor, incoming)
    assert(not ok and reason == "home_finish_busy",
        "registered HomeTrip guard blocks floor drop from a held backpack")
    ok, reason = U.takeWorldItemVerified(worldItem, held, grounded)
    assert(not ok and reason == "home_finish_busy",
        "registered HomeTrip guard blocks floor pickup into a held backpack")
    assert(#supplies.items == 1 and supplies.items[1] == outgoing
        and #held.items == 1 and held.items[1] == incoming
        and #floor.worldItems == 1 and floor.worldItems[1] == worldItem
        and grounded.worldItem == worldItem, "handover rejections preserve each exact owner")

    local unrelated = {}
    U.addItem(free, unrelated)
    assert(U.transferItemVerified(free, supplies, unrelated),
        "handover does not block unrelated inventories")

    active.homeRelease = nil
    assert(U.transferItemVerified(supplies, held, outgoing),
        "ordinary transfer resumes when HomeTrip releases the inventory")
    assert(U.takeWorldItemVerified(worldItem, held, grounded),
        "ordinary floor pickup resumes when HomeTrip releases the inventory")
    assert(U.inventoryContains(held, outgoing) and U.inventoryContains(held, incoming)
        and U.inventoryContains(held, grounded) and grounded.worldItem == nil
        and #floor.worldItems == 0, "successful transfers preserve each exact item")
    SC.Expedition = previousExpedition
end

do
    local item = {}
    local revision = SC.BaseLife.workConsistencyRevision()
    assert(U.itemStableId(item, false) == nil and SC.BaseLife.workConsistencyRevision() == revision,
        "reading a missing stable identity does not change work ownership")

    local rejected = setmetatable({}, { __newindex = function() end })
    local unwritable = { getModData = function() return rejected end }
    assert(U.itemStableId(unwritable, true) == nil and SC.BaseLife.workConsistencyRevision() == revision,
        "failed stable identity readback does not change work ownership")

    local id = U.itemStableId(item, true)
    assert(type(id) == "string" and U.itemStableId(item, false) == id
        and SC.BaseLife.workConsistencyRevision() == revision + 1,
        "verified stable identity creation advances the BaseLife work revision once")
    assert(U.itemStableId(item, true) == id and SC.BaseLife.workConsistencyRevision() == revision + 1,
        "reusing a stable identity does not change work ownership")
end

do
    local container = inventory()
    local calls, received = {}, {}
    local base, encounter = SC.BaseLife.noteStockContainerChanged, SC.Encounter.noteScavengeContainerChanged
    local medical, index = SC.Medical.noteInventoryChanged, SC.InventoryIndex.touchContainer
    local function record(name, value)
        calls[#calls + 1] = name
        received[#received + 1] = value
    end
    SC.BaseLife.noteStockContainerChanged = function(value) record("base", value) end
    SC.Encounter.noteScavengeContainerChanged = function(value)
        record("encounter", value)
        error("scavenge invalidation failed")
    end
    SC.Medical.noteInventoryChanged = function(value) record("medical", value) end
    SC.InventoryIndex.touchContainer = function(value)
        record("index", value)
        return "index receipt"
    end

    local result = U.touchInventoryIndex(container)
    SC.BaseLife.noteStockContainerChanged, SC.Encounter.noteScavengeContainerChanged = base, encounter
    SC.Medical.noteInventoryChanged, SC.InventoryIndex.touchContainer = medical, index
    assert(table.concat(calls, ",") == "base,encounter,medical,index",
        "registered container observers keep their order and isolate an exception")
    assert(#received == 4, "each observer receives the changed container")
    for _, value in ipairs(received) do
        assert(value == container, "container observers receive the exact container")
    end
    assert(result == "index receipt", "container touch still returns the inventory index result")
end

do
    local actor = {
        isAsleep = function(self) return self.nativeAsleep end,
        isOnBed = function(self) return self.onBed end,
        getVariableString = function(self, name)
            assert(name == "OnBedAnim", "read the native bed animation state")
            return self.bedAnimation
        end,
    }
    local state, calls = {}, 0
    local peek = SC.Downtime.peek
    SC.Downtime.peek = function(value)
        assert(value == actor, "Downtime probe receives the exact actor")
        calls = calls + 1
        return state
    end

    actor.nativeAsleep = true
    assert(U.isSleeping(actor) and calls == 0, "native asleep flag short-circuits Downtime")
    actor.nativeAsleep = false
    actor.onBed, actor.bedAnimation = true, "Asleep"
    assert(U.isSleeping(actor) and calls == 0, "native sleeping bed animation short-circuits Downtime")

    actor.bedAnimation = "Reading"
    state.active = { kind = "read", sleepStarted = true }
    assert(not U.isSleeping(actor) and calls == 1, "reading on a bed is awake")
    state.active = { kind = "rest_bed", sleepStarted = false }
    assert(not U.isSleeping(actor) and calls == 2, "preparing to rest is awake")
    state.active.sleepStarted = true
    assert(U.isSleeping(actor) and calls == 3, "registered Downtime fallback recognizes started bed rest")
    SC.Downtime.peek = peek
end

-- A cramped garage. The room corner itself reads free, but a follower
-- squeezing in past the shelving cannot make either diagonal step back.
do
    local grid, topology = U.gridSquare, SC.Topology
    local function tile(x, y)
        return { x = x, y = y, objects = {},
            getRoom = function() return "garage" end,
            getObjects = function(self) return self.objects end,
            isBlockedTo = function(_, other) return other.edge ~= nil end,
            isSolid = function(self) return self.solid == true end,
            HasStairs = function(self) return self.stairs == true end,
        }
    end
    local corner, east, south = tile(0, 0), tile(1, 0), tile(0, 1)
    local west, north = tile(-1, 0), tile(0, -1)
    local furniture = { getContainer = function() return {} end }
    east.objects[1], south.objects[1] = furniture, furniture
    west.edge, north.edge = "blocked", "blocked"
    local reads = 0
    U.gridSquare = function(x, y, z)
        reads = reads + 1
        assert(z == 0 and math.abs(x) + math.abs(y) == 1, "only immediate cardinal sides")
        if x == 1 then return east end
        if x == -1 then return west end
        if y == 1 then return south end
        return north
    end
    SC.Topology = {
        barrierBetween = function(_, other) return nil, other.edge end,
        squareHasStairs = function(square) return square.stairs end,
    }
    assert(U.isSquareFree(corner) and U.isSquareFree(south) and U.isSquareFree(east),
        "the ordinary free-square test cannot see partial furniture")
    assert(U.isBoxedInByFurniture(corner) and reads == 4, "garage corner has no cardinal exit")
    for _, kind in ipairs({ "door", "window", "fence", "invalid" }) do
        west.edge = kind
        assert(not U.isBoxedInByFurniture(corner), "keep ordinary traversal for " .. kind)
    end
    west.edge = "blocked"
    east.objects[1], reads = nil, 0
    assert(not U.isBoxedInByFurniture(corner) and reads == 1, "one open side is enough after moving the box")
    east.solid = true
    assert(U.isBoxedInByFurniture(corner), "solid tile also closes an exit")
    south.objects[1], south.solid = nil, true
    assert(not U.isBoxedInByFurniture(corner), "a non-furniture enclosure uses normal routing")
    south.objects[1], south.solid = furniture, false
    corner.stairs = true
    assert(not U.isBoxedInByFurniture(corner), "a stair is a possible exit")
    corner.stairs, south.stairs = false, true
    assert(not U.isBoxedInByFurniture(corner), "adjacent stairs keep ordinary traversal")
    south.stairs, north = false, nil
    assert(not U.isBoxedInByFurniture(corner), "an unloaded neighbor cannot prove enclosure")
    U.gridSquare, SC.Topology = grid, topology
end

print("SC_TEST_REPORT gameplay-hooks passed")
