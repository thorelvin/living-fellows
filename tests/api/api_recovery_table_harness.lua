-- SPDX-License-Identifier: MIT
-- Recovery through the public reads, with no finish listeners.
-- The Markdown rows above the cases are checked by test_api_surface.py.
local SC = LivingFellows
local F, U, Host = SC.TestFixture, SC.GameplayUtil, SC.ApiHost
local People, Move, Scenes = SC.People, SC.CompanionControl, SC.AddonScenes
local Escort, Standoff, Endings = SC.PeopleEscort, SC.AddonStandoff, SC.AddonEndings
local Clear, Protect, Exchange = SC.PlaceClearing, SC.PlaceProtection, SC.CompanionExchange
local owner = "test.recovery-table"
local checks, hour = 0, 500
function require() return true end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
local player = F.actor("player", 0, 0, { className = "IsoPlayer" })
function getSpecificPlayer() return player end
function getNumActivePlayers() return 1 end
SC.Scheduler = { setEnabled = function() end }
SC.Registry.records = SC.Registry.snapshot
SC.Senses.cached = function() end
SC.Senses.snapshot = function()
    return { valid = true, time = SC_TEST_CLOCK, scanComplete = true,
        scanDiscoveryComplete = true, scanVisualComplete = true }
end
SC.Positioning = {}
LFTestSceneHold()

local function person(id, source, key, square)
    local actor = F.actor(id, square and square:getX() or 0, square and square:getY() or 0)
    local record = { id = id, actor = actor, source = source, key = key, recruited = not source,
        personStayUntil = source and 600 or nil, state = {}, runtime = {} }
    F.registry[id] = record
    return record
end
local mate = person("sc-recovery-mate")
local walker = person("sc-recovery-walker", owner, "walker")
local robber = person("sc-recovery-robber", owner, "robber")
local command = { order = "follow", commandSerial = 0 }
SC.Commands = {
    peek = function() return command end,
    peekExisting = function() return command end,
    issue = function(_, order)
        command.order, command.commandSerial = order, command.commandSerial + 1
        return true
    end,
    beginEscort = function() walker.recruited = true; return true end,
    endEscort = function() walker.recruited = false; return true end,
}
local arrived
SC.Decision = { arrivedMoveSerial = function() return arrived end, peek = function() end }
SC.CompanionLife = { ownsDeparture = function() return false end, ownsTurning = function() return false end }
SC.BanditEncounter = { settle = function() end, validate = function() return true end }
SC.BanditToll = { forgetRuntime = function() end }

local savedEndings, pendingEscort, pendingStandoff
Endings.bindHost({
    read = function() return savedEndings end,
    write = function(rows)
        savedEndings = assert(SC.StableValue.copyStrict(rows, { maxDepth = 2, maxEntries = 2000 }))
    end,
})
Endings.start()
local persistence = SC.Persistence
SC.Persistence = {
    restoreStatus = function() return true end,
    stagePeopleJournal = function() return true end,
    pendingSnapshot = function() return {} end,
    pendingHold = function(kind, id, handle)
        if id ~= owner then return end
        local row = kind == "escort" and pendingEscort or kind == "standoff" and pendingStandoff
        if row and handle == row.handle then return row, kind == "escort" and walker.id or robber.id end
    end,
}
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile) return { square = square, profile = profile } end,
    pollSpawn = function(ticket)
        local profile = ticket.profile
        local record = person(profile.id, profile.source, profile.key, ticket.square)
        assert(profile.initialize(record.actor, record))
        return record.actor
    end,
}
SC.PeopleSetup.profile = function(id, recruited, source, key)
    return { id = id, recruited = recruited, source = source, key = key }
end
SC.SpawnSafety.checkArrival = function() return true end
function getScriptManager()
    return { FindItem = function(_, name)
        if name == "Base.Bandage" then return { getFullName = function() return name end } end
    end }
end

local lf = assert(SC.API.addon({ id = owner, name = "Recovery table", version = "1", api = "1.0" }))
SC.State = { active = false }
Host.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
assert(lf.groups.define { name = "family", kind = "household", spawn = "manual",
    members = { { identity = { gender = "female" } }, { identity = { gender = "male" } } } })
assert(Host.seal())
SC.State.active = true
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function() return true end,
    unregister = function() return true end,
}, { preciseNowMs = function() return 0 end })

local function case(name, run)
    local ok, failure, trace = pcall(run)
    assert(ok, name .. " failed: " .. tostring(failure) .. "\n" .. tostring(trace))
    checks = checks + 1
end

-- | `people.spawn` | Request number | `spawn.finished`. No callback. | `people.spawnStatus(request)` or `people.find(key)` for a named person. | Pending requests, retained results and named people. A pending request can fail if the person did not make it into the save. |
case("people.spawn", function()
    local function spawn(key, x)
        local request = assert(lf.people.spawn { how = "appear", recruited = false, key = key,
            at = { x = x, y = 0, z = 0 }, identity = { gender = "female", forename = "Nora" } })
        assert(type(request) == "number" and lf.people.spawnStatus(request) == "pending")
        return request
    end
    local done = spawn("nora", 5)
    People.pulse()
    local state, id = lf.people.spawnStatus(done)
    assert(state == "spawned" and id == lf.people.find("nora"))
    local pending = spawn("ruth", 6)
    local saved = People.export()
    assert(People.reset() and People.restore(saved))
    assert(lf.people.spawnStatus(pending) == "pending")
    People.pulse()
    assert(lf.people.spawnStatus(pending) == "failed")
    local loaded, personId = lf.people.spawnStatus(done)
    assert(loaded == "spawned" and personId == id and lf.people.find("nora") == id)
end)

-- | `companions.moveTo` | Handle | `move.finished` and optional callback. | `companions.moveStatus(handle)` | Session only, including recent endings. |
case("companions.moveTo", function()
    local function start()
        command.order = "follow"
        local handle = assert(lf.companions.moveTo(mate.id, { x = 4, y = 0, z = 0 }))
        assert(type(handle) == "string" and lf.companions.moveStatus(handle) == "pending")
        return handle
    end
    local done = start()
    arrived = command.commandSerial
    Move.pulse()
    assert(lf.companions.moveStatus(done) == "arrived")
    local pending = start()
    Move.reset()
    for _, handle in ipairs({ done, pending }) do
        local state, reason = lf.companions.moveStatus(handle)
        assert(state == nil and reason == "move_not_found")
    end
    command.order = "follow"
end)

-- | `people.moveTo` | Handle | `move.finished` and optional callback. | `people.moveStatus(handle)` | The last completed destination stays. Walks, handles and callbacks end at reload. |
case("people.moveTo", function()
    local visitor = person("sc-recovery-visitor", owner, "visitor")
    local function start(x)
        local handle = assert(lf.people.moveTo(visitor.id, { x = x, y = 0, z = 0 }))
        assert(lf.people.moveStatus(handle) == "pending")
        local outcome, why = lf.companions.moveStatus(handle)
        assert(not outcome and why == "move_not_found")
        return handle
    end
    local done = start(3)
    visitor.actor.square = U.gridSquare(3, 0, 0)
    Move.pulse()
    assert(lf.people.moveStatus(done) == "arrived")
    local pending = start(4)
    Move.reset()
    for _, handle in ipairs({ done, pending }) do
        local state, reason = lf.people.moveStatus(handle)
        assert(state == nil and reason == "move_not_found")
    end
    local post = visitor.personPost
    assert(post and post.x == 3 and post.y == 0 and post.z == 0)
end)

-- | `people.playScene` | Handle | `scene.finished` and optional callback. | `people.sceneStatus(handle)` | Session only, including recent endings. |
case("people.playScene", function()
    local function start()
        local handle = assert(lf.people.playScene { people = { friend = mate.id }, beats = { { wait = 1 } } })
        assert(type(handle) == "string" and lf.people.sceneStatus(handle) == "pending")
        return handle
    end
    local done = start()
    Scenes.pulse()
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    Scenes.pulse()
    local outcome, _, beat = lf.people.sceneStatus(done)
    assert(outcome == "finished" and beat == 1)
    local pending = start()
    Scenes.reset()
    for _, handle in ipairs({ done, pending }) do
        local state, reason = lf.people.sceneStatus(handle)
        assert(state == nil and reason == "scene_not_found")
    end
end)

-- | `people.escort` | Handle | `escort.finished` and optional callback. | `people.escortStatus(handle)` | Active escort and retained endings. An active record can read `pending` while the person loads. The callback is gone. |
case("people.escort", function()
    local function start(callback)
        local target = { at = { x = 0, y = 0, z = 0 }, radius = 2 }
        local handle = assert(lf.people.escort(walker.id, target, callback))
        assert(type(handle) == "string" and lf.people.escortStatus(handle) == "pending")
        return handle
    end
    local done = start()
    Escort.pulse()
    assert(lf.people.escortStatus(done) == "arrived")
    local called = false
    local pending = start(function() called = true end)
    pendingEscort = assert(Escort.copySaved(Escort.savedData(walker), owner, walker.key))
    Escort.reset()
    Endings.reset()
    Endings.start()
    assert(lf.people.escortStatus(done) == "arrived")
    assert(lf.people.escortStatus(pending) == "pending")
    assert(Escort.bindRestored(walker, pendingEscort))
    pendingEscort = nil
    Escort.pulse()
    assert(lf.people.escortStatus(pending) == "arrived" and not called)
end)

-- | `people.standoff` | Handle | `standoff.finished` and optional callback. | `people.standoffStatus(handle)` | Active standoff and retained endings. An active record can read `pending` while the people load. The callback is gone. |
case("people.standoff", function()
    local function start(callback)
        local handle = assert(lf.people.standoff({ robber.id }, { take = "toll", after = "stay" }, callback))
        assert(type(handle) == "string" and lf.people.standoffStatus(handle) == "pending")
        return handle
    end
    local function expire(handle)
        SC_TEST_CLOCK = SC_TEST_CLOCK + 61000
        Standoff.pulse()
        local outcome, reason = lf.people.standoffStatus(handle)
        assert(outcome == "interrupted" and reason == "no_contact")
    end
    local done = start()
    expire(done)
    local called = false
    local pending = start(function() called = true end)
    pendingStandoff = assert(Standoff.copySaved(Standoff.savedData(robber), owner, robber.id))
    Standoff.reset()
    Endings.reset()
    Endings.start()
    local outcome, reason = lf.people.standoffStatus(done)
    assert(outcome == "interrupted" and reason == "no_contact")
    assert(lf.people.standoffStatus(pending) == "pending")
    assert(Standoff.bindRestored(robber, pendingStandoff))
    pendingStandoff = nil
    expire(pending)
    assert(not called)
end)

-- | `places.clear` | Handle | `clear.finished` and optional callback. | `places.clearStatus(handle)` | Session only, including recent endings and the daily count. |
case("places.clear", function()
    local function start()
        local handle = assert(lf.places.clear { x = 0, y = 0, z = 0, radius = 1 })
        assert(type(handle) == "string" and lf.places.clearStatus(handle) == "pending")
        return handle
    end
    local done = start()
    for _ = 1, 20 do Clear.pulse() end
    assert(lf.places.clearStatus(done) == "cleared")
    local pending = start()
    Clear.reset()
    for _, handle in ipairs({ done, pending }) do
        local state, reason = lf.places.clearStatus(handle)
        assert(state == nil and reason == "clear_not_found")
    end
end)

-- | `places.protect` | Handle | No event or callback. | `places.protectStatus(handle)` | Active protections and room-door holds still waiting to be released. Other endings are session only. |
case("places.protect", function()
    local square = F.makeSquare(30, 0, 0)
    function square:getBuilding() return {} end
    local bounds = { x1 = 30, y1 = 0, x2 = 31, y2 = 1, z = 0 }
    local opening = { x = 30, y = 0, z = 0, kind = "door", north = true, objectIndex = 0 }
    SC.Factions.oddballHouseAt = function()
        return { id = "recovery-house", bounds = bounds, openings = { opening } }
    end
    -- Door operations are the world boundary here. The protection record and
    -- its export, release and status run through the production provider.
    SC.DoorProtection.viewers = function() return {} end
    SC.DoorProtection.objectAt = function() return opening end
    SC.DoorProtection.protect = function() return 1, { opening } end
    SC.DoorProtection.locator = function() return opening end
    SC.DoorProtection.reconcileOwner = function() end
    local function start()
        local handle = assert(lf.places.protect { x = 30, y = 0, z = 0 })
        assert(type(handle) == "string" and lf.places.protectStatus(handle).state == "protected")
        return handle
    end
    local done = start()
    assert(lf.places.release(done))
    assert(lf.places.protectStatus(done).state == "ended")
    local active = start()
    local saved = assert(Protect.export())
    assert(Protect.reset() and Protect.restore(saved))
    local state, reason = lf.places.protectStatus(done)
    assert(state == nil and reason == "protection_not_found")
    assert(lf.places.protectStatus(active).state == "protected")
    assert(lf.places.release(active))
    assert(lf.places.protectStatus(active).state == "ended")
end)

-- | `timers.start` | `true` | `timer.finished` once to the owner, with `name` and `hoursLate`. | `timers.get(name)` returns zero if due. `timers.stop(name)` cancels even a due timer before delivery. | The deadline survives removal. Delivery waits for the owner and listener after `game.ready`. |
case("timers.start", function()
    local saved, oldData, before = {}, ModData, hour
    ModData = {
        get = function(key) return saved[key] end,
        add = function(key, value) saved[key] = value; return true end,
    }
    SC.Lifecycle.notify("persistence-after-restore")
    assert(lf.timers.start("meeting", 2))
    hour = before + 1
    SC.Lifecycle.notify("persistence-after-save")
    SC.Lifecycle.notify("persistence-after-restore")
    assert(lf.timers.get("meeting") == 1)
    hour = before + 3
    assert(lf.timers.get("meeting") == 0)
    local accepted, reason = lf.timers.start("meeting", 2)
    assert(not accepted and reason == "timer_name_taken")
    assert(lf.timers.stop("meeting"))
    local remaining, missing = lf.timers.get("meeting")
    assert(remaining == nil and missing == "timer_not_found")
    ModData, hour = oldData, before
end)

-- | `inventory.exchange` | Receipt key on commit. `nil, "pending"` while an interrupted transfer recovers. | `inventory.transferred` on a new commit. No callback or recovery event. | `inventory.status(receipt)` | Retained receipts and outstanding item recovery. |
case("inventory.exchange", function()
    SC.Persistence = persistence
    local bandage = F.item("Base.Bandage")
    function bandage:getID() return 1 end
    player.inventory:AddItem(bandage)
    local request = { receipt = "aid", toPerson = { "Base.Bandage" } }
    local receipt = assert(lf.inventory.exchange(mate.id, request))
    assert(receipt == request.receipt and lf.inventory.status(receipt) == "committed"
        and bandage.container == mate.actor.inventory)

    -- Feed a recoverable stock transfer failure at the inventory boundary.
    -- api-inventory exercises the full custody path and its save section.
    local recoveryOpen = true
    SC.Trade.exchangeCompanion = function(_, _, _, _, _, report)
        report.recoveries = { "lf-trade:recovery-test" }
        return false
    end
    SC.Trade.recoveryOpen = function() return recoveryOpen end
    local value, reason = lf.inventory.exchange(mate.id, { receipt = "later", toPlayer = { "Base.Bandage" } })
    assert(value == nil and reason == "pending" and lf.inventory.status("later") == "pending")
    local saved = assert(Exchange.export())
    assert(Exchange.reset() and Exchange.restore(saved))
    assert(lf.inventory.status(receipt) == "committed" and lf.inventory.status("later") == "pending")
    recoveryOpen = false
    assert(lf.inventory.status("later") == "rolled_back")
end)

-- The place world fixture replaces the player, clock, grid and inventory.
-- Run these cases once it is installed, on the same sealed public handle.
function LFTestRecoveryPlaces(W)
-- | `places.prepare` | `true` | Owner-only `place.found` on first sighting. No callback or event for placement or failure. | `places.prepareStatus(name)` returns `pending`, `placed`, `found` or `failed`. A failed order also gives its reason. | The order and its status are saved. Pending orders resume with placement receipts. A found order stays found. |
case("places.prepare", function()
    local order = { name = "clues", things = {
        { item = "Base.Pen", at = { x = 100, y = 100, z = 0 } },
        { item = "Base.Axe", at = { x = 101, y = 100, z = 0 } },
    } }
    assert(lf.places.prepare(order) == true and lf.places.prepareStatus("clues") == "pending")
    W.rejectWrite = function(value)
        for _, row in ipairs(value.preparedPlaces or {}) do
            if row.order.name == "clues" and #row.receipts == 2 then return true end
        end
    end
    W.pulse()
    assert(#W.things == 1 and W.things[1].item.kind == "Base.Pen")
    W.rejectWrite = nil
    W.reload()
    assert(lf.places.prepareStatus("clues") == "pending")
    W.pulse()
    assert(lf.places.prepareStatus("clues") == "placed" and #W.things == 2
        and W.things[2].item.kind == "Base.Axe", "resume without repeating the first item")
    W.reload()
    assert(lf.places.prepareStatus("clues") == "placed")
    W.player.x, W.things[1].square.visible = 94, true
    W.pulse()
    assert(lf.places.prepareStatus("clues") == "found", "recover a missed place.found")
    W.reload()
    assert(lf.places.prepareStatus("clues") == "found" and #W.things == 2)
    local house = W.house(120, 100, { "kitchen", "bedroom" })
    assert(lf.places.prepare { name = "ash", place = house.id, things = { { blood = 1, room = "bedroom" } } })
    W.square(121, 100, 0).burned = true
    for _ = 1, 4 do W.pulse() end
    local state, reason = lf.places.prepareStatus("ash")
    assert(state == "failed" and reason == "home_burned")
    W.reload()
    state, reason = lf.places.prepareStatus("ash")
    assert(state == "failed" and reason == "home_burned")
end)

-- | `groups.place` | `true` | No finish event or callback. The assignment gives a manual group a home, and its members appear later when the site is ready. | `groups.get(name)` for the assigned `home`, group state and member states. | The home assignment and group history are saved. |
case("groups.place", function()
    local house = W.house(80, 100, { "kitchen", "bedroom" })
    local function checkHome(state, first)
        local status = assert(lf.groups.get("family"))
        assert(status.state == state and status.home.x == 80 and status.home.y == 100 and status.home.z == 0)
        assert(#status.members == 2 and status.members[1].state == first and status.members[2].state == "waiting")
    end
    assert(not lf.groups.get("family").home)
    assert(lf.groups.place("family", house.id) == true)
    checkHome("waiting", "waiting")
    W.reload()
    checkHome("waiting", "waiting")

    -- Supply the household and actor at the faction boundary. The placement
    -- scheduler, creation ledger, manual home and status reads are real.
    local family
    SC.Factions.quietHome = function() return true end
    SC.Factions.placedHouseholdAt = function(square, home, addon)
        assert(addon == owner and square.x == 80)
        return { id = house.id, anchor = home, interior = { home, { x = 81, y = 100, z = 0 } },
            bounds = SC.PlaceBuildings.bounds(house.id) }
    end
    SC.Factions.placedHouseReady = function() end
    SC.Factions.createAddonGroup = function(candidate, template, spawns)
        assert(not family and candidate.id == house.id and #spawns == 2)
        family = { id = "family_record", addon = { id = template.id }, house = candidate,
            members = { { actorId = "sc-jo" }, {} }, lifecycle = "active" }
        assert(SC.AddonGroups.noteCreated(template, family))
        return family
    end
    SC.Factions.group = function(id) if family and id == family.id then return family end end
    SC.PlacedSites.pulse(W.player, W.time)
    checkHome("active", "active")
    local history = assert(SC.AddonGroups.export())
    assert(SC.AddonGroups.restore(nil))
    W.reload()
    assert(SC.AddonGroups.restore(history))
    checkHome("active", "active")
    assert(lf.groups.get("family").members[1].person == "sc-jo")
    local accepted, reason = lf.groups.place("family", house.id)
    assert(not accepted and reason == "group_already_created")
end)

assert(checks == 12, "each recovery row ran")
SC_TEST_REPORT = "API_RECOVERY_TABLE_PASS cases=" .. tostring(checks)
end
