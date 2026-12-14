-- SPDX-License-Identifier: MIT
-- Real Downtime + Supervisor, with deterministic furniture and route adapters.
local SC, D, S = LivingFellows, LivingFellows.Downtime, LivingFellows.ActionSupervisor
local U, checks, routes, cancelled = SC.GameplayUtil, 0, {}, 0
local _, _, _, begin, _, _, _, _, _, _, _, stateFor = D._furnitureForTests()
local quiet = { snapshot = { indoors=true, threatCount=0, immediateCount=0 } }
local function check(value, message)
    checks = checks + 1
    assert(value, "downtime seat route " .. checks .. ": " .. message)
end
U.distance = function(first, second)
    return math.sqrt((first.x-second.x)^2+(first.y-second.y)^2)
end
U.movingBlocker = function() return nil end
U.stableHash = function() return 1 end
U.directInteractionAccess = function(actor, object)
    return actor.access == true, {object.useSquare}, "approaching"
end
local originalMove = U.move
U.move = function(actor, mode, intent)
    if intent.action == "sit" or intent.action == "rest_bed" then
        actor.entryCalls = (actor.entryCalls or 0) + 1
        actor.routeDuringEntry = routes[actor]
    end
    return originalMove(actor, mode, intent)
end
SC.NativeActions.seatingStatus = function(actor) return actor.seatState or "standing" end
SC.NativeActions.furnitureStatus = function(actor)
    return actor.entered and "entered" or "entering"
end
SC.NativeActions.leaveSeating = function(actor)
    actor.seatState, actor.entered = "standing", false
    actor.leaveCalls = (actor.leaveCalls or 0) + 1
    return true
end
SC.Navigation = {
    peek = function(actor) return routes[actor] end,
    cancel = function(actor)
        if actor.rejectRouteCancel then return false, "test_route_cancel_rejected" end
        cancelled, routes[actor] = cancelled+1, nil
        return true
    end,
    requestAny = function(actor, targets, _, intent)
        if routes[actor] == nil then
            routes[actor] = { goalAction=intent.action, goalSquare=targets[1],
                actionTokenSerial=intent.supervisorToken.serial,
                lastApproachRequest={goal=targets[1],intent=intent},
                nativeLease={ultimateGoal=targets[1],supervisorToken=intent.supervisorToken} }
        end
        return true, actor.exactArrival and "arrived" or "native_path_owned"
    end,
}
local function start(id)
    SC_READING_CLOCK = SC_READING_CLOCK + 10000
    local actor = SC_READING_ACTOR("seat:"..id)
    local object = {x=11,y=10,z=0,useSquare={x=11,y=10,z=0}}
    local activity = {kind="sit",object=object,square=object,fact={activity="sit"}}
    local okay, why = begin(actor,stateFor(actor),activity,actor.commands,SC_READING_CLOCK)
    check(okay and activity.approaching and routes[actor] ~= nil,
        "a real supervised furniture activity starts its owned approach: "..tostring(why))
    return actor, activity
end

local actor, activity = start("access")
local originalRoute, before = routes[actor], cancelled
D.update(actor,nil,quiet,"sit")
check(routes[actor] == originalRoute and cancelled == before and actor.entryCalls == nil,
    "an unfinished approach keeps its live route and does not enter furniture")
actor.access = true
D.update(actor,nil,quiet,"sit")
check(routes[actor] == nil and cancelled == before+1 and actor.entryCalls == 1
        and actor.routeDuringEntry == nil and activity.approaching == nil,
    "physical furniture access retires the old exact-tile lease before native chair entry")
actor.entered, actor.seatState = true, "furniture"
D.update(actor,nil,quiet,"sit")
check(S.current(actor) and S.current(actor).phase == "waiting"
        and D.peek(actor).active == activity and routes[actor] == nil,
    "a fully entered chair waits under its controller without any leftover approach")
local player = SC_READING_ACTOR("seat:player")
player.x = actor.x + 1
actor.commands.order, actor.commands.commandSerial = "follow", actor.commands.commandSerial+1
local _, why = D.update(actor,player,quiet)
check(why == "cancelled_for_order" and D.peek(actor).active == nil
        and S.current(actor) == nil and actor.seatState == "standing"
        and actor.commands.order == "follow" and cancelled == before+1,
    "public update accepts a newer Follow order, releases the chair and keeps no obsolete route")

-- A pre-fix runtime can already have entered while its approach remains.
actor, activity = start("legacy_wait")
activity.approaching, activity.actionAccepted, activity.startedAt = nil, true, SC_READING_CLOCK
before = cancelled
D.cancel(actor,"new_player_order")
check(routes[actor] == nil and cancelled == before+1 and S.current(actor) == nil,
    "cancelling an already-entered legacy activity still retires its exact owned chair route")

-- A newer route/owner must survive old furniture cleanup, including when the
-- old controller still says it was approaching.
for _, kind in ipairs({"follow","new_token","new_object","foreign_lease","unidentified"}) do
    actor, activity = start(kind)
    local route = routes[actor]
    if kind == "follow" then route.goalAction = "follow_formation"
    elseif kind == "new_token" then route.lastApproachRequest.intent.supervisorToken = {}
    elseif kind == "new_object" then route.lastApproachRequest.intent.object = {}
    elseif kind == "foreign_lease" then route.nativeLease.supervisorToken = {}
    elseif kind == "unidentified" then route.lastApproachRequest = nil end
    before = cancelled
    local okay = D.cancel(actor,"old_activity_cleanup")
    check(okay and routes[actor] == route and cancelled == before,
        "old furniture cleanup preserves a "..kind.." route")
    routes[actor] = nil
end

actor, activity = start("exact_arrival")
actor.exactArrival = true
before = cancelled
D.update(actor,nil,quiet,"sit")
check(routes[actor] == nil and cancelled == before+1 and actor.entryCalls == 1,
    "Navigation's own exact arrival retires the matching route before chair entry as well")
D.cancel(actor,"fixture_done")

actor, activity = start("cancel_rejected")
actor.access, actor.rejectRouteCancel = true, true
before = cancelled
local okay, rejected = D.update(actor,nil,quiet,"sit")
-- Since 0.27.10 a failure whose resources cannot be released yet keeps
-- Downtime as owner (true) and retries the release, so nothing else starts.
check(okay == true and rejected == "test_route_cancel_rejected" and actor.entryCalls == nil
        and routes[actor] ~= nil and cancelled == before,
    "a refused route stop cannot start a competing furniture animation")
actor.rejectRouteCancel = false
D.cancel(actor,"fixture_done")

-- A bed's first leg can be the walk to its bedroom light switch. A rest
-- cancelled on that leg (danger, an order) retires the switch route too, and
-- leaves a switch route that is not its own alone.
do
    local room, tiles = {}, {}
    local function tile(x, y)
        local key = x .. ":" .. y
        tiles[key] = tiles[key] or { x = x, y = y, z = 0, objects = {},
            getRoom = function() return room end }
        return tiles[key]
    end
    local light = { __class = "IsoLightSwitch", x = 13, y = 10, z = 0,
        useSquare = { x = 13, y = 11, z = 0 } }
    function light:isActivated() return true end
    function light:canSwitchLight() return true end
    tile(13, 10).objects[1] = light
    local priorGrid, priorObjects, priorInstance = U.gridSquare, U.squareObjects, U.instanceOf
    U.gridSquare = function(x, y) return tile(x, y) end
    U.squareObjects = function(square, visit)
        for _, object in ipairs(square.objects or {}) do
            if visit(object) == false then return end
        end
    end
    U.instanceOf = function(object, class)
        return type(object) == "table" and object.__class == class
    end
    local function lightLeg(id)
        SC_READING_CLOCK = SC_READING_CLOCK + 10000
        local sleeper = SC_READING_ACTOR("seat:" .. id)
        local bed = { x = 11, y = 10, z = 0, useSquare = { x = 11, y = 10, z = 0 },
            square = tile(11, 10) }
        local rest = { kind = "rest_bed", object = bed, square = bed,
            fact = { activity = "rest_bed" } }
        local started, why = begin(sleeper, stateFor(sleeper), rest,
            sleeper.commands, SC_READING_CLOCK)
        local leg = routes[sleeper]
        check(started and rest.approaching and rest.lightSwitch == light and leg
                and leg.goalAction == "move_to_light_switch"
                and leg.lastApproachRequest.intent.object == light,
            "a bed rest first walks to its bedroom light switch: " .. tostring(why))
        return sleeper, rest, leg
    end
    local sleeper = lightLeg("light_leg")
    before = cancelled
    local okay = D.cancel(sleeper, "danger_seen")
    check(okay and routes[sleeper] == nil and cancelled == before + 1
            and S.current(sleeper) == nil,
        "a rest cancelled on its light-switch leg retires that route")
    local leg
    sleeper, _, leg = lightLeg("light_leg_foreign")
    leg.lastApproachRequest.intent.object = {}
    before = cancelled
    okay = D.cancel(sleeper, "old_activity_cleanup")
    check(okay and routes[sleeper] == leg and cancelled == before,
        "old bed cleanup preserves a light-switch route for another switch")
    routes[sleeper] = nil
    U.gridSquare, U.squareObjects, U.instanceOf = priorGrid, priorObjects, priorInstance
end

do
    local oldBase, oldCare, oldLogistics, oldWash = SC.BaseLife, SC.NativeCareActions,
        SC.Logistics, SC.BandageWash
    local oldGrid, oldSameFloor, oldSort = U.gridSquare, U.sameFloor, U.sortByScoreDescending
    local oldInventoryItems = U.inventoryItems
    local inventoryScans, washScans, furnitureScans, libraryScans, craftScans = 0, 0, 0, 0, 0
    local rootScans, auditedItems = 0, {}
    local reader = SC_READING_ACTOR("seat:chore_probes", { SC_READING_BOOK("RootInventory") })
    local book = SC_READING_BOOK("ChoreProbe")
    local shelf = { x = reader.x, y = reader.y + 1, z = reader.z }
    local source = SC_READING_INVENTORY({ book })
    SC.BaseLife = {
        isInside = function() return true end,
        storageRows = function()
            libraryScans = libraryScans + 1
            return { { id = "shelf" } }
        end,
        resolveContainer = function() return source, shelf end,
    }
    SC.Logistics = { audit = function()
        inventoryScans = inventoryScans + 1
        return { items = auditedItems }
    end }
    SC.NativeCareActions = {
        repairCandidate = function() return { kind = "repair", score = 43 } end,
        craftCandidate = function()
            craftScans = craftScans + 1
            return { kind = "craft_supply", score = 41 }
        end,
    }
    SC.BandageWash = { inventoryEntries = function()
        washScans = washScans + 1
        return {}
    end }
    U.inventoryItems = function(inventory, limit)
        if inventory == reader.inventory then rootScans = rootScans + 1 end
        return oldInventoryItems(inventory, limit)
    end
    U.gridSquare = function() furnitureScans = furnitureScans + 1 end
    U.sameFloor = function(a, b) return a.z == b.z end
    U.sortByScoreDescending = function(rows)
        table.sort(rows, function(a, b) return a.score > b.score end)
    end
    local available, kind = D.canPerform(reader, "repair")
    check(available and kind == "repair" and inventoryScans == 1,
        "an explicit repair still uses carried inventory and returns its own candidate")
    check(washScans == 0 and furnitureScans == 0 and libraryScans == 0 and craftScans == 0,
        "probing repairs skips unrelated washing, seats, library storage and crafting")
    available, kind = D.canPerform(reader, "read")
    check(available and kind == "read" and libraryScans > 0,
        "explicit reading still falls back to an eligible camp library loan")
    check(washScans == 0 and furnitureScans == 0 and craftScans == 0,
        "explicit reading skips the unrelated chores and chair survey")
    local previousLibraryScans = libraryScans
    auditedItems = { { item = SC_READING_BOOK("NestedInventory") } }
    available, kind = D.canPerform(reader, "read")
    check(available and kind == "read" and rootScans == 0 and libraryScans == previousLibraryScans,
        "a nested audit result supplies carried books without a second inventory enumeration")
    auditedItems = nil
    available, kind = D.canPerform(reader, "read")
    check(available and kind == "read" and rootScans == 1 and libraryScans == previousLibraryScans,
        "a missing audit item list still falls back to the actor's direct inventory")
    SC.BaseLife, SC.NativeCareActions, SC.Logistics, SC.BandageWash = oldBase, oldCare,
        oldLogistics, oldWash
    U.gridSquare, U.sameFloor, U.sortByScoreDescending = oldGrid, oldSameFloor, oldSort
    U.inventoryItems = oldInventoryItems
end

do
    local furnitureKind = D._furnitureForTests()
    local oldManager, oldBase = SeatingManager, SC.BaseLife
    local oldGrid, oldObjects, oldStat = U.gridSquare, U.squareObjects, U.characterStatValue
    local oldConfig, oldMoodle, oldSort = U.config, U.moodleLevel, U.sortByScoreDescending
    local capacityChecks, occupiedChecks, tiles = 0, 0, 0
    SeatingManager = { getInstance = function()
        return { getTilePositionCount = function(_, object)
            capacityChecks = capacityChecks + 1
            return object.seats or 0
        end }
    end }
    local square = { x = 10.5, y = 10.5, z = 0, getRoom = function() return nil end }
    local decoration = { getName = function() return "Decorative Bed" end,
        getSprite = function() return { getProperties = function() return {} end } end,
        isFurnitureOccupied = function() occupiedChecks = occupiedChecks + 1 end }
    check(furnitureKind(decoration) == nil and capacityChecks == 1,
        "decorative furniture needs one native seating query to rule it out")
    local mattress = { getName = function() return "Twin Bed" end,
        getSprite = function()
            return { getSpriteGrid = function() return {} end,
                getProperties = function()
                    return { get = function(_, key) if key == "BedType" then return "goodBed" end end }
                end }
        end }
    check(furnitureKind(mattress) == "rest_bed" and capacityChecks == 1,
        "a bed with native mattress metadata does not consult chair seating capacity")

    local chair = { square = square, useSquare = square, seats = 1 }
    local reader = SC_READING_ACTOR("seat:single_chair_survey", { SC_READING_BOOK("Survey") })
    reader.square = square
    U.config = function(key)
        if key == "downtimeFurnitureSquareBudget" then return 16 end
        return oldConfig(key)
    end
    U.gridSquare = function(x, y)
        tiles = tiles + 1
        if x == reader.x and y == reader.y then return square end
        return { getRoom = square.getRoom }
    end
    U.squareObjects = function(_, visit) visit(decoration) end
    U.moodleLevel = function(_, _, fallback) return fallback end
    U.sortByScoreDescending = function(rows)
        table.sort(rows, function(a, b) return a.score > b.score end)
    end
    local available = D.canPerform(reader, "sit")
    check(not available and tiles == 16 and occupiedChecks == 0,
        "a reader with no chair scans once and skips occupancy on decoration")

    local base = { zones = { { kind = "rest", x1 = 100, x2 = 120, y1 = 100, y2 = 120, z = 0 } } }
    SC.BaseLife = { active = function() return base end, isInside = function() return true end }
    U.characterStatValue = function(_, stat, fallback)
        return stat == "FATIGUE" and 0.70 or oldStat(reader, stat, fallback)
    end
    U.squareObjects = function(tile, visit) visit(tile == square and chair or decoration) end
    tiles = 0
    local kind
    available, kind = D.canPerform(reader, "sit")
    check(available and kind == "sit" and tiles == 321 and occupiedChecks == 0,
        "a pending marked-bed survey still lets a reader look for an eligible chair")

    SeatingManager, SC.BaseLife = oldManager, oldBase
    U.gridSquare, U.squareObjects, U.characterStatValue = oldGrid, oldObjects, oldStat
    U.config, U.moodleLevel, U.sortByScoreDescending = oldConfig, oldMoodle, oldSort
end
do
    local previous, previousStarted = SC.NativeActions.rememberBedExit, SC.NativeActions.bedEntryStarted
    local reports = {}
    SC.NativeActions.rememberBedExit = function(actor, line)
        reports[#reports + 1] = { actor = actor, line = line }
    end
    local bed = {x = 11, y = 10, z = 0,
        getSprite = function() return {getName = function() return "fixture_bed" end} end}
    local sleeper = SC_READING_ACTOR("seat:bed_exit")
    local state = stateFor(sleeper)
    local _, _, _, _, _, _, _, _, fail, _, _, _, _, _, _, release = D._furnitureForTests()
    local function seen(reason, phase)
        local report = reports[#reports]
        return report and report.actor == sleeper
            and report.line:find("actor=seat:bed_exit bed=fixture_bed at=11,10,0", 1, true)
            and report.line:find("phase=" .. phase .. " reason=" .. reason, 1, true)
    end

    state.active = {kind = "rest_bed", object = bed, square = bed, approaching = true}
    check(D.cancel(sleeper, "new_order") and #reports == 0,
        "an interrupted approach never reports an exit from an unused bed")

    SC.NativeActions.bedEntryStarted = function(actor) return actor == sleeper end
    state.active = {kind = "rest_bed", object = bed, square = bed}
    local accepted, reason = fail(sleeper, state, "bed_entry_failed")
    check(not accepted and reason == "bed_entry_failed" and seen(reason, "entering"),
        "a started native entry records the exact failure before the bed pose becomes observable")
    SC.NativeActions.bedEntryStarted = previousStarted

    state.active = {kind = "rest_bed", object = bed, square = bed, furnitureEntered = true}
    accepted, reason = fail(sleeper, state, "not_tired_enough")
    check(not accepted and reason == "not_tired_enough" and seen(reason, "awake"),
        "a settled entry failing the sleep recheck retains the exact verdict")

    state.active = {kind = "rest_bed", object = bed, square = bed,
        furnitureEntered = true, sleepStarted = true}
    check(D.wakeForAlarm(sleeper) and seen("woken_by_alarm", "asleep"),
        "an alarm uses the ordinary cancellation cause for a sleeping actor")

    state.active = {kind = "rest_bed", object = bed, square = bed, furnitureEntered = true}
    D.noteNativeBedExit(sleeper, "native_bed_pose_lost")
    D.cancel(sleeper, "new_order")
    check(#reports == 4 and seen("native_bed_pose_lost", "awake"),
        "supervisor cleanup preserves the first native exit diagnosis")

    release(sleeper, {kind = "rest_bed", object = bed, square = bed, sleepStarted = true,
        preserveSeating = true}, "sleep_completed")
    check(#reports == 5 and seen("sleep_completed", "asleep"),
        "natural wake retains its reason for the later exit even if the actor stays seated")
    SC.NativeActions.rememberBedExit = previous
end

do
    local native, previousStat, previousMoodle = SC.NativeActions, U.characterStatValue, U.moodleLevel
    local previousTime, previousCharacterStat = getGameTime, CharacterStat
    local previousBedStatus, previousEntryStarted = native.bedStatus, native.bedEntryStarted
    local previousReport, previousAlign = native.rememberBedExit, native.alignSleepingBedModel
    local gameHour, reports = 100, {}
    function getGameTime()
        return {
            getWorldAgeHours = function() return gameHour end,
            getTimeOfDay = function() return gameHour % 24 end,
        }
    end
    CharacterStat = { FATIGUE = "FATIGUE" }
    U.moodleLevel = function() return 0 end
    U.characterStatValue = function(actor, stat, fallback)
        if stat == "FATIGUE" and actor.fatigue then return actor.fatigue end
        return previousStat(actor, stat, fallback)
    end
    native.bedStatus = function(actor)
        return actor.entryState or "entered", SC_READING_CLOCK, actor.entryDetail
    end
    native.bedEntryStarted = function() return true end
    native.rememberBedExit = function(_, line) reports[#reports + 1] = line end
    native.alignSleepingBedModel = function(actor)
        actor.alignmentCalls = (actor.alignmentCalls or 0) + 1
    end

    local bed = { x=11, y=10, z=0,
        getSprite=function() return { getName=function() return "fixture_sleep_bed" end } end }
    local alternate = { x=11, y=11, z=0 }
    local function nativeSleeper(id, posture)
        SC_READING_CLOCK = SC_READING_CLOCK + 1000
        local actor = SC_READING_ACTOR("sleep:" .. id)
        actor.fatigue, actor.asleep, actor.nativeSeat, actor.seatState = 0.92, false, bed, posture
        actor.sleepCalls, actor.anim = {}, {}
        function actor:isOnBed() return self.seatState == "bed" end
        function actor:isSittingOnFurniture() return self.seatState == "furniture" end
        function actor:getSitOnFurnitureObject() return self.nativeSeat end
        function actor:hasTrait() return false end
        function actor:getMoodles()
            return { getMoodleLevel = function() return 0 end }
        end
        function actor:isAsleep() return self.asleep end
        function actor:setAsleep(value)
            self.sleepCalls[#self.sleepCalls + 1] = value
            if not value or not self.rejectSleep then self.asleep = value end
        end
        function actor:setBed(object) self.sleepBed = object end
        function actor:setVariable(key, value) self.anim[key] = value end
        function actor:getStats()
            return {
                set = function(_, stat, value)
                    if stat == CharacterStat.FATIGUE then self.fatigue = value end
                end,
            }
        end
        local activity = { kind="rest_bed", object=bed, square=bed,
            actionAccepted=true, commandSerial=0, entryStartedAt=SC_READING_CLOCK,
            gameDurationHours=4, fact={activity="rest_bed"}, bedSegments={alternate} }
        stateFor(actor).active = activity
        return actor, activity
    end
    local function updateSleep(actor)
        return D.update(actor, nil, quiet, "rest_bed")
    end

    local actor, sleep = nativeSleeper("before_entry", "standing")
    actor.entryState = "entering"
    check(updateSleep(actor) and #actor.sleepCalls == 0 and D.peek(actor).active == sleep,
        "a pending native bed entry never requests sleep")
    actor.entryState, actor.entryDetail = "failed", "adjacent pillow mismatch" .. string.char(10) .. string.rep("a", 220)
    local accepted, reason = updateSleep(actor)
    local receipt = reports[#reports]
    check(not accepted and reason == "bed_entry_failed" and receipt
            and receipt:find("phase=entering reason=bed_entry_failed detail=adjacent_pillow_mismatch_", 1, true)
            and #receipt:match("detail=(.*)$") <= 180,
        "terminal native details are bounded in the existing bed exit receipt")

    actor = nativeSleeper("unowned_posture", "bed")
    actor.nativeSeat = {}
    accepted, reason = updateSleep(actor)
    check(not accepted and reason == "native_bed_pose_unverified"
            and #actor.sleepCalls == 0 and D.peek(actor).active == nil,
        "an entered status for a different bed cannot authorize sleep")

    actor = nativeSleeper("rejected_flag", "bed")
    actor.rejectSleep = true
    accepted, reason = updateSleep(actor)
    check(not accepted and reason == "native_sleep_rejected" and not actor.asleep
            and #actor.sleepCalls == 2 and actor.sleepCalls[1] == true and actor.sleepCalls[2] == false
            and D.peek(actor).active == nil,
        "an ineffective setAsleep request rolls back and releases downtime")

    actor, sleep = nativeSleeper("real_sleep", "bed")
    actor.nativeSeat = alternate
    accepted, reason = updateSleep(actor)
    check(accepted and reason == "sleeping_on_bed" and actor.asleep
            and actor.sleepBed == alternate and actor.anim.OnBedAnim == "Asleep",
        "a reserved normalized mattress segment can start verified native sleep")
    gameHour = gameHour + 1
    check(updateSleep(actor) and actor.fatigue < 0.92 and actor.alignmentCalls == 1,
        "verified sleep recovers fatigue and can align the sleeping model")
    local remaining = actor.fatigue
    actor.nativeSeat = {}
    gameHour = gameHour + 1
    accepted, reason = updateSleep(actor)
    check(not accepted and reason == "native_bed_pose_lost" and not actor.asleep
            and actor.fatigue == remaining and actor.alignmentCalls == 1
            and actor.anim.OnBedAnim == "Awake" and D.peek(actor).active == nil,
        "a lost sleeping pose wakes without granting more fatigue recovery")

    actor = nativeSleeper("seated_cot", "furniture")
    check(updateSleep(actor) and actor.asleep and not actor.anim.OnBedAnim,
        "a native cot or couch keeps the seated pose while sleeping")
    actor.asleep = false
    gameHour = gameHour + 1
    accepted, reason = updateSleep(actor)
    check(not accepted and reason == "native_sleep_ended" and actor.fatigue == 0.92
            and D.peek(actor).active == nil,
        "an early native wake releases seated rest without phantom recovery")

    actor, sleep = nativeSleeper("scheduled_wake", "bed")
    check(updateSleep(actor) and actor.asleep, "normal native sleep starts before a scheduled wake")
    gameHour = gameHour + sleep.gameDurationHours
    accepted, reason = updateSleep(actor)
    check(accepted and D.peek(actor).active == nil and not actor.asleep
            and actor.anim.OnBedAnim == "Awake" and actor.fatigue < 0.20,
        "normal sleep completes with fatigue recovery and its original wake cleanup")

    native.bedStatus, native.bedEntryStarted = previousBedStatus, previousEntryStarted
    native.rememberBedExit, native.alignSleepingBedModel = previousReport, previousAlign
    U.characterStatValue, U.moodleLevel = previousStat, previousMoodle
    getGameTime, CharacterStat = previousTime, previousCharacterStat
end

SC_TEST_REPORT = "DOWNTIME_SEAT_ROUTE_PASS checks="..checks
