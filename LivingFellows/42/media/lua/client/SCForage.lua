-- SPDX-License-Identifier: MIT
-- One forage spot, taken by a companion the way the stock search takes it for
-- the player. The stock item definition builds the finds with the companion as
-- the character, so skill, season and poison odds are the game's own. The spot
-- leaves the zone's saved stock and every player's search view, and the game's
-- Foraging XP goes to the finder. Never call the player-only search paths
-- (ISSearchManager.getManager, forageSystem.actionComplete) with a companion:
-- they create or read a player search manager.
local SC = LivingFellows
local Forage = {}
SC.Forage = Forage

Forage.RECEIPT = "LF_ForageFind"
-- A forager this skilled knows a poisoned berry or mushroom when it sees one.
Forage.DISCARD_LEVEL = 5
local CLAIM_MS = 120000
local FAILED_MS = 600000
local TOP_UP_MS = 600000
local TOP_UP_COUNT = 16
local MAX_SPOTS = 2000
local MAX_ITEMS = 50
-- forageServer.maxXPDistance: the stock caps the walk a find pays XP for.
local XP_WALK_CAP = 20
local TABLE_CAP = 256

local claims, failed = {}, {}
local claimCount, failedCount = 0, 0
local toppedUp = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end
local function read(object, method, ...) return (U().call(object, method, ...)) end

local function prune(map, count, current, expiry)
    if count < TABLE_CAP then return count end
    count = 0
    for id, row in pairs(map) do
        if expiry(row) <= current then map[id] = nil else count = count + 1 end
    end
    return count
end

function Forage.available()
    local stock = rawget(_G, "forageSystem")
    return type(stock) == "table" and type(stock.itemDefs) == "table"
        and type(stock.zoneDefs) == "table" and type(stock.getForageZoneAt) == "function"
        and type(stock.createForageIcons) == "function" and type(stock.takeItem) == "function"
        and type(stock.isForageable) == "function" and type(stock.addOrDropItems) == "function"
end

local function zoneShape(zoneData)
    return Forage.available() and type(zoneData) == "table" and type(zoneData.forageIcons) == "table"
        and type(zoneData.id) == "string" and forageSystem.zoneDefs[zoneData.name] ~= nil
end

-- The stock zone at a square. The stock creates its data on first use, as the
-- player's own search does when it enters a zone.
function Forage.zoneAt(x, y)
    if not Forage.available() then return nil end
    local ok, zoneData = pcall(forageSystem.getForageZoneAt, x, y)
    return ok and zoneShape(zoneData) and zoneData or nil
end

function Forage.zoneById(id)
    local saved = type(id) == "string" and rawget(_G, "forageData") or nil
    local zoneData = type(saved) == "table" and saved[id] or nil
    return zoneShape(zoneData) and zoneData or nil
end

function Forage.stock(zoneData)
    return math.max(0, math.floor(tonumber(zoneData and zoneData.itemsLeft) or 0))
end

function Forage.spotCount(zoneData)
    local count = 0
    for _ in pairs(zoneData.forageIcons) do
        count = count + 1
        if count >= MAX_SPOTS then break end
    end
    return count
end

-- Spots are scattered over the whole zone. Add the stock's own spots, up to 16
-- at a time and never more than the zone's stock, once per zone in ten minutes.
function Forage.topUp(zoneData, current)
    if not zoneShape(zoneData) or (toppedUp[zoneData] or -math.huge) > current then return false end
    toppedUp[zoneData] = current + TOP_UP_MS
    if Forage.spotCount(zoneData) >= Forage.stock(zoneData) then return false end
    return (pcall(forageSystem.createForageIcons, zoneData, false, TOP_UP_COUNT))
end

function Forage.definition(spot)
    return type(spot) == "table" and Forage.available() and forageSystem.itemDefs[spot.itemType] or nil
end

-- The stock check the search runs: month, zone, skill, traits, recipes
-- (Herbalist for medicinal plants) and required items, for this companion.
function Forage.canTake(actor, zoneData, spot)
    local def = Forage.definition(spot)
    local zoneDef = zoneShape(zoneData) and forageSystem.zoneDefs[zoneData.name] or nil
    if not def or not zoneDef then return false end
    local ok, allowed = pcall(forageSystem.isForageable, actor, def, zoneDef)
    return ok and allowed == true
end

function Forage.spotPresent(zoneData, spot)
    return zoneShape(zoneData) and type(spot) == "table" and spot.id ~= nil
        and zoneData.forageIcons[spot.id] == spot
end

function Forage.claimedByOther(spotId, ownerId, current)
    local claim = claims[spotId]
    if not claim then return false end
    if claim.untilMs <= current then
        claims[spotId], claimCount = nil, claimCount - 1
        return false
    end
    return claim.owner ~= ownerId
end

-- Two foragers never walk to the same bush: a claim holds for two minutes.
function Forage.claim(spotId, ownerId, current)
    if spotId == nil or ownerId == nil or Forage.claimedByOther(spotId, ownerId, current) then return false end
    if not claims[spotId] then
        claimCount = prune(claims, claimCount, current, function(row) return row.untilMs end) + 1
    end
    claims[spotId] = { owner = ownerId, untilMs = current + CLAIM_MS }
    return true
end

function Forage.release(spotId, ownerId)
    local claim = spotId ~= nil and claims[spotId] or nil
    if claim and claim.owner == ownerId then claims[spotId], claimCount = nil, claimCount - 1 end
end

-- A spot the companion could not reach rests for ten minutes.
function Forage.markFailed(spotId, current)
    if spotId == nil then return end
    if not failed[spotId] then
        failedCount = prune(failed, failedCount, current, function(untilMs) return untilMs end) + 1
    end
    failed[spotId] = current + FAILED_MS
end

-- A queued stock pickup keeps its cached items even if its icon is removed.
-- Let the primary player finish their exact pickup without consuming its spot.
local function pendingPlayerPickups(zoneData)
    local queues = type(ISTimedActionQueue) == "table" and ISTimedActionQueue.queues
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    local actions = queues and player and queues[player]
    local queue = actions and actions.queue
    if not queue then return nil end

    local pending
    for _, action in ipairs(queue) do
        if action.Type == "ISForageAction" and action.zoneData == zoneData and action.iconID ~= nil then
            pending = pending or {}
            pending[action.iconID] = true
        end
    end
    return pending
end

-- One pure-Lua pass over a zone's spots: the nearest spot this companion may
-- take inside the allowed area that nobody else has claimed.
function Forage.nearest(actor, zoneData, from, allow, current, budget)
    if not zoneShape(zoneData) or type(from) ~= "table" then return nil end
    local ownerId = U().idOf(actor)
    local playerPickups = pendingPlayerPickups(zoneData)
    local best, bestDistance, seen = nil, math.huge, 0
    local limit = math.min(MAX_SPOTS, budget or MAX_SPOTS)
    for id, spot in pairs(zoneData.forageIcons) do
        if seen >= limit then break end
        seen = seen + 1
        if type(spot) == "table" and spot.id == id and type(spot.x) == "number" and type(spot.y) == "number"
            and (tonumber(spot.z) or 0) == 0 and (failed[id] or -math.huge) <= current
            and not (playerPickups and playerPickups[id])
            and not Forage.claimedByOther(id, ownerId, current) then
            local dx, dy = spot.x - from.x, spot.y - from.y
            local distance = dx * dx + dy * dy
            if distance < bestDistance and allow(spot) == true and Forage.canTake(actor, zoneData, spot) then
                best, bestDistance = spot, distance
            end
        end
    end
    return best, best and math.sqrt(bestDistance) or nil, seen
end

function Forage.level(actor)
    local perk = rawget(_G, "Perks") and Perks.PlantScavenging
    return tonumber(perk and read(actor, "getPerkLevel", perk)) or 0
end

function Forage.poisoned(item)
    return (tonumber(read(item, "getPoisonPower")) or 0) > 0
end

-- The finds, built as ISBaseIcon:getItemList builds them for the player.
local function buildFinds(actor, spot, def)
    local count = tonumber(spot.count)
    if not count then
        count = tonumber(def.minCount) or 1
        local maximum = tonumber(def.maxCount)
        if maximum and maximum ~= count then count = ZombRand(count, maximum) + 1 end
    end
    local items = ArrayList.new()
    for _ = 1, math.max(1, math.min(MAX_ITEMS, math.floor(count))) do
        local item = instanceItem(def.type)
        if item then items:add(item) end
    end
    for _, spawnFunc in ipairs(type(def.spawnFuncs) == "table" and def.spawnFuncs or {}) do
        if type(spawnFunc) == "function" then
            items = spawnFunc(actor, U().inventory(actor), def, items) or items
        end
    end
    return items
end

local function removeSpot(zoneData, spot)
    zoneData.forageIcons[spot.id] = nil
    forageSystem.takeItem(zoneData)
    local client = rawget(_G, "forageClient")
    if type(client) == "table" and type(client.updateIcon) == "function" then
        client.updateIcon(zoneData, spot.id, nil)
    else
        triggerEvent("onUpdateIcon", zoneData, spot.id, nil)
    end
end

-- Take one spot. Call only after the companion's verified pick action has
-- completed beside it. Returns nil and a reason when nothing was taken.
-- `receipt` is written on every kept find until it reaches camp storage.
function Forage.take(actor, zoneData, spot, receipt, walked, validateCargo)
    if not Forage.spotPresent(zoneData, spot) then return nil, "forage_spot_gone" end
    -- Recheck at commit because the player may have queued a pickup while the
    -- companion was walking or playing the pick animation.
    local playerPickups = pendingPlayerPickups(zoneData)
    if playerPickups and playerPickups[spot.id] then return nil, "forage_player_pickup_pending" end
    if not Forage.canTake(actor, zoneData, spot) then return nil, "forage_spot_not_allowed" end
    local def = Forage.definition(spot)
    local built, items = pcall(buildFinds, actor, spot, def)
    if not built or not items then return nil, "forage_finds_unavailable" end
    local keep, report = ArrayList.new(), { kept = 0, discarded = 0, types = {}, itemType = spot.itemType,
        catName = spot.catName, items = {} }
    local discard = Forage.level(actor) >= Forage.DISCARD_LEVEL
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if item ~= nil then
            if discard and Forage.poisoned(item) then
                report.discarded = report.discarded + 1
            else
                local data = U().modData(item)
                if data and type(receipt) == "table" then
                    data[Forage.RECEIPT] = { owner = receipt.owner, base = receipt.base }
                end
                keep:add(item)
                report.kept = report.kept + 1
                report.items[#report.items + 1] = item
                local fullType = U().itemType(item)
                if fullType then report.types[fullType] = (report.types[fullType] or 0) + 1 end
            end
        end
    end
    if validateCargo then
        local accepted, reason = validateCargo(report.items)
        if accepted ~= true then return nil, reason end
    end
    -- The spot leaves the world before the finds reach the companion, so a
    -- failure below can never leave a spot that can be taken twice.
    removeSpot(zoneData, spot)
    if keep:size() > 0 then forageSystem.addOrDropItems(actor, U().inventory(actor), keep) end
    pcall(forageSystem.doFatiguePenalty, actor)
    pcall(forageSystem.doEndurancePenalty, actor)
    local distance = math.max(1, math.min(XP_WALK_CAP, tonumber(walked) or 1))
    pcall(forageSystem.giveXP, actor, def, distance)
    return report
end

function Forage.receipt(item)
    local data = U().modData(item)
    local row = data and data[Forage.RECEIPT]
    return type(row) == "table" and row or nil
end

function Forage.clearReceipt(item)
    local data = U().modData(item)
    if data then data[Forage.RECEIPT] = nil end
end

function Forage._resetForTests()
    claims, failed, claimCount, failedCount = {}, {}, 0, 0
    toppedUp = setmetatable({}, { __mode = "k" })
end

-- Reserve the exact carrier's finds for camp storage, including in bags.
local function checkForageFind(item, data)
    local find = data and data.LF_ForageFind
    if type(find) ~= "table" or type(find.owner) ~= "string" then return end
    local forager = SC.ForagerWork
    if not forager or type(forager.reserved) ~= "function" then return true, "item_owner_unavailable" end
    if not forager.reserved(item, data) then return end
    local personal = SC.PersonalItems
    if not personal or type(personal.heldByCampRole) ~= "function" then return true, "item_owner_unavailable" end
    if personal.heldByCampRole(item, "forager", find.owner) then return true end
end

if not SC.Custody and type(require) == "function" then require "SCCustody" end
local Custody = SC.Custody
if not Custody.registered("forage-find", "SCForage") then
    Custody.claim {
        name = "forage-find", owner = "SCForage",
        marks = { "LF_ForageFind" },
        check = checkForageFind,
    }
end

do
    local forageClass

    -- The stock ISForageAction reads the player's search manager, so a companion
    -- gets the same 50-tick Forage pose and pickup sound from an action of its own.
    -- The pick (`intent.effect`) runs once, only when that action completes with
    -- its exact intent still valid; an interrupted pick takes nothing.
    local function forageActionClass()
        if forageClass then return forageClass end
        if type(ISBaseTimedAction) ~= "table" or type(ISBaseTimedAction.derive) ~= "function" then return nil end
        local class = ISBaseTimedAction:derive("SCCompanionForageAction")
        function class:isValid()
            local ok, allowed = pcall(self.scOwns)
            return not self.scProof.cancelled and ok and allowed == true
        end
        function class:waitToStart()
            SC.Call.method(self.character, "faceLocation", self.spotX, self.spotY)
            self.scWaitTicks = (self.scWaitTicks or 0) + 1
            if self.scWaitTicks > 60 then return false end
            local ok, turning = SC.Call.method(self.character, "shouldBeTurning")
            return ok and turning == true
        end
        function class:update()
            SC.Call.method(self.character, "faceLocation", self.spotX, self.spotY)
            if Metabolics then SC.Call.method(self.character, "setMetabolicTarget", Metabolics.LightWork) end
        end
        function class:start()
            self:setActionAnim("Forage")
            self:setOverrideHandModels(nil, nil)
            SC.Call.method(self.character, "playSound", "ForagingPickup")
        end
        function class:stop()
            self.scProof.cancelled = true
            ISBaseTimedAction.stop(self)
        end
        function class:perform()
            local proof = self.scProof
            if not proof.attempted then
                proof.attempted = true
                if not self:isValid() then
                    proof.reason = "foraging_intent_changed"
                else
                    local called, done, detail = pcall(self.scEffect)
                    proof.completed = called and done == true
                    proof.reason = proof.completed and "foraging_result_verified"
                        or (called and type(detail) == "string" and detail or "foraging_effect_failed")
                end
            end
            ISBaseTimedAction.perform(self)
        end
        function class:new(character, square, owns, effect, proof)
            local value = ISBaseTimedAction.new(self, character)
            value.spotX, value.spotY = square:getX(), square:getY()
            value.scOwns, value.scEffect, value.scProof = owns, effect, proof
            value.stopOnWalk, value.stopOnRun, value.stopOnAim = true, true, true
            local _, instant = SC.Call.method(character, "isTimedActionInstant")
            value.maxTime = instant == true and 1 or 50
            return value
        end
        forageClass = class
        return class
    end

    function Forage.startForaging(actor, intent)
        local native = SC.NativeActions
        local workKit = SC.NativeWorkKit
        if not actor or type(intent) ~= "table" or type(intent.jobId) ~= "string" or intent.square == nil
            or type(intent.validate) ~= "function" or type(intent.effect) ~= "function" then
            return false, "foraging_intent_invalid"
        end
        if (type(isClient) == "function" and isClient())
            or (type(isServer) == "function" and isServer()) then
            return false, "foraging_native_singleplayer_required"
        end
        if native.workKind(actor) ~= nil then return false, "work_action_pending" end
        local validate = intent.validate
        local function owns()
            local ok, allowed = pcall(validate)
            return ok and allowed == true
        end
        if not owns() then return false, "foraging_intent_changed" end
        local class = forageActionClass()
        if not class then return false, "foraging_native_action_unavailable" end
        local record, reason = workKit.prepareWorkInventory(actor, {}, nil, nil)
        if not record then return false, reason end
        record.baseJobId, record.verifySurvivingItems = intent.jobId, true
        local proof = {}
        -- Work status reads this proof for every tracked camp work action.
        record.trapping = proof
        local created, action = pcall(class.new, class, actor, intent.square, owns, intent.effect, proof)
        if not created or not action then
            workKit.restoreWorkInventory(actor, record)
            return false, "foraging_native_action_creation_failed"
        end
        return workKit.queueTrackedWork(actor, action, record, "foraging")
    end
end

return Forage
