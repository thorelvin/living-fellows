-- SPDX-License-Identifier: MIT

local SC, f = LivingFellows, LivingFellows.TestFixture
local net = SC.NativeFishingNets
local checks = 0
local function check(ok, why)
    checks = checks + 1
    assert(ok, "native fishing nets " .. checks .. ": " .. why)
end

local current, nowAt, calls, effect, cooldown = nil, 16*3600000, 0, nil, nil
local actor = f.actor("net-native", 4, 4)
local stand, water = actor:getCurrentSquare(), f.cell:getGridSquare(4, 3, 0)
local inventory = actor:getInventory()
local objects, tileData = {}, {}

function water:getObjects() return objects end
function water:getModData() return tileData end
function actor:isLocalPlayer() return false end
function actor:isAsleep() return false end
function getGameTime() return {getCalender=function() return {getTimeInMillis=function() return nowAt end} end} end
SC.Topology.squareIsWater = function(square) return square == water end
local function read(object, method, ...)
    if object and object[method] then return pcall(object[method], object, ...) end
    return false
end
local function item(fullType)
    local object = f.item(fullType, "Item", {})
    function object:getHungChange() return -0.03 end
    function object:setJobDelta(value) self.delta = value end
    inventory:AddItem(object)
    return object
end
local function object()
    return { getName=function() return "FishingNet" end }
end
local function stock(operation, callback)
    return {new=function(_, who, a, b, sprite)
        local action = { character=who, target=a, supply=b, sprite=sprite, hours=b }
        function action:isValid() return true end
        function action:start() self.stockStarted = true end
        function action:stop() self.stockStopped = true; current = nil end
        function action:complete()
            calls = calls + 1
            callback(self)
            return true
        end
        return action
    end}
end
Fishing = { fishNet = { "Base.Mussels", "Base.Crayfish" }, fishNetWithBait = {} }
ISPlaceFishingNetAction = stock("place", function(action)
    assert(action.sprite == "constructedobjects_01_15" and action.supply == water)
    inventory:Remove(action.target)
    objects[1] = object()
    tileData.fishingNetTS = nowAt
end)
ISAddBaitToFishNetAction = stock("bait", function(action)
    inventory:Remove(action.supply)
    tileData.fishingNetBait = 3
end)
ISCheckFishingNetAction = stock("check", function(action)
    check(action.hours == math.floor((nowAt-tileData.fishingNetTS)/3600000), "stock receives real due age")
    if cooldown == "break" then
        objects[1] = nil
        item("Base.BrokenFishingNet")
    else
        if cooldown == "fish" then item("Base.Mussels"); item("Base.Crayfish") end
        if cooldown == "stray" then item("Base.Crayfish"); item("Base.Pencil") end
        tileData.fishingNetTS = nowAt
    end
end)
ISRemoveFishingNetAction = stock("remove", function(action)
    objects[1] = nil
    item("Base.FishingNet")
end)

local api = {}
local token = {}
SC.ActionSupervisor.isCurrent = function(candidate) return candidate == token end
net.configure(api, {
    invoke=read, activity=function() return "none" end, leaveSeating=function() return true end,
    now=function() return nowAt end, tracked=function(_, record) return current == record.timedAction end,
    rootOwns=function(_, exact) return exact:getContainer() == inventory and inventory:contains(exact) end,
    consumed=function(_, exact) return exact:getContainer() == nil and not inventory:contains(exact) end,
    stage=function() return true end, restore=function() return true end,
    enqueue=function(_, action) current = action; action:start(); return true end,
    stopQueue=function(_, action) action:stop() end,
})

local function begin(operation, existing, supply)
    effect = nil
    local ok, why, action = api.startFishingNetAction(actor, {
        operation=operation, object=existing, item=supply, token=token, stand=stand, square=water,
        valid=function() return true end, commit=function(execute) return execute() end,
        settle=function(receipt) effect=receipt; return true end,
    })
    check(ok and action and action.stockStarted, "stock action started: " .. tostring(why))
    return action
end
local function complete(action)
    local before = calls
    check(action:complete(), "stock callback verifies")
    check(action:complete() and calls == before+1, "same stock callback commits exactly once")
    current = nil
    local phase, _, receipt = api.fishingNetActionStatus(actor, action)
    check(phase == "completed" and receipt == effect, "exact stock receipt settled")
    return receipt
end

local exactItem = item("Base.FishingNet")
local place = begin("place", nil, exactItem)
local playerNet = object()
objects[1] = playerNet
check(not place:isValid() and not place:complete() and inventory:contains(exactItem) and calls == 0,
    "player net replacement fails the guarded placement without consuming")
check(api.cancelFishingNetAction(actor, place, "interrupted"), "cancellation releases the exact queue entry")
objects[1] = nil
local placed = complete(begin("place", nil, exactItem)).object
check(placed == net.find(water) and not inventory:contains(exactItem), "stock placed the exact object")

local bait = item("Base.BaitFish")
local baiting = begin("bait", placed, bait)
check(api.cancelFishingNetAction(actor, baiting, "threat"), "cancelled bait can resume")
check(inventory:contains(bait) and net.baitStrength(water) == nil and not baiting:complete(),
    "cancelled native bait does not spend the exact item")
complete(begin("bait", placed, bait))
check(not inventory:contains(bait) and net.baitStrength(water) == 3, "native bait strength verified")

nowAt = nowAt + 9*3600000
local inspecting = begin("check", placed)
tileData.fishingNetTS = tileData.fishingNetTS + 3600000
check(not inspecting:isValid() and not inspecting:complete(), "a player check invalidates stale exact age")
check(api.cancelFishingNetAction(actor, inspecting), "stale check releases")
complete(begin("check", placed))
check(#effect.catches == 0, "empty native catch is successful without an invented item")

nowAt, cooldown = nowAt + 15*3600000, "fish"
local overdue = begin("check", placed)
nowAt = nowAt + 3600000
complete(overdue)
check(effect.hours == 16 and #effect.catches == 2 and effect.object == placed,
    "actual completion age and exact multiple gains survive the adapter")

nowAt, cooldown = nowAt + 9*3600000, "stray"
complete(begin("check", placed))
check(#effect.catches == 1 and effect.catches[1]:getFullType() == "Base.Crayfish",
    "an item that is not a net catch type is never delivered as one")
nowAt, cooldown = nowAt + 16*3600000, "break"
complete(begin("check", placed))
check(effect.broken:getFullType() == "Base.BrokenFishingNet" and net.find(water) == nil,
    "overdue stock break passes as a verified broken item")
local replacement = complete(begin("place", nil, item("Base.FishingNet"))).object
complete(begin("remove", replacement))
check(effect.recovered:getFullType() == "Base.FishingNet" and net.find(water) == nil,
    "native removal returns a new exact physical item")
print("NATIVE_FISHING_NETS_PASS checks=" .. tostring(checks))
