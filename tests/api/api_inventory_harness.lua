-- SPDX-License-Identifier: MIT
-- API 1.4 step Q3b through the public facade, before 1.4 is published:
-- lf.inventory.list, exchange with receipts, status, and the owner-only
-- inventory.transferred event. SCTrade moves the exact objects.

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local Trade, Exchange = SC.Trade, SC.CompanionExchange
local checks, nextId = 0, 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api inventory check " .. tostring(checks) .. ": " .. message)
end

local installed = { ["Base.Saw"] = true, ["Base.Hammer"] = true, ["Base.Bandage"] = true,
    ["Base.Nails"] = true, ["Base.Bag_Schoolbag"] = true, ["Base.Axe"] = true }
local manager = {}
function manager:FindItem(kind)
    if installed[kind] then return { getFullName = function() return kind end } end
end
function getScriptManager() return manager end

local function item(itemType, data)
    nextId = nextId + 1
    local value = { __class = "InventoryItem", itemType = itemType,
        nativeId = nextId, modData = data or {}, condition = 6 }
    function value:getID() return self.nativeId end
    function value:getFullType() return self.itemType end
    function value:getActualWeight() return 1 end
    function value:getCondition() return self.condition end
    function value:setCondition(condition) self.condition = condition end
    function value:isFavorite() return self.favorite == true end
    function value:setFavorite(favorite) self.favorite = favorite end
    function value:getContainer() return self.container end
    function value:getWorldItem() return nil end
    function value:getModData() return self.modData end
    function value:getInventory() return self.inner end
    return value
end

local function inventoryOf()
    local inventory = { items = {}, capacity = 8, mutations = 0 }
    function inventory:getItems() return self.items end
    function inventory:getCapacityWeight() return #self.items end
    function inventory:getEffectiveCapacity() return self.capacity end
    function inventory:hasRoomFor() return #self.items < self.capacity end
    function inventory:AddItem(candidate)
        self.mutations = self.mutations + 1
        if self.refuse == candidate then return false end
        if type(candidate) == "string" then candidate = item(candidate) end
        self.items[#self.items + 1] = candidate
        candidate.container = self
        if self.throwAfterAdd == candidate then
            self.throwAfterAdd = nil
            error("failed after AddItem changed inventory")
        end
        return candidate
    end
    function inventory:Remove(candidate)
        self.mutations = self.mutations + 1
        if self.refuseRemove == candidate then return false end
        for index, current in ipairs(self.items) do
            if current == candidate then
                table.remove(self.items, index)
                candidate.container = nil
                return true
            end
        end
        return false
    end
    return inventory
end

local function actor(id)
    local value = { __class = "IsoPlayer", id = id, inventory = inventoryOf() }
    function value:getInventory() return self.inventory end
    function value:getPrimaryHandItem() return self.primary end
    function value:getSecondaryHandItem() return nil end
    return value
end

local player, mate = actor("sc-inv-player"), actor("sc-inv-mate")
function getSpecificPlayer() return player end
local record = { id = mate.id, actor = mate, recruited = true }
local loaded, away = true, false
local function resolve(id) if loaded and id == mate.id then return mate end end
SC.Registry.byId = function(id) if id == mate.id then return record end end
SC.Registry.isActive = function(value, id) return loaded and value == mate and id == mate.id end
SC.Factions = { group = function() return nil end }
SC.Expedition = { isMemberId = function(id) return away and id == mate.id end }
SC.GameplayUtil.idOf = function(value) return value and value.id end
SC.GameplayUtil.resolveActor = resolve
SC.GameplayUtil.isDead = function(value) return value ~= nil and value.dead == true end
SC.GameplayUtil.canSee = function() return true end
SC.GameplayUtil.distance = function() return 1 end
InventoryItemFactory = { CreateItem = item }
local reserved = {}
SC.BaseWork = { choreReserved = function(candidate) return reserved[candidate] == true end }

local P, M = player.inventory, mate.inventory
local function mutations() return P.mutations + M.mutations end
local function total() return #P.items + #M.items end
local function holds(inventory, ...)
    for _, value in ipairs({ ... }) do
        if value.container ~= inventory then return false end
    end
    return true
end

-- Add-ons: two on 1.4, one on 1.3.
local one = assert(API.addon({ id = "inv.one", name = "Inventory one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "inv.two", name = "Inventory two", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "inv.old", name = "Inventory old", version = "1", api = "1.3" }))
check(old.inventory == nil and type(one.inventory) == "table", "only a 1.4 add-on has lf.inventory")
local heardOne, heardTwo = {}, {}
check(one.events.on("inventory.transferred", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("inventory.transferred", function(data) heardTwo[#heardTwo + 1] = data end),
    "1.4 add-ons can listen to inventory.transferred")
local oldListens, oldReason = old.events.on("inventory.transferred", function() error("1.3 heard 1.4") end)
check(not oldListens and oldReason == "event_not_public", "a 1.3 add-on cannot listen to it")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end

-- Stock: the list counts only loose, free items in the main inventory.
local bandage = P:AddItem(item("Base.Bandage", { payload = "bandage" }))
local nails = P:AddItem(item("Base.Nails"))
local saw = M:AddItem(item("Base.Saw", { payload = "saw" }))
local saw2 = M:AddItem(item("Base.Saw"))
local hammer = M:AddItem(item("Base.Hammer"))
local favourite = M:AddItem(item("Base.Saw"))
favourite.favorite = true
local held = M:AddItem(item("Base.Axe"))
mate.primary = held
local bag = M:AddItem(item("Base.Bag_Schoolbag"))
bag.inner = inventoryOf()
local inBag = bag.inner:AddItem(item("Base.Hammer"))
local function listed(items)
    local counts = {}
    for _, row in ipairs(items or {}) do counts[row.type] = row.count end
    return counts
end
local items = one.inventory.list(mate.id)
local counts = listed(items)
check(items and #items == 2 and items[1].type == "Base.Hammer" and counts["Base.Hammer"] == 1
    and counts["Base.Saw"] == 2 and not counts["Base.Axe"] and not counts["Base.Bag_Schoolbag"],
    "list counts free loose items: no favourite, item in hand, bag or item inside a bag")
check(select(2, one.inventory.list("sc-nobody")) == "companion_not_found", "an unknown person is not found")
record.recruited = false
check(select(2, one.inventory.list(mate.id)) == "companion_not_found", "a person not recruited is not listed")
record.recruited = true
away = true
check(select(2, one.inventory.list(mate.id)) == "companion_unavailable", "a companion away is unavailable")
away = false

-- Requests are checked before anything moves; a refusal uses no receipt.
local before = mutations()
local function refused(request, reason, path)
    local receipt, why, field = one.inventory.exchange(mate.id, request)
    return receipt == nil and why == reason and field == path and mutations() == before
end
check(refused("aid", "exchange_invalid", "request"), "a request must be a table")
check(refused({ receipt = "Bad Name", toPerson = { "Base.Bandage" } }, "exchange_invalid", "receipt"),
    "a receipt must be a Name")
check(refused({ receipt = "aid", toPerson = { "Base.Bandage" }, extra = true }, "exchange_invalid", "extra"),
    "an unknown field is named")
check(refused({ receipt = "aid", toPerson = { "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails",
    "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails", "Base.Nails" } }, "exchange_invalid", "toPerson"),
    "at most eight items each way")
check(refused({ receipt = "aid", toPlayer = { "Base.Saw", "Base.Unknown" } }, "exchange_invalid", "toPlayer[2]"),
    "an item type must exist in this game")
check(refused({ receipt = "aid", toPerson = {}, toPlayer = {} }, "exchange_invalid", "toPerson"),
    "at least one item must move")
check(refused({ receipt = "aid", toPlayer = { "Base.Saw", "Base.Saw", "Base.Saw" } }, "items_missing", nil),
    "a repeated type needs distinct free objects")
check(refused({ receipt = "aid", toPlayer = { "Base.Axe" } }, "items_missing", nil), "an item in hand stays")
check(refused({ receipt = "aid", toPlayer = { "Base.Bag_Schoolbag" } }, "items_missing", nil),
    "a container that holds something stays")
check(one.inventory.status("aid") == "unknown", "a refused request leaves its receipt unused")

-- A stale list and work that starts in between are refused at the exchange.
M:Remove(hammer)
before = mutations()
check(refused({ receipt = "aid", toPlayer = { "Base.Hammer" } }, "items_missing", nil),
    "a stale list is refused; the hammer inside the bag is never taken")
M:AddItem(hammer)
before = mutations()
reserved[saw], reserved[saw2] = true, true
check(refused({ receipt = "aid", toPlayer = { "Base.Saw" } }, "items_missing", nil), "a chore-reserved item stays")
reserved[saw], reserved[saw2] = nil, nil
before = mutations()

-- A two-way exchange moves the original objects, once.
local count = total()
local receipt = one.inventory.exchange(mate.id, { receipt = "aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Saw" } })
check(receipt == "aid" and holds(M, bandage) and holds(P, saw) and bandage.modData.payload == "bandage"
    and saw.modData.payload == "saw" and saw.condition == 6 and total() == count,
    "a committed exchange moves the exact objects with their data")
check(one.inventory.status("aid") == "committed", "status reads committed")
local guideSaved = Exchange.export()
check(Exchange.restore(nil) and Exchange.restore(guideSaved), "timing example reloads the receipt book")
local beforeReplay = mutations()
local _, replayed = LFDefinitionTimingExamples.recover(one, mate.id, nil, {
    receipt = "aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Saw" },
})
check(replayed == "aid" and mutations() == beforeReplay, "timing guide repeats the original receipt after reload")
drain()
check(#heardOne == 1 and #heardTwo == 0, "inventory.transferred reaches only the add-on that asked")
local event = heardOne[1]
check(event.id == mate.id and event.receipt == "aid" and #event.toPerson == 1 and event.toPerson[1] == "Base.Bandage"
    and #event.toPlayer == 1 and event.toPlayer[1] == "Base.Saw", "the event names the person, receipt and items")
before = mutations()
check(one.inventory.exchange(mate.id, { receipt = "aid", toPlayer = { "Base.Saw" }, toPerson = { "Base.Bandage" } }) == "aid"
    and mutations() == before, "a double click returns the known receipt without moving anything")
drain()
check(#heardOne == 1, "a repeated receipt sends no second event")
local _, conflict, conflictPath = one.inventory.exchange(mate.id, { receipt = "aid", toPerson = { "Base.Nails" } })
check(conflict == "receipt_conflict" and conflictPath == "receipt" and mutations() == before,
    "the same receipt for another request conflicts")
local function conflicts(person, request)
    local _, why, field = one.inventory.exchange(person, request)
    return why == "receipt_conflict" and field == "receipt" and mutations() == before
end
check(conflicts("sc-inv-somebody", { receipt = "aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Saw" } })
    and conflicts(mate.id, { receipt = "aid", toPerson = { "Base.Nails" }, toPlayer = { "Base.Saw" } })
    and conflicts(mate.id, { receipt = "aid", toPerson = { "Base.Bandage" }, toPlayer = { "Base.Hammer" } }),
    "another person, another payment or another item each conflict")
check(two.inventory.status("aid") == "unknown", "receipts belong to one add-on")
check(two.inventory.exchange(mate.id, { receipt = "aid", toPerson = { "Base.Nails" } }) == "aid" and holds(M, nails),
    "another add-on may use the same receipt name")
drain()
check(#heardOne == 1 and #heardTwo == 1 and heardTwo[1].receipt == "aid", "each add-on hears its own exchange")

-- A full inventory rolls back after the move started; the same request runs again later.
P.capacity = #P.items
count = total()
local _, full = one.inventory.exchange(mate.id, { receipt = "tool", toPlayer = { "Base.Hammer" } })
check(full == "inventory_full" and holds(M, hammer) and total() == count, "a full inventory refuses the exchange")
check(one.inventory.status("tool") == "rolled_back", "status reads rolled_back after a verified rollback")
P.capacity = 8
check(one.inventory.exchange(mate.id, { receipt = "tool", toPlayer = { "Base.Hammer" } }) == "tool" and holds(P, hammer),
    "a rolled-back receipt runs again")
check(one.inventory.exchange(mate.id, { receipt = "tool-back", toPerson = { "Base.Hammer" } }) == "tool-back"
    and holds(M, hammer), "a one-way gift to the companion")

-- Injected failures put both sides back.
local function failed(label, receiptName, prepare)
    prepare()
    count = total()
    local done, why = one.inventory.exchange(mate.id, { receipt = receiptName, toPerson = { "Base.Bandage" },
        toPlayer = { "Base.Hammer" } })
    P.refuse, P.refuseRemove, P.throwAfterAdd, M.refuse, M.refuseRemove, M.throwAfterAdd = nil, nil, nil, nil, nil, nil
    check(done == nil and why == "exchange_failed" and holds(P, bandage) and holds(M, saw, hammer) and total() == count
        and one.inventory.status(receiptName) == "rolled_back", label .. " (" .. tostring(why) .. ", "
        .. tostring(one.inventory.status(receiptName)) .. ")")
end
P:Remove(saw)
M:Remove(bandage)
P:AddItem(bandage)
M:AddItem(saw)
failed("a failure after the first removal rolls back", "fail-remove", function() M.refuseRemove = hammer end)
failed("a failure after the first insertion rolls back", "fail-insert", function() M.throwAfterAdd = bandage end)
failed("a refused last insertion rolls back", "fail-last", function() P.refuse = hammer end)
check(holds(P, bandage) and holds(M, saw, hammer), "every object is home")

-- The player's side follows the same rules: a favourite stays.
bandage.favorite = true
before = mutations()
check(select(2, one.inventory.exchange(mate.id, { receipt = "fav", toPerson = { "Base.Bandage" } })) == "items_missing"
    and mutations() == before, "the player's favourite is never taken")
bandage.favorite = nil

-- A request is normalized: the same items in another order are the same request.
check(one.inventory.exchange(mate.id, { receipt = "pair", toPerson = { "Base.Bandage" },
    toPlayer = { "Base.Saw", "Base.Hammer" } }) == "pair" and holds(M, bandage) and holds(P, hammer),
    "a three-item exchange")
before = mutations()
check(one.inventory.exchange(mate.id, { receipt = "pair", toPerson = { "Base.Bandage" },
    toPlayer = { "Base.Hammer", "Base.Saw" } }) == "pair" and mutations() == before,
    "the same items in another order repeat the receipt")
check(one.inventory.exchange(mate.id, { receipt = "pair-back", toPerson = { "Base.Saw", "Base.Hammer" },
    toPlayer = { "Base.Bandage" } }) == "pair-back" and holds(P, bandage) and holds(M, hammer), "and back")

-- A stuck transfer of another kind with this companion holds new exchanges back.
M.throwAfterAdd, M.refuseRemove = bandage, bandage
check(not Trade.giveToActor(mate, player, { item = bandage, container = P }) and Trade.hasPendingActor(mate),
    "a stuck gift leaves a recovery with the companion")
before = mutations()
check(select(2, one.inventory.exchange(mate.id, { receipt = "behind", toPlayer = { "Base.Hammer" } })) == "exchange_busy"
    and mutations() == before and one.inventory.status("behind") == "unknown",
    "an exchange waits behind the companion's other pending transfer")
M.refuseRemove = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(Trade.recoverPending(player, 4, true) and holds(P, bandage) and not Trade.hasPendingActor(mate),
    "the gift recovers")

-- Rollback that cannot verify keeps the items in recovery: pending.
P.throwAfterAdd, P.refuseRemove = hammer, hammer
count = total()
local pendingReceipt, pendingReason = one.inventory.exchange(mate.id, { receipt = "stuck", toPlayer = { "Base.Hammer" } })
check(pendingReceipt == nil and pendingReason == "pending" and one.inventory.status("stuck") == "pending"
    and total() == count, "uncertain rollback reports pending and keeps every object")
before = mutations()
check(select(2, one.inventory.exchange(mate.id, { receipt = "stuck", toPlayer = { "Base.Hammer" } })) == "pending"
    and mutations() == before, "repeating a pending receipt never moves again")
check(select(2, two.inventory.exchange(mate.id, { receipt = "other", toPerson = { "Base.Bandage" } })) == "exchange_busy"
    and two.inventory.status("other") == "unknown" and mutations() == before,
    "a new exchange waits behind the companion's pending recovery")

-- Reload while pending: the receipt and the recovery come back together.
local tradeSaved, bookSaved = Trade.export(), Exchange.export()
Trade.reset()
Exchange.reset()
check(one.inventory.status("stuck") == "unknown", "a reset clears the book")
check(Trade.restore(tradeSaved) and Exchange.restore(bookSaved) and one.inventory.status("stuck") == "pending"
    and one.inventory.status("aid") == "committed" and two.inventory.status("aid") == "committed",
    "receipts survive a reload")
P.refuseRemove = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(Trade.recoverPending(player, 4, true) and holds(M, hammer) and one.inventory.status("stuck") == "rolled_back",
    "recovery returns the exact item and the receipt reads rolled_back")
check(one.inventory.exchange(mate.id, { receipt = "stuck", toPlayer = { "Base.Hammer" } }) == "stuck" and holds(P, hammer),
    "after recovery the same request runs again")

-- A receipt for an add-on that is gone keeps its record and its recovery.
P.throwAfterAdd, M.refuseRemove = nil, nil
M.throwAfterAdd, M.refuseRemove = bandage, bandage
check(select(2, Exchange.exchange("inv.gone", mate.id, { receipt = "left", toPerson = { "Base.Bandage" } })) == "pending",
    "an exchange for a later-removed add-on is pending")
tradeSaved, bookSaved = Trade.export(), Exchange.export()
Trade.reset()
Exchange.reset()
check(Trade.restore(tradeSaved) and Exchange.restore(bookSaved) and Exchange.status("inv.gone", "left") == "pending",
    "a missing add-on's receipt is kept")
M.refuseRemove = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 300001
check(Trade.recoverPending(player, 4, true) and holds(P, bandage) and Exchange.status("inv.gone", "left") == "rolled_back"
    and Exchange.export().books["inv.gone"].left.state == "rolled_back", "recovery runs with no add-on code")

-- Limits: 64 kept receipts per add-on, 16 add-ons; never a silent drop.
local function book(prefix, size, state)
    local entries = {}
    for index = 1, size do
        entries[prefix .. index] = { state = state, person = mate.id, serial = index, toPerson = { "Base.Nails" }, toPlayer = {} }
    end
    return entries
end
local full64 = { version = 1, serial = 100, books = { ["inv.one"] = book("k", 64, "committed") } }
check(Exchange.restore(full64), "64 kept receipts load")
before = mutations()
local _, limit, limitPath = one.inventory.exchange(mate.id, { receipt = "one-more", toPerson = { "Base.Bandage" } })
check(limit == "receipt_limit_reached" and limitPath == "receipt" and mutations() == before,
    "a 65th kept receipt is refused")
check(one.inventory.exchange(mate.id, { receipt = "k7", toPerson = { "Base.Nails" } }) == "k7",
    "a kept receipt still answers at the limit")
full64.books["inv.one"].k65 = { state = "committed", person = mate.id, serial = 65, toPerson = { "Base.Nails" }, toPlayer = {} }
check(not Exchange.restore(full64), "a saved book over the limit is refused")
local books16 = {}
for index = 1, 16 do books16["inv.b" .. index] = book("r", 1, "committed") end
check(Exchange.restore({ version = 1, serial = 1, books = books16 }), "16 add-on books load")
check(select(2, one.inventory.exchange(mate.id, { receipt = "new", toPerson = { "Base.Bandage" } })) == "receipt_limit_reached",
    "a 17th add-on with receipts is refused")
check(Exchange.restore({ version = 1, serial = 40, books = { ["inv.one"] = book("rb", 16, "rolled_back") } }),
    "16 rolled-back receipts load")
check(one.inventory.exchange(mate.id, { receipt = "fresh", toPerson = { "Base.Bandage" } }) == "fresh"
    and one.inventory.status("rb1") == "rolled_back", "a committed receipt drops no rolled-back one")
P.capacity = #P.items
check(select(2, one.inventory.exchange(mate.id, { receipt = "rb17", toPlayer = { "Base.Saw" } })) == "inventory_full"
    and one.inventory.status("rb17") == "rolled_back" and one.inventory.status("rb1") == "unknown"
    and one.inventory.status("rb2") == "rolled_back" and one.inventory.status("fresh") == "committed",
    "a 17th rolled-back receipt drops the oldest rolled-back one only")
P.capacity = 8

-- An unreadable book fails closed until a readable one loads.
local damaged = { version = 1, serial = 5, books = { ["inv.one"] = { x = { state = "pending", person = mate.id,
    serial = 1, toPerson = { "Base.Nails" }, toPlayer = {} } } } }
check(not Exchange.restore(damaged), "a pending receipt without recovery is refused")
damaged.books["inv.one"].x = { state = "rolled_back", person = mate.id, serial = 1, toPerson = { "Base.Nails" },
    toPlayer = {}, recoveries = { "lf-trade:1:1" } }
check(not Exchange.restore(damaged), "a rolled-back receipt with recovery is refused")
check(select(2, one.inventory.exchange(mate.id, { receipt = "after", toPlayer = { "Base.Saw" } })) == "api_unavailable"
    and one.inventory.status("fresh") == "unknown", "no exchange runs while the book is unreadable")
check(Exchange.restore(nil) and one.inventory.exchange(mate.id, { receipt = "after", toPlayer = { "Base.Saw" } }) == "after",
    "a readable book clears the block")

-- A disabled surface refuses.
for _, candidate in ipairs(Host.ordered()) do
    if candidate.id == "inv.two" then Host.disable(candidate, "inventory", "test") end
end
check(select(2, two.inventory.list(mate.id)) == "api_unavailable"
    and select(2, two.inventory.exchange(mate.id, { receipt = "x", toPerson = { "Base.Bandage" } })) == "api_unavailable",
    "a disabled add-on cannot exchange")

SC_TEST_REPORT = "API_INVENTORY_PASS checks=" .. tostring(checks)
