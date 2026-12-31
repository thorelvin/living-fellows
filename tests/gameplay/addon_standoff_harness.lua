-- SPDX-License-Identifier: MIT
-- Add-on API standoffs (0.27.471): an add-on's strangers rob the player through
-- LF's real bandit encounter, toll, allegiance, strangers and escort rules.
-- The world, the trade catalog and the faction step are stand-ins.

local SC = LivingFellows
local Standoff = SC.AddonStandoff
local checks = 0
local now, hour = 100000, 50
local known = { ["Base.TinnedBeans"] = true, ["Base.WaterBottle"] = true, ["Base.Pills"] = true,
    ["Base.Bandage"] = true, ["Base.Pistol"] = true, ["Base.BaseballBat"] = true }
local events, callbacks, lines, steps, equips, owners = {}, {}, {}, {}, 0, {}
local reach = true

local function check(condition, message)
    checks = checks + 1
    if not condition then error("addon standoff check " .. checks .. ": " .. message, 2) end
end

-- World ---------------------------------------------------------------------

local squares = {}
local function squareAt(x, y, z)
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    local key = x .. "," .. y .. "," .. z
    local square = squares[key]
    if not square then
        square = { x = x, y = y, z = z, objects = {} }
        function square:getWorldObjects()
            local objects = self.objects
            return { size = function() return #objects end, get = function(_, index) return objects[index + 1] end }
        end
        squares[key] = square
    end
    return square
end

local function container() return { items = {} } end
local function contains(box, item)
    for _, value in ipairs(box.items) do if value == item then return true end end
    return false
end
local function removeFrom(box, item)
    for index, value in ipairs(box.items) do
        if value == item then table.remove(box.items, index) return true end
    end
    return false
end

local serialItem = 0
local function newItem(fullType, category, value, name)
    serialItem = serialItem + 1
    local item = { id = "item-" .. serialItem, fullType = fullType, category = category, value = value or 2,
        name = name or fullType }
    function item:getDisplayName() return self.name end
    function item:isFavorite() return self.favorite == true end
    function item:hasModData() return true end
    function item:getWorldItem() return self.wrapper end
    return item
end

local player = { id = "player", x = 0, y = 0, z = 0, inv = container() }
function player:isAiming() return self.aiming == true end
function player:isRunning() return self.running == true end
function player:isSprinting() return false end
function player:getPrimaryHandItem() return self.primary end
function player:getSecondaryHandItem() return nil end
function player:getVehicle() return nil end

local records = {}
local function robber(id, x, y, owner)
    local actor = { id = id, x = x, y = y, z = 0, health = 100, inv = container() }
    function actor:getPrimaryHandItem() return self.primary end
    function actor:getSecondaryHandItem() return nil end
    function actor:getVehicle() return self.vehicle end
    local record = { id = id, actor = actor, recruited = false, source = owner or "mod_a", key = id,
        personStayUntil = hour + 24, name = "Robber " .. id }
    records[id] = record
    return record, actor
end

function getGameTime() return { getWorldAgeHours = function() return hour end } end
function getSpecificPlayer(slot) if slot == 0 then return player end end
function getScriptManager()
    return { FindItem = function(_, itemType) if known[itemType] then return {} end end }
end

local function sees(a, b) return not a.blind and not b.hidden end

SC.GameplayUtil = {
    config = SC.Config.get,
    nowMs = function() return now end,
    call = function(value, method, ...)
        if type(value) == "table" and type(value[method]) == "function" then return value[method](value, ...), true end
        return nil, false
    end,
    idOf = function(actor) return type(actor) == "table" and actor.id or nil end,
    isValidActor = function(actor) return actor ~= nil and not actor.dead end,
    isDead = function(actor) return actor == nil or actor.dead == true end,
    sameFloor = function(a, b) return math.floor(a.z or 0) == math.floor(b.z or 0) end,
    position = function(value) if type(value) == "table" then return value.x, value.y, value.z end end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    canSee = sees,
    squareOf = function(actor) if actor and not actor.noSquare then return squareAt(actor.x, actor.y, actor.z) end end,
    loadedSquare = function(position) return position and squareAt(position.x, position.y, position.z) end,
    gridSquare = function(x, y, z) return squareAt(x, y, z) end,
    inventory = function(actor) return actor and actor.inv end,
    inventoryItems = function(box) local list = {} for i, v in ipairs(box.items) do list[i] = v end return list end,
    itemType = function(item) return item and item.fullType end,
    itemStableId = function(item) return item and item.id end,
    instanceOf = function(item, class) return item and item.weapon == true and string.find(class, "HandWeapon") ~= nil end,
    nativeHealth = function(actor) return actor.health end,
    containerContainsIdentity = function(box, item) return box ~= nil and contains(box, item) end,
    dropItem = function(box, square, item)
        if not removeFrom(box, item) then return false end
        local wrapper = { item = item }
        function wrapper:getItem() return self.item end
        item.wrapper = wrapper
        square.objects[#square.objects + 1] = wrapper
        return true, wrapper
    end,
    worldItemPresent = function(square, wrapper)
        for _, value in ipairs(square.objects) do if value == wrapper then return true end end
        return false
    end,
    takeWorldItemVerified = function(wrapper, box, item)
        for _, square in pairs(squares) do
            for index, value in ipairs(square.objects) do
                if value == wrapper then
                    table.remove(square.objects, index)
                    box.items[#box.items + 1] = item
                    return true
                end
            end
        end
        return false
    end,
    directInteractionAccess = function() return reach, {} end,
    containerHasRoom = function() return true end,
    pendingWorldRecovery = function() return false end,
    stop = function() end,
    say = function() end,
}
SC.Registry = {
    byId = function(id) return records[id] end,
    idOf = function(actor) return actor and actor.id end,
    records = function()
        local list = {}
        for _, record in pairs(records) do list[#list + 1] = record end
        return list
    end,
}
SC.Trade = {
    playerCatalog = function(source)
        local rows = {}
        for _, item in ipairs(source.inv.items) do
            rows[#rows + 1] = { item = item, container = source.inv, type = item.fullType,
                category = item.category, value = item.value }
        end
        return rows
    end,
    usableTollSupply = function() return true end,
    canOfferHeldWeapon = function() return false end,
}
SC.Dialogue = { say = function(actor, topic) lines[#lines + 1] = { actor = actor, topic = topic } return true end }
SC.Factions = { markDiscovered = function() error("a standoff is not a camp to discover") end }
SC.AddonGroups = { firearmKind = function(itemType) if itemType == "Base.Pistol" then return "pistol" end end }
SC.People = { cancelNeutralArrival = function() end }
SC.CompanionLife = { ownsDeparture = function() return false end, ownsTurning = function() return false end }
SC.Navigation = { cancel = function() end }
SC.Combat = { equipPreferred = function() equips = equips + 1 return true end }

local function hostileTo(actor, target)
    return SC.Allegiance.isHostile({ sourceExists = true, targetExists = true,
        sourceStandoff = Standoff.phaseOf(actor), targetParty = target == player })
end
SC.FactionBehavior = {
    standoffStep = function(actor, source, scene, mode, detail)
        steps[#steps + 1] = { actor = actor, mode = mode }
        if mode == "toll" then return SC.BanditToll.update(actor, scene, source, detail) end
        return true, "step_" .. mode
    end,
    standoffThreat = function(actor, source)
        if hostileTo(actor, source) and sees(actor, source) and SC.GameplayUtil.distance(actor, source) <= 24 then
            return { actor = source, x = source.x, y = source.y, z = source.z, visible = true }
        end
    end,
}
SC.Lifecycle.on("standoff.finished", "api", function(payload, options)
    events[#events + 1] = { payload = payload, owner = options and options.owner }
end)
Standoff.bindOwnerCheck(function(owner) return owners[owner] ~= false end)

-- Helpers -------------------------------------------------------------------

local function reset()
    Standoff.reset()
    SC.PeopleStrangers.reset()
    records, squares, events, callbacks, lines, steps, equips, owners = {}, {}, {}, {}, {}, {}, 0, {}
    reach = true
    now, hour = now + 100000, 50
    player.x, player.y, player.z, player.inv = 0, 0, 0, container()
    player.aiming, player.running, player.primary, player.hidden, player.blind, player.dead =
        false, false, nil, false, false, false
end

local function stock(...)
    for _, spec in ipairs({ ... }) do
        player.inv.items[#player.inv.items + 1] = newItem(spec[1], spec[2], spec[3], spec[4])
    end
end

local function startTwo(demand, onFinished)
    local leader, leaderActor = robber("sc-r1", 20, 0)
    local _, otherActor = robber("sc-r2", 21, 1)
    local handle, reason, path = Standoff.start("mod_a", { leader.id, "sc-r2" }, demand, onFinished)
    return handle, leaderActor, otherActor, reason, path
end

local function update(actors, snapshot)
    local results = {}
    for _, actor in ipairs(actors) do
        results[#results + 1] = { Standoff.update(actor, player, nil, snapshot) }
    end
    return results
end

-- Steps in 500 ms so the gap rule never pauses the clocks.
local function run(actors, ms)
    local elapsed = 0
    while elapsed < ms do
        local step = math.min(500, ms - elapsed)
        now, elapsed = now + step, elapsed + step
        update(actors)
    end
end

local function sceneOf(handle)
    for _, record in pairs(records) do
        local saved = Standoff.savedData(record)
        if saved and saved.handle == handle then return saved end
    end
end

local function phase(actor) return Standoff.phaseOf(actor) end

local function toDemand(handle, actors)
    player.x = 12
    update(actors)
    check(phase(actors[1]) == "challenging", "a visible player inside 24 m is challenged")
    run(actors, 3000)
    check(phase(actors[1]) == "demanding", "after three seconds the leader names the demand")
    local rows = Standoff.menuRows(player)
    check(#rows == 1 and rows[1].id == handle and rows[1].name == "Robber sc-r1" and rows[1].standoff == true,
        "the menu offers the demand under the leader's name")
    return rows[1]
end

-- Refusals --------------------------------------------------------------------

do
    reset()
    robber("sc-r1", 10, 0)
    local function refused(ids, demand, expected, expectedPath)
        local handle, reason, path = Standoff.start("mod_a", ids, demand)
        return handle == nil and reason == expected and path == expectedPath
    end
    check(refused({}, { take = "toll" }, "standoff_invalid", "ids"), "no people is refused")
    check(refused({ "a", "b", "c", "d", "e" }, { take = "toll" }, "standoff_invalid", "ids"), "five people are refused")
    check(refused({ "sc-r1", "sc-r1" }, { take = "toll" }, "standoff_invalid", "ids[2]"), "the same person twice is refused")
    check(refused({ "sc-r1" }, "toll", "standoff_invalid", "demand"), "a demand must be a table")
    check(refused({ "sc-r1" }, { take = "toll", when = 1 }, "standoff_invalid", "demand"), "unknown demand fields are refused")
    check(refused({ "sc-r1" }, { take = "all" }, "standoff_invalid", "demand.take"), "take is toll or a list")
    check(refused({ "sc-r1" }, { take = { { type = "Base.Nope", count = 1 } } }, "standoff_invalid", "demand.take[1].type"),
        "an unknown item type is refused")
    check(refused({ "sc-r1" }, { take = { { type = "Base.Pills", count = 0 } } }, "standoff_invalid", "demand.take[1].count"),
        "a count of zero is refused")
    check(refused({ "sc-r1" }, { take = { { type = "Base.Pills", count = 4 }, { type = "Base.Bandage", count = 4 } } },
        "standoff_invalid", "demand.take"), "more than seven items in all are refused")
    check(refused({ "sc-r1" }, { take = "toll", seconds = 9 }, "standoff_invalid", "demand.seconds"), "nine seconds is refused")
    check(refused({ "sc-r1" }, { take = "toll", seconds = 61 }, "standoff_invalid", "demand.seconds"), "61 seconds is refused")
    check(refused({ "sc-r1" }, { take = "toll", after = "run" }, "standoff_invalid", "demand.after"), "after is leave or stay")
    check(select(2, Standoff.start("mod_a", { "sc-r1" }, { take = "toll" }, 5)) == "standoff_invalid",
        "onFinished must be a function")
    check(refused({ "sc-x" }, { take = "toll" }, "person_not_found"), "an unknown id is refused")
    robber("sc-other", 10, 1, "mod_b")
    check(refused({ "sc-other" }, { take = "toll" }, "person_not_found"), "another add-on's person is refused")
    records["sc-r1"].recruited = true
    check(refused({ "sc-r1" }, { take = "toll" }, "person_not_found"), "a companion is refused")
    records["sc-r1"].recruited = false
    records["sc-r1"].personLeaving = true
    check(refused({ "sc-r1" }, { take = "toll" }, "person_busy"), "a stranger already leaving is busy")
    records["sc-r1"].personLeaving = nil
    records["sc-r1"].actor.vehicle = {}
    check(refused({ "sc-r1" }, { take = "toll" }, "person_unavailable"), "a stranger in a car is unavailable")
    records["sc-r1"].actor.vehicle = nil
    records["sc-r1"].actor.x = 31
    check(refused({ "sc-r1" }, { take = "toll" }, "player_too_far"), "the player more than 30 m away is refused")
    records["sc-r1"].actor.x = 10
    player.dead = true
    check(refused({ "sc-r1" }, { take = "toll" }, "api_unavailable"), "a dead player cannot be robbed")
    player.dead = false
    -- Two strangers exist (one per add-on): two more may come, not three.
    check(SC.PeopleStrangers.canAdmit(1) == true and SC.PeopleStrangers.canAdmit(2) == false,
        "four add-on strangers may exist at once, all add-ons together")
end

do
    reset()
    for index = 1, 4 do robber("sc-r" .. index, 20 + index, 0) end
    local handle = Standoff.start("mod_a", { "sc-r1", "sc-r2", "sc-r3", "sc-r4" }, { take = "toll" })
    check(type(handle) == "string" and #sceneOf(handle).members == 4, "four people may rob together")
    check(sceneOf(handle).payMs == 20000 and sceneOf(handle).after == "leave",
        "with no seconds or after: twenty seconds to pay, then they leave")
end

-- The toll: start, hold fire, pay, pick up, walk off -----------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3, "Beans" }, { "Base.WaterBottle", "water", 2, "Water Bottle" })
    local handle, leader, other = startTwo({ take = "toll", seconds = 15 }, function(payload)
        callbacks[#callbacks + 1] = payload
    end)
    check(type(handle) == "string" and string.sub(handle, 1, 12) == "lf-standoff:", "the call returns a standoff handle")
    check(Standoff.status("mod_a", handle) == "pending" and Standoff.status("mod_b", handle) == nil,
        "the owner reads pending; nobody else sees it")
    check(Standoff.start("mod_a", { "sc-r1" }, { take = "toll" }) == nil
        and select(2, Standoff.start("mod_a", { "sc-r1" }, { take = "toll" })) == "person_busy",
        "a robber already in a standoff is busy")
    robber("sc-r3", 5, 0)
    check(select(2, Standoff.start("mod_a", { "sc-r3" }, { take = "toll" })) == "standoff_busy",
        "one standoff at a time")
    check(Standoff.holds(records["sc-r1"]) and Standoff.blocksLeave(records["sc-r1"]),
        "the robbers are held until the ending")
    check(Standoff.pressing(leader) and Standoff.pressing(other) and not Standoff.pressing(records["sc-r3"].actor),
        "the robbers' scene is pressing before the turning point; nobody else's")
    check(select(2, SC.PeopleStrangers.leave("mod_a", "sc-r1")) == "person_busy",
        "lf.people.leave waits for the ending")
    check(SC.PeopleStrangers.canRecruit(records["sc-r1"]) == false, "a robber cannot be recruited")
    check(select(2, SC.PeopleEscort.start("mod_a", "sc-r1", { at = { x = 1, y = 1 }, radius = 5 })) == "person_busy",
        "a robber cannot be escorted")
    check(sceneOf(handle).bandit.threatTier == "melee", "robbers without a gun ask as a melee camp")
    player.x = -10
    update({ leader, other })
    check(phase(leader) == "unaware" and steps[#steps].mode == "approach",
        "out of earshot the robbers walk up to the player")
    local row = toDemand(handle, { leader, other })
    check(lines[1].actor == leader and lines[1].topic == "faction.bandit.challenge", "the leader calls the challenge")
    check(not hostileTo(leader, player) and not SC.Allegiance.isHostile({ sourceExists = true, targetExists = true,
        sourceParty = true, targetStandoff = phase(leader) }), "both sides hold fire while the demand stands")
    check(sceneOf(handle).bandit.demand.remainingMs == 15000 and string.find(row.demand, "Beans") ~= nil,
        "the demand uses LF's own pick and the add-on's fifteen seconds")
    check(equips >= 1, "the robbers draw their weapons when they call out")
    local accepted = Standoff.respond(handle, player, "pay", row.serial)
    check(accepted == true and Standoff.status("mod_a", handle) == "paid", "paying ends it as paid")
    check(#events == 1 and events[1].owner == "mod_a" and events[1].payload.outcome == "paid"
        and #events[1].payload.people == 2 and events[1].payload.people[1] == "sc-r1",
        "standoff.finished goes to the owner with the robbers' ids")
    local items = events[1].payload.items
    check(#items == 2 and items[1].count == 1 and #player.inv.items == 0,
        "the items left the player through the drop and are listed with counts")
    check(#callbacks == 1 and callbacks[1].outcome == "paid", "onFinished hears the same ending once")
    check(Standoff.blocksLeave(records["sc-r1"]) == false and Standoff.holds(records["sc-r1"]),
        "after the ending leave is allowed while they wait to pick up")
    player.x = 30
    run({ leader, other }, 1000)
    local collected = false
    for _ = 1, 12 do
        run({ leader, other }, 500)
        if records["sc-r1"].personLeaving and records["sc-r2"].personLeaving then collected = true break end
    end
    check(collected, "once the player backs off they pick it up and walk off")
    check(#leader.inv.items + #other.inv.items == 2, "the pickup is in the robbers' own pockets")
    check(not Standoff.holds(records["sc-r1"]) and phase(leader) == nil, "walking off they are no longer held")
    Standoff.pulse()
    check(Standoff.activeCount() == 0 and Standoff.status("mod_a", handle) == "paid",
        "the scene is gone and the journal keeps the ending")
    check(#events == 1, "a pickup sends no second ending")
end

-- Exact items: what the player has of them; nothing at all is empty pockets ----

do
    reset()
    stock({ "Base.Pills", "medical", 0, "Pills" }, { "Base.Bandage", "medical", 0, "Bandage" },
        { "Base.TinnedBeans", "food", 3, "Beans" })
    local handle, leader, other = startTwo({ take = { { type = "Base.Pills", count = 2 }, { type = "Base.Bandage", count = 1 } } })
    local row = toDemand(handle, { leader, other })
    check(string.find(row.demand, "Pills") and string.find(row.demand, "Bandage") and not string.find(row.demand, "Beans"),
        "the demand names only the add-on's items the player has")
    check(Standoff.respond(handle, player, "pay", row.serial), "exact items with no trade value can be paid")
    local items = events[1].payload.items
    check(#items == 2 and #player.inv.items == 1 and player.inv.items[1].fullType == "Base.TinnedBeans",
        "only the named items were set down")
end

do
    reset()
    stock({ "Base.Pills", "medical", 0, "Pills" }, { "Base.Pills", "medical", 0, "Pills" },
        { "Base.Pills", "medical", 0, "Pills" }, { "Base.Pills", "medical", 0, "Pills" })
    player.inv.items[1].favorite = true
    local handle, leader, other = startTwo({ take = { { type = "Base.Pills", count = 2 } } })
    local row = toDemand(handle, { leader, other })
    check(Standoff.respond(handle, player, "pay", row.serial), "an exact demand can be paid")
    local items = events[1].payload.items
    check(#items == 1 and items[1].type == "Base.Pills" and items[1].count == 2 and #player.inv.items == 2,
        "they take as many as they asked for, no more")
    check(player.inv.items[1].favorite == true, "a favourite is never part of an exact demand")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3, "Beans" })
    local handle, leader, other = startTwo({ take = { { type = "Base.Pills", count = 1 } } })
    player.x = 12
    update({ leader, other })
    run({ leader, other }, 3000)
    check(Standoff.status("mod_a", handle) == "paid" and #events[1].payload.items == 0
        and lines[#lines].topic == "faction.bandit.empty", "with none of the items it is paid with nothing, LF's empty line")
    check(#player.inv.items == 1, "nothing else was taken")
end

-- Refused, time up, fought, struck --------------------------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    local row = toDemand(handle, { leader, other })
    check(Standoff.respond(handle, player, "refuse", row.serial) and Standoff.status("mod_a", handle) == "refused",
        "refusing ends it as refused")
    check(phase(leader) == "attacking" and hostileTo(leader, player), "after a refusal the robbers are hostile")
    check(SC.Allegiance.isHostile({ sourceExists = true, targetExists = true, sourceParty = true,
        targetStandoff = phase(leader) }), "and the party may fight them")
    update({ leader, other })
    check(steps[#steps].mode == "fight", "they fight the visible player")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", seconds = 10 })
    toDemand(handle, { leader, other })
    run({ leader, other }, 9500)
    check(Standoff.status("mod_a", handle) == "pending", "the add-on's ten seconds are not up yet")
    run({ leader, other }, 600)
    check(Standoff.status("mod_a", handle) == "refused" and lines[#lines].topic == "faction.bandit.refused",
        "time running out is a refusal")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    player.x = 12
    update({ leader, other })
    player.aiming, player.primary = true, { weapon = true }
    player.x = 15
    update({ leader, other })
    check(Standoff.status("mod_a", handle) == "fought", "drawing a weapon inside talking range is a fight")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    player.x = 12
    update({ leader, other })
    local stranger = { id = "sc-nobody" }
    check(Standoff.noteHit(stranger, leader, player) == false and Standoff.status("mod_a", handle) == "pending",
        "a blow from someone outside the party changes nothing")
    check(Standoff.noteHit(player, leader, player) == true and Standoff.status("mod_a", handle) == "fought",
        "the player striking a robber is a fight")
    check(Standoff.noteHit(player, leader, player) == false and #events == 1, "a second blow sends no second ending")
end

-- Fled -----------------------------------------------------------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    toDemand(handle, { leader, other })
    player.hidden = true
    run({ leader, other }, 5500)
    check(Standoff.status("mod_a", handle) == "pending", "a moment out of sight is not a flight")
    run({ leader, other }, 1000)
    check(Standoff.status("mod_a", handle) == "fled", "six seconds out of sight while they wait is a flight")
    check(records["sc-r1"].personLeaving and records["sc-r2"].personLeaving, "after a flight they walk off by default")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    local actors = { leader, other }
    toDemand(handle, actors)
    leader.blind, other.blind = true, true
    run(actors, 5000)
    other.blind = false
    update(actors)
    other.blind = true
    run(actors, 6000)
    check(Standoff.status("mod_a", handle) == "pending", "a second robber seeing the player restarts the sight clock")
    run(actors, 1)
    check(Standoff.status("mod_a", handle) == "fled", "a fresh loss of sight ends the demand")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", after = "stay" })
    player.x = 12
    update({ leader, other })
    player.hidden = true
    run({ leader, other }, 7000)
    check(Standoff.status("mod_a", handle) == "fled", "a lost challenge is a flight")
    check(not records["sc-r1"].personLeaving and phase(leader) == "attacking" and hostileTo(leader, player),
        "after = stay: they stay and attack on sight")
    player.hidden = false
    update({ leader, other })
    check(steps[#steps].mode == "fight", "the player seen again is attacked")
end

-- After a fight: lose the player, break off ---------------------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "refuse", row.serial)
    update({ leader, other })
    other.health = 30
    update({ leader, other })
    check(records["sc-r2"].personLeaving and not records["sc-r1"].personLeaving,
        "a badly hurt robber breaks off alone")
    check(phase(other) == nil and phase(leader) == "attacking", "the one breaking off is no longer a target")
    check(Standoff.pressing(leader) and not Standoff.pressing(other), "a fight in contact is pressing")
    player.hidden = true
    run({ leader }, 29000)
    check(not records["sc-r1"].personLeaving, "they look for the player a while")
    check(Standoff.pressing(leader), "the search stays pressing for 30 s")
    run({ leader }, 1500)
    check(records["sc-r1"].personLeaving, "after = leave: once they lose the player they walk off")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", after = "stay" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "refuse", row.serial)
    update({ leader, other })
    player.hidden = true
    run({ leader, other }, 31000)
    check(not records["sc-r1"].personLeaving and hostileTo(leader, player) and steps[#steps].mode ~= "fight",
        "after = stay: they hold their ground, still hostile")
    check(not Standoff.pressing(leader) and phase(leader) == "attacking",
        "holding ground with the player long gone is not pressing (needs come first)")
end

-- Paid with stay: the payer is left alone, coming back for it is a fight ----------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", after = "stay" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "pay", row.serial)
    check(not hostileTo(leader, player) and phase(leader) == "paid", "a payer is not attacked")
    check(not Standoff.pressing(leader) and Standoff.holds(records["sc-r1"]), "after paying, staying is not pressing")
    reach = false
    player.x = 26
    run({ leader, other }, 1000)
    player.x = 12.5
    run({ leader, other }, 1000)
    check(phase(leader) == "attacking" and Standoff.status("mod_a", handle) == "paid" and #events == 1,
        "coming back for the drop starts a fight, but the ending stays paid")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", after = "stay" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "pay", row.serial)
    player.x = 30
    run({ leader, other }, 7000)
    check(#leader.inv.items + #other.inv.items == 1, "after = stay: they pick up what was set down")
    check(not records["sc-r1"].personLeaving and Standoff.holds(records["sc-r1"]) and phase(leader) == "paid",
        "and stay put instead of walking off")
end

-- Interrupted --------------------------------------------------------------------

do
    reset()
    local handle, leader, other = startTwo({ take = "toll" })
    check(Standoff.stop("mod_b", handle) == false, "another add-on cannot stop it")
    check(Standoff.stop("mod_a", handle) == true and Standoff.status("mod_a", handle) == "interrupted"
        and select(2, Standoff.status("mod_a", handle)) == "standoff_stopped", "stopping before the ending is interrupted")
    check(#events == 1 and events[1].payload.reason == "standoff_stopped", "and is told once")
    check(not Standoff.holds(records["sc-r1"]) and SC.PeopleStrangers.leave("mod_a", "sc-r1") == true,
        "the robbers are ordinary strangers again")
    check(Standoff.update(leader, player, nil, nil) == nil, "a released robber is not driven by the standoff")
    check(other ~= nil, "the second robber exists")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", after = "stay" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "refuse", row.serial)
    check(Standoff.stop("mod_a", handle) == true and #events == 1 and Standoff.status("mod_a", handle) == "refused",
        "stopping after the ending calms them without a second ending")
    check(phase(leader) == nil and not hostileTo(leader, player), "released robbers are not hostile")
end

do
    reset()
    local handle, leader, other = startTwo({ take = "toll" })
    leader.dead, other.dead = true, true
    Standoff.pulse()
    check(Standoff.status("mod_a", handle) == "interrupted" and select(2, Standoff.status("mod_a", handle)) == "people_gone",
        "robbers dead before a turning point: interrupted, people_gone")
end

do
    reset()
    local handle, leader, other = startTwo({ take = "toll" })
    other.dead = true
    Standoff.pulse()
    check(Standoff.status("mod_a", handle) == "pending" and Standoff.holds(records["sc-r1"])
        and not Standoff.holds(records["sc-r2"]) and phase(other) == nil,
        "a dead robber is let go; the scene goes on with the other")
end

do
    reset()
    local handle = startTwo({ take = "toll" })
    player.dead = true
    Standoff.pulse()
    check(select(2, Standoff.status("mod_a", handle)) == "player_died", "a dead player: interrupted, player_died")
end

do
    reset()
    local handle, leader, other = startTwo({ take = "toll" })
    player.x = -20
    run({ leader, other }, 59000)
    Standoff.pulse()
    check(Standoff.status("mod_a", handle) == "pending", "they keep walking up for a minute")
    now = now + 1500
    Standoff.pulse()
    check(select(2, Standoff.status("mod_a", handle)) == "no_contact", "no contact in a minute: interrupted, no_contact")
end

do
    reset()
    local handle = startTwo({ take = "toll" })
    owners.mod_a = false
    Standoff.pulse()
    check(select(2, Standoff.status("mod_a", handle)) == "addon_missing" and #events == 0,
        "a missing add-on ends it quietly")
    owners.mod_a = nil
    local second = startTwo({ take = "toll" })
    Standoff.dropOwner("mod_a")
    check(select(2, Standoff.status("mod_a", second)) == "addon_disabled" and #events == 0 and Standoff.activeCount() == 0,
        "a disabled add-on's standoff ends quietly and lets them go")
end

-- Clocks: gaps and walkers ----------------------------------------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", seconds = 20 })
    toDemand(handle, { leader, other })
    run({ leader, other }, 1000)
    local before = sceneOf(handle).bandit.demand.remainingMs
    now = now + 10000
    update({ leader, other })
    check(sceneOf(handle).bandit.demand.remainingMs == before, "ten seconds without a step do not use up the time")
    local stepped = true
    for _ = 1, 3 do
        now = now + 400
        if Standoff.update(leader, player, nil, { threatCount = 2 }) ~= nil then stepped = false end
        Standoff.update(other, player, nil, { threatCount = 2 })
    end
    check(stepped, "walkers come first: the standoff steps aside")
    update({ leader, other })
    check(sceneOf(handle).bandit.demand.remainingMs == before, "and the clock waited while they fought")
end

-- Losing sight counts active time once for the whole group, even when
-- everyone has to deal with danger in the middle of a challenge or toll.
for _, phaseName in ipairs({ "demanding", "challenging" }) do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll", seconds = 20 })
    local actors = { leader, other }
    if phaseName == "demanding" then
        toDemand(handle, actors)
    else
        player.x = 12
        update(actors)
    end
    player.hidden = true
    run(actors, 2000)
    for i = 1, 16 do
        now = now + 500
        update(actors, i <= 8 and { threatCount = 1 } or { immediateCount = 1 })
    end
    update(actors)
    check(phase(leader) == phaseName and #events == 0, phaseName .. " sight clock waits through danger")
    local bandit = sceneOf(handle).bandit
    check(phaseName == "demanding" and bandit.demand.remainingMs == 18000
        or phaseName == "challenging" and bandit.challengeRemainingMs == 1000,
        phaseName .. " clock keeps the same active time as sight")
    now = now + 10000
    update(actors)
    run(actors, 4000)
    check(Standoff.status("mod_a", handle) == "pending", phaseName .. " excludes the gap at six active seconds")
    run(actors, 1)
    check(Standoff.status("mod_a", handle) == "fled" and #events == 1,
        phaseName .. " remembers time out of sight before danger and a gap")
end

-- Contact can resume on the exact update that would otherwise resolve
-- flight. Do not let the order of the two strangers decide the outcome.
for _, first in ipairs({ "witness", "blind" }) do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    toDemand(handle, { leader, other })
    local actors = first == "witness" and { other, leader } or { leader, other }
    leader.blind, other.blind = true, true
    run(actors, 6000)
    other.blind = false
    run(actors, 1)
    check(Standoff.status("mod_a", handle) == "pending",
        "a witness regains sight on the deciding step, first observer " .. first)
    other.blind = true
    run(actors, 6000)
    check(Standoff.status("mod_a", handle) == "pending", "the sighting buys a full new interval")
    run(actors, 1)
    check(Standoff.status("mod_a", handle) == "fled", "a later true escape still resolves")
end

for _, why in ipairs({ "another floor", "outside awareness", "dead" }) do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    toDemand(handle, { leader, other })
    leader.blind, other.blind = true, true
    run({ leader, other }, 6000)
    other.blind = false
    if why == "another floor" then other.z = 1
    elseif why == "outside awareness" then other.x = 300
    else other.dead = true end
    run({ leader }, 1)
    check(Standoff.status("mod_a", handle) == "fled", "no contact from a witness " .. why)
end

-- Save and load ------------------------------------------------------------------

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local item = player.inv.items[1]
    local handle, leader, other = startTwo({ take = "toll", seconds = 20 },
        function(result) callbacks[#callbacks + 1] = result end)
    local actors = { leader, other }
    local row = toDemand(handle, actors)
    player.hidden = true
    local save = sceneOf(handle)
    Standoff.reset()
    for _, actor in ipairs(actors) do
        local copy = Standoff.copySaved(save, "mod_a", actor.id)
        check(copy and Standoff.bindRestored(records[actor.id], copy), "bind the saved demand with the player hidden")
    end
    now = now + 30000
    update(actors)
    check(#Standoff.menuRows(player) == 0 and sceneOf(handle).bandit.demand.remainingMs == 20000,
        "no sight or toll time runs while waiting for the first restored step")
    run(actors, 6000)
    check(Standoff.status("mod_a", handle) == "pending" and sceneOf(handle).bandit.demand.remainingMs == 14000,
        "both robbers count six active seconds just once after load")
    run(actors, 1)
    check(Standoff.status("mod_a", handle) == "fled", "a hidden player can flee a restored demand without being seen again")
    run(actors, 15000)
    Standoff.pulse()
    check(#events == 1 and events[1].owner == "mod_a" and events[1].payload.handle == handle
        and events[1].payload.outcome == "fled" and #callbacks == 0, "one owner flight event and no old callback")
    check(not Standoff.respond(handle, player, "pay", row.serial) and contains(player.inv, item)
        and records[leader.id].personLeaving and records[other.id].personLeaving,
        "the expired demand takes nothing and both robbers leave")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = { { type = "Base.TinnedBeans", count = 1 } }, seconds = 30, after = "stay" })
    toDemand(handle, { leader, other })
    local first, second = Standoff.savedData(records["sc-r1"]), Standoff.savedData(records["sc-r2"])
    check(first and second and first.handle == handle and first.bandit.engagement == "demanding"
        and first.payMs == 30000 and first.after == "stay", "each robber saves the whole scene")
    Standoff.reset()
    check(Standoff.status("mod_a", handle) == nil, "a cold load starts empty")
    local copyOne = Standoff.copySaved(first, "mod_a", "sc-r1")
    local copyTwo = Standoff.copySaved(second, "mod_a", "sc-r2")
    check(copyOne and copyTwo, "valid saved rows are accepted")
    check(Standoff.bindRestored(records["sc-r1"], copyOne) and Standoff.bindRestored(records["sc-r2"], copyTwo)
        and Standoff.activeCount() == 1, "both robbers join one scene")
    check(Standoff.status("mod_a", handle) == "pending" and phase(leader) == "demanding", "the demand is still standing")
    local rows = Standoff.menuRows(player)
    check(#rows == 1 and Standoff.respond(handle, player, "pay", rows[1].serial)
        and Standoff.status("mod_a", handle) == "paid", "and can be paid after the load")
    local function bad(change, id)
        local saved = {}
        for key, value in pairs(first) do saved[key] = value end
        change(saved)
        return Standoff.copySaved(saved, "mod_a", id or "sc-r1") == nil
    end
    check(bad(function(s) s.handle = "lf-escort:1:1" end), "a foreign handle is refused")
    check(bad(function(s) s.source = "mod_b" end), "another add-on's row is refused")
    check(bad(function() end, "sc-r9"), "a row that does not list the person is refused")
    check(bad(function(s) s.payMs = 61000 end), "a pay time out of range is refused")
    check(bad(function(s) s.after = "run" end), "an unknown after is refused")
    check(bad(function(s) s.outcome = "won" end), "an unknown outcome is refused")
    check(bad(function(s) s.reason = {} end), "a reason that is not text is refused")
    check(bad(function(s) s.take = {} end), "an empty item list is refused")
    check(bad(function(s) s.bandit = { encounterSchema = 1, demandSerial = 0, engagement = "attacking",
        threatTier = "melee" } end), "a fight with no ending is refused")
    check(bad(function(s)
        local bandit = {}
        for key, value in pairs(first.bandit) do bandit[key] = value end
        local demand = {}
        for key, value in pairs(first.bandit.demand) do demand[key] = value end
        demand.remainingMs = 31000
        bandit.demand = demand
        s.bandit = bandit
    end), "a demand longer than its own pay time is refused")
end

do
    reset()
    stock({ "Base.TinnedBeans", "food", 3 })
    local handle, leader, other = startTwo({ take = "toll" })
    local row = toDemand(handle, { leader, other })
    Standoff.respond(handle, player, "refuse", row.serial)
    update({ leader, other })
    other.health = 30
    update({ leader, other })
    check(records["sc-r2"].personLeaving == true, "one robber breaks off before the save")
    local first = Standoff.savedData(records["sc-r1"])
    check(first and first.members[2].leaving == true, "the save remembers who was walking off")
    Standoff.reset()
    local copy = Standoff.copySaved(first, "mod_a", "sc-r1")
    check(copy and Standoff.bindRestored(records["sc-r1"], copy), "the leader loads back into the fight")
    local again = Standoff.copySaved(first, "mod_a", "sc-r2")
    check(again and Standoff.bindRestored(records["sc-r2"], again) and phase(other) == nil
        and not Standoff.holds(records["sc-r2"]) and phase(leader) == "attacking",
        "the one walking off is not held again after the load")
    local foreign = {}
    for key, value in pairs(first) do foreign[key] = value end
    foreign.source = "mod_b"
    local stranger = Standoff.copySaved(foreign, "mod_b", "sc-r2")
    records["sc-r2"].personLeaving, records["sc-r2"].source = nil, "mod_b"
    check(stranger ~= nil and Standoff.bindRestored(records["sc-r2"], stranger) == false
        and Standoff.status("mod_b", handle) == nil, "another add-on's row cannot join this scene")
end

-- LF's own camps keep twenty seconds -----------------------------------------------

do
    local camp = { id = "camp", archetype = "bandit_camp", lifecycle = "settled",
        members = { { key = "m1", role = "leader", actorId = "x" } },
        bandit = { encounterSchema = 1, demandSerial = 1, engagement = "demanding",
            demand = { serial = 1, remainingMs = 20001, speakerKey = "m1", label = "x", items = { { id = "a" } } } } }
    check(not SC.BanditEncounter.validate(camp), "a camp's demand still may not exceed twenty seconds")
    camp.bandit.demand.remainingMs = 20000
    check(SC.BanditEncounter.validate(camp), "twenty seconds is still valid for a camp")
    check(SC.BanditEncounter.settle(camp, "paid") == false and camp.bandit.engagement == "demanding",
        "an encounter settles only to unaware or attacking")
    check(SC.BanditEncounter.settle(camp, "attacking") == true and camp.bandit.engagement == "attacking",
        "settling to attacking starts the fight")
end

print("ADDON_STANDOFF_PASS checks=" .. checks)
