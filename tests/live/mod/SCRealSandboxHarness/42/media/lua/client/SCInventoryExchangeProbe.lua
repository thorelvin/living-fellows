-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4's item exchange on real inventories: one
-- fresh companion beside the player, a real two-way exchange of exact
-- objects, a repeated receipt, and an exchange whose rollback is forced to
-- stay unverified so its items wait in recovery. The stage saves the world
-- with that receipt pending. The resume run checks both receipts after a real
-- reload, lets recovery return the item with no add-on loaded, and runs the
-- same request again.
local Probe = {}
local PROOF = "SCInventoryExchangeProof"
local MARK = "LF_LiveExchangeProbe"
local OWNER, GONE = "live.probe", "live.gone"

local function call(object, method, ...)
    if object == nil then return nil end
    local ok, value = pcall(function(...) return object[method](object, ...) end, ...)
    return ok and value or nil
end

local function itemsOf(inventory)
    local rows, items = {}, call(inventory, "getItems")
    local size = tonumber(call(items, "size")) or 0
    for index = 0, size - 1 do rows[#rows + 1] = items:get(index) end
    return rows
end

local function findById(inventory, id)
    for _, item in ipairs(itemsOf(inventory)) do
        if call(item, "getID") == id then return item end
    end
end

-- LF rebuilds a companion's inventory from its own save, so native item IDs
-- there change on reload; the probe mark does not.
local function findByMark(inventory, value)
    for _, item in ipairs(itemsOf(inventory)) do
        local data = call(item, "getModData")
        if data and data[MARK] == value then return item end
    end
end

local function marked(inventory)
    local count = 0
    for _, item in ipairs(itemsOf(inventory)) do
        local data = call(item, "getModData")
        if data and data[MARK] then count = count + 1 end
    end
    return count
end

local function make(inventory, kind, token)
    local item = inventory:AddItem(kind)
    if item and token then item:getModData()[MARK] = token end
    return item
end

local function disableArrivals(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
end

-- Ordinary decisions could equip or put away the items being exchanged.
local function holdDecisions(H, SC)
    if H.exchangeDecision then return end
    H.exchangeDecision = SC.Decision.update
    SC.Decision.update = function() return true, "inventory_exchange_probe" end
end

local function freeSquareBeside(U, player)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for _, offset in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
        local square = getCell():getGridSquare(x + offset[1], y + offset[2], z)
        if square and U.isSquareFree(square) then return square end
    end
end

-- Forces the rollback of one item to stay unverified: the item reaches the
-- player, the move then fails, and its removal from the player is refused
-- until the world is saved. Recovery after the reload is ordinary.
local function holdInPlayer(SC, player, target)
    local U, original = SC.GameplayUtil, SC.GameplayUtil.call
    local inventory = player:getInventory()
    -- Arguments pass through exactly: an explicit nil would change a native
    -- call's arity.
    U.call = function(object, method, ...)
        if object == inventory and select("#", ...) >= 1 and (select(1, ...)) == target then
            if method == "AddItem" and not Probe.failedOnce then
                Probe.failedOnce = true
                original(object, method, ...)
                error("inventory exchange probe: failure after AddItem")
            elseif method == "Remove" then
                return false, true
            end
        end
        return original(object, method, ...)
    end
end

-- The danger scan behind every trade is bounded per frame; a refusal while
-- it completes is retried for up to 20 seconds.
local function settled(reason)
    return reason ~= "danger_nearby"
end

local function load(inventory, owner)
    return string.format("%.1f/%.1f", tonumber(call(inventory, "getCapacityWeight")) or -1,
        tonumber(call(inventory, "getEffectiveCapacity", owner)) or -1)
end

-- The cloned observer may already carry its whole capacity. Loose items go to
-- the floor of this disposable clone until 5 units are free.
local function makeRoom(player)
    local inventory, square = player:getInventory(), player:getCurrentSquare()
    local dropped = 0
    for _, item in ipairs(itemsOf(inventory)) do
        local weight = tonumber(call(inventory, "getCapacityWeight")) or 0
        local capacity = tonumber(call(inventory, "getEffectiveCapacity", player)) or 0
        if weight + 5 <= capacity then break end
        if not call(player, "isEquipped", item) and call(player:getWornItems(), "contains", item) ~= true
            and call(player, "getPrimaryHandItem") ~= item and call(player, "getSecondaryHandItem") ~= item then
            inventory:Remove(item)
            square:AddWorldInventoryItem(item, 0.5, 0.5, 0)
            dropped = dropped + 1
        end
    end
    return dropped
end

local function traceTrade(SC, s)
    if s.traced then return end
    s.traced = true
    local original = SC.Trade.exchangeCompanion
    SC.Trade.exchangeCompanion = function(...)
        local okay, why = original(...)
        s.raw = why
        return okay, why
    end
end

local function stock(H, SC, s, current, check, result)
    local player, actor = H.player, s.actor
    local P, M = player:getInventory(), actor:getInventory()
    traceTrade(SC, s)
    local before = load(P, player)
    s.dropped = makeRoom(player)
    s.loads = "player " .. before .. " -> " .. load(P, player) .. " (dropped " .. tostring(s.dropped)
        .. ") companion " .. load(M, actor)
    s.token = "inv-" .. tostring(current)
    s.bandage = make(P, "Base.Bandage", s.token .. "-bandage")
    s.saw = make(M, "Base.Saw", s.token .. "-saw")
    s.hammer = make(M, "Base.Hammer", s.token .. "-hammer")
    local favourite = make(M, "Base.Saw", s.token .. "-favourite")
    if favourite then favourite:setFavorite(true) end
    local bag = make(M, "Base.Bag_Schoolbag", s.token .. "-bag")
    local inBag = bag and bag:getInventory():AddItem("Base.Nails")
    if not (s.bandage and s.saw and s.hammer and favourite and bag and inBag) then
        result("FAIL", "inventory_exchange_stock", "could not create the test items")
        return false
    end
    s.total = marked(P) + marked(M)
    local items, why = SC.CompanionExchange.list(s.id)
    local counts = {}
    for _, row in ipairs(items or {}) do counts[row.type] = row.count end
    check("inventory_exchange_list", items ~= nil and counts["Base.Saw"] == 1 and counts["Base.Hammer"] == 1
            and not counts["Base.Bag_Schoolbag"] and not counts["Base.Nails"],
        "why=" .. tostring(why) .. " saw=" .. tostring(counts["Base.Saw"]) .. " hammer=" .. tostring(counts["Base.Hammer"])
            .. " bag=" .. tostring(counts["Base.Bag_Schoolbag"]) .. " nails=" .. tostring(counts["Base.Nails"]))
    return true
end

local function swap(H, SC, s, current, check)
    local P, M = H.player:getInventory(), s.actor:getInventory()
    local bandage, saw = s.bandage, s.saw
    local receipt, reason = SC.CompanionExchange.exchange(OWNER, s.id,
        { receipt = "live-aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Saw" } })
    if not receipt and not settled(reason) and current - s.swapFrom < 20000 then return false end
    check("inventory_exchange_two_way", receipt == "live-aid" and findById(M, bandage:getID()) == bandage
            and findById(P, saw:getID()) == saw and bandage:getContainer() == M and saw:getContainer() == P
            and saw:getModData()[MARK] == s.token .. "-saw" and marked(P) + marked(M) == s.total,
        "receipt=" .. tostring(receipt) .. " reason=" .. tostring(reason) .. " raw=" .. tostring(s.raw)
            .. " sawHome=" .. tostring(saw:getContainer() == P)
            .. " total=" .. tostring(marked(P) + marked(M)) .. "/" .. tostring(s.total) .. " " .. tostring(s.loads))
    local again = SC.CompanionExchange.exchange(OWNER, s.id,
        { receipt = "live-aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Saw" } })
    check("inventory_exchange_repeat", again == "live-aid" and saw:getContainer() == P and bandage:getContainer() == M,
        "again=" .. tostring(again))
    return true
end

local function strand(H, SC, s, current, check, result)
    local P, M = H.player:getInventory(), s.actor:getInventory()
    local hammer = s.hammer
    if not s.holding then
        holdInPlayer(SC, H.player, hammer)
        s.holding = true
    end
    local stuck, stuckReason = SC.CompanionExchange.exchange(GONE, s.id,
        { receipt = "live-stuck", toPlayer = { "Base.Hammer" } })
    if stuck == nil and not settled(stuckReason) and current - s.strandFrom < 20000 then return false end
    local mark = hammer:getModData().LF_TradeRecoveryId
    check("inventory_exchange_pending", stuck == nil and stuckReason == "pending"
            and SC.CompanionExchange.status(GONE, "live-stuck") == "pending" and type(mark) == "string"
            and marked(P) + marked(M) == s.total,
        "result=" .. tostring(stuck) .. "/" .. tostring(stuckReason) .. " raw=" .. tostring(s.raw) .. " status="
            .. tostring(SC.CompanionExchange.status(GONE, "live-stuck")) .. " mark=" .. tostring(mark)
            .. " where=" .. tostring(hammer:getContainer() == P and "player" or hammer:getContainer() == M and "companion"))
    local saved, document = SC.Runtime.save()
    local book = saved and document and document.companionExchange and document.companionExchange.books
    local entry = book and book[GONE] and book[GONE]["live-stuck"]
    local done = book and book[OWNER] and book[OWNER]["live-aid"]
    check("inventory_exchange_saved", entry ~= nil and entry.state == "pending" and entry.recoveries ~= nil
            and done ~= nil and done.state == "committed",
        "saved=" .. tostring(saved) .. " pending=" .. tostring(entry and entry.state) .. " committed="
            .. tostring(done and done.state))
    local proof = ModData.getOrCreate(PROOF)
    proof.actorId, proof.token, proof.total = s.id, s.token, s.total
    proof.bandageId, proof.sawId, proof.hammerId = s.bandage:getID(), s.saw:getID(), hammer:getID()
    result("PASS", "inventory_exchange_stage_saved", "actor=" .. s.id .. " hammer=" .. tostring(proof.hammerId))
    return true
end

local function resume(H, SC, s, current, check, result, setPhase)
    local proof = ModData.get(PROOF)
    local record = proof and SC.Registry.byId(proof.actorId)
    local actor = record and record.actor
    if not actor or current - H.phaseStartedAt < 3000 then
        if current - H.phaseStartedAt > 60000 then
            result("FAIL", "inventory_exchange_resume_restore", "proof=" .. tostring(proof ~= nil)
                .. " record=" .. tostring(record ~= nil))
            setPhase("finish", current)
        end
        return
    end
    local P, M = H.player:getInventory(), actor:getInventory()
    if not s.checked then
        s.checked = true
        local first = SC.CompanionExchange.status(GONE, "live-stuck")
        check("inventory_exchange_resume_receipts", SC.CompanionExchange.status(OWNER, "live-aid") == "committed"
                and (first == "pending" or first == "rolled_back"),
            "committed=" .. tostring(SC.CompanionExchange.status(OWNER, "live-aid")) .. " stuck=" .. tostring(first))
        local bandage = findByMark(M, proof.token .. "-bandage")
        check("inventory_exchange_resume_items", bandage ~= nil and findById(P, proof.sawId) ~= nil
                and findByMark(P, proof.token .. "-saw") ~= nil and marked(P) + marked(M) == proof.total,
            "bandage=" .. tostring(bandage ~= nil) .. " saw=" .. tostring(findById(P, proof.sawId) ~= nil)
                .. " total=" .. tostring(marked(P) + marked(M)) .. "/" .. tostring(proof.total))
        s.waitFrom = current
    end
    if SC.CompanionExchange.status(GONE, "live-stuck") ~= "rolled_back" then
        if current - s.waitFrom > 5000 then SC.Trade.recoverPending(H.player, 4, true) end
        if current - s.waitFrom > 60000 then
            result("FAIL", "inventory_exchange_resume_recovered", "still " .. tostring(SC.CompanionExchange.status(GONE, "live-stuck")))
            setPhase("finish", current)
        end
        return
    end
    if not s.rerunFrom then
        local hammer = findById(M, proof.hammerId)
        check("inventory_exchange_resume_recovered", hammer ~= nil and hammer:getModData().LF_TradeRecoveryId == nil
                and findById(P, proof.hammerId) == nil and marked(P) + marked(M) == proof.total,
            "home=" .. tostring(hammer ~= nil) .. " mark=" .. tostring(hammer and hammer:getModData().LF_TradeRecoveryId))
        s.rerunFrom = current
    end
    local again, reason = SC.CompanionExchange.exchange(GONE, proof.actorId,
        { receipt = "live-stuck", toPlayer = { "Base.Hammer" } })
    if not again and not settled(reason) and current - s.rerunFrom < 20000 then return end
    check("inventory_exchange_resume_runs_again", again == "live-stuck" and findById(P, proof.hammerId) ~= nil
            and SC.CompanionExchange.status(GONE, "live-stuck") == "committed",
        "result=" .. tostring(again) .. "/" .. tostring(reason))
    setPhase("finish", current)
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.exchange = H.exchange or {}
    local s = H.exchange
    local function fail(name, detail)
        result("FAIL", "inventory_exchange_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    if H.phase == "inventory_exchange_resume" then
        holdDecisions(H, SC)
        return resume(H, SC, s, current, check, result, setPhase)
    end
    if H.phase == "inventory_exchange_load" then
        if not s.loadAt then
            disableArrivals(SC)
            holdDecisions(H, SC)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        local square = freeSquareBeside(U, H.player)
        if not square then return fail("site", "no free square beside the player") end
        H.clearZombiesNear(square, 80)
        local ticket, why = SC.Actor.beginSpawn(square, { recruited = true,
            background = { profession = "unemployed", aptitude = "fast_learner", abilitySeed = "inventory-exchange" },
            state = { personality = { version = 2, courage = 60, caution = 50, compassion = 50, practicality = 50 } },
            identity = { forename = "Swap", surname = "Tester", gender = "woman", outfit = "Generic01", visualSeed = 2720 } })
        if not ticket then return fail("spawn", why) end
        s.ticket = ticket
        setPhase("inventory_exchange_poll", current)
        return
    end
    if H.phase == "inventory_exchange_poll" then
        local actor, why = SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why ~= "spawn_pending" or current - H.phaseStartedAt > 15000 then return fail("spawn", why) end
            return
        end
        s.actor, s.id = actor, SC.Registry.idOf(actor)
        SC.Downtime.cancel(actor, "inventory_exchange")
        SC.Navigation.cancel(actor, "inventory_exchange")
        setPhase("inventory_exchange_stock", current)
        return
    end
    if H.phase == "inventory_exchange_stock" then
        if current - H.phaseStartedAt < 1500 then return end
        if not stock(H, SC, s, current, check, result) then return setPhase("finish", current) end
        s.swapFrom = current
        setPhase("inventory_exchange_swap", current)
        return
    end
    if H.phase == "inventory_exchange_swap" then
        if not swap(H, SC, s, current, check) then return end
        s.strandFrom = current
        setPhase("inventory_exchange_strand", current)
        return
    end
    if H.phase == "inventory_exchange_strand" then
        if not strand(H, SC, s, current, check, result) then return end
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCInventoryExchangeProbe = Probe
return Probe
