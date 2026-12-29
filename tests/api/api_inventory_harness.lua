-- SPDX-License-Identifier: MIT
-- API 1.0 step Q3b through the public facade, with all calls available:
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
    function value:setID(id) self.nativeId = id end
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

-- Add-ons: two with the same API.
local one = assert(API.addon({ id = "inv.one", name = "Inventory one", version = "1", api = "1.0" }))
local two = assert(API.addon({ id = "inv.two", name = "Inventory two", version = "1", api = "1.0" }))
check(type(one.inventory) == "table", "inventory is available")
local heardOne, heardTwo = {}, {}
check(one.events.on("inventory.transferred", function(data) heardOne[#heardOne + 1] = data end)
    and two.events.on("inventory.transferred", function(data) heardTwo[#heardTwo + 1] = data end),
    "1.0 add-ons can listen to inventory.transferred")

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
local function repeated(kind, size)
    local list = {}
    for index = 1, size do list[index] = kind end
    return list
end
check(refused({ receipt = "aid", toPerson = repeated("Base.Nails", 21) }, "exchange_invalid", "toPerson"),
    "twenty-one items going to the companion are refused")
check(refused({ receipt = "aid", toPlayer = repeated("Base.Saw", 21) }, "exchange_invalid", "toPlayer"),
    "twenty-one items coming from the companion are refused")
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

-- A last recovery may finish after the rollback history is already full.
-- Querying status, retrying a receipt and exporting can each find it first.
local function completedRollback(first)
    local rows = book("old", 16, "rolled_back")
    rows.keep = { state = "committed", person = mate.id, serial = 17, toPerson = { "Base.Nails" }, toPlayer = {} }
    rows.closed = { state = "pending", person = mate.id, serial = 18, toPerson = { "Base.Nails" }, toPlayer = {},
        recoveries = { "lf-trade:closed" } }
    rows.open = { state = "pending", person = mate.id, serial = 19, toPerson = { "Base.Nails" }, toPlayer = {},
        uncertain = true }
    check(Exchange.restore({ version = 1, serial = 19, books = { ["inv.one"] = rows } }),
        "a full history accepts a receipt awaiting recovery")
    if first == "status" then
        check(one.inventory.status("closed") == "rolled_back" and one.inventory.status("old1") == "unknown",
            "reading a settled receipt trims the oldest rollback immediately")
    elseif first == "retry" then
        before = mutations()
        check(conflicts(mate.id, { receipt = "closed", toPerson = { "Base.Bandage" } })
            and one.inventory.status("old1") == "unknown", "a conflicting retry still trims a settled rollback")
    end
    local saved = Exchange.export()
    check(saved.books["inv.one"].old1 == nil and one.inventory.status("old1") == "unknown",
        "saving a settled receipt trims the oldest rollback in memory and on disk")
    check(Exchange.reset() and Exchange.restore(saved) and one.inventory.status("old2") == "rolled_back"
        and one.inventory.status("closed") == "rolled_back" and one.inventory.status("open") == "pending"
        and one.inventory.status("keep") == "committed", "a full history reloads without losing kept receipts")
end
completedRollback("save")
completedRollback("status")
completedRollback("retry")

-- Full books include both retained history and kept transactions.
local function fullReceiptSection()
    local saved = { version = 1, serial = 0, books = {} }
    for index = 1, 16 do
        local rows = {}
        saved.books["inv.b" .. index] = rows
        for n = 1, 80 do
            saved.serial = saved.serial + 1
            rows["order" .. n] = { state = n <= 16 and "rolled_back" or "committed",
                serial = saved.serial, storage = "both", person = "sc-host", toPerson = repeated("Base.Nails", 20),
                toPlayer = repeated("Base.Bandage", 20) }
        end
    end
    local scope = Exchange.saveSection
    check(Exchange.restore(saved), "all sixteen full household receipt books load")
    local copied, _, count = SC.StableValue.copyStrict(Exchange.export(),
        { maxDepth = scope.depth, maxEntries = scope.entries })
    check(copied and count == 60180 and Exchange.reset() and Exchange.restore(copied)
        and Exchange.status("inv.b16", "order80") == "committed"
        and Exchange.status("inv.b1", "order1") == "rolled_back", "full receipt books fit the real save section")
end
fullReceiptSection()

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

-- Keep inventory.list companion-only and the original companion request shape.
before = mutations()
check(refused({ receipt = "companion", toPlayer = { "Base.Saw" }, storage = "resident" },
    "exchange_invalid", "storage"), "the companion request has no storage selector")
check(conflicts(mate.id, { receipt = "after", toPlayer = { "Base.Saw" }, storage = "stash" }),
    "a stored companion receipt cannot become a household receipt")

local function maximumCompanionTrade()
    drain()
    heardOne, heardTwo = {}, {}
    P, M = inventoryOf(), inventoryOf()
    player.inventory, mate.inventory = P, M
    P.capacity, M.capacity = 20, 20
    local offered, stock = {}, {}
    for i = 1, 20 do
        offered[i] = P:AddItem(item("Base.Nails"))
        stock[i] = M:AddItem(item("Base.Bandage"))
    end
    local req = { receipt = "maximum", toPerson = repeated("Base.Nails", 20), toPlayer = repeated("Base.Bandage", 20) }
    check(one.inventory.exchange(mate.id, req) == "maximum" and #P.items == 20 and #M.items == 20,
        "a companion can exchange twenty actual items each way")
    for i = 1, 20 do
        check(holds(M, offered[i]) and holds(P, stock[i]), "each exact companion item changes owner")
    end
    local start = mutations()
    local book = Exchange.export()
    check(Exchange.reset() and Exchange.restore(book) and one.inventory.exchange(mate.id, req) == "maximum"
        and mutations() == start, "a maximum companion receipt survives reload")
    drain()
    check(#heardOne == 1 and #heardTwo == 0 and #heardOne[1].toPerson == 20 and #heardOne[1].toPlayer == 20,
        "the full companion event reaches only the owner")
end
maximumCompanionTrade()

local function householdChecks()
    local U = SC.GameplayUtil
    local group, resident, leader, record, shelf, cupboard, home, building
    local R, S, loose, spare, first, second, payment
    local owner, present, ready, danger, visible, distance, deposits, withdrawals
    local function fresh()
        Trade.reset()
        Exchange.reset()
        drain()
        heardOne, heardTwo = {}, {}
        owner, present, ready, danger, visible, distance = "inv.one", true, true, false, true, 1
        deposits, withdrawals = {}, {}
        player, resident, leader = actor("sc-host"), actor("sc-resident"), actor("sc-leader")
        P, R, S = player.inventory, resident.inventory, inventoryOf()
        group = { id = "faction-household-17-1", archetype = "barricaded_household",
            members = { { actorId = leader.id, role = "leader" }, { actorId = resident.id } },
            house = { bounds = { x1 = 10, x2 = 20, y1 = 30, y2 = 40 } } }
        record = { id = resident.id, actor = resident, factionId = group.id, recruited = false }
        local def = { getX = function() return 10 end, getX2 = function() return 20 end,
            getY = function() return 30 end, getY2 = function() return 40 end }
        building = { getDef = function() return def end }
        local function tile(x, y)
            return { x = x, y = y, z = 0, building = building, getBuilding = function(self) return self.building end }
        end
        home, player.square, resident.square = tile(12, 32), tile(13, 32), tile(13, 33)
        for _, who in ipairs({ player, resident }) do who.x, who.y = who.square.x, who.square.y end
        resident.reach = true
        cupboard = { square = home, data = {} }
        function cupboard:getContainer() return S end
        function cupboard:getModData() return self.data end
        function cupboard:hasModData() return true end
        function cupboard:isDestroyed() return self.broken == true end
        shelf = cupboard
        function home:getObjects() return { shelf } end
        function S:getType() return "crate" end
        function S:getParent() return cupboard end
        function S:isLockedToCharacter(who) return self.locked == who end
        function S:isRemoveItemAllowed(which) return self.blocked ~= which end
        U.gridSquare = function(x, y, z)
            if present and x == home.x and y == home.y and z == home.z then return home end
        end
        SC.Navigation = { interactionTargets = function(who, source, options)
            if source == cupboard and options.requireDirectAccess and who.reach then return { who.square } end
            return {}
        end }
        check(SC.HouseholdStash.choose(group, { x = 12, y = 32, z = 0, objectIndex = 0, containerType = "crate" })
            and SC.HouseholdStash.container(group) == S, "the real household shelf is chosen and tagged")
        SC.Registry.byId = function(id)
            if id == resident.id then return record end
            if id == leader.id then return { actor = leader } end
        end
        SC.Registry.isActive = function(value, id) return value == resident and id == resident.id end
        U.resolveActor = function(id) local row = SC.Registry.byId(id); return row and row.actor end
        -- The addon-households group covers the membership ledger. Here the
        -- lookup must receive this owner and this exact (non-leader) ID.
        SC.AddonGroups = { resident = function(caller, id)
            if caller == owner and id == resident.id and group.archetype == "barricaded_household" then
                return group, record, 2
            end
        end }
        SC.Factions = {
            group = function(id) if id == group.id then return group end end,
            noteTradedContainerDeposit = function(_, _, _, value) deposits[value] = true end,
            noteTradedContainerItem = function(_, _, _, value) withdrawals[value] = true end,
        }
        SC.FactionLife = { canTrade = function(which, who) return ready and which == group and who == resident end }
        SC.Senses = { snapshot = function() return { valid = true, threatCount = danger and 1 or 0,
            scanComplete = true, scanDiscoveryComplete = true, scanVisualComplete = true } end }
        U.canSee = function() return visible end
        U.distance = function() return distance end
        SC.Custody.bindPreparedPlaces(function(mark) return mark == "unfound" end)
        payment = P:AddItem(item("Base.Bandage", { stamp = "payment" }))
        loose = R:AddItem(item("Base.Nails", { stamp = "pocket" }))
        first = S:AddItem(item("Base.Nails", { stamp = "shelf-1" }))
        second = S:AddItem(item("Base.Nails", { stamp = "shelf-2" }))
        spare = S:AddItem(item("Base.Nails", { stamp = "spare" }))
    end
    local function attempts() return P.mutations + R.mutations + S.mutations + leader.inventory.mutations end
    local function request(storage, n)
        local ask = {}
        for i = 1, n or 1 do ask[i] = "Base.Nails" end
        return { receipt = "home", toPerson = { "Base.Bandage" }, toPlayer = ask, storage = storage }
    end
    local function trade(req, handle)
        return (handle or one).inventory.exchange(resident.id, req)
    end
    local function denied(req, why, label, handle)
        local start = attempts()
        local paid, reason, path = trade(req, handle)
        check(not paid and reason == why and (why ~= "exchange_invalid" or path == "storage")
            and attempts() == start and (handle or one).inventory.status("home") == "unknown",
            label .. " (" .. tostring(reason) .. ")")
    end
    local unavailable = "household_stash_unavailable"
    fresh()
    check(select(2, one.inventory.list(resident.id)) == "companion_not_found", "a resident is not listed as a companion")
    denied(request(nil), "exchange_invalid", "a resident needs an explicit choice")
    denied(request("nearby"), "exchange_invalid", "a storage typo is refused")
    denied(request("resident"), "companion_not_found", "another author cannot use this resident", two)
    group.archetype = "bandit_camp"
    denied(request("resident"), "companion_not_found", "a bandit cannot trade this way")
    group.archetype = "barricaded_household"
    ready = false
    denied(request("resident"), "companion_unavailable", "a laid-up resident cannot trade")
    ready, danger = true, true
    denied(request("both"), "danger_nearby", "a threat prevents both sources")
    danger, visible = false, false
    denied(request("stash"), "companion_too_far", "stash requires line of sight to the resident")
    visible, distance = true, 1000
    denied(request("resident"), "companion_too_far", "a distant resident cannot trade")
    distance, player.square.building = 1, {}
    denied(request("stash"), "companion_too_far", "the player must be at the resident's home")
    player.square.building, resident.square.building = building, nil
    denied(request("both"), "companion_too_far", "the resident must be at home for both")
    resident.square.building, present = building, false
    denied(request("both"), unavailable, "both requires a loaded shelf even with enough in the pocket")
    present, shelf = true, nil
    denied(request("stash"), unavailable, "a missing marked shelf never falls back to the pocket")
    shelf, cupboard.broken = cupboard, true
    denied(request("stash"), unavailable, "destroyed furniture cannot be used")
    cupboard.broken, home.building = false, {}
    denied(request("stash"), unavailable, "a marked container must be in the same building")
    home.building, cupboard.data.LF_PreparedPlace = building, "unfound"
    denied(request("stash"), unavailable, "prepared furniture is still under custody")
    cupboard.data.LF_PreparedPlace, resident.reach = nil, false
    denied(request("both"), unavailable, "a wall between both people and the shelf prevents a trade")
    player.reach, S.locked = true, resident
    denied(request("stash"), unavailable, "a locked shelf cannot supply stock")
    S.locked = player
    denied(request("both", 0), unavailable, "a locked shelf cannot receive a payment")
    S.locked, S.blocked = nil, first
    denied(request("stash"), unavailable, "the native removal rule cannot be bypassed")
    S.blocked = nil
    group.house.bounds.x2 = 21
    denied(request("both"), "companion_too_far", "the building must match the household bounds")
    group.house.bounds.x2 = 20
    denied(request("resident", 2), "items_missing", "resident never takes the rest from the shelf")
    denied(request("stash", 4), "items_missing", "stash never takes the rest from the pocket")
    denied(request("both", 5), "items_missing", "a combined shortfall takes nothing")
    loose.favorite, first.modData.LF_QuestReward, second.modData.LF_PreparedPlace, reserved[spare] = true, true, "unfound", true
    denied(request("both"), "items_missing", "favourites, rewards, prepared items and chore reservations stay")
    loose.favorite, first.modData.LF_QuestReward, second.modData.LF_PreparedPlace, reserved[spare] = nil, nil, nil, nil
    first.setID = nil
    denied(request("stash"), "exchange_failed", "a world item needs restorable native identity")

    -- A valid installed type can exceed the inventory save format. A failed
    -- transfer must never recreate an item or a part using a shortened type.
    fresh()
    local longKind = "Test." .. string.rep("x", 155)
    installed[longKind] = true
    payment.itemType = longKind
    denied({ receipt = "home", storage = "both", toPerson = { longKind }, toPlayer = { "Base.Nails" } },
        "exchange_failed", "a shortened payment type refuses the whole trade before removal")
    fresh()
    local longPart = item(longKind)
    function payment:getAllWeaponParts() return { longPart } end
    denied(request("both"), "exchange_failed", "a shortened part type refuses the whole trade before removal")
    installed[longKind] = nil
    local dataLimit = U.config("persistenceMaxItemModDataEntries")
    fresh()
    -- The data table and stamp cost two values, plus three marker values at
    -- the peak of cold reconstruction. One extra value must fail preflight.
    for i = 1, dataLimit - 4 do first.modData[i] = true end
    denied(request("stash"), "exchange_failed", "cold reconstruction needs room for all three markers")
    fresh()
    local part = item("Base.Saw", repeated("v", dataLimit - 1))
    function payment:getAllWeaponParts() return { part } end
    denied(request("both"), "exchange_failed", "a weapon part needs room for the build marker")
    fresh()
    local section = Trade.saveSection
    local entries, depth = section.entries, section.depth
    section.entries = 100
    denied(request("both", 3), "exchange_busy", "all four snapshots must fit the recovery section together")
    section.entries, section.depth = entries, 5
    denied(request("both"), "exchange_busy", "deep recovery data cannot exceed the section depth")
    section.depth = depth
    local snapshot = SC.Persistence.captureDetachedItem(first, { preserveNativeIds = true })
    local _, _, values = SC.StableValue.copyStrict(snapshot)
    -- One fewer value than the envelope, worst row, snapshot and two markers.
    section.entries = 5 + 24 + values + 1
    denied({ receipt = "home", storage = "stash", toPlayer = { "Base.Nails" } }, "exchange_busy",
        "the save budget must include both durable markers")
    section.entries = entries

    fresh()
    local sense = SC.Senses.snapshot
    SC.Senses.snapshot = function() owner = nil; return sense() end
    denied(request("both", 3), "companion_unavailable", "changed membership after selection prevents exchange")
    fresh()
    SC.Senses.snapshot = function() shelf = nil; return sense() end
    denied(request("both", 1), unavailable, "loss during selection blocks payment before withdrawing anything")
    fresh()
    SC.Senses.snapshot = function() S.locked = player; return sense() end
    denied(request("both", 0), unavailable, "a payment cannot go to a shelf locked after selection")
    fresh()
    SC.Senses.snapshot = function() resident.reach = false; return sense() end
    denied(request("both", 0), unavailable, "a payment cannot cross a newly blocked approach")
    fresh()
    SC.Senses.snapshot = function() cupboard.broken = true; return sense() end
    denied(request("stash"), unavailable, "a shelf broken during selection cannot supply goods")
    fresh()
    SC.Senses.snapshot = function() reserved[first] = true; return sense() end
    denied(request("both", 3), "items_missing", "a newly reserved shelf item stays protected")

    fresh()
    resident.square.building, shelf = nil, nil
    check(trade(request("resident")) == "home" and holds(P, loose) and holds(R, payment)
        and holds(S, first, second, spare) and leader.inventory.mutations == 0, "the named resident trades away from home")
    fresh()
    resident.reach, player.reach = false, true
    check(trade(request("stash")) == "home" and holds(P, first) and holds(S, payment, second, spare)
        and holds(R, loose), "player reach alone permits a stash-only trade")
    fresh()
    check(trade(request("both", 3)) == "home" and holds(P, loose, first, second) and holds(S, spare, payment)
        and #P.items == 3 and #R.items == 0 and #S.items == 2, "combined withdrawal uses pocket before two shelf items")
    check(deposits[payment] and withdrawals[first] and withdrawals[second] and not withdrawals[loose],
        "only actual shelf exchanges update the theft observer")
    local saved = Exchange.export()
    local entry = saved.books[owner].home
    check(entry.storage == "both" and Exchange.reset() and Exchange.restore(saved), "the receipt keeps its chosen storage")
    local start = attempts()
    present, owner = false, nil
    check(trade(request("both", 3)) == "home" and attempts() == start, "cold replay needs no shelf or present resident")
    check(select(2, trade(request("stash", 3))) == "receipt_conflict" and attempts() == start,
        "different storage conflicts even on cold replay")
    drain()
    check(#heardOne == 1 and #heardTwo == 0 and heardOne[1].id == resident.id and #heardOne[1].toPlayer == 3
        and heardOne[1].toPerson[1] == "Base.Bandage", "the owner alone hears one complete household exchange")
    entry.storage = "random"
    check(not Exchange.restore(saved), "invalid saved storage cannot erase the receipt book silently")

    local function original()
        return holds(P, payment) and holds(R, loose) and holds(S, first, second, spare)
            and #P.items == 1 and #R.items == 1 and #S.items == 3
    end
    local function rolled(label, fault, why)
        fresh()
        fault()
        local result, reason = trade(request("both", 3))
        drain()
        check(not result and reason == (why or "exchange_failed") and original() and #heardOne == 0
            and one.inventory.status("home") == "rolled_back" and Trade.pendingRecoveryCount() == 0, label)
    end
    rolled("refused resident removal restores the payment", function() R.refuseRemove = loose end)
    rolled("refused shelf removal restores both sources", function() S.refuseRemove = second end)
    rolled("a late native removal veto restores the first two owners", function()
        SC.Senses.snapshot = function() S.blocked = second; return sense() end
    end, unavailable)
    rolled("failed shelf payment restores all three owners", function() S.throwAfterAdd = payment end)
    rolled("failed player insertion restores both withdrawals", function() P.throwAfterAdd = second end)
    rolled("a full stash cannot redirect payment", function() S.capacity = 1 end, "inventory_full")
    rolled("a full player restores both sources", function() P.capacity = 1 end, "inventory_full")

    local function pending(where)
        fresh()
        local dest = where == "payment" and S or P
        local stuck = where == "payment" and payment or where == "resident" and loose or second
        dest.throwAfterAdd, dest.refuseRemove = stuck, stuck
        local req = request("both", 3)
        check(select(2, trade(req)) == "pending" and one.inventory.status("home") == "pending" and holds(dest, stuck),
            where .. " rollback failure retains tested identity")
        local journal, book = Trade.export(), Exchange.export()
        local row = journal.entries[1]
        local which = where == "payment" and row.destinationOwner or row.sourceOwner
        check(#journal.entries == 1 and row.exchangeKind == "household" and row.factionId == group.id
            and row.recoveryId == stuck.modData.LF_TradeRecoveryId and book.books[owner].home.recoveries[1] == row.recoveryId
            and (where == "resident" and which.id == resident.id or where ~= "resident" and which.kind == "stash"
            and which.stashId == group.stash.identity and row.itemState.roots[1].nativeId == stuck.nativeId),
            where .. " recovery binds its original owner")
        Trade.reset()
        Exchange.reset()
        check(Trade.restore(journal) and Exchange.restore(book) and one.inventory.status("home") == "pending",
            where .. " recovery is readable after reload")
        local beforeRetry = attempts()
        local other = request("resident", 0)
        other.receipt = "second"
        check(select(2, trade(req)) == "pending" and select(2, trade(request("stash", 3))) == "receipt_conflict"
            and select(2, trade(other)) == "exchange_busy" and attempts() == beforeRetry, where .. " pending blocks a second trade")
        dest.refuseRemove = nil
        if where ~= "resident" then
            present = false
            check(not Trade.recoverPending(player, 8, true) and holds(dest, stuck), where .. " recovery waits for unloaded furniture")
            present = true
        end
        check(Trade.recoverPending(player, 8, true) and original() and one.inventory.status("home") == "rolled_back"
            and not stuck.modData.LF_TradeRecoveryId, where .. " recovery settles only at the original owner")
        -- Returning objects can change the shelf order.
        check(trade(req) == "home" and holds(S, payment) and holds(P, loose)
            and #P.items == 3 and #S.items == 2 and #R.items == 0,
            where .. " compensated exchange can be requested once more")
    end
    pending("payment")
    pending("resident")
    pending("stash")

    fresh()
    local attach = S.AddItem
    function S:AddItem(value)
        local result = attach(self, value)
        if value == payment then present = false end
        return result
    end
    check(select(2, trade(request("both", 0))) == "pending" and holds(S, payment)
        and one.inventory.status("home") == "pending", "a missing holder after payment cannot commit")
    present, shelf = true, nil
    check(not Trade.recoverPending(player, 1, true) and #P.items == 0 and holds(S, payment)
        and one.inventory.status("home") == "pending", "a missing shelf can still contain the payment")
    shelf = cupboard
    check(Trade.recoverPending(player, 1, true) and one.inventory.status("home") == "rolled_back" and original(),
        "a hidden payment is returned once the holder reloads")

    local function lostPaymentShelf(reload)
        fresh()
        local remove, key = P.Remove, payment.nativeId
        function P:Remove(value)
            local result = remove(self, value)
            if value == payment then shelf = nil end
            return result
        end
        check(select(2, trade(request("stash", 0))) == "pending" and #P.items == 0 and payment.container == nil,
            "the shelf vanished between payment removal and insertion")
        local journal = Trade.export()
        check(#journal.entries == 1 and journal.entries[1].detachedProof
            and journal.entries[1].destinationOwner.kind == "stash", "the payment was proved detached")
        if reload then
            local book = Exchange.export()
            check(Trade.reset() and Exchange.reset() and Trade.restore(journal) and Exchange.restore(book),
                "the detached payment survives reload")
        else
            R:AddItem(payment)
            check(not Trade.recoverPending(player, 1, true) and holds(R, payment) and #P.items == 0
                and not Trade.export().entries[1].detachedProof,
                "later possession invalidates a live payment's detachment proof")
            R:Remove(payment)
        end
        present = false
        check(not Trade.recoverPending(player, 1, true) and #P.items == 0,
            "an unloaded payment destination is still pending")
        present = true
        check(Trade.recoverPending(player, 1, true) and one.inventory.status("home") == "rolled_back",
            "a detached payment is returned when its destination no longer exists")
        local returned = P.items[1]
        check(#P.items == 1 and returned.nativeId == key and returned.modData.stamp == "payment"
            and not returned.modData.LF_TradeRecoveryId and (reload or returned == payment)
            and #S.items == 3 and #R.items == 1 and #leader.inventory.items == 0
            and not withdrawals[returned], "only the original payer receives the exact payment")
        drain()
        check(#heardOne == 0 and Trade.pendingRecoveryCount() == 0, "returning the payment never completes a sale")
    end
    lostPaymentShelf(false)
    lostPaymentShelf(true)

    local function shelfLost(destroyed)
        fresh()
        for i = 1, dataLimit - 5 do first.modData[i] = true end
        local remove = S.Remove
        function S:Remove(value)
            local result = remove(self, value)
            if destroyed then shelf = nil else present = false end
            return result
        end
        local req = { receipt = "home", storage = "stash", toPlayer = { "Base.Nails" } }
        local key = first.nativeId
        check(select(2, trade(req)) == "pending" and first.container == nil and #P.items == 1,
            "no delivery when a marked shelf vanishes after removal")
        local journal, book = Trade.export(), Exchange.export()
        local row = journal.entries[1]
        local identity = row.sourceOwner.stashId
        row.sourceOwner.stashId = "wrong-shelf"
        check(not Trade.restore(journal), "wrong saved stash identity fails closed")
        row.sourceOwner.stashId = identity
        check(row.detachedProof and row.itemState.preserveNativeIds and row.itemState.roots[1].nativeId == key
            and Trade.reset() and Exchange.reset() and Trade.restore(journal) and Exchange.restore(book),
            "a detached household item round trips with its original native ID")
        if not destroyed then
            check(not Trade.recoverPending(player, 4, true) and #leader.inventory.items == 0
                and one.inventory.status("home") == "pending", "an unloaded shelf is never treated as destroyed")
            -- A different actor with a small trade cannot spend capacity
            -- already needed by the large pending recovery for this shelf.
            local lookup, start = SC.Registry.byId, attempts()
            SC.Registry.byId = function(id)
                if id == mate.id then return { actor = mate, recruited = true } end
                return lookup(id)
            end
            section.entries = 200
            local ok, why = Trade.exchangeCompanion(mate, player, { "Base.Bandage" }, {})
            section.entries, SC.Registry.byId = entries, lookup
            check(not ok and why == "trade_recovery_capacity_exhausted" and attempts() == start,
                "existing pending snapshots consume the same save budget")
            present = true
        end
        check(Trade.recoverPending(player, 4, true) and one.inventory.status("home") == "rolled_back",
            "a detached item returns without completing the sale")
        local destination = destroyed and leader.inventory or S
        local returned = destination.items[#destination.items]
        check(returned ~= first and returned.nativeId == key and returned.modData.stamp == "shelf-1"
            and returned.modData[dataLimit - 5] and not returned.modData.LF_TradeRecoveryBuildId
            and not returned.modData.LF_TradeRecoveryId and holds(P, payment) and #P.items == 1
            and #S.items + #leader.inventory.items == 3 and #R.items == 1,
            destroyed and "destroyed shelf compensation uses a living resident" or "reloaded shelf regains exact stock")
        drain()
        check(#heardOne == 0, "emergency compensation is not a successful exchange")
    end
    shelfLost(false)
    shelfLost(true)

    local function maximumHouseholdTrade()
        fresh()
        P.capacity, R.capacity, S.capacity = 20, 20, 20
        local req = request("both", 20)
        req.toPerson = repeated("Base.Bandage", 20)
        for i = 2, 20 do P:AddItem(item("Base.Bandage", { stamp = "player" .. i })) end
        for i = 2, 10 do R:AddItem(item("Base.Nails", { stamp = "pocket" .. i })) end
        for i = 4, 10 do S:AddItem(item("Base.Nails", { stamp = "shelf" .. i })) end
        local expected = {}
        for _, inventory in ipairs({ P, R, S }) do
            for _, value in ipairs(inventory.items) do
                expected[value.modData.stamp] = { inventory = inventory, nativeId = value.nativeId }
            end
        end
        -- Fail every insertion after all forty removals, including rollback.
        local add = P.AddItem
        local function reject() return false end
        P.AddItem, R.AddItem, S.AddItem = reject, reject, reject
        check(select(2, trade(req)) == "pending" and #P.items + #R.items + #S.items == 0
            and Trade.pendingRecoveryCount() == 40, "all forty detached items are retained")
        P.AddItem, R.AddItem, S.AddItem = add, add, add
        local function copy(saved, scope)
            return SC.StableValue.copyStrict(saved, { maxDepth = scope.depth, maxEntries = scope.entries })
        end
        local journal = copy(Trade.export(), Trade.saveSection)
        local book = copy(Exchange.export(), Exchange.saveSection)
        check(journal and #journal.entries == 40 and book and #book.books[owner].home.recoveries == 40,
            "one receipt and forty journal entries fit their real save sections")
        local keys = book.books[owner].home.recoveries
        keys[41] = "lf-trade:extra"
        check(not Exchange.restore(book), "a forty-first recovery key is invalid")
        keys[41] = nil
        check(Trade.reset() and Exchange.reset() and Trade.restore(journal) and Exchange.restore(book)
            and one.inventory.status("home") == "pending", "forty recovery keys survive reload")
        check(not Trade.recoverPending(player, 39, true) and Trade.pendingRecoveryCount() == 1
            and one.inventory.status("home") == "pending", "the final missing object keeps the whole receipt pending")
        check(Trade.recoverPending(player, 1, true) and one.inventory.status("home") == "rolled_back"
            and #P.items == 20 and #R.items == 10 and #S.items == 10, "all three owners regain their full stock")
        for _, inventory in ipairs({ P, R, S }) do
            for _, value in ipairs(inventory.items) do
                local before = expected[value.modData.stamp]
                check(before and before.inventory == inventory and not value.modData.LF_TradeRecoveryId
                    and (inventory == R or before.nativeId == value.nativeId), "each original payload returns exactly once")
                expected[value.modData.stamp] = nil
            end
        end
        local missing = false
        for _ in pairs(expected) do missing = true break end
        check(not missing and trade(req) == "home" and #P.items == 20 and #S.items == 20 and #R.items == 0,
            "the full household exchange retries after verified recovery")
        for _, value in ipairs(P.items) do check(value.itemType == "Base.Nails", "the player receives only stock") end
        for _, value in ipairs(S.items) do check(value.itemType == "Base.Bandage", "the shelf receives only payment") end
        drain()
        check(#heardOne == 1 and #heardTwo == 0 and #heardOne[1].toPerson == 20 and #heardOne[1].toPlayer == 20,
            "one complete event follows recovery and a single successful exchange")
    end
    maximumHouseholdTrade()
end
householdChecks()

-- A disabled surface refuses.
for _, candidate in ipairs(Host.ordered()) do
    if candidate.id == "inv.two" then Host.disable(candidate, "inventory", "test") end
end
check(select(2, two.inventory.list(mate.id)) == "api_unavailable"
    and select(2, two.inventory.exchange(mate.id, { receipt = "x", toPerson = { "Base.Bandage" } })) == "api_unavailable",
    "a disabled add-on cannot exchange")

SC_TEST_REPORT = "API_INVENTORY_PASS checks=" .. tostring(checks)
