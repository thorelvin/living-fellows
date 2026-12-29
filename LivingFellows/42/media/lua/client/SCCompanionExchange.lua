-- SPDX-License-Identifier: MIT
-- Item exchange with a companion or an add-on's resident, with receipts an add-on
-- can repeat safely. SCTrade moves the exact objects and owns recovery; this
-- module keeps the receipt book in the world document.

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.CompanionExchange then return SC.CompanionExchange end

local Exchange = {}
SC.CompanionExchange = Exchange

local ITEMS_PER_SIDE = 20
local KEPT_PER_ADDON = 64       -- committed or pending receipts, never dropped
local ROLLED_BACK_PER_ADDON = 16 -- the oldest rolled-back receipt makes room
local BOOK_LIMIT = 16           -- add-on IDs holding receipts in one save
local RECOVERIES_PER_RECEIPT = ITEMS_PER_SIDE * 2

local books, bookCount, serial, unreadable = {}, 0, 0, false

local rules = {
    request = "must be a plain table with receipt, toPerson, toPlayer and storage for a household",
    storage = "must be resident, stash or both for a household and absent for a companion",
    receipt = "must be a Name: up to 47 lowercase letters, digits, _ or -",
    toPerson = "must list up to 20 exact item types",
    toPlayer = "must list up to 20 exact item types",
    item = "must be an item type in this game",
    empty = "must move at least one item",
    conflict = "was used for a different exchange",
    limit = "allows 64 kept receipts per add-on, and 16 add-ons with receipts, in one save",
}

-- SCTrade's reasons, folded into the public refusals.
local publicReasons = {
    exchange_items_missing = "items_missing",
    trade_actor_unavailable = "companion_unavailable",
    trade_selection_changed = "companion_unavailable",
    inventory_unavailable = "companion_unavailable",
    household_stash_unavailable = "household_stash_unavailable",
    household_stash_changed = "household_stash_unavailable",
    faction_hostile = "companion_unavailable",
    too_far_to_trade = "companion_too_far",
    line_of_sight_lost = "companion_too_far",
    danger_nearby = "danger_nearby",
    danger_check_pending = "danger_nearby",
    danger_check_unavailable = "danger_nearby",
    trade_recovery_pending = "exchange_busy",
    trade_recovery_capacity_exhausted = "exchange_busy",
    player_inventory_full = "inventory_full",
    faction_inventory_full = "inventory_full",
    player_capacity_check_unavailable = "inventory_full",
    faction_capacity_check_unavailable = "inventory_full",
}

local states = { committed = true, pending = true, rolled_back = true }
local storageChoices = { resident = true, stash = true, both = true }

local function whole(value, minimum, maximum)
    return type(value) == "number" and value >= minimum and value <= maximum and value % 1 == 0
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function addonId(value)
    return type(value) == "string" and #value >= 3 and #value <= 48
        and value:match("^[a-z0-9.%-]+$") ~= nil
end

local function itemPattern(value)
    return type(value) == "string" and #value <= 160 and value:match("^[%w_%-]+%.[%w_%-]+$") ~= nil
end

local function personId(value)
    return type(value) == "string" and #value <= 96 and string.sub(value, 1, 3) == "sc-"
end

local function installedItem(kind)
    if not itemPattern(kind) or type(getScriptManager) ~= "function" then return false end
    local okay, manager = pcall(getScriptManager)
    local found, script = SC.Call.method(okay and manager or nil, "FindItem", kind)
    return found and script ~= nil and select(2, SC.Call.method(script, "getFullName")) == kind
end

-- A dense list of at most `maximum` values, each accepted by `accept`.
local function denseList(value, maximum, convert)
    if not plain(value) then return nil end
    local size, seen = #value, 0
    if size > maximum then return nil end
    for index in pairs(value) do
        if not whole(index, 1, size) then return nil end
        seen = seen + 1
    end
    if seen ~= size then return nil end
    local copy = {}
    for index = 1, size do
        local entry = convert(value[index], index)
        if not entry then return nil, index end
        copy[index] = entry == true and value[index] or entry
    end
    return copy
end

local function copyList(list)
    local copy = {}
    for index, value in ipairs(list) do copy[index] = value end
    return copy
end

local function sameList(left, right)
    if #left ~= #right then return false end
    for index = 1, #left do
        if left[index] ~= right[index] then return false end
    end
    return true
end

local function itemList(value, path, owner)
    if value == nil then return {} end
    local list, bad = denseList(value, ITEMS_PER_SIDE, function(entry)
        if installedItem(entry) then return entry end
        if owner and SC.Notes and SC.FolkDefinition then
            return SC.Notes.reference(owner, SC.FolkDefinition.noteName(entry))
        end
    end)
    if list then
        table.sort(list)
        return list
    end
    if bad then
        return nil, path .. "[" .. bad .. "]", owner and "must be an installed item type or a ready note from this add-on"
            or rules.item
    end
    return nil, path, rules[path]
end

local function normalize(owner, request)
    if not plain(request) then return nil, "exchange_invalid", "request", rules.request end
    for field in pairs(request) do
        if field ~= "receipt" and field ~= "toPerson" and field ~= "toPlayer" and field ~= "storage" then
            return nil, "exchange_invalid", type(field) == "string" and field or "request", rules.request
        end
    end
    if not SC.StableValue.isAddonName(request.receipt) then
        return nil, "exchange_invalid", "receipt", rules.receipt
    end
    if request.storage ~= nil and not storageChoices[request.storage] then
        return nil, "exchange_invalid", "storage", rules.storage
    end
    local toPerson, path, rule = itemList(request.toPerson, "toPerson")
    if not toPerson then return nil, "exchange_invalid", path, rule end
    local toPlayer
    toPlayer, path, rule = itemList(request.toPlayer, "toPlayer", owner)
    if not toPlayer then return nil, "exchange_invalid", path, rule end
    if #toPerson + #toPlayer == 0 then return nil, "exchange_invalid", "toPerson", rules.empty end
    return { receipt = request.receipt, storage = request.storage, toPerson = toPerson, toPlayer = toPlayer }
end

-- Listing remains companion-only. Exchange supplies the add-on ID so the
-- same actor checks can admit a verified member of its own household.
local function companion(id, owner)
    local registry, utility = SC.Registry, SC.GameplayUtil
    if not registry or not registry.isValidId(id) then return nil, "companion_not_found" end
    if SC.Vehicle and SC.Vehicle.contains and SC.Vehicle.contains(id)
        or SC.Expedition and SC.Expedition.isMemberId and SC.Expedition.isMemberId(id)
        or SC.Persistence and SC.Persistence.pendingRestoreStatus and SC.Persistence.pendingRestoreStatus(id) then
        return nil, "companion_unavailable"
    end
    local record = registry.byId(id)
    if record == nil or SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return nil, "companion_not_found"
    end
    local group
    if record.recruited ~= true then
        local groups, member = SC.AddonGroups
        if owner and groups and groups.resident then group, member = groups.resident(owner, id) end
        if not group or member ~= record then return nil, "companion_not_found" end
    end
    local actor = record.actor
    if actor == nil or not registry.isActive(actor, id) or utility.isDead(actor) then
        return nil, "companion_unavailable"
    end
    if group and SC.FactionLife and not SC.FactionLife.canTrade(group, actor) then
        return nil, "companion_unavailable"
    end
    return actor, nil, group
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

-- A pending receipt is rolled back once SCTrade has closed every recovery
-- record that held its items.
local function settle(entry)
    if entry.state ~= "pending" or entry.uncertain then return end
    for _, recovery in ipairs(entry.recoveries) do
        if SC.Trade.recoveryOpen(recovery) then return end
    end
    entry.state, entry.recoveries = "rolled_back", nil
    return true
end

local function kept(book)
    local count = 0
    for _, entry in pairs(book) do
        if entry.state ~= "rolled_back" then count = count + 1 end
    end
    return count
end

local function trimRolledBack(book)
    local rolled = {}
    for receipt, entry in pairs(book) do
        if entry.state == "rolled_back" then rolled[#rolled + 1] = { receipt = receipt, serial = entry.serial } end
    end
    table.sort(rolled, function(left, right) return left.serial < right.serial end)
    for index = 1, #rolled - ROLLED_BACK_PER_ADDON do book[rolled[index].receipt] = nil end
end

local function store(owner, request, id, state, report)
    local book = books[owner]
    if not book then
        book = {}
        books[owner] = book
        bookCount = bookCount + 1
    end
    serial = serial + 1
    local entry = { state = state, person = id, storage = request.storage,
        toPerson = request.toPerson, toPlayer = request.toPlayer,
        serial = serial }
    if state == "pending" then
        if report.recoveries and #report.recoveries > 0 then
            entry.recoveries = copyList(report.recoveries)
        else
            entry.uncertain = true
        end
    end
    book[request.receipt] = entry
    trimRolledBack(book)
end

function Exchange.list(id)
    local actor, reason = companion(id)
    if not actor then return nil, reason end
    if not SC.Trade then return nil, "api_unavailable" end
    local items = SC.Trade.companionItems(actor)
    if not items then return nil, "companion_unavailable" end
    return items
end

-- Returns the receipt once committed; nil, "pending" while recovery holds
-- the items. The same receipt with the same request never moves twice.
local function outgoingItems(list)
    local copy = {}
    for index, value in ipairs(list) do
        local note = string.match(value, "^[^:]+:(.+)$")
        copy[index] = note and { note = note } or value
    end
    return copy
end

function Exchange.exchange(owner, id, request)
    if unreadable or not SC.Trade then return nil, "api_unavailable" end
    local normal, reason, path, rule = normalize(owner, request)
    if not normal then return nil, reason, path, rule end
    local book = books[owner]
    local entry = book and book[normal.receipt]
    if entry then
        if settle(entry) then trimRolledBack(book) end
        if entry.person ~= id or entry.storage ~= normal.storage or not sameList(entry.toPerson, normal.toPerson)
            or not sameList(entry.toPlayer, normal.toPlayer) then
            return nil, "receipt_conflict", "receipt", rules.conflict
        end
        if entry.state == "committed" then return normal.receipt end
        if entry.state == "pending" then return nil, "pending" end
    end
    if book and kept(book) >= KEPT_PER_ADDON or not book and bookCount >= BOOK_LIMIT then
        return nil, "receipt_limit_reached", "receipt", rules.limit
    end
    local actor, unavailable, group = companion(id, owner)
    if not actor then return nil, unavailable end
    if (group ~= nil) ~= (normal.storage ~= nil) then
        return nil, "exchange_invalid", "storage", rules.storage
    end
    local player = localPlayer()
    if not player then return nil, "api_unavailable" end
    if SC.Trade.hasPendingActor(actor) or group and SC.Trade.hasPendingFaction(group.id) then
        return nil, "exchange_busy"
    end
    local report = {}
    local okay, tradeReason
    if group then
        local function current()
            local live, _, home = companion(id, owner)
            return live == actor and home == group
        end
        okay, tradeReason = SC.Trade.exchangeHousehold(group, actor, player, normal.toPerson,
            normal.toPlayer, normal.storage, current, report)
    else
        okay, tradeReason = SC.Trade.exchangeCompanion(actor, player, normal.toPerson, normal.toPlayer, nil, report)
    end
    if okay then
        store(owner, normal, id, "committed")
        SC.Lifecycle.publishInventoryTransfer(owner, id, normal.receipt,
            copyList(normal.toPerson), outgoingItems(normal.toPlayer))
        return normal.receipt
    end
    if report.recoveries or report.uncertain then
        store(owner, normal, id, "pending", report)
        return nil, "pending"
    end
    if report.started then store(owner, normal, id, "rolled_back") end
    return nil, publicReasons[tradeReason] or "exchange_failed"
end

function Exchange.status(owner, receipt)
    local book = not unreadable and books[owner]
    local entry = book and type(receipt) == "string" and book[receipt]
    if not entry then return "unknown" end
    if settle(entry) then trimRolledBack(book) end
    return entry.state
end

function Exchange.export()
    if bookCount == 0 and serial == 0 then return nil end
    local saved = { version = 1, serial = serial, books = {} }
    for owner, book in pairs(books) do
        -- A recovery can finish without another trade or status call.
        -- Evict only old rollbacks, before copying any rows to the save.
        local changed = false
        for _, entry in pairs(book) do
            if settle(entry) then changed = true end
        end
        if changed then trimRolledBack(book) end
        local copy = {}
        for receipt, entry in pairs(book) do
            copy[receipt] = { state = entry.state, person = entry.person, serial = entry.serial, storage = entry.storage,
                toPerson = copyList(entry.toPerson), toPlayer = copyList(entry.toPlayer),
                recoveries = entry.recoveries and copyList(entry.recoveries) or nil,
                uncertain = entry.uncertain }
        end
        saved.books[owner] = copy
    end
    return saved
end

local entryFields = { state = true, person = true, serial = true, storage = true, toPerson = true, toPlayer = true,
    recoveries = true, uncertain = true }

local function readEntry(entry, top, owner)
    if not plain(entry) then return nil end
    for field in pairs(entry) do
        if not entryFields[field] then return nil end
    end
    if not states[entry.state] or not personId(entry.person) or not whole(entry.serial, 1, top) then return nil end
    if entry.storage ~= nil and not storageChoices[entry.storage] then return nil end
    local toPerson = denseList(entry.toPerson, ITEMS_PER_SIDE, itemPattern)
    local toPlayer = denseList(entry.toPlayer, ITEMS_PER_SIDE, function(value)
        if itemPattern(value) then return true end
        if not SC.StableValue.isAddonKind(value) then return false end
        local prefix = owner .. ":"
        return string.sub(value, 1, #prefix) == prefix
    end)
    if not toPerson or not toPlayer or #toPerson + #toPlayer == 0 then return nil end
    local copy = { state = entry.state, person = entry.person, serial = entry.serial, storage = entry.storage,
        toPerson = toPerson, toPlayer = toPlayer }
    if entry.state == "pending" then
        if entry.uncertain == true and entry.recoveries == nil then
            copy.uncertain = true
        else
            local recoveries = entry.uncertain == nil and denseList(entry.recoveries, RECOVERIES_PER_RECEIPT,
                function(value) return type(value) == "string" and #value <= 96
                    and string.sub(value, 1, 9) == "lf-trade:" end)
            if not recoveries or #recoveries == 0 then return nil end
            copy.recoveries = recoveries
        end
    elseif entry.uncertain ~= nil or entry.recoveries ~= nil then
        return nil
    end
    return copy
end

local function readSaved(saved)
    if not plain(saved) or saved.version ~= 1 or not whole(saved.serial, 0, 2147483647)
        or not plain(saved.books) then return nil end
    for field in pairs(saved) do
        if field ~= "version" and field ~= "serial" and field ~= "books" then return nil end
    end
    local restored, count = {}, 0
    for owner, book in pairs(saved.books) do
        count = count + 1
        if count > BOOK_LIMIT or not addonId(owner) or not plain(book) then return nil end
        local copy, keptCount, rolledCount = {}, 0, 0
        for receipt, entry in pairs(book) do
            local clean = SC.StableValue.isAddonName(receipt) and readEntry(entry, saved.serial, owner)
            if not clean then return nil end
            if clean.state == "rolled_back" then rolledCount = rolledCount + 1 else keptCount = keptCount + 1 end
            copy[receipt] = clean
        end
        if keptCount > KEPT_PER_ADDON or rolledCount > ROLLED_BACK_PER_ADDON then return nil end
        restored[owner] = copy
    end
    return restored, count, saved.serial
end

-- An unreadable book is quarantined by SCPersistence and saved back
-- unchanged; until a readable one loads, no exchange can run, so a committed
-- receipt is never mistaken for an unused one.
function Exchange.restore(saved)
    books, bookCount, serial, unreadable = {}, 0, 0, false
    if saved == nil then return true end
    local restored, count, top = readSaved(saved)
    if not restored then
        unreadable = true
        return false, "companion exchange receipts are unreadable"
    end
    books, bookCount, serial = restored, count, top
    return true
end

function Exchange.reset() return Exchange.restore(nil) end

SC.SaveSections.publish("CompanionExchange", Exchange)
return Exchange
