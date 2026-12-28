-- SPDX-License-Identifier: MIT
-- Native-shaped needs, survival priority, stamina reserve and sleep speech ownership.
local SC, f = LivingFellows, LivingFellows.TestFixture
local check = f.check
local worker = f.actor("essential-needs", 2, 1, {})
f.registry[worker.id] = worker
worker.modData.SC_Order = "stay"
local player, playerHealth = f.player, f.player.body.health
local hunger, thirst = player.hunger, player.thirst
worker.hunger, worker.thirst, worker.fatigue = 0.9, 0.2, 0
local needs = SC.Needs.assess(worker, {})
check(needs.hungry and needs.hungerEmergency and needs.emergency,
    "actual carried actor stats expose urgent hunger")
local quiet = { threats = {}, allies = {}, threatCount = 0, immediateCount = 0,
    pressure = 0, closeThreatCount = 0, player = { danger = 0 } }
local commands = { recruited = true, order = "stay", commandSerial = 1 }
local healthy = { health = 100, alive = true, wounds = {}, bleedingCount = 0 }
local candidates = SC.Decision._evaluateForTests(worker, player, quiet, commands,
    healthy, needs, {}, f.clock)
check(candidates[1].kind == "needs" and candidates[1].emergency,
    "urgent food outranks ordinary orders and downtime")
local immediate = { threats = { { actor = f.zombie(3, 1, {}), visible = true } },
    threatCount = 1, immediateCount = 1, closeThreatCount = 1, pressure = 1,
    player = { danger = 0 } }
local threatened = SC.Decision._evaluateForTests(worker, player, immediate, commands,
    healthy, needs, {}, f.clock)
check(threatened[1].kind == "combat", "immediate defense interrupts a routine meal")
worker.endurance = 0.05
local readiness = SC.Combat.readiness(worker, immediate, nil, commands)
check(readiness.staminaCritical and readiness.endurance <= readiness.enduranceReserve,
    "native endurance below reserve is unavailable for sustained fighting")

local meal = f.item("Base.EssentialMeal", "Food", { hungerChange = -1 })
local spoiled = f.item("Base.EssentialSpoiledMeal", "Food", { hungerChange = -1, rotten = true })
worker.inventory:AddItem(spoiled)
worker.inventory:AddItem(meal)
local accepted, mealReason, eating
local mealRuntime = { snapshot = quiet }
for _ = 1, 12 do
    accepted, mealReason = SC.Needs.update(worker, player, mealRuntime, { expeditionMember = true })
    eating = worker.lastIntent
    if eating and eating.action == "eat_food" then break end
    f.clock = f.clock + 501
end
check(accepted and eating and eating.action == "eat_food" and eating.item == meal,
    "real needs dispatch selects its safe carried meal: " .. tostring(mealReason))
-- Complete the native consumption boundary, then let the real controller observe recovery.
worker:getStats():set(CharacterStat.HUNGER, worker.hunger + meal:getHungerChange() * eating.percentage)
worker.inventory:Remove(meal)
worker.lastIntent, f.clock = nil, f.clock + 1001
SC.Needs.update(worker, player, mealRuntime, { expeditionMember = true })
check(not SC.Needs.assess(worker, mealRuntime).hungry and worker.hunger < 0.3 and not worker.lastIntent
        and worker.inventory:contains(spoiled),
    "verified meal recovery releases needs without selecting rotten food")

f.makeSquare(60,60,0)
local empty=f.actor("empty-camp-meal",60,60,{})
empty.modData.SC_Order="base_duty";empty.hunger,empty.thirst=.8,.2
local oldInside,oldSupply=SC.BaseLife.isInside,SC.Encounter.takePlayerSupply
SC.BaseLife.isInside=function(a) return a==empty or oldInside(a) end
local searching=true
SC.Encounter.takePlayerSupply=function() return searching and "in_progress" or "missing","test search","searching" end
local emptyRuntime={snapshot=quiet}
SC.Needs.update(empty,player,emptyRuntime)
check(not SC.Needs.assess(empty,emptyRuntime).supplyMissing,"an unfinished preferred-food search is not a shortage")
searching=false
for _=1,5 do SC.Needs.update(empty,player,emptyRuntime);f.clock=f.clock+1001 end
check(SC.Needs.assess(empty,emptyRuntime).supplyMissing,"a completed empty search exposes the actual food shortage")
empty.inventory:AddItem(f.item("Base.RecoveredMeal","Food",{hungerChange=-1}))
for _=1,5 do SC.Needs.update(empty,player,emptyRuntime);f.clock=f.clock+1001 end
check(not SC.Needs.assess(empty,emptyRuntime).supplyMissing,"finding a real meal clears the supply shortage")
SC.BaseLife.isInside,SC.Encounter.takePlayerSupply=oldInside,oldSupply

worker.hunger, worker.thirst, worker.fatigue = 0.2, 0.2, 1
SC.Needs.reset(worker)
check(SC.Needs.assess(worker, {}).exhausted, "native fatigue exposes exhaustion")
local native, access, time = SC.NativeActions, SC.GameplayUtil.directInteractionAccess, getGameTime
local elapsed, baseHour = 0, getGameTime():getWorldAgeHours()
getGameTime = function() return { getWorldAgeHours = function() return baseHour + elapsed end,
    getTimeOfDay = function() return 12 end } end
function worker:setAsleep(value) self.asleep = value end
function worker:isOnBed() return self.onBed == true end
SC.NativeActions = { bedStatus = function() worker.onBed = true return "entered" end,
    seatingStatus = function() return worker.onBed and "bed" or "standing" end,
    leaveSeating = function() worker.onBed = false return true end }
local bed = { getSquare = function() return worker.square end }
SC.GameplayUtil.directInteractionAccess = function(subject, object)
    if object == bed then return true, { worker.square }, "arrived" end
    return access(subject, object)
end
local _, _, _, begin, _, _, _, _, _, _, _, stateFor = SC.Downtime._furnitureForTests()
local function sleep()
    local sleepCommands = SC.Commands.effective(worker)
    local accepted, reason = begin(worker, stateFor(worker), { kind = "rest_bed", object = bed,
        square = worker.square, lightChecked = true, fact = { activity = "rest_bed" } }, sleepCommands, f.clock)
    check(accepted, "real bed rest starts: " .. tostring(reason))
    local entered, why
    for _ = 1, 8 do
        entered, why = SC.Downtime.update(worker, player, { snapshot = quiet }, "rest_bed")
        if worker.asleep or not SC.Downtime.peek(worker).active then break end
        f.clock = f.clock + 501
    end
    check(entered and worker.asleep and why == "sleeping_on_bed", "native bed entry starts actual sleep: " .. tostring(why))
    return SC.Downtime.peek(worker).active
end
local sleeping = sleep()
local moves = worker.movementCalls or 0
local receipt = SC.Dialogue.lastSpokenAt(worker)
local said, why = SC.Dialogue.say(worker, "essential.sleep", { "Still asleep." })
check(SC.GameplayUtil.isSleeping(worker) and not said and why == "speaker_asleep"
        and SC.Dialogue.lastSpokenAt(worker) == receipt
        and (worker.movementCalls or 0) == moves,
    "owned bed sleep suppresses speech and receipts without moving the actor")
check(not SC.Banter.availableSpeaker({ actor = worker, runtime = { snapshot = quiet } },
        player, f.clock, 14), "sleep takes priority over optional conversation")
elapsed = sleeping.gameDurationHours / 2
SC.Downtime.update(worker, player, { snapshot = quiet }, "rest_bed")
check(worker.asleep and worker.fatigue > 0.1 and worker.fatigue < 0.7,
    "sleep restores fatigue gradually while retaining the same bed")
elapsed = sleeping.gameDurationHours + 0.01
SC.Downtime.update(worker, player, { snapshot = quiet }, "rest_bed")
check(not worker.asleep and worker.fatigue <= 0.1 and not SC.Downtime.peek(worker).active,
    "completed sleep wakes the actor and releases its activity")
elapsed, worker.fatigue = elapsed + 1.01, 0.85
sleep()
SC.Downtime.update(worker, player, { snapshot = immediate }, "rest_bed")
check(not worker.asleep and not SC.Downtime.peek(worker).active and not worker.onBed,
    "danger wakes the sleeper and releases the native bed posture")
SC.NativeActions, SC.GameplayUtil.directInteractionAccess, getGameTime = native, access, time

do
    local hauler = f.actor("essential-wood-rest", 60, 60, {})
    f.registry[hauler.id] = hauler
    hauler.modData.SC_Order = "base_duty"
    hauler.endurance, hauler.fatigue = 0, 0.10
    local runtime = { snapshot = quiet }
    local onGround = false
    SC.NativeActions = {
        groundStatus = function() onGround = true return "entered" end,
        seatingStatus = function() return onGround and "ground" or "standing" end,
        leaveSeating = function() onGround = false return true end,
    }
    check(SC.Downtime.update(hauler, player, runtime, "rest_floor", nil, 0.50),
        "waiting to recover keeps the worker from starting another job")
    f.clock = f.clock + 5500
    check(SC.Downtime.update(hauler, player, runtime, "rest_floor", nil, 0.50)
        and hauler.lastIntent and hauler.lastIntent.action == "sit_ground",
        "a stamina recovery request sits on the spot even outside camp with low fatigue")
    SC.Downtime.update(hauler, player, runtime)
    check(onGround and SC.Downtime.peek(hauler).active.startedAt,
        "ordinary ownership polling maintains the recovery seat")
    hauler.endurance = 0.49
    local jobFor, workUpdate = SC.BaseLife.jobFor, SC.BaseWork.update
    local workStarted = false
    SC.BaseLife.jobFor = function() return { type = "sort_floor" } end
    SC.BaseWork.update = function() workStarted = true return true end
    local held = SC.Decision._holdOwnedActivityOrPacingForTests(hauler, player,
        quiet, healthy, {}, SC.Commands.effective(hauler), {}, f.clock, runtime)
    check(held and onGround and not workStarted,
        "a routine camp job leaves the hauler seated just below the requested stamina")
    SC.BaseLife.jobFor, SC.BaseWork.update = jobFor, workUpdate
    hauler.endurance = 0.50
    SC.Downtime.update(hauler, player, runtime)
    check(not onGround and not SC.Downtime.peek(hauler).active,
        "the recovery seat is released as soon as the hauler has enough stamina")
    f.clock = f.clock + 5500
    local safe = SC.Downtime.update(hauler, player, { snapshot = immediate }, "rest_floor", nil, 0.50)
    check(not safe and not SC.Downtime.peek(hauler).active,
        "a threat takes precedence over a request to recover stamina")
    SC.NativeActions = native
end

-- Returned cargo must get a decision after a casual pause, without waking a
-- sleeper or interrupting cleaning's owned item transfers.
local downtime, expedition = SC.Downtime, SC.ExpeditionPrototype
local supervisor = SC.ActionSupervisor
SC.ExpeditionPrototype = { integrationFor = function(subject)
    return subject == worker and { id = "returned-cargo" } or nil
end }
for _, kind in ipairs({ "sit", "read", "rest_bed", "clean_base" }) do
    supervisor.reset(worker)
    SC.Downtime = {
        peek = function() return { active = { kind = kind } } end,
        update = function() return true, "owned_pause" end,
        cancel = function(subject, reason) return supervisor.cancel(subject, reason, nil, false) end,
    }
    local token = assert(supervisor.begin(worker, {
        owner = "downtime", action = kind, priority = supervisor.Priority.WORK,
        metadata = { commandSerial = 1 }, ignoreRetry = true,
        onCancel = function() return true end,
    }))
    local held = SC.Decision._holdOwnedActivityOrPacingForTests(worker, player,
        quiet, healthy, {}, { recruited = true, order = "base_duty", commandSerial = 1 },
        {}, f.clock, {})
    local casual = kind == "sit" or kind == "read"
    check(casual and held == false and not supervisor.isCurrent(token)
            or not casual and held == true and supervisor.isCurrent(token),
        "ready expedition cargo releases only casual downtime: " .. kind)
    if casual then
        local delivery = false
        for _, candidate in ipairs(SC.Decision._evaluateForTests(worker, player,
                quiet, commands, healthy, {}, {}, f.clock)) do
            if candidate.kind == "expedition_delivery" then delivery = true end
        end
        check(delivery, "released downtime exposes the returned-cargo decision")
    end
end
supervisor.reset(worker)
SC.Downtime, SC.ExpeditionPrototype = downtime, expedition

local wound = f.bodyPart({ name = "ForeArm_R", isBleeding = true })
local patient = f.actor("essential-bandage", 0, 2, { body = f.bodyDamage(70, { wound }) })
local bandage = f.item("Base.Bandage", "Medical")
player.inventory:AddItem(bandage)
check(SC.Medical.assessCached(patient).needsBandage, "the wound cache sees the original bleeding injury")
local ready, _, context = SC.Medical.playerBandagePreflight(patient, player)
check(ready and context.wound.part == wound and context.bandage == bandage
        and player.inventory:contains(bandage), "player-care preflight resolves exact wound and dressing without consuming it")
check(SC.Medical.applyPlayerBandage(patient, player) and wound.isBandaged and not wound.isBleeding
        and not player.inventory:contains(bandage) and bandage:getContainer() == nil
        and not SC.Medical.assessCached(patient).needsBandage,
    "verified player care consumes exactly its dressing, stops bleeding and invalidates cached need")
check(not SC.Medical.applyPlayerBandage(patient, player), "completed player care cannot consume another dressing")
check(player.hunger == hunger and player.thirst == thirst and player.body.health == playerHealth
        and not player.lastIntent, "companion needs never change player vitals or actions")
-- The real ownership gate must poll a floor pickup's parent, including a
-- completed result; generic visuals must not overwrite that parent identity.
local oldFloor, oldWork, oldLife, oldNative = SC.FloorSort, SC.BaseWork, SC.BaseLife, SC.NativeActions
local pickupToken, foreignToken = {}, {}
local floorJob = { id = "floor:owned", type = "sort_floor" }
local currentToken, phase, polled, paused, releaseOkay = pickupToken, "active", 0, 0, true
SC.FloorSort = {
    pendingPickup = function() return floorJob.id, pickupToken end,
    pause = function(subject, job)
        check(subject == worker and (job == floorJob or job == nil), "only matching floor controller is paused")
        paused = paused + 1
        if not releaseOkay then return false, "cancel_pending" end
        currentToken = nil; return true
    end,
}
SC.BaseWork = { update = function() polled = polled + 1; return true, "floor_controller_polled" end }
SC.BaseLife = { jobFor = function() return floorJob end, isInside = function() return true end }
SC.NativeActions = { activityStatus = function() return phase, "visual", "loot_container" end,
    visualToken = function() return currentToken end }
local floorCommands = { recruited = true, order = "base_duty" }
for _, value in ipairs({ "active", "result_pending" }) do
    phase = value
    local decision = {}
    local held = SC.Decision._holdOwnedActivityOrPacingForTests(worker, player,
        quiet, healthy, {}, floorCommands, decision, f.clock + 5000, {})
    check(held and decision.current == "base_work", "floor result stays with its parent: " .. value)
end
check(polled == 2 and paused == 0, "both running and delayed completed pickups are polled")
releaseOkay = false
local held = SC.Decision._holdOwnedActivityOrPacingForTests(worker, player,
    quiet, healthy, { emergency = true }, floorCommands, {}, f.clock, {})
check(held and currentToken == pickupToken, "urgent handoff waits for exact pickup cancellation")
releaseOkay = true
held = SC.Decision._holdOwnedActivityOrPacingForTests(worker, player,
    quiet, healthy, { emergency = true }, floorCommands, {}, f.clock, {})
check(not held and currentToken == nil and polled == 2, "released pickup hands control to survival without claiming completion")
currentToken, phase = foreignToken, "active"
local beforePause = paused
SC.Decision._holdOwnedActivityOrPacingForTests(worker, player, quiet, healthy, {}, floorCommands, {}, f.clock, {})
check(paused == beforePause and polled == 2, "a foreign token is neither polled nor cancelled as a floor pickup")
SC.FloorSort, SC.BaseWork, SC.BaseLife, SC.NativeActions = oldFloor, oldWork, oldLife, oldNative

-- The native damage callback is deliberately pure Lua even when called from
-- inside a native operation. Damage and summaries stay isolated by identity.
local oldIdOf, oldById = SC.Registry.idOf, SC.Registry.byId
local damaged = f.actor("damage:one", 0, 0, {})
local second = f.actor("damage:two", 1, 0, {})
local owned = { [damaged.id] = { actor = damaged }, [second.id] = { actor = second } }
SC.Registry.idOf = function(subject) return subject == damaged and damaged.id or subject == second and second.id end
SC.Registry.byId = function(id) return owned[id] end
local util = SC.GameplayUtil
SC.GameplayUtil = setmetatable({}, { __index = function() error("native damage callback tried a gameplay/native read") end })
SC.Medical.noteNativeDamage(damaged, "HUNGRY", 1.5)
SC.Medical.noteNativeDamage(damaged, "HUNGRY", 1.5)
SC.Medical.noteNativeDamage(second, "THIRST", 4)
SC.Medical.noteNativeDamage(player, "POISON", 100)
SC.GameplayUtil = util
do
    local medical,oldClock=SC.Medical,f.clock
    local assess,hash=medical.assess,util.stableHash
    local scans,otherScans=0,0
    local part=f.bodyPart({isBleeding=false})
    damaged.body=f.bodyDamage(99.8,{part})
    util.stableHash=function(key)
        if key==damaged.id..":personal-assessment" then return 0 end
        if key==second.id..":personal-assessment" then return 100 end
        return hash(key)
    end
    medical.assess=function(subject,...)
        if subject==damaged then scans=scans+1 end
        if subject==second then otherScans=otherScans+1 end
        return assess(subject,...)
    end
    local function observe(quiet) return medical.assessPersonal(damaged,{},quiet) end
    observe(true)
    medical.assessPersonal(second,{},true)
    f.clock=oldClock+110
    observe(true)
    f.clock=oldClock+160
    observe(true)
    medical.assessPersonal(second,{},true)
    check(scans==1 and otherScans==2,"quiet actors with different phases renew on different pulses")
    f.clock=oldClock+220
    observe(true)
    check(scans==1,"stable personal wound facts survive successive 110 ms decisions")
    observe(false)
    check(scans==2,"danger switches immediately to the 100 ms personal facts age")
    damaged.body.health=99.7
    observe(true)
    check(scans==3,"a fractional health change invalidates stable facts inside the same integer bucket")
    part.isBleeding=true
    f.clock=oldClock+470
    check(not observe(true).needsBandage and scans==3,"an unreported same-health wound is bounded by the stable age")
    f.clock=oldClock+471
    check(observe(true).needsBandage and scans==4,"stable facts never survive beyond 250 ms")
    part.isBleeding=false
    medical.noteNativeDamage(damaged,"SICK",0.01)
    check(not observe(true).needsBandage and scans==5,"native damage invalidation applies immediately at unchanged health")
    medical.assess,f.clock,util.stableHash=assess,oldClock,hash
    medical.invalidate(damaged)
end
local summary = SC.Medical.deathSummary(damaged)
check(string.find(summary, "HUNGRY:3/2", 1, true) and not string.find(summary, "THIRST:", 1, true)
    and not string.find(summary, "POISON:", 1, true), "death records only the intended companion's native damage")
check(string.find(SC.Medical.deathSummary(second), "THIRST:4/1", 1, true), "second companion retains its own damage receipt")
for _, reason in ipairs({ "SICK", "THIRST", "HEAVYLOAD", "INFECTION" }) do SC.Medical.noteNativeDamage(damaged, reason, 1) end
check(not string.find(SC.Medical.deathSummary(damaged), "HUNGRY:", 1, true), "native damage history is bounded to four coalesced records")
SC.Medical.releaseActor(damaged)
check(string.find(SC.Medical.deathSummary(damaged), "recentNativeDamage=unknown", 1, true), "actor retirement explicitly clears damage history")
local originalPrint, warnings = print, 0
print = function(line) if string.find(tostring(line), "[LivingFellows/health-decline]", 1, true) then warnings = warnings + 1 end end
for _, health in ipairs({ 69, 68, 75, 69 }) do damaged.body.health = health; SC.Medical.assess(damaged) end
print = originalPrint
check(warnings == 2, "critical snapshots occur once per decline and rearm after recovery")
SC.Medical.releaseActor(damaged); SC.Medical.releaseActor(second)
SC.Registry.idOf, SC.Registry.byId = oldIdOf, oldById
local milkFarmer=f.actor("milk-loan-refill",1,1,{})
local milkBucket=f.item("Base.Bucket","Drainable")
local emptyMilkFluid={getAmount=function() return 0 end,getCapacity=function() return 2 end,
    isInputLocked=function() return false end,isPoisonous=function() return false end,
    canAddFluid=function() return true end}
function milkBucket:getFluidContainer() return emptyMilkFluid end
milkFarmer.inventory:AddItem(milkBucket)
local milkLoan = {id="farm-receipt:base:1:7",actorId=milkFarmer.id,itemType="Base.Bucket",phase="borrowed"}
local priorFarmLookup = SC.BaseLife.farmReceipt
SC.BaseLife.farmReceipt = function(id)
    if id == milkLoan.id then return milkLoan end
    return priorFarmLookup(id)
end
milkBucket:getModData()[SC.FarmWork.ITEM_MARKER]=milkLoan.id
check(not SC.Needs.refillDue(milkFarmer,f.clock),"an empty receipted milk bucket cannot trigger hydration refill")
milkLoan.phase="returned"
SC.Needs.reset(milkFarmer)
check(SC.Needs.refillDue(milkFarmer,f.clock+60000),"releasing the same vessel restores ordinary hydration eligibility")
check(milkBucket:getModData()[SC.FarmWork.ITEM_MARKER]==nil,"observing a returned bucket retires its exact farm marker")
SC.BaseLife.farmReceipt = priorFarmLookup
-- A bloody backpack does not soil the clean supplies inside it. The displayed
-- counts, relationship replies, restocking and treatment must see the same kit.
do
    local U = SC.GameplayUtil
    local bagItems, kitItems = f.inventory({}), f.inventory({})
    local bag = f.item("Base.Bag_Schoolbag", "Container", { bloodLevel = 100 })
    function bag:getItemContainer() return bagItems end
    local kit = f.item("Base.FirstAidKit", "Container")
    function kit:getInventory() return kitItems end
    bagItems:AddItem(kit)
    for _ = 1, 5 do kitItems:AddItem(f.item("Base.Bandage", "Medical")) end
    local peach = f.item("Base.Peach", "Food", { hungerChange = -0.2 })
    local bottle = f.item("Base.WaterBottle", "Drainable", { fluidContainer = {
        isEmpty = function() return false end, getAmount = function() return 0.5 end,
        getCapacity = function() return 0.5 end, isPoisonous = function() return false end,
        isTainted = function() return false end, isWaterOnlySource = function() return true end,
    } })
    bagItems:AddItem(peach); bagItems:AddItem(bottle)
    local carrier = f.actor("essential-backpack-supplies", 2, 2, { inventory = f.inventory({ bag }) })
    f.registry[carrier.id] = carrier
    local counts = SC.Commands.describe(carrier.id, player).supplies
    check(counts.bandages == 5 and counts.food == 1 and counts.water == 1,
        "Loadout counts five clean bandages, food and water inside a backpack and first-aid kit")
    local view = SC.Commands.describe(carrier.id, player)
    check(view.currentNeed ~= "bandages", "a stocked backpack does not produce a false bandage request")
    local commandState = SC.Commands.peek(carrier)
    local mind = SC.Community.mindFor(carrier, commandState)
    mind.boredom, mind.lastSupplyRequestAt, mind.pendingRequest = 60, -1000000000, nil
    local lastRun, joy, ritual = SC.Community.lastSupplyRunAt, SC.Community.joyReady, SC.Quirks.ritualIntent
    SC.Community.lastSupplyRunAt = function() return SC.LifeEvents.now() end
    SC.Community.joyReady = function() return false end
    SC.Quirks.ritualIntent = function() return nil end
    local stocked = SC.Autonomy.intentFor(carrier, nil, quiet, commandState, {})
    carrier.inventory:Remove(bag)
    local missing = SC.Autonomy.intentFor(carrier, nil, quiet, commandState, {})
    carrier.inventory:AddItem(bag)
    SC.Community.lastSupplyRunAt, SC.Community.joyReady, SC.Quirks.ritualIntent = lastRun, joy, ritual
    check((not stocked or stocked.purpose ~= "supply_request") and missing and missing.purpose == "supply_request",
        "a real supply request starts only after the stocked backpack is removed")
    local candidate, source = SC.Medical._findBandageForTests(carrier, false)
    check(candidate and source == kitItems, "treatment resolves the exact dressing's inner container")
    local canTake, why = SC.Logistics.canTake(carrier, f.item("Base.Bandage", "Medical"), "medicine")
    check(not canTake and why == "loadout_satisfied", "five carried bandages already satisfy ordinary restocking")
    local dressing = f.item("Example.GauzeDressing", "Item")
    function dressing:isCanBandage() return true end
    local manual = f.item("Example.SterileBandageManual", "Literature")
    function manual:isCanBandage() return false end
    local dirty = f.item("Base.BandageDirty", "Medical")
    kitItems:AddItem(dressing); kitItems:AddItem(manual); kitItems:AddItem(dirty)
    check(SC.Medical.dressingRank(dressing, false) and SC.Logistics.itemCategory(dressing) == "medicine"
            and not SC.Medical.dressingRank(manual, false)
            and not SC.Medical.dressingRank(dirty, false) and SC.Medical.dressingRank(dirty, true)
            and SC.Commands.carriedSupplies(carrier).bandages == 6,
        "native dressing eligibility covers modded gauze and excludes dirty dressings and misleading names")
    local bloody = f.item("Base.Bandage", "Medical")
    function bloody:isDirty() return false end
    function bloody:isBloody() return true end
    check(not SC.Medical.dressingRank(bloody, false) and SC.Medical.dressingRank(bloody, true) == 6,
        "blood-soiled dressings stay emergency-only even when isDirty returns false")
    -- Shared and cyclic container references must not duplicate supplies.
    local cycle = f.item("Example.CyclicBag", "Container")
    function cycle:getItemContainer() return carrier.inventory end
    kitItems:AddItem(cycle)
    check(SC.Commands.carriedSupplies(carrier).bandages == 6,
        "bounded nested discovery does not revisit the root through a cyclic bag")
    local protected = SC.PersonalItems.isProtected
    SC.PersonalItems.isProtected = function(item, ...)
        return item == bag or protected(item, ...)
    end
    candidate, source = SC.Medical._findBandageForTests(carrier, false)
    SC.PersonalItems.isProtected = protected
    check(candidate and source == kitItems, "a protected bag does not hide its usable dressings")
    local injury = f.bodyPart({ name = "ForeArm_R", isBleeding = true })
    carrier.body = f.bodyDamage(80, { injury })
    local before = #kitItems.items
    check(SC.Medical.applyPlayerBandage(carrier, carrier) and injury.isBandaged and not injury.isBleeding
            and #kitItems.items == before - 1 and SC.Commands.carriedSupplies(carrier).bandages == 5,
        "real treatment consumes exactly one nested dressing and the displayed count updates immediately")
end
do
    f.makeSquare(70,70,0)
    local overloaded=f.actor("essential-large-inventory",70,70,{})
    overloaded.modData.SC_Order="stay"
    overloaded.hunger,overloaded.thirst=0.9,0
    for _=1,256 do overloaded.inventory:AddItem(f.item("Base.Paperclip","Item")) end
    local bag=f.item("Base.HiddenSupplies","Container",{nestedInventory=f.inventory({})})
    overloaded.inventory:AddItem(bag)
    local apple=f.item("Base.HiddenApple","Food",{hungerChange=-0.5})
    bag.nestedInventory:AddItem(apple)
    local runtime={snapshot=quiet}
    local options={expeditionMember=true}
    local function pulse()
        f.clock=f.clock+501
        return SC.Needs.update(overloaded,player,runtime,options)
    end
    local handled,why=pulse()
    for _=1,4 do if overloaded.lastIntent then break end handled,why=pulse() end
    check(handled and overloaded.lastIntent and overloaded.lastIntent.action=="eat_food"
        and overloaded.lastIntent.item==apple,
        "a meal in a nested bag beyond the first inventory slice is found: "..tostring(why))
    overloaded.hunger,overloaded.thirst,overloaded.lastIntent=0,0.9,nil
    local water=f.item("Base.HiddenWater","Item",{fluidContainer={
        getAmount=function() return 0.5 end,
        isEmpty=function() return false end,
        isWaterOnlySource=function() return true end,
    }})
    bag.nestedInventory:AddItem(water)
    pulse()
    local early=f.item("Base.ReplacementDrink","Item",{fluidContainer=water.fluidContainer})
    overloaded.inventory:Remove(overloaded.inventory.items[1])
    overloaded.inventory:Remove(overloaded.inventory.items[1])
    table.insert(overloaded.inventory.items,1,early)
    early.container=overloaded.inventory
    bag.nestedInventory:Remove(water)
    for _=1,4 do if overloaded.lastIntent then break end pulse() end
    check(overloaded.lastIntent and overloaded.lastIntent.action=="drink_item"
        and overloaded.lastIntent.item==early,"inventory mutation restarts the scan and drinks an exact carried item")
    overloaded.lastIntent=nil
    overloaded.inventory:Remove(early)
    overloaded.inventory:AddItem(f.item("Base.Paperclip","Item"))
    overloaded.inventory:AddItem(f.item("Base.Paperclip","Item"))
    bag.nestedInventory:AddItem(water)
    local available=SC.Needs.carriedSuppliesAvailable(overloaded,{thirsty=true})
    for _=1,4 do
        if available then break end
        available=SC.Needs.carriedSuppliesAvailable(overloaded,{thirsty=true})
    end
    check(available,"availability also resumes the same bounded nested scan")
    for _=1,4 do if overloaded.lastIntent then break end pulse() end
    check(overloaded.lastIntent and overloaded.lastIntent.action=="drink_item"
        and overloaded.lastIntent.item==water,"the exact nested drink is found beyond the first slice")

    local tainted=false
    early.fluidContainer={
        getAmount=function() return 1 end,
        isEmpty=function() return false end,
        isWaterOnlySource=function() return true end,
        isTainted=function() return tainted end,
    }
    table.insert(overloaded.inventory.items,1,early)
    early.container=overloaded.inventory
    overloaded.lastIntent=nil
    pulse()
    tainted=true
    for _=1,5 do if overloaded.lastIntent then break end pulse() end
    check(overloaded.lastIntent and overloaded.lastIntent.action=="drink_item"
        and overloaded.lastIntent.item==water,"a previously scanned drink that becomes tainted is skipped")
end

-- Use real shelf reservations. The native adapter reports the current visual
-- or a traversal record while the companion is still turning to climb.
do
    local E, U = SC.Encounter, SC.GameplayUtil
    local priorNative, priorAccess = SC.NativeActions, U.directInteractionAccess
    local priorLife, priorRoute = SC.BaseLife, SC.Navigation.requestAny
    local resident = f.actor("needs-pickup", 2, 1, {})
    resident.modData.SC_Order = "stay"
    resident.hunger, resident.thirst, resident.fatigue = 0.9, 0.2, 0
    f.registry[resident.id] = resident
    local food = f.item("Base.Crisps", "Food", { hungerChange = -0.15 })
    local bottle = f.item("Base.WaterBottle", "Item")
    local bin = f.containerObject(f.makeSquare(61, 60, 0), { food, bottle })
    local row = { x = 61, y = 60, z = 0, id = "storage:needs", category = "food" }
    local atShelf, record, token, interrupted = false, nil, {}, false
    local status, owner, name = "active", "traversal", "climb_ladder"
    SC.BaseLife = setmetatable({
        isInside = function() return true end,
        storageRows = function() return { row } end,
        resolveContainer = function(storage) if storage == row then return bin end end,
        storageReserve = function() return 0 end,
    }, { __index = priorLife })
    U.directInteractionAccess = function() return atShelf, { resident.square } end
    SC.Navigation.requestAny = function(_, _, _, intent)
        record = { approachToken = intent.approachToken }
        return true
    end
    SC.NativeActions = {
        activityStatus = function() return status, owner, name, f.clock, record end,
        visualToken = function() return token end,
        visualStatus = function() return "active", "loot_container" end,
        interruptOwnedActivity = function() interrupted = true return true end,
        cancelVisualOwned = function() return true end,
    }
    local function reserve(key, item)
        local result = E.takePlayerSupply(resident, key, function(candidate) return candidate == item end,
            { snapshot = quiet, completeSearch = true })
        check(result == "in_progress", "a real shelf reservation starts for " .. key)
    end
    local function gate(snapshot, assessment)
        interrupted = false
        local heldNow, _, recheck = SC.Decision._holdOwnedActivityOrPacingForTests(resident, player,
            snapshot, assessment, { emergency = true }, commands, {}, f.clock, {})
        return heldNow, recheck
    end
    reserve("needs_food_2", food)
    check(record and record.approachToken and gate(quiet, healthy) and not interrupted,
        "hunger leaves its pending ladder climb in place")
    check(not gate(quiet, { bleedingCount = 1 }) and interrupted, "bleeding interrupts the waiting climb")
    record = { approachToken = {} }
    check(not gate(quiet, healthy) and interrupted, "an unrelated climb has no pickup protection")

    atShelf, owner, name = true, "visual", "loot_container"
    for _, key in ipairs({ "needs_food_2", "needs_water" }) do
        status, token = "active", {}
        reserve(key, key == "needs_water" and bottle or food)
        local heldNow, recheck = gate(quiet, healthy)
        check(heldNow and recheck and not interrupted, key .. " keeps its exact pickup until the next beat")
        check(not gate(immediate, healthy) and interrupted, "danger interrupts " .. key)
        check(not gate(quiet, { bleedingCount = 1 }) and interrupted, "bleeding interrupts " .. key)
        status = "result_pending"
        check(not gate(quiet, healthy) and not interrupted, key .. " releases its completed result to Needs")
        token = {}
        check(not gate(quiet, healthy) and interrupted, "a replacement result cannot inherit " .. key)
        E.cancelPlayerSupply(resident)
    end
    status = "active"
    reserve("camp_job", food)
    check(not gate(quiet, healthy) and interrupted, "an ordinary job still yields to emergency hunger")
    E.cancelPlayerSupply(resident)
    SC.NativeActions, U.directInteractionAccess = priorNative, priorAccess
    SC.BaseLife, SC.Navigation.requestAny = priorLife, priorRoute
    f.registry[resident.id] = nil
end

print("BEHAVIOUR_NEEDS_PASS checks=" .. tostring(f.checks()))
