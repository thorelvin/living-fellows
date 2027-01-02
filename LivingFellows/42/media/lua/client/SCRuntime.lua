-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCCall"
require "SCConfig"
require "SCDiagnostics"
require "SCRegistry"
require "SCLifecycle"
require "SCBanditsAdapter"
require "SCALifeAdapter"
require "SCStayWithMeAdapter"
require "SCPZOptimizerAdapter"
require "SCScheduler"
require "SCPerformance"
require "SCActor"
require "SCPersistence"
require "SCVehicle"
require "SCDriving"
require "SCExpeditionRoute"
require "SCSpawn"
require "SCFactions"
require "SCExpeditionPlaces"
require "SCTrade"
require "SCTraderCatalog"
require "SCTraderSocial"
require "SCTraderVisits"
require "SCTraderTradeUI"
require "SCTraderVehicleGuard"
require "SCFactionBehavior"
require "SCFactionContracts"
require "SCFactionWorld"
require "SCCombatActionTypes"
require "SCZombieTargeting"
require "SCZombieAttack"
require "SCBaseLife"
require "SCDowntimeActivities"
require "SCDowntimeStudy"
require "SCDowntimeRespect"
require "SCWorkTransport"
require "SCGatherWork"
require "SCFarmWork"
require "SCChefWork"
require "SCBaseWork"
require "SCCampFireResponse"
require "SCVehicleUnload"
require "SCBaseFuel"
require "SCVehicleRefuel"
require "SCGeneratorRefuel"
require "SCVehicleUpkeep"
require "SCInfectionCrisis"
require "SCLifeEvents"
require "SCCommunity"
require "SCQuirks"
require "SCAutonomy"
require "SCCommands"
require "SCConvoy"
require "SCCompanionGifts"
require "SCKeySpotter"
require "SCExpeditionRoute"
require "SCExpeditionCar"
require "SCVehicleHotwire"
require "SCExpeditionIntegration"
require "SCExpeditionPhases"
require "SCExpeditionKinds"
require "SCExpeditionTrapLine"
require "SCExpedition"
require "SCBaseWatch"
require "SCRadioOrders"
require "SCRadioOrdersUI"
require "SCFactionRecruitment"

local SC = LivingFellows
SC.Runtime = SC.Runtime or {}

local runtime = SC.Runtime
local tickAttached = false
local tasksRegistered = false
local running = false
local lastStartReady = false
local lastStartReason = nil
local startupCommitted = false
local restoreCommitted = false
local startupFailureReason = "runtime has not started"
local teardownPending = false
local decisionCursor = 1
local criticalCursor = 1
local criticalDecisionActive = setmetatable({}, { __mode = "k" })
local decisionServiceEstimateMs = 0.5
local vitalsCursor = 1
local frameSerial, inProductionTick = 0, false
function runtime.frameSerial()
    return inProductionTick and frameSerial or nil
end
local lastPlayerVehicle = nil
local vehicleRestoreDeadline = nil
-- Whether the loot-pane container refresh hook is currently ours. Owned by
-- installContainerHook/removeContainerHook alongside the two wrappers.
local refreshHookInstalled = false
local originalSelectContainer = nil
local originalSetNewContainer = nil
local selectContainerWrapper = nil
local setNewContainerWrapper = nil
local unpackReturns = table.unpack or unpack
local function packReturns(...) return { n = select("#", ...), ... } end
local lastDisabledNoticeAt = -math.huge
local lastDebugSpawnReportAt = -math.huge
local lastDebugSpawnReason = nil

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    return math.floor(os.clock() * 1000)
end

local function preciseNowMs()
    if SC.Performance and type(SC.Performance.preciseNowMs) == "function" then
        return SC.Performance.preciseNowMs()
    end
    return nowMs()
end

local function player()
    -- Split screen may make getPlayer() return the companion in slot 1.
    if ((SC.Expedition and SC.Expedition.current())
        or (SC.BaseWatch and SC.BaseWatch.current())
        or (SC.ViewSession and SC.ViewSession.owner() == "handover")
        or (SC.PickupService and (SC.PickupService.current() or SC.PickupService.previewCurrent())))
        and type(getSpecificPlayer) == "function" then
        local ok, primary = pcall(getSpecificPlayer, 0)
        if ok and primary ~= nil then return primary end
    end
    if type(getPlayer) ~= "function" then return nil end
    local ok, value = pcall(getPlayer)
    return ok and value or nil
end

local function multiplayerActive()
    for _, callback in ipairs({ isClient, isServer }) do
        if type(callback) == "function" then
            local ok, value = pcall(callback)
            if ok and value == true then return true end
        end
    end
    return false
end

local function translated(key, fallback, ...)
    if type(getText) == "function" then
        local ok, value = pcall(getText, key, ...)
        if ok and type(value) == "string" and value ~= "" and value ~= key then return value end
    end
    return fallback
end

local function method(object, name)
    local ok, callback = SC.Call.resolve(object, name)
    return ok and callback or nil
end

local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end

local function notifyDisabled(reason)
    local current = nowMs()
    if current - lastDisabledNoticeAt < SC.Config.get("disabledNoticeCooldownMs") then return false end
    lastDisabledNoticeAt = current
    local message
    if multiplayerActive() then
        message = translated("UI_SC_RuntimeDisabled_Multiplayer",
            "Living Fellows supports single-player only.")
    else
        message = translated("UI_SC_RuntimeDisabled_Provider",
            "Companion spawning is unavailable: " .. tostring(reason), tostring(reason))
    end
    local currentPlayer = player()
    local shown = false
    if currentPlayer ~= nil then
        shown = invoke(currentPlayer, "setHaloNote", message, 255, 180, 80, 300)
        if not shown then shown = invoke(currentPlayer, "setHaloNote", message) end
    end
    if not shown then print("[LivingFellows] " .. message) end
    return shown
end

-- A captured crew cannot begin another inventory/needs/speech
-- action while its exact native retirement is being retried. Keep the normal
-- roster fast path and continue servicing everyone outside that transaction.
local function serviceRoster()
    local records = SC.Registry.snapshot()
    local home = SC.HomeTrip
    local handover = home and type(home.activeHandover) == "function" and home.activeHandover()
    if not handover or type(home.handoverOwns) ~= "function" then
        return records
    end
    local available = {}
    for _, record in ipairs(records) do
        if not home.handoverOwns(record.actor) then available[#available + 1] = record end
    end
    return available
end

local function nextRecord(cursor, snapshot)
    -- Reuse the versioned sorted roster across actor services and background
    -- pulses. A new table is published only when membership changes.
    local records = type(snapshot) == "table" and snapshot or serviceRoster()
    if #records == 0 then return nil, 1 end
    if cursor > #records then cursor = 1 end
    local record = records[cursor]
    cursor = cursor + 1
    if cursor > #records then cursor = 1 end
    return record, cursor
end

local function commandState(record)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, value = pcall(SC.Commands.peek, record.actor)
        if ok and type(value) == "table" then return value end
    end
    return { recruited = record.recruited == true }
end

-- CB-07. The candidate list alone cannot tell "nobody is holding this
-- companion" apart from "nothing was observed this pass", and the pinned path
-- treats a thin pile as a rescue. Return the evidence quality alongside the
-- candidates so the caller can refuse to act on an absence it never actually
-- established.
local function observedZombieCandidates(runtime)
    runtime = type(runtime) == "table" and runtime or {}
    local snapshot = type(runtime.senses) == "table" and runtime.senses.current
        or runtime.snapshot
    local threats = type(snapshot) == "table" and snapshot.threats or nil
    local candidates = {}
    local complete = false
    if type(snapshot) == "table" and SC.Senses
        and type(SC.Senses.isCompleteObservation) == "function" then
        local called, result = pcall(SC.Senses.isCompleteObservation, snapshot)
        complete = called and result == true
    end
    if type(threats) ~= "table" then
        return candidates, { complete = false, observed = false }
    end
    for _, threat in ipairs(threats) do
        local actor = type(threat) == "table" and threat.actor or threat
        if actor ~= nil then candidates[#candidates + 1] = actor end
    end
    return candidates, { complete = complete, observed = true }
end

-- A pinned companion's decision pass is suspended, and with it the perception
-- work that discovers newly arriving attackers. Run the bounded reflex refresh
-- that SCDecision already uses -- it revalidates known contacts and inspects
-- only squares overlapping the immediate radius, and rate-limits itself -- so a
-- pin is resolved against who is actually there rather than against whoever was
-- there when the pin began.
local function refreshPinnedContacts(record, currentPlayer)
    if SC.Senses == nil or type(SC.Senses.refreshImmediate) ~= "function" then return end
    local runtime = record.runtime
    local snapshot = type(runtime.senses) == "table" and runtime.senses.current
        or runtime.snapshot
    if type(snapshot) ~= "table" then return end
    pcall(SC.Senses.refreshImmediate, record.actor, currentPlayer, snapshot, runtime)
end

local function recoverySquare(currentPlayer)
    local utility = SC.GameplayUtil
    if not utility or not currentPlayer then return nil end
    local x, y, z = utility.position(currentPlayer)
    if not x then return nil end
    for radius = 2, 6 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = utility.gridSquare(x + dx, y + dy, z)
                    if square and utility.isSquareFree(square) then return square end
                end
            end
        end
    end
    return nil
end

local function recordServiceable(record)
    if record == nil or record.actor == nil then return false end
    -- A valid string id is required: it keys the serviced set and every dueFor
    -- clock, so a malformed record is skipped rather than risking a nil-key write.
    if type(record.id) ~= "string" or record.id == "" then return false end
    local rt = record.runtime
    if type(rt) == "table" and (rt.inactive == true or rt.dying == true) then return false end
    return true
end

-- Cheap emergency probe used to route an actor into the critical decision lane.
-- Cached emergency flags are checked first; a native grab is probed when they
-- are clear. Once an actor senses a
-- threat it stays critical and keeps getting fast service until the danger clears,
-- while first detection of a brand-new threat still comes from the (now
-- multi-actor) ordinary round-robin below.
local function recordIsCritical(record)
    local rt = type(record.runtime) == "table" and record.runtime or nil
    if rt ~= nil then
        if rt.downed == true or rt.needsRescue == true then return true end
        local snapshot = type(rt.senses) == "table" and rt.senses.current or rt.snapshot
        if type(snapshot) == "table" then
            if (tonumber(snapshot.immediateCount) or 0) >= 1 then return true end
            if (tonumber(snapshot.threatCount) or 0) >= 1 then return true end
            local playerState = snapshot.player
            if type(playerState) == "table"
                and (tonumber(playerState.danger) or 0) > 0 then return true end
        end
    end
    return SC.ZombieAttack and type(SC.ZombieAttack.isGrabbed) == "function"
        and SC.ZombieAttack.isGrabbed(record.actor) == true or false
end

-- Service one companion for a decision beat: run its decision (or sustain a grab),
-- then resolve zombie targeting and the incoming attacks the engine will not write
-- to a non-local body. Assumes the caller has already verified the record is
-- serviceable and the local player is present.
local function serviceRecord(record, current, currentPlayer)
    record.runtime = type(record.runtime) == "table" and record.runtime or {}
    -- Markus is a registered native actor so vehicle control and save recovery
    -- can find him, but his movement belongs to the taxi visit, not follow,
    -- wander, faction, or base-work decisions.
    local taxiDriver = SC.TaxiService
        and type(SC.TaxiService.isDriver) == "function"
        and SC.TaxiService.isDriver(record.actor) == true
    -- A companion pinned by a zombie grab cannot act until it is freed. Skip its
    -- decision (movement/combat) and cancel any in-flight action, but still fall
    -- through to the targeting/attack resolve below so the grab is sustained,
    -- rescued, or dragged down.
    local trader = SC.TraderVisits and SC.TraderVisits.isActor(record.actor)
    if taxiDriver and not trader then
        local guarded, handled, reason = SC.Diagnostics.guard("taxi-defense",
            record.id, SC.TaxiService.pulseDefense, record.actor,
            currentPlayer, record.runtime, current)
        record.runtime.lastDecision = guarded and reason or handled
        record.runtime.lastDecisionHandled = guarded and handled == true
    elseif SC.ZombieAttack and type(SC.ZombieAttack.isGrabbed) == "function"
        and SC.ZombieAttack.isGrabbed(record.actor) == true then
        record.runtime.lastDecision = "grabbed_by_zombies"
        record.runtime.lastDecisionHandled = false
        if SC.Driving and type(SC.Driving.stop) == "function" then
            SC.Call.checked("runtime", "survival-priority-driving",
                SC.Driving.stop, record.actor, "survival_priority")
        end
        -- Stop once when the pin begins. Stopping on every critical beat reset
        -- the native animation each time and made the pinned companion jerk.
        if record.runtime.grabStopped ~= true then
            SC.Call.checked("runtime", "stop-grabbed-companion", SC.Actor.stop, record.actor)
            record.runtime.grabStopped = true
        end
        if not trader and SC.Banter ~= nil and type(SC.Banter.grabbedPulse) == "function" then
            local rt = record.runtime
            pcall(SC.Banter.grabbedPulse, record.actor, currentPlayer,
                type(rt.senses) == "table" and rt.senses.current or rt.snapshot, current)
        end
        -- CB-07: keep discovering attackers while voluntary decisions are off.
        refreshPinnedContacts(record, currentPlayer)
    elseif trader then
        record.runtime.grabStopped = nil
        record.runtime.lastDecision = "trader_visit"
        record.runtime.lastDecisionHandled = true
    else
        record.runtime.grabStopped = nil
        local decisionStarted = preciseNowMs()
        local guarded, ok, reason = SC.Diagnostics.guard("decision", record.id,
            SC.Decision.update, record.actor, currentPlayer, record.runtime, current)
        if SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("decision", record.id, preciseNowMs() - decisionStarted)
        end
        record.runtime.lastDecision = reason
        record.runtime.lastDecisionHandled = guarded and ok == true or false
    end
    if SC.ZombieTargeting and type(SC.ZombieTargeting.scan) == "function" then
        local targetingStarted = preciseNowMs()
        local candidates, evidence = observedZombieCandidates(record.runtime)
        record.runtime.candidateEvidence = evidence
        local targetingGuarded, scanned, scanReason, scanDetail = SC.Diagnostics.guard(
            "zombie-targeting", record.id, SC.ZombieTargeting.scan,
            record.actor, current, candidates)
        if SC.Performance and type(SC.Performance.record) == "function" then
            SC.Performance.record("zombie-targeting", record.id,
                preciseNowMs() - targetingStarted)
        end
        if not targetingGuarded then
            record.runtime.lastZombieTargeting = scanned
        elseif scanned == true then
            record.runtime.lastZombieTargeting = scanReason
            record.runtime.zombieTargeting = scanDetail
        end
        -- Apply the wounds those attackers land: the engine resolves the swing
        -- but never writes the bite/scratch to a non-local companion's body.
        if SC.ZombieAttack and type(SC.ZombieAttack.resolve) == "function" then
            local attackStarted = preciseNowMs()
            local attackGuarded, resolved, attackReason, attackDetail = SC.Diagnostics.guard(
                "zombie-attack", record.id, SC.ZombieAttack.resolve,
                record.actor, current, candidates, evidence)
            if SC.Performance and type(SC.Performance.record) == "function" then
                SC.Performance.record("zombie-attack", record.id,
                    preciseNowMs() - attackStarted)
            end
            if not attackGuarded then
                record.runtime.lastZombieAttack = resolved
            elseif resolved == true then
                record.runtime.lastZombieAttack = attackReason
                record.runtime.zombieAttack = attackDetail
            end
        end
    end
end

-- One decision callback services several actors instead of one, so reaction time
-- stops scaling with party size (review 2.1/2.2/2.3). It runs two passes within
-- the frame budget the scheduler hands it:
--   1. Critical lane -- every actor in an emergency (grab/threat/downed/rescue) is
--      serviced this callback at a tight interval, capped so a permanently
--      threatened actor can't starve the rest.
--   2. Ordinary round-robin -- multiple actors per callback (not one), each still
--      held to its own per-actor cadence so a single companion never thrashes.
-- The scheduler owns *when* an actor gets CPU; per-actor dueFor only enforces a
-- minimum cadence and is bypassed for the critical lane so an emergency is never
-- gated behind it.
local function decisionTaskCore(current, budgetRemaining)
    if SC.Expedition then
        SC.Diagnostics.guard("expedition", nil, SC.Expedition.pulse)
    end
    if SC.BaseWatch then SC.BaseWatch.pulse() end
    local startedAt = preciseNowMs()
    local records = serviceRoster()
    local total = #records
    if total == 0 then return end
    local currentPlayer = player()
    if currentPlayer == nil or SC.Decision == nil or type(SC.Decision.update) ~= "function" then
        return
    end
    local softBudget = tonumber(budgetRemaining)
    local function overBudget()
        return softBudget ~= nil and (preciseNowMs() - startedAt) >= softBudget
    end
    local function predictedOver(limit)
        return limit ~= nil
            and (preciseNowMs() - startedAt) + decisionServiceEstimateMs > limit
    end
    local function service(record)
        local serviceStartedAt = preciseNowMs()
        local anchor = SC.Expedition
            and SC.Expedition.contextFor(record.actor, currentPlayer)
            or currentPlayer
        if SC.BaseWatch then
            anchor = SC.BaseWatch.contextFor(record.actor, anchor)
        end
        if SC.PickupService then anchor=SC.PickupService.contextFor(record.actor,anchor) end
        serviceRecord(record, current, anchor)
        local elapsed = math.max(0, preciseNowMs() - serviceStartedAt)
        -- A decision beat is not preemptible. Retain a decaying high-water
        -- estimate so the dispatcher does not begin another actor when that work
        -- is likely to push the callback beyond its remaining frame budget.
        if elapsed > 0 then
            decisionServiceEstimateMs = math.max(elapsed,
                decisionServiceEstimateMs * 0.8, 0.1)
        end
    end
    local serviced = {}
    local criticalCache = {}
    local function isCritical(record)
        local actor = record and record.actor or nil
        if actor == nil then return false end
        local cached = criticalCache[actor]
        if cached ~= nil then return cached end
        local value = recordIsCritical(record) == true
        criticalCache[actor] = value
        return value
    end

    -- Classify the stable roster once. Apart from avoiding duplicate native grab
    -- probes in the two lanes, this tells the critical lane whether it must leave
    -- enough headroom for a genuine ordinary actor below.
    local hasOrdinary = false
    for _, record in ipairs(records) do
        if recordServiceable(record) then
            if isCritical(record) ~= true then
                hasOrdinary = true
                criticalDecisionActive[record.actor] = nil
            end
        end
    end

    local ordinaryCap = SC.Config.get("decisionOrdinaryPerTick")
    local ordinaryReserved = SC.Config.get("decisionOrdinaryReservedPerTick")
    local criticalBudget = softBudget
    if criticalBudget ~= nil and hasOrdinary and ordinaryReserved > 0 then
        criticalBudget = math.max(0, criticalBudget - decisionServiceEstimateMs)
    end

    -- Critical lane, serviced from a rotating cursor (LF-03). Scanning from a fixed
    -- prefix every callback let a permanently-critical actor early in the id order
    -- consume the per-callback cap (or frame budget) and starve later critical
    -- actors forever. The cursor resumes where the previous callback stopped, so
    -- critical service rotates fairly across the whole set; each critical actor is
    -- reached within one rotation regardless of where the cap or budget cut off.
    local criticalCap = SC.Config.get("decisionCriticalPerTick")
    local criticalInterval = SC.Config.get("decisionCriticalIntervalMs")
    local criticalDone = 0
    local criticalScanned = 0
    while criticalDone < criticalCap and criticalScanned < total do
        -- Always permit the first emergency beat. Thereafter, use the measured
        -- service estimate rather than discovering the overrun only after another
        -- non-preemptible actor has already executed.
        if criticalDone > 0 and predictedOver(criticalBudget) then break end
        local record
        record, criticalCursor = nextRecord(criticalCursor, records)
        criticalScanned = criticalScanned + 1
        if recordServiceable(record) then
            local critical = isCritical(record)
            if critical then
                local entering = criticalDecisionActive[record.actor] ~= true
                criticalDecisionActive[record.actor] = true
                -- Prime/update the normal cadence even on entry, but do not make a
                -- newly observed emergency wait for Scheduler.dueFor's stagger.
                -- Follow-up service remains bounded by decisionCriticalIntervalMs.
                local due = SC.Scheduler.dueFor(record.id,
                    "decision-critical", criticalInterval, current)
                if entering or due then
                    service(record)
                    serviced[record.id] = true
                    criticalDone = criticalDone + 1
                end
            end
        end
    end

    -- Guarantee a minimum ordinary service per callback even if the critical lane
    -- has already consumed the frame budget, so ordinary actors are not starved
    -- indefinitely under sustained emergencies (R2-05). The budget is only enforced
    -- once that reserved minimum has been met.
    local movementInterval = SC.Config.get("movementIntervalMs")
    local ordinaryDone = 0
    local scanned = 0
    while ordinaryDone < ordinaryCap and scanned < total do
        -- The frame budget is enforced only once the reserved ordinary minimum has
        -- been serviced.
        if ordinaryDone >= ordinaryReserved
            and (overBudget() or predictedOver(softBudget)) then break end
        local record
        record, decisionCursor = nextRecord(decisionCursor, records)
        scanned = scanned + 1
        if recordServiceable(record) and not serviced[record.id] then
            -- Critical actors have their own rotating high-frequency lane. Letting
            -- another critical actor overflow through this lane duplicated costly
            -- combat decisions and could consume the slot reserved for ordinary
            -- movement. Keep both lanes disjoint.
            if isCritical(record) ~= true
                and SC.Scheduler.dueFor(record.id, "decision", movementInterval, current) then
                service(record)
                serviced[record.id] = true
                ordinaryDone = ordinaryDone + 1
            end
        end
    end
end
local function decisionTask(current, budgetRemaining)
    if SC.GameplayUtil and type(SC.GameplayUtil.withSpatialReadBatch) == "function" then
        return SC.GameplayUtil.withSpatialReadBatch(
            decisionTaskCore, current, budgetRemaining)
    end
    return decisionTaskCore(current, budgetRemaining)
end
runtime._decisionTaskForTests = decisionTask
runtime._recordIsCriticalForTests = recordIsCritical
runtime._observedZombieCandidatesForTests = observedZombieCandidates
runtime._refreshPinnedContactsForTests = refreshPinnedContacts
runtime._resetDecisionDispatchForTests = function()
    decisionCursor = 1
    criticalCursor = 1
    criticalDecisionActive = setmetatable({}, { __mode = "k" })
    decisionServiceEstimateMs = 0.5
    return true
end

-- Decide whether an unhealthy native companion should be removed now or tolerated
-- for a bounded settling window. Native validity dips transiently (notably in the
-- frames after a teleport-recovery re-seats the actor), and removing on the first
-- failed check deleted a follower that would have recovered. Returns "defer" until
-- the failure persists past the grace window, then "remove". Pure aside from the
-- runtime.healthFailingSince bookkeeping so it can be unit-tested directly.
local function healthGateDecision(runtimeState, current, grace)
    grace = tonumber(grace) or 1500
    local firstFailAt = runtimeState.healthFailingSince
    if firstFailAt == nil then
        runtimeState.healthFailingSince = current
        return "defer"
    end
    if current - firstFailAt < grace then
        return "defer"
    end
    runtimeState.healthFailingSince = nil
    return "remove"
end
runtime._healthGateDecisionForTests = healthGateDecision

-- Both failures describe a living actor whose world placement has detached and
-- can be repaired in place. Treating the second reason as a generic native-health
-- failure caused the runtime to retire a perfectly live recruit and persistence
-- to create/reclothe a replacement (while the old render/chat shell remained).
local function isRecoverablePlacementFailure(reason)
    reason = tostring(reason or "")
    return reason == "living native companion has no current world square"
        or reason == "living native companion is absent from its square moving-object list"
end
runtime._isRecoverablePlacementFailureForTests = isRecoverablePlacementFailure

local function postedRecoveryNearby(record, px, py)
    local state = type(record) == "table" and record.runtime or nil
    local stable = type(state) == "table" and state.lastStablePosition or nil
    if type(stable) ~= "table" and type(state) == "table"
        and type(state.lastStableSnapshot) == "table" then
        stable = state.lastStableSnapshot.position
    end
    local sx = type(stable) == "table" and tonumber(stable.x) or nil
    local sy = type(stable) == "table" and tonumber(stable.y) or nil
    return px ~= nil and py ~= nil and sx ~= nil and sy ~= nil
        and (px - sx) ^ 2 + (py - sy) ^ 2 <= 30 * 30
end
runtime._postedRecoveryNearbyForTests = postedRecoveryNearby

-- A companion released from an unloaded car goes back to that car's door,
-- found again by its database id. The car can join the cell a moment after
-- its squares load, so wait briefly before using the bare saved position,
-- which may lie under the car body.
local function postedRecoverySquare(record, current)
    local anchor = type(record.runtime) == "table" and record.runtime.unloadedCar or nil
    if type(anchor) ~= "table" or SC.Vehicle == nil
        or type(SC.Vehicle.reloadedCarSquare) ~= "function" then
        return SC.Persistence.loadedRecoverySquare(record)
    end
    local square, reason = SC.Vehicle.reloadedCarSquare(anchor)
    if square ~= nil then return square end
    -- A loaded car without a safe stopped exit must keep its passenger waiting.
    -- The timed position fallback only covers a car that has not loaded again.
    if reason ~= "car_not_loaded" then
        anchor.loadedSince = nil
        return nil
    end
    local fallback = SC.Persistence.loadedRecoverySquare(record)
    if fallback == nil then
        anchor.loadedSince = nil
        return nil
    end
    current = tonumber(current) or 0
    anchor.loadedSince = anchor.loadedSince or current
    if current - anchor.loadedSince < 10000 then return nil end
    return fallback
end
runtime._postedRecoverySquareForTests = postedRecoverySquare

local function followerRecoverySquare(record, currentPlayer, current)
    if type(record.runtime) == "table" and type(record.runtime.unloadedCar) == "table" then
        -- Follow/regroup does not grant a free ride from a different car. Keep
        -- the exact actor at that car's origin until its area is loaded again.
        local square = postedRecoverySquare(record, current)
        return square, square and "unloaded_car" or "deferred_unloaded_car"
    end
    local px, py = SC.GameplayUtil.position(currentPlayer)
    if postedRecoveryNearby(record, px, py) then
        -- A follower resting in the next room can briefly lose native square
        -- membership. Restore near its last verified position, not beside the
        -- player in another room. If that position is unavailable, retry later.
        local persistence = SC.Persistence
        if persistence and type(persistence.loadedRecoverySquare) == "function" then
            local square = postedRecoverySquare(record, current)
            return square, square and "last_verified_position" or "deferred_nearby"
        end
        return nil, "deferred_nearby"
    end
    return recoverySquare(currentPlayer), "catch_up"
end
runtime._followerRecoverySquareForTests = followerRecoverySquare

local function finishNativeDeath(record)
    if SC.PickupService then SC.PickupService.noteDeath(record.actor) end
    local retired, retireReason = SC.Actor.retireDead(record.actor)
    if retired and SC.CompanionLife then SC.CompanionLife.retired(record) end
    if retired and record.source and SC.People then SC.People.markFate(record, "died") end
    if retired and SC.PeopleStrangers then SC.PeopleStrangers.noteDeath(record) end
    if retired and SC.Factions and type(SC.Factions.memberDied) == "function" then
        pcall(SC.Factions.memberDied, retireReason)
    end
    if retired and SC.BaseLife and SC.BaseLife.forgetGoneResident then
        SC.BaseLife.forgetGoneResident(record.id)
    end
    if not retired and retireReason ~= "death_pending" then
        SC.Diagnostics.report("actor-death", record.id,
            "permanent companion death finalization failed", retireReason)
    end
end

local function repairNativeSchedule(record, current)
    local actor = record and record.actor
    if actor == nil then return false, "missing_actor" end
    local seated = SC.Vehicle ~= nil
        and type(SC.Vehicle.isNativeSeated) == "function"
        and SC.Vehicle.isNativeSeated(actor) == true
    if seated then return true, "seated" end
    local scheduledOk, scheduled = invoke(actor, "isScheduled")
    if not scheduledOk then return true, "scheduler_probe_unavailable" end
    if scheduled == true then return true, "scheduled" end
    local repairedOk, repaired = invoke(actor, "ensureScheduled")
    if repairedOk and repaired == true then
        record.runtime.nativeScheduleRepairReportedAt = nil
        print("[LivingFellows][recovery] repaired companion update scheduling actor="
            .. tostring(record.id))
        return true, "repaired"
    end
    if record.runtime.nativeScheduleRepairReportedAt == nil
        or current - record.runtime.nativeScheduleRepairReportedAt >= 30000 then
        record.runtime.nativeScheduleRepairReportedAt = current
        SC.Diagnostics.report("actor-provider", record.id,
            "companion update scheduling recovery deferred",
            "native actor still has its world square")
    end
    return false, "repair_deferred"
end
runtime._repairNativeScheduleForTests = repairNativeSchedule

local function vitalsTask(current)
    local record
    record, vitalsCursor = nextRecord(vitalsCursor, serviceRoster())
    if record == nil or record.actor == nil then return end
    if not SC.Scheduler.dueFor(record.id, "vitals", 1000, current) then return end
    local lifecycle = SC.Lifecycle
    if type(record.runtime) == "table" and record.runtime.inactive == true then
        -- retireDead quarantines a dying actor until vanilla creates its
        -- corpse. Keep polling that exact pending cleanup instead of skipping
        -- every inactive record and leaving ownership stranded indefinitely.
        if record.runtime.dying == true
            and record.runtime.removalPending == true then
            finishNativeDeath(record)
        elseif record.runtime.banditDepartureActor == record.actor
            and lifecycle and lifecycle.has("bandit-prisoner-departure") then
            lifecycle.call("bandit-prisoner-departure", record)
        elseif record.runtime.refugeeDepartureActor == record.actor
            and lifecycle and lifecycle.has("household-refugee-departure") then
            lifecycle.call("household-refugee-departure", record)
        elseif SC.PeopleStrangers then
            SC.PeopleStrangers.retryDeparture(record)
        end
        return
    end
    local deadOk, dead = invoke(record.actor, "isDead")
    if deadOk and dead == true then
        record.runtime = type(record.runtime) == "table" and record.runtime or {}
        record.runtime.dying = true
        -- One line in the log with the body's state at death: which wounds,
        -- whether it was still bleeding, bitten or infected.
        local firstReport = record.runtime.deathReported ~= true
        if firstReport then
            record.runtime.deathReported = true
            local utility = SC.GameplayUtil
            if utility and type(utility.diagnostic) == "function"
                and lifecycle and lifecycle.has("death-report") then
                local summaryOk, summary = pcall(lifecycle.call, "death-report", record.actor)
                utility.diagnostic("death", record.actor,
                    summaryOk and tostring(summary) or "died summary_unavailable")
            end
        end
        if lifecycle then lifecycle.notify("companion-death", record) end
        local escorted = SC.PeopleEscort and SC.PeopleEscort.isEscorted(record)
        if firstReport and record.recruited == true and not escorted
            and lifecycle and lifecycle.has("companion.died") then
            local life = SC.CompanionLife
            local cause = life and life.deathCause and life.deathCause(record)
            lifecycle.notify("companion.died", { companion = record.id, at = current }, { cause = cause })
        end
        finishNativeDeath(record)
        return
    end
    if SC.PeopleStrangers and SC.PeopleStrangers.expire(record, player(), current) then return end
    if SC.Background and type(SC.Background.refreshCarryCapacity) == "function" then
        pcall(SC.Background.refreshCarryCapacity, record.actor)
    end
    if SC.Dialogue and type(SC.Dialogue.monitorMortality) == "function" then
        local farewellOk, farewellReason = pcall(
            SC.Dialogue.monitorMortality, record.actor, player(), nil)
        if not farewellOk then
            SC.Diagnostics.report("last-words", record.id,
                "mortality dialogue probe failed", farewellReason)
        end
    end
    record.runtime = type(record.runtime) == "table" and record.runtime or {}
    -- A car unloaded with its area keeps the companion seated in a removed
    -- object; the reloaded car is a new one. Release the seat so the ordinary
    -- unloaded-area recovery below puts the companion back beside the car.
    if SC.Vehicle ~= nil and type(SC.Vehicle.releaseUnloadedSeat) == "function" then
        local released, anchor = SC.Vehicle.releaseUnloadedSeat(record.actor)
        if released == true and type(anchor) == "table" then
            record.runtime.unloadedCar = anchor
            if anchor.x ~= nil and anchor.y ~= nil then
                record.runtime.lastStablePosition = {
                    x = math.floor(anchor.x), y = math.floor(anchor.y),
                    z = math.floor(anchor.z or 0),
                }
            end
            print("[LivingFellows][recovery] companion released from an unloaded car actor="
                .. tostring(record.id))
        elseif released == false and anchor ~= "not_seated" and anchor ~= "vehicle_loaded" then
            SC.Diagnostics.report("vehicle", record.id,
                "unloaded car seat release deferred", anchor)
        end
    end
    if SC.CompanionLife and SC.CompanionLife.ownsDeparture(record) then return end
    local healthy, healthReason = SC.Actor.validateNative(record.actor)
    if healthy then repairNativeSchedule(record, current) end
    local missingSquare = not healthy and isRecoverablePlacementFailure(healthReason)
    local detachedFromMovingList = not healthy
        and tostring(healthReason)
            == "living native companion is absent from its square moving-object list"
    if missingSquare and SC.Vehicle ~= nil and type(SC.Vehicle.isNativeSeated) == "function"
        and SC.Vehicle.isNativeSeated(record.actor) == true then
        -- Vehicle passengers legitimately leave the square moving-object list.
        -- Pulling one back into the world beside a moving car can place them
        -- under the wheels, and also destroys the native seat transaction.
        healthy, healthReason, missingSquare = true, nil, false
        record.runtime.nativeSquareMissingAt = nil
        record.runtime.vehicleRecoveryDeferred = nil
    end
    if missingSquare then
        -- Do not allow an OnSave pulse during a missing-membership/recovery episode
        -- to promote the transient native coordinates into the durable save.
        record.runtime.positionUnstableUntil = math.max(
            tonumber(record.runtime.positionUnstableUntil) or 0, current + 5000)
        if record.runtime.nativeSquareMissingAt == nil then
            record.runtime.nativeSquareMissingAt = current
            return
        end
        if current - record.runtime.nativeSquareMissingAt < 1200 then return end
        local state = commandState(record)
        local prisoner = SC.BanditCaptivity and SC.BanditCaptivity.isPrisoner(state.formerBandit)
        local factionRecord = SC.Factions
            and type(SC.Factions.isFactionRecord) == "function"
            and SC.Factions.isFactionRecord(record) == true
        local debugProtected = SC.Spawn ~= nil
            and type(SC.Spawn.isDebugProtected) == "function"
            and SC.Spawn.isDebugProtected(record.actor) == true

        -- If the actor still has a loaded square, repair the two native membership
        -- lists in place before considering relocation. ensureScheduled() calls the
        -- companion's idempotent ensureWorldMembership() and therefore preserves
        -- its exact position, appearance, inventory, path and action state. A
        -- previous fallback also unpacked SC.Call.method backwards here, passing
        -- the success Boolean as an IsoGridSquare; after that failed, the follower
        -- branch moved the actor beside the player and looked like a one-tile wall
        -- teleport.
        if detachedFromMovingList then
            local scheduledOk, scheduled = invoke(record.actor, "ensureScheduled")
            if scheduledOk and scheduled == true then
                healthy, healthReason = SC.Actor.validateNative(record.actor)
                if healthy then
                    record.runtime.nativeSquareMissingAt = nil
                    record.runtime.vehicleRecoveryDeferred = nil
                    record.runtime.postedRecoveryDeferred = nil
                    print("[LivingFellows][recovery] repaired companion world membership in place.")
                end
            end
        end

        if not healthy and factionRecord then
            local handled, factionReason = SC.Factions.handleMissingSquare(record, player())
            if handled then
                record.runtime.nativeSquareMissingAt = nil
                return
            end
            SC.Diagnostics.report("faction", record.id,
                "faction actor missing-square recovery deferred", factionReason)
            return
        elseif not healthy and SC.Expedition
            and SC.Expedition.isMember(record.actor) then
            record.runtime.nativeSquareMissingAt = current
            record.runtime.expeditionPlacementDeferred = true
            SC.Expedition.notePlacementFailure(record.actor, healthReason)
            SC.Diagnostics.report("expedition", record.id,
                "remote member placement retained for native recovery", healthReason)
            return
        elseif not healthy and prisoner and SC.BanditCaptivity.isExpired(state.formerBandit)
            and lifecycle and lifecycle.has("bandit-prisoner-departure") then
            lifecycle.call("bandit-prisoner-departure", record)
            return
        elseif not healthy and SC.HouseholdRefugee and SC.HouseholdRefugee.isLeaving(state)
            and lifecycle and lifecycle.has("household-refugee-departure") then
            lifecycle.call("household-refugee-departure", record)
            return
        elseif not healthy and (state.recruited == true or prisoner or state.householdRefugee == true
            or SC.PeopleStrangers and SC.PeopleStrangers.is(record)) then
            local currentPlayer = player()
            -- Only a following companion catches up to the player. Posted
            -- companions stay at their last verified position while the player
            -- is away, then reattach the same native actor when that area loads.
            -- "Loads" is the whole rule, as when a save is restored: waiting for
            -- the player to come within 30 tiles left companions missing from a
            -- loaded, visible area (the chunk map reaches about 76 tiles) until
            -- a restart.
            if record.rescueLeg ~= nil or state.order ~= "follow" and state.order ~= "regroup"
                or SC.PeopleStrangers and SC.PeopleStrangers.is(record) then
                record.runtime.nativeSquareMissingAt = current
                record.runtime.postedRecoveryDeferred = true
                if SC.Persistence
                    and type(SC.Persistence.loadedRecoverySquare) == "function" then
                    local square = postedRecoverySquare(record, current)
                    local recovered, recoverReason
                    if square then
                        recovered, recoverReason = SC.Actor.recover(record.actor, square)
                    end
                    if recovered == true then
                        healthy, healthReason = SC.Actor.validateNative(record.actor)
                        if healthy then
                            record.runtime.nativeSquareMissingAt = nil
                            record.runtime.postedRecoveryDeferred = nil
                            record.runtime.unloadedCar = nil
                            print("[LivingFellows][recovery] posted companion restored in place actor="
                                .. tostring(record.id))
                        end
                    elseif square ~= nil then
                        SC.Diagnostics.report("actor-provider", record.id,
                            "posted companion in-place recovery deferred", recoverReason)
                    end
                end
                if healthy then
                    record.runtime.postedRecoveryDeferred = nil
                else
                    return
                end
            end
            record.runtime.postedRecoveryDeferred = nil
            if not healthy then
                local playerVehicleOk, playerVehicle = invoke(currentPlayer, "getVehicle")
                if playerVehicleOk and playerVehicle ~= nil
                    and type(record.runtime.unloadedCar) ~= "table" then
                    -- A follower that missed boarding may unload while the player
                    -- drives away. Keep its registry record intact and recover it
                    -- only after the player exits instead of teleporting it into a
                    -- moving vehicle's collision path.
                    record.runtime.nativeSquareMissingAt = current
                    record.runtime.vehicleRecoveryDeferred = true
                    return
                end
                local square, recoveryKind = followerRecoverySquare(record, currentPlayer, current)
                local recovered = square and SC.Actor.recover(record.actor, square)
                if recovered == true then
                    healthy, healthReason = SC.Actor.validateNative(record.actor)
                    if healthy then
                        record.runtime.nativeSquareMissingAt = nil
                        record.runtime.vehicleRecoveryDeferred = nil
                        record.runtime.unloadedCar = nil
                        print("[LivingFellows][recovery] recruited companion rejoined actor="
                            .. tostring(record.id) .. " placement=" .. tostring(recoveryKind))
                    end
                end
            end
        elseif not healthy and debugProtected then
            local currentPlayer = player()
            local square, squareReason = SC.Spawn.chooseDebugSquare(currentPlayer)
            if square == nil then
                square = recoverySquare(currentPlayer)
                if square ~= nil then squareReason = "near-player recovery fallback" end
            end
            local recovered, recoverReason
            if square then recovered, recoverReason = SC.Actor.recover(record.actor, square) end
            if recovered == true then
                healthy, healthReason = SC.Actor.validateNative(record.actor)
                if healthy then
                    record.runtime.nativeSquareMissingAt = nil
                    SC.Spawn.debugLog("recovered", record.actor, currentPlayer,
                        "unloaded_before_discovery:" .. tostring(squareReason or "debug_square"))
                end
            else
                SC.Diagnostics.report("debug-spawn", record.id,
                    "undiscovered debug companion retained while unloaded",
                    recoverReason or squareReason or "no recovery square")
                return
            end
        elseif not healthy then
            if SC.TraderVisits and SC.TraderVisits.retainsActor(record.id) then return end
            local debugDescription = SC.Spawn ~= nil
                and type(SC.Spawn.debugDescription) == "function"
                and SC.Spawn.debugDescription(record.actor, player()) or nil
            local removed, removeReason = SC.Actor.remove(record.actor)
            if not removed then
                SC.Diagnostics.report("actor-provider", record.id,
                    "unloaded encounter cleanup failed", removeReason)
            else
                if SC.FirstMeeting then SC.FirstMeeting.retired(record.id) end
                if debugDescription ~= nil then
                    print("[LivingFellows][debug-spawn] event=removed " .. debugDescription
                        .. " reason=unloaded_after_discovery")
                else
                    print("[LivingFellows][encounter] unloaded neutral companion retired.")
                end
            end
            return
        end

        -- Recruited/faction/debug-protected actors are never destructively
        -- retired for a placement-only failure. If repair did not settle on this
        -- pulse, preserve the same native actor and retry; persistence must not
        -- manufacture a replacement body for this condition.
        if not healthy and (state.recruited == true or factionRecord or debugProtected) then
            record.runtime.nativeSquareMissingAt = current
            SC.Diagnostics.report("actor-provider", record.id,
                "companion placement recovery retained for retry", healthReason)
            return
        end
    elseif healthy then
        record.runtime.nativeSquareMissingAt = nil
        record.runtime.expeditionPlacementDeferred = nil
        record.runtime.unloadedCar = nil
        if SC.Expedition then
            SC.Expedition.notePlacementRestored(record.actor)
        end
    end
    if healthy then
        record.runtime.healthFailingSince = nil
        if SC.Persistence and type(SC.Persistence.noteStablePosition) == "function" then
            SC.Persistence.noteStablePosition(record, current)
        end
        -- Sustained healthy activation clears the repeated-retirement history so a
        -- single transient dip does not accumulate toward the recovery quarantine
        -- ceiling (R2-02). Only a spawn that stays healthy long enough counts.
        if record.runtime.healthySince == nil then record.runtime.healthySince = current end
        if SC.Persistence and type(SC.Persistence.clearRecoveryHistory) == "function"
            and current - record.runtime.healthySince
                >= ((SC.Config and SC.Config.get("recoverySustainedHealthMs")) or 30000) then
            SC.Persistence.clearRecoveryHistory(record.id)
        end
    else
        record.runtime.healthySince = nil
    end
    if not healthy then
        -- A genuinely dead actor is already retired by the death path above; here
        -- native validity has merely dipped, which happens transiently (notably in
        -- the handful of frames after a teleport-recovery re-seats the actor on a
        -- fresh square). Removing on the first failed check deleted a follower that
        -- would have settled a moment later (playtest: "teleported to me, then a
        -- health-check despawned her, body never came back"). Tolerate a bounded
        -- window so only a persistently broken actor is torn down.
        -- Snapshot a recruited/faction companion on the first failed check, while
        -- it is still mostly intact, so a later retirement can recover it even if
        -- the native instance degrades further before the grace window elapses.
        local recruitState = commandState(record)
        local recoverable = recruitState.recruited == true or recruitState.householdRefugee == true
            or (SC.BanditCaptivity and SC.BanditCaptivity.isPrisoner(recruitState.formerBandit)) == true
            or (SC.Factions and type(SC.Factions.isFactionRecord) == "function"
                and SC.Factions.isFactionRecord(record) == true)
        if recoverable and record.runtime.healthFailingSince == nil
            and SC.Persistence and type(SC.Persistence.captureRecord) == "function" then
            local okCapture, snapshot = pcall(SC.Persistence.captureRecord, record)
            if okCapture and type(snapshot) == "table" then
                record.runtime.lastStableSnapshot = snapshot
            end
        end
        local grace = (SC.Config and type(SC.Config.get) == "function"
            and SC.Config.get("runtimeHealthGraceMs")) or 1500
        if healthGateDecision(record.runtime, current, grace) ~= "remove" then
            return
        end
        -- Recoverable retirement (LF-01): a still-living recruit must never be
        -- silently deleted. Preserve it into the persistence recovery queue before
        -- native cleanup; if it cannot be preserved (no capture and no prior
        -- snapshot), keep it registered and retry rather than destroying it.
        if recoverable then
            local retained, retainReason = false, nil
            if SC.Persistence and type(SC.Persistence.retainForRecovery) == "function" then
                local okRetain, ok, reason = pcall(SC.Persistence.retainForRecovery, record)
                retained = okRetain and ok == true
                retainReason = okRetain and reason or ok
            end
            if not retained then
                SC.Diagnostics.report("actor-provider", record.id,
                    "recoverable retirement blocked; recruit kept to avoid permanent loss",
                    retainReason)
                record.runtime.healthFailingSince = nil
                return
            end
        end
        SC.Diagnostics.report("actor-provider", record.id,
            "native companion failed its runtime health gate", healthReason)
        local debugDescription = SC.Spawn ~= nil
            and type(SC.Spawn.debugDescription) == "function"
            and SC.Spawn.debugDescription(record.actor, player()) or nil
        local removed, removeReason = SC.Actor.remove(record.actor)
        if not removed then
            SC.Diagnostics.report("actor-provider", record.id,
                "unhealthy native companion cleanup failed", removeReason)
        elseif debugDescription ~= nil then
            print("[LivingFellows][debug-spawn] event=removed " .. debugDescription
                .. " reason=native_health_gate:" .. tostring(healthReason):gsub("[\r\n]", " "))
        end
        return
    end
    local guarded, summary, reason = SC.Diagnostics.guard("vitals", record.id,
        SC.Vitals.summary, record.actor)
    if not guarded then return end
    if summary ~= nil then
        record.runtime.vitals = summary
        if SC.VitalsTrace and type(SC.VitalsTrace.report) == "function" then
            pcall(SC.VitalsTrace.report, record, current)
        end
    else
        SC.Diagnostics.report("vitals", record.id, "native vitals update failed", reason)
    end
end
runtime._vitalsTaskForTests = vitalsTask

local function restoreTask()
    SC.Persistence.restorePulse(player())
end

local function tradeRecoveryTask()
    if SC.Trade ~= nil and type(SC.Trade.recoverPending) == "function" then
        SC.Trade.recoverPending(player(),
            SC.Config.get("tradeRecoveryPerPulse"))
    end
end

local function saveRequestTask()
    local requested, reason = SC.Persistence.requestScheduledSave(player())
    if requested ~= true and reason ~= "retry_delayed" then
        SC.Diagnostics.report("persistence", nil,
            "scheduled save request reported failure", reason)
    end
    return requested, reason
end

local function savePulseTask()
    local status, reason = SC.Persistence.pulse()
    if status == "failed" then
        SC.Diagnostics.report("persistence", nil,
            "scheduled save pulse reported failure", reason)
    end
    -- Camp is waiting on this checkpoint. Give its short capture slices the
    -- next available scheduler turn without speeding up ordinary autosaves.
    local waitingForCamp = status == "yielded" and reason ~= "inventory_settling"
        and SC.Persistence.hasScheduledCheckpoint()
    return status ~= "failed", reason, waitingForCamp
end

local CAMP_RETURN_SAVE_MAX_DELAY_MS = 24
local CAMP_RETURN_RECAPTURE_MAX_DELAY_MS = 1

local function spawnCompletionTask(current)
    if SC.Spawn == nil or type(SC.Spawn.pollPending) ~= "function" then return end
    local status, detail, source = SC.Spawn.pollPending()
    if status == "spawned" then
        lastDebugSpawnReportAt = current
        lastDebugSpawnReason = nil
        if source == "debug" and SC.Spawn.debugLog("spawned", detail, player(), "deferred") then
            return
        end
        print("[LivingFellows][" .. tostring(source or "deferred-spawn")
            .. "] companion spawned")
    elseif status == "failed" then
        local reason = tostring(detail or "unknown spawn rejection")
        lastDebugSpawnReportAt = current
        lastDebugSpawnReason = reason
        print("[LivingFellows][" .. tostring(source or "deferred-spawn")
            .. "] rejected: " .. reason)
    end
end

local function productionSpawnTask(current)
    SC.Spawn.productionPulse(player(), SC.State, current)
end

local function backgroundBudget(remaining)
    local clock = SC.Performance.preciseNowMs
    local deadline = clock() + math.max(0, math.min(1, tonumber(remaining) or 1))
    return function() return math.max(0, deadline - clock()) end
end

local function factionTask(current, remaining)
    if SC.Factions and type(SC.Factions.pulse) == "function" then
        return SC.Factions.pulse(player(), current, backgroundBudget(remaining))
    end
end

local function uiTask()
    if SC.UI ~= nil and type(SC.UI.scheduledRefresh) == "function" then
        SC.UI.scheduledRefresh()
    end
end

local function nearbyInventoryTask()
    if SC.UIBridge and type(SC.UIBridge.refreshNearbyInventory) == "function" then
        SC.UIBridge.refreshNearbyInventory(player())
    end
end

local observedBridgeGeneration = nil
local function bridgeGenerationTask()
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge == nil or not SC.Call then return end
    local called, generation = SC.Call.static(bridge, "getBootstrapGeneration")
    generation = called and tonumber(generation) or nil
    if generation == nil then return end
    if observedBridgeGeneration ~= nil and observedBridgeGeneration ~= generation
        and type(SC.Call.resetMethodCache) == "function" then
        SC.Call.resetMethodCache()
    end
    observedBridgeGeneration = generation
end

local function baseMaintenanceTask(current, remaining)
    if SC.CampFireResponse then SC.CampFireResponse.pulse(backgroundBudget(remaining)) end
    if SC.BaseWork ~= nil and type(SC.BaseWork.auditMaintenance) == "function" then
        return SC.BaseWork.auditMaintenance(player(), backgroundBudget(remaining))
    end
end

local function infectionCrisisTask(current)
    if SC.InfectionCrisis ~= nil and type(SC.InfectionCrisis.pulse) == "function" then
        SC.InfectionCrisis.pulse(player(), current)
    end
end

local function communityTask(current)
    if SC.Autonomy ~= nil and type(SC.Autonomy.pulse) == "function" then
        SC.Autonomy.pulse(player(), current)
    end
end

-- Private diaries: one recruited companion per pulse. Bounded observation only;
-- writing itself happens later inside supervised downtime.
local function diaryTask(current)
    if SC.Diary ~= nil and type(SC.Diary.pulse) == "function" then
        SC.Diary.pulse(player(), current)
    end
end

-- Party banter: place remarks, idle jokes, first meetings and camp chats.
local function banterTask(current)
    if SC.Banter ~= nil and type(SC.Banter.update) == "function" then
        SC.Banter.update(player(), serviceRoster(), current)
    end
    -- Work and expedition talk keeps its own pacing; it only shares the lane.
    if SC.WorkVoice ~= nil and type(SC.WorkVoice.update) == "function" then
        SC.WorkVoice.update(player(), serviceRoster(), current)
    end
end

local function companionGiftTask(current)
    if SC.CompanionGifts and type(SC.CompanionGifts.pulse) == "function" then
        SC.CompanionGifts.pulse(player(), serviceRoster(), current)
    end
end

-- Companions near the player point out car keys on the ground (SCKeySpotter).
local function keySpottingTask(current)
    if SC.KeySpotter and type(SC.KeySpotter.pulse) == "function" then
        SC.KeySpotter.pulse(player(), serviceRoster(), current)
    end
end

-- Body language: yawns, stretches, sneezes and workout chatter. Animation only.
local function gesturesTask(current)
    if SC.Gestures ~= nil and type(SC.Gestures.update) == "function" then
        SC.Gestures.update(player(), serviceRoster(), current)
    end
    if SC.BodyLanguage ~= nil and type(SC.BodyLanguage.update) == "function" then
        SC.BodyLanguage.update(player(), serviceRoster(), current)
    end
    if SC.Idle ~= nil and type(SC.Idle.update) == "function" then
        SC.Idle.update(player(), serviceRoster(), current)
    end
end

-- Heads that follow somebody. Often, so that they move evenly.
local function gazeTask(current)
    if SC.Gaze ~= nil then SC.Gaze.update(player(), serviceRoster(), current) end
end

local function vehicleTask()
    local currentPlayer = player()
    if currentPlayer == nil then return end
    if SC.Vehicle ~= nil and type(SC.Vehicle.restorePulse) == "function" then
        SC.Vehicle.restorePulse()
    end
    local ok, currentVehicle = invoke(currentPlayer, "getVehicle")
    if not ok then return end
    if SC.FieldWork and SC.FieldWork.leaderPulse then
        SC.FieldWork.leaderPulse(currentPlayer)
    end
    if currentVehicle ~= nil and SC.FieldWork then
        SC.FieldWork.observePlayerVehicle(currentVehicle)
    end
    if lastPlayerVehicle ~= nil and currentVehicle == nil then
        -- Retry the just-exited vehicle's stranded passengers on later pulses within
        -- a bounded window, instead of consuming the exit after a single attempt: a
        -- missing exit square or a temporary spawn rejection is recoverable (LF-04).
        local _, remaining = SC.Vehicle.restoreForVehicle(lastPlayerVehicle, currentPlayer)
        if type(remaining) == "number" and remaining > 0 then
            local now = nowMs()
            if vehicleRestoreDeadline == nil then
                vehicleRestoreDeadline = now
                    + (SC.Config.get("vehicleRestoreRetryWindowMs"))
            end
            if now < vehicleRestoreDeadline then return end
        end
    end
    vehicleRestoreDeadline = nil
    lastPlayerVehicle = currentVehicle
end

local function loopedEmoteTask(current)
    local visual = SC.NativeVisualActions
    if not visual or type(visual.releaseLoopedEmote) ~= "function" then return true end
    for _, record in ipairs(serviceRoster()) do
        if recordServiceable(record) then
            visual.releaseLoopedEmote(record.actor, current)
        end
    end
    return true
end

local function registerTasks()
    SC.Scheduler.reset(true)
    local generatorPulseAt = -math.huge
    -- Advance the startup scans onto different frames without changing the
    -- intervals between later runs or continuations.
    local definitions = {
        { name = "decision", intervalMs = 1, priority = 100, run = decisionTask, lane = "critical" },
        { name = "vitals", intervalMs = 25, priority = 80, run = vitalsTask, lane = "critical" },
        { name = "vehicle", intervalMs = 250, priority = 70, run = vehicleTask, lane = "critical" },
        { name = "looped-emotes", intervalMs = 500, priority = 65, run = loopedEmoteTask, lane = "normal" },
        { name = "driving", intervalMs = 250, priority = 60, lane = "normal", run = function(current)
            if SC.Driving and type(SC.Driving.tick) == "function" then
                return SC.Driving.tick(current)
            end
            return true
        end },
        { name = "convoy", intervalMs = 250, priority = 60, lane = "normal", run = function(current)
            return SC.Convoy.tick(current)
        end },
        { name = "taxi-service", intervalMs = 250, priority = 59, lane = "normal", run = function(current)
            if SC.TaxiService and type(SC.TaxiService.tick) == "function" then
                return SC.TaxiService.tick(current)
            end
            return true
        end },
        { name = "trader-visits", intervalMs = 250, priority = 59, lane = "normal", run = function(current)
            return not SC.TraderVisits or SC.TraderVisits.tick(current)
        end },
        { name = "roadside-encounters", intervalMs = 100, priority = 59, lane = "normal", run = function(current)
            return not SC.OddballRoadside or SC.OddballRoadside.tick(current, player())
        end },
        { name = "camp-pickup", intervalMs = 250, priority = 59, lane = "normal", run = function(current)
            return not SC.PickupService or SC.PickupService.tick(current)
        end },
        { name = "restore", intervalMs = 1000, priority = 50, run = restoreTask, lane = "high" },
        { name = "trade-recovery", intervalMs = SC.Config.get("tradeRecoveryIntervalMs"), priority = 45,
            run = tradeRecoveryTask, lane = "high" },
        { name = "spawn-completion", intervalMs = 100, priority = 32, run = spawnCompletionTask, lane = "normal" },
        { name = "encounter-spawn", intervalMs = SC.Config.get("productionSpawnCheckIntervalMs"), priority = 31,
            run = productionSpawnTask, lane = "background" },
        { name = "first-hour-guidance", intervalMs = 1000, priority = 10, lane = "background", run = function(current)
            if SC.FirstMeeting then SC.FirstMeeting.pulse() end
            if SC.Guidance then return SC.Guidance.pulse(player(),current) end
            return true
        end },
        { name = "factions", intervalMs = SC.Config.get("factionPulseIntervalMs"), priority = 30,
            run = factionTask, lane = "normal", continuations = true },
        -- A larger roster needs several small panel slices. Admit each due
        -- slice promptly so a complete pass stays responsive at 16 members.
        { name = "ui-refresh", intervalMs = 50, priority = 20, run = uiTask, lane = "background",
            fixedInterval = true, maxDelayMs = 1, enabled = function()
                return SC.UI ~= nil and type(SC.UI.isOpen) == "function" and SC.UI.isOpen()
            end },
        { name = "nearby-inventory", intervalMs = 250, priority = 22, run = nearbyInventoryTask,
            lane = "background", startupAdvanceMs = 30 },
        { name = "computer-services", intervalMs = 1000, priority = 21, lane = "background",
            startupAdvanceMs = 110, run = function(current, remaining)
                current = tonumber(current) or nowMs()
                local budget = backgroundBudget(remaining)
                local guard = SC.Diagnostics.guard
                if SC.TerminalHardware then guard("terminal-hardware", nil, SC.TerminalHardware.pulse) end
                if SC.RadioWork then guard("radio-work", nil, SC.RadioWork.pulse) end
                if SC.People and SC.People.pulse then guard("people", nil, SC.People.pulse) end
                if SC.Scenarios then guard("scenarios", nil, SC.Scenarios.pulse) end
                if SC.Quests then guard("quests", nil, SC.Quests.pulse) end
                if SC.Notes and SC.Notes.hasDefinitions() then guard("notes", nil, SC.Notes.pulse) end
                if SC.ScenarioUI then guard("scenario-window", nil, SC.ScenarioUI.update) end
                if SC.CompanionControl then guard("companion-control", nil, SC.CompanionControl.pulse) end
                if SC.PreparedPlaces and SC.PreparedPlaces.hasOrders() then
                    guard("prepared-places", nil, SC.PreparedPlaces.pulse, current)
                end
                if SC.PlaceProtection then guard("door-protection", nil, SC.PlaceProtection.pulse) end
                if SC.PeopleEscort then guard("people-escort", nil, SC.PeopleEscort.pulse, current) end
                if SC.AddonStandoff then guard("people-standoff", nil, SC.AddonStandoff.pulse, current) end
                if SC.ExternalNpcs then guard("external-npcs", nil, SC.ExternalNpcs.pulse, current) end
                if SC.CompanionLife then guard("companion-life", nil, SC.CompanionLife.pulse, player(), current) end
                if SC.PeopleStrangers then guard("people", nil, SC.PeopleStrangers.pulse) end
                if SC.CompanionView then guard("people-health", nil, SC.CompanionView.pulseHealth, current) end
                if SC.GridControl then guard("grid-control", nil, SC.GridControl.pulse) end
                if SC.PowerNight then guard("power-night", nil, SC.PowerNight.pulse) end
                if SC.Broadcast then guard("last-broadcast", nil, SC.Broadcast.pulse, player(), current) end
                if SC.BroadcastMarla then guard("last-broadcast-marla", nil, SC.BroadcastMarla.pulse, player(), current) end
                if SC.BroadcastMall then guard("last-broadcast-mall", nil, SC.BroadcastMall.pulse, current) end
                if current - generatorPulseAt >= 1000 or current < generatorPulseAt then
                    generatorPulseAt = current
                    if SC.GeneratorServices then guard("generator-services", nil, SC.GeneratorServices.pulse) end
                end
                if SC.BuildingControls then guard("building-controls", nil, SC.BuildingControls.pulse, budget) end
                return true
            end },
        -- An arrival's search for a way in: a slice each frame, only while one runs.
        { name = "people-search", intervalMs = 16, priority = 21, lane = "background", fixedInterval = true,
            maxDelayMs = 100, enabled = function()
                return SC.People ~= nil and SC.People.searching ~= nil and SC.People.searching()
            end, run = function()
                -- Its own few milliseconds: what the lane has left would stretch a search to minutes.
                SC.Diagnostics.guard("people", nil, SC.People.searchPulse)
                return true
            end },
        { name = "place-watches", intervalMs = 1000, priority = 21, lane = "background",
            fixedInterval = true, continuations = true, enabled = function()
                return SC.Places ~= nil and SC.Places.watchCount() > 0
            end,
            run = function(current, remaining)
                return SC.Places.pulse(current, backgroundBudget(remaining))
            end },
        -- An add-on's conversation: its close checks and the person's hold, only while one runs.
        -- Never more than a second late, so LF's five-second hold cannot lapse under load.
        { name = "addon-dialogue", intervalMs = 250, priority = 21, lane = "background", fixedInterval = true,
            maxDelayMs = 1000, enabled = function()
                return SC.AddonDialogue ~= nil and SC.AddonDialogue.isOpen()
            end,
            run = function()
                SC.Diagnostics.guard("addon-dialogue", nil, SC.AddonDialogue.pulse)
                return true
            end },
        { name = "addon-scenes", intervalMs = SC.Config.get("addonScenePulseMs"),
            priority = 21, lane = "background", fixedInterval = true, maxDelayMs = 1000, enabled = function()
                return SC.AddonScenes ~= nil and SC.AddonScenes.isRunning()
            end,
            run = function()
                SC.Diagnostics.guard("addon-scenes", nil, SC.AddonScenes.pulse)
                return true
            end },
        { name = "place-clearing", intervalMs = 100, priority = 21, lane = "background", fixedInterval = true,
            enabled = function()
                return SC.PlaceClearing ~= nil and SC.PlaceClearing.activeCount() > 0
            end,
            run = function()
                SC.Diagnostics.guard("place-clearing", nil, SC.PlaceClearing.pulse)
                return true
            end },
        { name = "building-scan", intervalMs = 100, priority = 21, lane = "background", fixedInterval = true,
            run = function(_, remaining)
                if SC.BuildingScan then SC.BuildingScan.pulse(backgroundBudget(remaining)) end
                return true
            end },
        { name = "terminal-callback", intervalMs = 100, priority = 21, lane = "background", fixedInterval = true,
            run = function(current)
                local guard = SC.Diagnostics.guard
                if SC.TerminalLockPhone then guard("terminal-lock-phone", nil, SC.TerminalLockPhone.pulse, current) end
                if SC.TerminalLockRadio then guard("terminal-lock-radio", nil, SC.TerminalLockRadio.pulse, current) end
                return true
            end },
        { name = "bridge-generation", intervalMs = 1000, priority = 21, run = bridgeGenerationTask, lane = "background" },
        { name = "base-maintenance", intervalMs = SC.Config.get("baseAuditIntervalMs"), priority = 19,
            run = baseMaintenanceTask, lane = "background", startupAdvanceMs = 190, continuations = true },
        { name = "infection-crisis", intervalMs = SC.Config.get("infectionCrisisIntervalMs"), priority = 18,
            run = infectionCrisisTask, lane = "normal" },
        { name = "community", intervalMs = SC.Config.get("communityPulseIntervalMs"), priority = 17,
            run = communityTask, lane = "background" },
        { name = "banter", intervalMs = SC.Config.get("banterPulseIntervalMs"), priority = 16,
            run = banterTask, lane = "background", maxDelayMs = 5000 },
        { name = "companion-gifts", intervalMs = 5000, priority = 15, run = companionGiftTask, lane = "background" },
        { name = "key-spotting", intervalMs = 1000, priority = 15, run = keySpottingTask, lane = "background" },
        { name = "gaze", intervalMs = 33, priority = 15, run = gazeTask, lane = "background", fixedInterval = true },
        { name = "gestures", intervalMs = SC.Config.get("gesturesPulseIntervalMs"), priority = 15,
            run = gesturesTask, lane = "background" },
        { name = "diary", intervalMs = SC.Config.get("diaryPulseIntervalMs"), priority = 14,
            run = diaryTask, lane = "background" },
        { name = "persistence-request", intervalMs = SC.Config.get("persistenceIntervalMs"), priority = 10,
            run = saveRequestTask, lane = "background", reportFailure = true },
        { name = "persistence", intervalMs = SC.Config.get("persistencePulseIntervalMs"), priority = 9,
            run = savePulseTask, lane = "background", reportFailure = true, fixedInterval = true, continuations = true },
    }
    for _, definition in ipairs(definitions) do
        local advance = definition.startupAdvanceMs
        local called, ok, reason = pcall(SC.Scheduler.register, definition.name,
            definition.intervalMs, definition.priority, definition.run, {
                lane = definition.lane, reportFailure = definition.reportFailure == true,
                fixedInterval = definition.fixedInterval == true,
                maxDelayMs = definition.maxDelayMs,
                initialDelayMs = advance and math.max(1, definition.intervalMs - advance) or nil,
                enabled = not definition.enabled or definition.enabled(),
                continuations = definition.continuations == true,
            })
        if not called or ok ~= true then
            SC.Scheduler.reset(true)
            tasksRegistered = false
            return false, "scheduler task " .. definition.name .. " failed: "
                .. tostring(called and reason or ok)
        end
    end
    tasksRegistered = true
    return true
end

-- Keep every live native companion in both its square's moving-object list and
-- the cell's update list. A manually constructed non-local actor can fall out of
-- either Build 42 collection; the former triggered destructive health recovery,
-- while the latter stopped simulation. This runs on the always-live player tick,
-- so it can repair the same actor even while that actor is not itself being ticked.
local function ensureCompanionsScheduled()
    local registry = SC.Registry
    if type(registry) ~= "table" or type(registry.living) ~= "function" then return end
    local ok, actors = pcall(registry.living)
    if not ok or type(actors) ~= "table" then return end
    local utility = SC.GameplayUtil
    if type(utility) ~= "table" or type(utility.call) ~= "function" then return end
    for _, actor in ipairs(actors) do
        if actor ~= nil then utility.call(actor, "ensureScheduled") end
    end
end

-- ensureScheduled is idempotent and cheap -- it repairs only missing memberships.
-- Re-verifying every single frame (review 2.6) is almost always a no-op that still
-- pays for a full roster scan. Run it instead as a bounded integrity pulse, forced
-- immediately whenever the roster size changes (add/recover/removal) so a newly
-- placed or re-seated actor is fully registered at once.
local scheduleRepairAt = -math.huge
local scheduleRepairKey = nil
local campFloorSurveyAt = -math.huge
local function scheduleRepairRosterKey()
    if type(SC.Registry) ~= "table"
        or type(SC.Registry.version) ~= "function" then return 0 end
    return SC.Registry.version()
end

local function productionTickCore(current, tickStarted)
    local now = tonumber(current) or nowMs()
    if SC.GameplayUtil and type(SC.GameplayUtil.advanceActiveClock) == "function" then
        SC.GameplayUtil.advanceActiveClock(current)
    end
    if SC.BanditsAdapter and type(SC.BanditsAdapter.pulse) == "function" then
        pcall(SC.BanditsAdapter.pulse)
    end
    if SC.ALifeAdapter and type(SC.ALifeAdapter.pulse) == "function" then
        pcall(SC.ALifeAdapter.pulse)
    end
    local key = scheduleRepairRosterKey()
    if key ~= scheduleRepairKey
        or (now - scheduleRepairAt) >= SC.Config.get("scheduleRepairIntervalMs") then
        ensureCompanionsScheduled()
        scheduleRepairAt = now
        scheduleRepairKey = key
    end
    -- CB-01. The zombie attack graph loses its target every frame: postupdate
    -- recomputes canSeeTarget from isTargetVisible(), which cannot find a
    -- detached companion. Restoring it only on the budgeted decision lane left
    -- the graph blind for most frames between services, so an attack the engine
    -- should have sustained was dropped and re-entered -- the bite/lunge
    -- stutter. This pass walks only pairs a resolve already validated (never
    -- the world, never the zombie list) and never requests attack entry, so it
    -- is cheap enough to run before the budgeted work rather than inside it.
    if SC.ZombieAttack and type(SC.ZombieAttack.sustainPulse) == "function" then
        pcall(SC.ZombieAttack.sustainPulse, now)
    end
    -- A native bobber advances every frame, while the decision lane only runs
    -- every few hundred milliseconds. Keep it on this central tick hook.
    if SC.Fishing and type(SC.Fishing.onTick) == "function" then
        SC.Fishing.onTick()
    end
    -- Peek is direct player input and must remain frame-smooth even when the AI
    -- scheduler yields under load. It only polls one key and writes one bounded
    -- camera offset while active or returning to the player.
    if SC.ViewControl and type(SC.ViewControl.update) == "function" then
        pcall(SC.ViewControl.update)
    end
    if SC.Steering and type(SC.Steering.update) == "function" then
        pcall(SC.Steering.update)
    end
    if SC.Rescue and SC.Rescue.update then SC.Rescue.update() end
    -- The medical panel owns a short movement hold while the player treats a
    -- companion. Maintain it on the central tick so closing or interrupting
    -- treatment releases the hold without a second OnTick listener.
    if SC.MedicalUI and type(SC.MedicalUI.current) == "function"
        and SC.MedicalUI.current()
        and type(SC.MedicalUI.maintain) == "function" then
        pcall(SC.MedicalUI.maintain)
    end
    if SC.PlayerCare and type(SC.PlayerCare.update) == "function" then
        local ok, reason = pcall(SC.PlayerCare.update)
        if not ok then SC.Diagnostics.report("player-care", nil, "care update failed", reason) end
    end
    if SC.Vehicle and type(SC.Vehicle.tickSeatAnimations) == "function" then
        local ok, reason = pcall(SC.Vehicle.tickSeatAnimations)
        if not ok then SC.Diagnostics.report("vehicle-animation", nil, "seat update failed", reason) end
    end
    if now - campFloorSurveyAt >= 100
        and SC.BaseLife and type(SC.BaseLife.autoExtendFloors) == "function" then
        campFloorSurveyAt = now
        pcall(SC.BaseLife.autoExtendFloors, 12)
    end
    -- While the crew waits for its return checkpoint, give the existing
    -- budgeted save slice a deadline even under sustained camp activity.
    if type(SC.Scheduler.setMaxDelay) == "function" then
        local waitingForReturn = SC.Persistence.hasScheduledCampReturn
            and SC.Persistence.hasScheduledCampReturn()
        local urgentRecapture = waitingForReturn and SC.Persistence.hasUrgentCampReturnRecapture
            and SC.Persistence.hasUrgentCampReturnRecapture()
        -- Late recapture briefly asks a sorter to defer item effects. Give
        -- those existing budgeted save slices the next scheduler turn.
        local maxDelay = urgentRecapture and CAMP_RETURN_RECAPTURE_MAX_DELAY_MS
            or waitingForReturn and CAMP_RETURN_SAVE_MAX_DELAY_MS or nil
        SC.Scheduler.setMaxDelay("persistence", maxDelay)
    end
    local schedulerStarted = preciseNowMs()
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("tick.pre-scheduler", nil,
            math.max(0, schedulerStarted - tickStarted))
    end
    SC.Scheduler.tick()
    if SC.Navigation and type(SC.Navigation.pumpSearch) == "function" then
        local pumped, reason = pcall(SC.Navigation.pumpSearch)
        if not pumped then SC.Diagnostics.report("navigation", nil, "route search step failed", reason) end
    end
end
local function productionTick(current)
    frameSerial = frameSerial + 1
    inProductionTick = true
    local tickStarted = preciseNowMs()
    local ok, reason
    if SC.GameplayUtil
        and type(SC.GameplayUtil.withSpatialReadBatch) == "function" then
        ok, reason = pcall(SC.GameplayUtil.withSpatialReadBatch,
            productionTickCore, current, tickStarted)
    else
        ok, reason = pcall(productionTickCore, current, tickStarted)
    end
    if SC.Performance and type(SC.Performance.record) == "function" then
        SC.Performance.record("tick.total", nil,
            math.max(0, preciseNowMs() - tickStarted))
    end
    inProductionTick = false
    if not ok then error(reason, 0) end
end
runtime._productionTickForTests = productionTick

local function attachTick()
    if tickAttached then return true end
    if Events == nil or Events.OnTick == nil or type(Events.OnTick.Add) ~= "function" then
        return false, "OnTick event is unavailable"
    end
    local ok, reason = pcall(Events.OnTick.Add, productionTick)
    if not ok then return false, tostring(reason) end
    tickAttached = true
    return true
end

local function detachTick()
    if not tickAttached then return true end
    if Events == nil or Events.OnTick == nil or type(Events.OnTick.Remove) ~= "function" then
        return false, "OnTick removal is unavailable"
    end
    local ok, reason = pcall(Events.OnTick.Remove, productionTick)
    if not ok then return false, tostring(reason) end
    tickAttached = false
    return true
end

local function markOpened(container)
    if container == nil or SC.Encounter == nil then return end
    local callback = SC.Encounter.onPlayerContainerOpened
    if type(callback) ~= "function" then callback = SC.Encounter.markPlayerOpened end
    if type(callback) == "function" then
        local ok, reason = pcall(callback, container)
        if not ok then SC.Diagnostics.report("container-hook", nil, "container marker failed", reason) end
    end
    if SC.Factions and type(SC.Factions.observeContainerOpened) == "function" then
        local ok, reason = pcall(SC.Factions.observeContainerOpened, container, player())
        if not ok then SC.Diagnostics.report("factions", nil,
            "faction container observer failed", reason) end
    end
end

-- Keep a companion's inventory in the loot pane's own container list.
--
-- ISInventoryPage:refreshBackpacks rebuilds that list from the containers it
-- can find around the player, and does so every time the player turns or
-- steps onto a new square. A companion is a moving character and not one of
-- those containers, so the container we put in the pane was absent from every
-- rebuild: `found` came out false and the pane fell back to backpacks[1],
-- which on a loot page is the floor. Opening a companion's inventory and then
-- moving the mouse closed it, and dragging an item over it -- which turns the
-- player -- dropped the item on the ground.
--
-- Build 42 raises this event from inside that rebuild for exactly this
-- purpose. Adding the button in the "buttonsAdded" phase puts the companion
-- in the list before the selection is resolved, so the pane keeps it, the
-- button is clickable, and drag-and-drop behaves like any other container.
local containerRefreshes = setmetatable({}, { __mode = "k" })
local bagNavigationButtons = setmetatable({}, { __mode = "k" })

function runtime.clearInventoryRefresh(page)
    if type(page) == "table" then
        containerRefreshes[page], bagNavigationButtons[page] = nil, nil
    end
end

local function addCompanionContainer(page, bridge, container, actor, icon, bagItem)
    for _, button in ipairs(page.backpacks or {}) do
        if button.inventory == container then return button end
    end
    local label = type(bridge.borrowedInventoryLabel) == "function"
        and bridge.borrowedInventoryLabel(actor) or "Companion"
    if bagItem then
        local named, name = invoke(bagItem, "getName")
        local textured, texture = invoke(bagItem, "getTex")
        if named and type(name) == "string" and name ~= "" then label = name end
        if textured and texture ~= nil then icon = texture end
    end
    return page:addContainerButton(container, icon, label, label)
end

local function addBagNavigationButton(page, bridge, buttons, container, actor, icon, bagItem)
    if not container then return end
    local button = addCompanionContainer(page, bridge, container, actor, icon, bagItem)
    if button then
        buttons[button] = container
        -- The stock mouse-up handler invokes onclick before its drag/drop
        -- check, then selects again. A bag switch can recycle that button.
        -- Keep the stock final selection so one click only switches once.
        button.onclick = nil
    end
end

local function refreshInventoryContainers(page, phase)
    if SC.TerminalDrawers then SC.TerminalDrawers.refresh(page,phase) end
    if phase ~= "begin" and phase ~= "buttonsAdded" and phase ~= "end" then return end
    if type(page) ~= "table" then return end
    local state = containerRefreshes[page]
    containerRefreshes[page] = nil
    if page.onCharacter == true
        or (tonumber(page.player) ~= nil and tonumber(page.player) ~= 0) then
        return
    end

    if phase == "begin" then
        -- Native container buttons are recycled, including into world slots.
        bagNavigationButtons[page] = nil
        -- Capture the selection before vanilla changes it. Classify it against
        -- the same companion rows used to build the buttons later in the refresh.
        containerRefreshes[page] = {
            selected = page.inventoryPane and page.inventoryPane.inventory,
        }
        return
    end
    if phase == "end" then
        local selected = state and state.retained
        if selected == nil or page.inventoryPane == nil
            or page.inventoryPane.inventory == selected
            or type(page.setNewContainer) ~= "function" then return end
        for _, button in ipairs(page.backpacks or {}) do
            if button.inventory == selected then
                -- Vanilla prefers the first loot button whenever the rebuilt
                -- list grew from one entry. That silently changes a borrowed
                -- companion inventory to Ground; preserve the selection that
                -- was active when this refresh began.
                page:setNewContainer(selected)
                return
            end
        end
        return
    end
    if type(page.addContainerButton) ~= "function" then return end
    local bridge = SC.UIBridge
    if type(bridge) ~= "table" or type(bridge.borrowedInventory) ~= "function" then return end
    local container, actor, bagItem = bridge.borrowedInventory(page)
    local selected = state and state.selected
    local selectedIsCompanion = selected ~= nil and selected == container
    local nearby
    if type(bridge.nearbyInventories) == "function" then
        local primary
        if type(getSpecificPlayer) == "function" then
            primary = getSpecificPlayer(0)
        elseif type(getPlayer) == "function" then
            primary = getPlayer()
        end
        if state and not state.retained
            and type(bridge.nearbyInventoriesForRefresh) == "function" then
            nearby = bridge.nearbyInventoriesForRefresh(page, primary)
        else
            nearby = bridge.nearbyInventories(primary)
        end
    end
    if not container and (not nearby or #nearby == 0) then return end
    -- A companion's root inventory normally has the same type as a corpse,
    -- which makes vanilla choose its dead-person icon. Pass the stock schoolbag
    -- texture explicitly; addContainerButton accepts it as a Texture and keeps
    -- the companion's name as the button tooltip.
    local icon
    if type(getTexture) == "function" then
        local found, texture = pcall(getTexture, "Item_Backpack_Black")
        if found then icon = texture end
    end
    if nearby then
        for _, row in ipairs(nearby) do
            if selected ~= nil and selected == row.container then selectedIsCompanion = true end
            addCompanionContainer(page, bridge, row.container, row.actor, icon)
        end
    end
    if container and bagItem then
        local buttons = {}
        local foundRoot, root = invoke(actor, "getInventory")
        if foundRoot then addBagNavigationButton(page, bridge, buttons, root, actor, icon) end
        if type(bridge.borrowedParentInventory) == "function" then
            local parent, parentItem = bridge.borrowedParentInventory(page)
            if parentItem and parent ~= container and parent ~= root then
                addBagNavigationButton(page, bridge, buttons, parent, actor, icon, parentItem)
            end
        end
        addBagNavigationButton(page, bridge, buttons, container, actor, icon, bagItem)
        bagNavigationButtons[page] = buttons
    elseif container then
        addCompanionContainer(page, bridge, container, actor, icon)
    end
    if selectedIsCompanion then
        state.retained = selected
        state.selected = nil
        containerRefreshes[page] = state
    end
end

-- The event boundary. A throwing handler here would break the player's whole
-- inventory window, so nothing from this hook is allowed to escape.
local function safeRefreshInventoryContainers(page, phase)
    local ok, reason = pcall(refreshInventoryContainers, page, phase)
    if not ok then
        runtime.clearInventoryRefresh(page)
        SC.Diagnostics.report("container-hook", nil,
            "companion container refresh failed", reason)
    end
end
runtime._refreshInventoryContainersForTests = refreshInventoryContainers

local function refreshEventAvailable()
    return Events ~= nil and type(Events.OnRefreshInventoryWindowContainers) == "table"
        and type(Events.OnRefreshInventoryWindowContainers.Add) == "function"
        and type(Events.OnRefreshInventoryWindowContainers.Remove) == "function"
end

local function installContainerHook()
    if originalSelectContainer ~= nil and originalSetNewContainer ~= nil then return true end
    if type(ISInventoryPage) ~= "table" then
        return false, "inventory-page class is unavailable"
    end
    if type(ISInventoryPage.selectContainer) ~= "function"
        or type(ISInventoryPage.setNewContainer) ~= "function" then
        return false, "inventory-page methods are unavailable"
    end
    originalSelectContainer = ISInventoryPage.selectContainer
    originalSetNewContainer = ISInventoryPage.setNewContainer
    -- Forward every argument and every return value verbatim: a Build update or
    -- another mod may add parameters or return multiple values, so a fixed
    -- (self, button)/(self, inventory) single-return wrapper would silently drop
    -- them and corrupt the inventory/hotbar chain. We only read the first
    -- argument to emit our narrow "container opened" signal.
    selectContainerWrapper = function(self, ...)
        local button = ...
        if self and self.onCharacter~=true and SC.TerminalDrawers and button
            and SC.TerminalDrawers.locked(button.inventory) then return end
        local bagButtons = self and bagNavigationButtons[self]
        local bagContainer = bagButtons and button and bagButtons[button]
        if bagContainer and bagContainer == button.inventory then
            -- Both mouse clicks and controller selection reach this method.
            -- Stock selection can generate loot for an unexplored container.
            local bridge = SC.UIBridge
            if bridge and type(bridge.selectBorrowedInventory) == "function" then
                bridge.selectBorrowedInventory(self, button.inventory)
            end
            return
        end
        local result = packReturns(originalSelectContainer(self, ...))
        if self ~= nil and self.onCharacter ~= true and button ~= nil
            and self.inventoryPane ~= nil and self.inventoryPane.inventory == button.inventory then
            markOpened(button.inventory)
        end
        return unpackReturns(result, 1, result.n)
    end
    setNewContainerWrapper = function(self, ...)
        local inventory = ...
        if self and self.onCharacter~=true and SC.TerminalDrawers
            and SC.TerminalDrawers.locked(inventory) then return end
        local result = packReturns(originalSetNewContainer(self, ...))
        if self ~= nil and self.onCharacter ~= true and inventory ~= nil
            and self.inventoryPane ~= nil and self.inventoryPane.inventory == inventory then
            markOpened(inventory)
        end
        return unpackReturns(result, 1, result.n)
    end
    local ok, reason = pcall(function()
        ISInventoryPage.selectContainer = selectContainerWrapper
        ISInventoryPage.setNewContainer = setNewContainerWrapper
    end)
    if ok and refreshEventAvailable() and not refreshHookInstalled then
        ok, reason = pcall(Events.OnRefreshInventoryWindowContainers.Add,
            safeRefreshInventoryContainers)
        refreshHookInstalled = ok == true
    end
    if not ok then
        pcall(function()
            ISInventoryPage.selectContainer = originalSelectContainer
            ISInventoryPage.setNewContainer = originalSetNewContainer
        end)
        originalSelectContainer, originalSetNewContainer = nil, nil
        selectContainerWrapper, setNewContainerWrapper = nil, nil
        return false, tostring(reason)
    end
    return true
end

local function preflightContainerHookRemoval()
    if originalSelectContainer == nil and originalSetNewContainer == nil then return true end
    if type(ISInventoryPage) ~= "table" then
        return false, "inventory-page class disappeared while wrappers are owned"
    end
    if originalSelectContainer ~= nil
        and not (ISInventoryPage.selectContainer == selectContainerWrapper) then
        return false, "selectContainer wrapper chain changed"
    end
    if originalSetNewContainer ~= nil
        and not (ISInventoryPage.setNewContainer == setNewContainerWrapper) then
        return false, "setNewContainer wrapper chain changed"
    end
    return true
end

local function removeRefreshHook()
    if not refreshHookInstalled then return true end
    if not refreshEventAvailable() then
        return false, "inventory refresh event is unavailable"
    end
    local ok, reason = pcall(Events.OnRefreshInventoryWindowContainers.Remove,
        safeRefreshInventoryContainers)
    if not ok then return false, tostring(reason) end
    refreshHookInstalled = false
    containerRefreshes = setmetatable({}, { __mode = "k" })
    return true
end

local function removeContainerHook()
    local refreshOk, refreshReason = removeRefreshHook()
    if not refreshOk then
        SC.Diagnostics.report("container-hook", nil,
            "companion container refresh hook removal deferred", refreshReason)
        return false, refreshReason
    end
    local ready, preflightReason = preflightContainerHookRemoval()
    if not ready then
        SC.Diagnostics.report("container-hook", nil,
            "container hook removal deferred", preflightReason)
        return false, preflightReason
    end
    if originalSelectContainer == nil and originalSetNewContainer == nil then return true end

    local removedSelect, removedSetNew = false, false
    if originalSelectContainer ~= nil then
        local ok, reason = pcall(function()
            ISInventoryPage.selectContainer = originalSelectContainer
        end)
        if not ok then return false, "selectContainer removal failed: " .. tostring(reason) end
        removedSelect = true
    end
    if originalSetNewContainer ~= nil then
        local ok, reason = pcall(function()
            ISInventoryPage.setNewContainer = originalSetNewContainer
        end)
        if not ok then
            if removedSelect then
                pcall(function() ISInventoryPage.selectContainer = selectContainerWrapper end)
            end
            return false, "setNewContainer removal failed: " .. tostring(reason)
        end
        removedSetNew = true
    end

    if removedSelect then
        originalSelectContainer = nil
        selectContainerWrapper = nil
    end
    if removedSetNew then
        originalSetNewContainer = nil
        setNewContainerWrapper = nil
    end
    return true
end

local function preflightInfrastructureTeardown(shouldDetach)
    if tickAttached and shouldDetach ~= true then
        return false, "runtime tick must be detached before destructive reset"
    end
    if tickAttached and (Events == nil or Events.OnTick == nil
        or type(Events.OnTick.Remove) ~= "function") then
        return false, "OnTick removal is unavailable"
    end
    -- The transfer hook never blocks teardown: when another mod has wrapped it,
    -- UIBridge leaves it in that chain as an inert pass-through instead.
    return preflightContainerHookRemoval()
end

local function removeInfrastructure(shouldDetach)
    local ready, reason = preflightInfrastructureTeardown(shouldDetach)
    if not ready then return false, reason end
    local detached = false
    if tickAttached then
        local tickOk, tickReason = detachTick()
        if not tickOk then return false, tickReason end
        detached = true
    end
    local containerOk, containerReason = removeContainerHook()
    if not containerOk then
        local rollbackOk, rollbackReason = true, nil
        if detached then rollbackOk, rollbackReason = attachTick() end
        return false, tostring(containerReason)
            .. (rollbackOk and "" or "; tick rollback failed: "
                .. tostring(rollbackReason))
    end
    if SC.UIBridge and type(SC.UIBridge.removeTransferHook) == "function" then
        local transferOk, transferReason = SC.UIBridge.removeTransferHook()
        if not transferOk then
            installContainerHook()
            if detached then attachTick() end
            return false, tostring(transferReason)
        end
    end
    return true
end

local function rollbackStartup(reason)
    local removed, removalReason = removeInfrastructure(true)
    if removed then
        local schedulerOk, schedulerReason = pcall(SC.Scheduler.reset, true)
        if schedulerOk then tasksRegistered = false
        else
            removed = false
            removalReason = "scheduler rollback failed: " .. tostring(schedulerReason)
        end
    end
    running = false
    startupCommitted = false
    restoreCommitted = false
    startupFailureReason = tostring(reason or "runtime startup failed")
    SC.State.active = false
    SC.State.disabledReason = startupFailureReason
    return false, startupFailureReason
        .. (removed and "" or "; infrastructure rollback incomplete: "
            .. tostring(removalReason))
end

function runtime.start()
    if SC.TraderVehicleGuard then SC.TraderVehicleGuard.install() end
    if SC.TVWatching and type(SC.TVWatching.install) == "function" then
        SC.TVWatching.install()
    end
    -- OnGameStart can be delivered more than once for the same loaded world.
    -- Once this runtime owns its scheduler and tick, startup is a read-only
    -- status query: tearing down here would dispose active native actors.
    if running and tickAttached and tasksRegistered then
        return lastStartReady, lastStartReason, true
    end
    if teardownPending then
        local resetOk, resetReason = runtime.reset(true)
        if not resetOk then return false, resetReason, false end
    end
    startupCommitted = false
    restoreCommitted = false
    startupFailureReason = "runtime startup is in progress"
    if SC.Performance and type(SC.Performance.configureNativeCallTracing) == "function" then
        SC.Performance.configureNativeCallTracing(
            SC.Config.get("performanceNativeCallTracing") == true)
    end

    -- A prior interrupted startup may still own local infrastructure. Clear
    -- only those runtime-owned pieces; never dispose actors or persistence as
    -- part of a startup retry.
    if tickAttached or originalSelectContainer ~= nil
        or originalSetNewContainer ~= nil or tasksRegistered then
        local cleaned, cleanReason = removeInfrastructure(true)
        if not cleaned then
            startupFailureReason = "stale runtime infrastructure could not be removed: "
                .. tostring(cleanReason)
            SC.State.active = false
            SC.State.disabledReason = startupFailureReason
            return false, startupFailureReason, false
        end
        local schedulerOk, schedulerReason = pcall(SC.Scheduler.reset, true)
        if not schedulerOk then
            startupFailureReason = "stale scheduler state could not be reset: "
                .. tostring(schedulerReason)
            SC.State.active = false
            SC.State.disabledReason = startupFailureReason
            return false, startupFailureReason, false
        end
        tasksRegistered = false
    end

    local bridgeCalled, ready, reason = pcall(SC.Actor.checkBridge, true)
    if not bridgeCalled then
        startupFailureReason = "actor bridge check failed: " .. tostring(ready)
        SC.State.active = false
        SC.State.disabledReason = startupFailureReason
        return false, startupFailureReason, false
    end
    -- Do not publish active/started state until persistence import commits.
    SC.State.active = false
    SC.State.disabledReason = nil
    local tasksOk, tasksReason = registerTasks()
    if not tasksOk then
        local _, failure = rollbackStartup(tasksReason)
        return false, failure, false
    end
    local containerOk, containerReason = installContainerHook()
    if not containerOk then
        local _, failure = rollbackStartup(containerReason)
        return false, failure, false
    end
    local tickOk, tickReason = attachTick()
    if not tickOk then
        local _, failure = rollbackStartup(tickReason)
        return false, failure, false
    end
    -- Always import the document, even while the actor provider is unavailable.
    -- Pending records are then re-emitted by save(), so a fail-closed provider
    -- can never erase an existing companion save merely by loading the world.
    local restoreCalled, restored, restoreReason = pcall(SC.Persistence.restore, player())
    if not restoreCalled then
        restoreReason = restored
        restored = false
    end
    if not restored then
        SC.Diagnostics.report("persistence", nil, "restore initialization failed", restoreReason)
        local _, failure = rollbackStartup(restoreReason)
        return false, failure, false
    end
    restoreCommitted = true
    startupCommitted = true
    if not ready then
        SC.Diagnostics.report("actor-provider", nil, "companion actors disabled", reason)
        notifyDisabled(reason)
    end
    running = true
    if SC.BanditsAdapter then SC.BanditsAdapter.initialize() end
    if SC.ALifeAdapter then SC.ALifeAdapter.initialize() end
    if SC.StayWithMeAdapter then SC.StayWithMeAdapter.initialize() end
    if SC.PZOptimizerAdapter and ready then SC.PZOptimizerAdapter.initialize() end
    lastStartReady = ready == true
    lastStartReason = reason
    startupFailureReason = nil
    SC.State.active = ready == true
    SC.State.disabledReason = (not ready) and reason or nil
    -- Which build is actually running. The same mod id can be installed twice
    -- at once -- a local build under mods/ and a Workshop staging copy -- and
    -- the game picks one. Without this line a playtest log cannot say which
    -- one produced it, and twice now a session has been read against the
    -- wrong source before anyone noticed.
    SC.Diagnostics.report("runtime", nil, "started",
        "release=" .. tostring(SC.Identity.release)
        .. " protocol=" .. tostring(SC.Identity.bridgeProtocol)
        .. " game=" .. tostring(SC.Identity.gameVersion)
        .. " save=" .. tostring(SC.Identity.worldSaveKey)
        .. "/schema-" .. tostring(SC.Identity.saveSchema)
        .. " actors=" .. (ready == true and "enabled" or "disabled"))
    -- Before game.ready, so an add-on reads this world's answer there.
    if ready and SC.Scenarios then SC.Diagnostics.guard("scenarios", nil, SC.Scenarios.start) end
    if ready and SC.Notes then
        SC.Notes.start()
        -- A saved paper still needs Inspect without its add-on, even before
        -- the player has opened a companion inventory or used a terminal.
        if SC.UIBridge and SC.UIBridge.installInventoryMenu then
            local installed, why = SC.UIBridge.installInventoryMenu()
            if not installed then SC.Diagnostics.report("notes", nil, "inventory menu unavailable", why) end
        end
    end
    if ready and SC.Quests then SC.Diagnostics.guard("quests", nil, SC.Quests.start) end
    if ready and SC.AddonEndings then SC.Diagnostics.guard("addon-endings", nil, SC.AddonEndings.start) end
    if ready and SC.PreparedPlaces then SC.Diagnostics.guard("prepared-places", nil, SC.PreparedPlaces.start) end
    if ready and SC.AddonGroups and SC.AddonGroups.startManual then
        SC.Diagnostics.guard("manual-groups", nil, SC.AddonGroups.startManual)
    end
    if ready and SC.ApiHost and SC.ApiHost.hasAddons() then
        SC.ApiHost.startRuntime(SC.Scheduler, SC.Performance)
    end
    if SC.ScenarioSetup then SC.Diagnostics.guard("story-setup", nil, SC.ScenarioSetup.apply, ready) end
    if SC.Lifecycle and SC.Lifecycle.has("game.ready") then
        SC.Lifecycle.notify("game.ready", {})
    end
    return ready, reason, true
end

function runtime.save()
    if not startupCommitted or not restoreCommitted or not running then
        return false, "runtime save is blocked until startup and persistence restore commit: "
            .. tostring(startupFailureReason or "startup is incomplete")
    end
    if SC.Persistence ~= nil and type(SC.Persistence.restoreStatus) == "function" then
        local called, committed, restoreReason = pcall(SC.Persistence.restoreStatus)
        if not called or committed ~= true then
            return false, "runtime save is blocked because persistence restore is not committed: "
                .. tostring(called and restoreReason or committed)
        end
    end
    if SC.TerminalHardware then
        -- The vanilla world save carries on whatever this returns, so a computer
        -- part that cannot be recorded yet must not cost the companions their save.
        local okay, reason = SC.TerminalHardware.save()
        if not okay and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("terminal_hardware", nil, "save incomplete", reason)
        end
    end
    return SC.Persistence.save(player())
end

function runtime.releaseActor(actor)
    if actor == nil then return false end
    if SC.CampFireResponse and SC.CampFireResponse.releaseActor(actor) ~= true then return false end
    if SC.FishingNets and SC.FishingNets.cancel(actor, "actor_released") ~= true then return false end
    if SC.Driving and type(SC.Driving.releaseActor) == "function" then
        local stopped = SC.Driving.releaseActor(actor, "actor_released")
        if stopped ~= true then return false end
    end
    if SC.Rescue and SC.Rescue.release then SC.Rescue.release(actor) end
    criticalDecisionActive[actor] = nil
    if SC.InventoryIndex and type(SC.InventoryIndex.release) == "function" then
        SC.InventoryIndex.release(actor)
    end
    return true
end

function runtime.reset(detach)
    if SC.Rescue and SC.Rescue.release then SC.Rescue.release() end
    if SC.Call and type(SC.Call.resetMethodCache) == "function" then
        SC.Call.resetMethodCache()
    end
    observedBridgeGeneration = nil
    local shouldDetach = detach ~= false
    local hadTick = tickAttached
    local hadContainer = originalSelectContainer ~= nil
        or originalSetNewContainer ~= nil
    local hadTransfer = SC.UIBridge
        and type(SC.UIBridge.transferHookState) == "function"
        and select(1, SC.UIBridge.transferHookState()) == true
    local hadInventoryMenu = SC.UIBridge
        and type(SC.UIBridge.inventoryMenuInstalled) == "function"
        and SC.UIBridge.inventoryMenuInstalled() == true
    local infrastructureOk, infrastructureReason = removeInfrastructure(shouldDetach)
    if not infrastructureOk then
        -- No destructive state mutation occurs unless both runtime-local hook
        -- removals passed their preflight and commit. A later retry can proceed
        -- once the foreign wrapper/event owner releases the chain.
        return false, tostring(infrastructureReason)
    end

    local function restoreInfrastructure()
        local failures = {}
        if hadTransfer and SC.UIBridge
            and type(SC.UIBridge.installTransferHook) == "function" then
            local ok, reason = SC.UIBridge.installTransferHook()
            if not ok then failures[#failures + 1] = tostring(reason) end
        elseif hadInventoryMenu then
            -- The terminal can own just the context menu with no companion
            -- transfer wrappers. Restore exactly that ownership on refusal.
            local called, ok, reason
            if SC.UIBridge and type(SC.UIBridge.installInventoryMenu) == "function" then
                called, ok, reason = pcall(SC.UIBridge.installInventoryMenu)
            end
            if not called or ok ~= true then
                failures[#failures + 1] = tostring(not called and (ok or "inventory context menu restoration unavailable")
                    or reason or "inventory context menu restoration failed")
            end
        end
        if hadContainer then
            local ok, reason = installContainerHook()
            if not ok then failures[#failures + 1] = tostring(reason) end
        end
        if hadTick then
            local ok, reason = attachTick()
            if not ok then failures[#failures + 1] = tostring(reason) end
        end
        return #failures == 0, table.concat(failures, "; ")
    end

    if SC.Expedition and type(SC.Expedition.prepareReset) == "function" then
        local called, prepared, prepareReason = pcall(SC.Expedition.prepareReset)
        if not called or prepared ~= true then
            local restored, rollbackReason = restoreInfrastructure()
            return false, "expedition reset preflight failed: "
                .. tostring(called and prepareReason or prepared)
                .. (restored and "" or "; infrastructure rollback failed: "
                    .. tostring(rollbackReason))
        end
    end
    if SC.PickupService and type(SC.PickupService.prepareReset)=="function" then
        local called,prepared,reason=pcall(SC.PickupService.prepareReset)
        if not called or prepared~=true then
            local restored,rollbackReason=restoreInfrastructure()
            return false,"pickup reset preflight failed: "..tostring(called and reason or prepared)
                ..(restored and "" or "; infrastructure rollback failed: "..tostring(rollbackReason))
        end
    end
    if SC.BaseWatch and type(SC.BaseWatch.prepareReset) == "function" then
        local called, prepared, prepareReason = pcall(SC.BaseWatch.prepareReset)
        if not called or prepared ~= true then
            local restored, rollbackReason = restoreInfrastructure()
            return false, "base watch reset preflight failed: "
                .. tostring(called and prepareReason or prepared)
                .. (restored and "" or "; infrastructure rollback failed: "
                    .. tostring(rollbackReason))
        end
    end

    if SC.People and SC.People.prepareReset then
        local called, prepared, reason = pcall(SC.People.prepareReset)
        if not called or prepared ~= true then
            local restored, rollbackReason = restoreInfrastructure()
            return false, "people reset preflight failed: " .. tostring(called and reason or prepared)
                .. (restored and "" or "; infrastructure rollback failed: " .. tostring(rollbackReason))
        end
    end

    -- Cancel deferred restore tickets while retaining their records. The
    -- persistence module clears those records only after native teardown is
    -- verified, so a bridge failure cannot erase the last retry reference.
    if SC.Persistence ~= nil and type(SC.Persistence.prepareReset) == "function" then
        local called, prepared, prepareReason = pcall(SC.Persistence.prepareReset)
        if not called or prepared ~= true then
            local restored, rollbackReason = restoreInfrastructure()
            local detail = "persistence reset preflight failed: "
                .. tostring(called and prepareReason or prepared)
                .. (restored and "" or "; infrastructure rollback failed: "
                    .. tostring(rollbackReason))
            if not restored then
                SC.State.active = false
                SC.State.disabledReason = detail
                startupCommitted = false
                restoreCommitted = false
                startupFailureReason = detail
                running = false
            end
            return false, detail
        end
    end

    -- Native actor teardown is the reset transaction boundary. If Java still
    -- owns an actor, keep every Lua registry/diagnostic reference intact so a
    -- later retry can finish cleanup instead of orphaning the native object.
    if SC.Driving and type(SC.Driving.reset) == "function" then
        local called, released, why = pcall(SC.Driving.reset)
        if not called or released == false then
            local restored, rollbackReason = restoreInfrastructure()
            local detail = "driving teardown incomplete: " .. tostring(called and why or released)
                .. (restored and "" or "; infrastructure rollback failed: " .. tostring(rollbackReason))
            if not restored then
                SC.State.active = false
                SC.State.disabledReason = detail
                startupCommitted = false
                restoreCommitted = false
                startupFailureReason = detail
                running = false
            end
            return false, detail
        end
    end
    if SC.Convoy and type(SC.Convoy.reset) == "function" then SC.Convoy.reset() end
    if SC.Actor ~= nil and type(SC.Actor.disposeAll) == "function" then
        local ok, disposed, reason = pcall(SC.Actor.disposeAll)
        if not ok or disposed ~= true then
            local detail = tostring(reason or disposed)
            SC.Diagnostics.report("actor-provider", nil,
                "native companion teardown was incomplete", detail)
            SC.State.active = false
            SC.State.disabledReason = "native companion teardown: " .. detail
            startupCommitted = false
            restoreCommitted = false
            startupFailureReason = SC.State.disabledReason
            teardownPending = true
            running = false
            return false, SC.State.disabledReason
        end
    end

    if SC.Persistence ~= nil and type(SC.Persistence.reset) == "function" then
        local called, resetOk, resetReason = pcall(SC.Persistence.reset)
        if not called or resetOk ~= true then
            SC.State.active = false
            SC.State.disabledReason = "persistence reset failed after native teardown: "
                .. tostring(called and resetReason or resetOk)
            startupCommitted = false
            restoreCommitted = false
            startupFailureReason = SC.State.disabledReason
            teardownPending = true
            running = false
            return false, SC.State.disabledReason
        end
    end
    -- Local subsystem teardown is checked and best-effort. A reset that
    -- explicitly returns false is just as fatal as an exception. Continue
    -- through peer subsystems to release independent state, but preserve the
    -- registry, actor ledger and diagnostics until every gameplay subsystem
    -- has accepted cleanup; a later reset can then retry without hiding the
    -- old-world owner which refused to release.
    local resetFailures = {}
    local function resetModule(label, owner, callbackName, ...)
        if owner == nil or type(owner[callbackName]) ~= "function" then return true end
        local called, ok, reason = pcall(owner[callbackName], ...)
        if not called or ok == false then
            resetFailures[#resetFailures + 1] = label .. ": "
                .. tostring(called and (reason or ok) or ok)
            return false
        end
        return true
    end
    resetModule("factions", SC.Factions, "reset")
    resetModule("oddballs", SC.Oddballs, "reset")
    resetModule("roadside encounters", SC.OddballRoadside, "reset")
    resetModule("trade", SC.Trade, "reset")
    resetModule("faction behavior", SC.FactionBehavior, "reset")
    resetModule("faction contracts", SC.FactionContracts, "reset")
    resetModule("companion habits", SC.Habits, "reset")
    resetModule("player care", SC.PlayerCare, "reset")
    resetModule("decision", SC.Decision, "resetAll")
    resetModule("ui", SC.UI, "reset")
    resetModule("computer terminal", SC.Terminal, "reset")
    resetModule("building security", SC.BuildingSecurity, "reset")
    resetModule("terminal hardware", SC.TerminalHardware, "reset")
    resetModule("building controls", SC.BuildingControls, "reset")
    resetModule("radio orders panel", SC.RadioOrdersUI, "reset")
    resetModule("radio orders", SC.RadioOrders, "reset")
    resetModule("radio endpoints", SC.RadioEndpoints, "reset")
    resetModule("radio work", SC.RadioWork, "reset")
    resetModule("people", SC.People, "reset")
    resetModule("scenarios", SC.Scenarios, "reset")
    resetModule("quests", SC.Quests, "reset")
    resetModule("notes", SC.Notes, "reset")
    resetModule("scenario window", SC.ScenarioUI, "reset")
    resetModule("companion control", SC.CompanionControl, "reset")
    resetModule("places", SC.Places, "reset")
    resetModule("people-escort", SC.PeopleEscort, "reset")
    resetModule("people-standoff", SC.AddonStandoff, "reset")
    resetModule("addon-endings", SC.AddonEndings, "reset")
    resetModule("prepared-places", SC.PreparedPlaces, "reset")
    resetModule("place-buildings", SC.PlaceBuildings, "reset")
    resetModule("manual-groups", SC.AddonGroups, "resetManual")
    resetModule("external-npcs", SC.ExternalNpcs, "reset")
    resetModule("place-clearing", SC.PlaceClearing, "reset")
    resetModule("addon-dialogue", SC.AddonDialogue, "reset")
    resetModule("addon-scenes", SC.AddonScenes, "reset")
    resetModule("addon-player", SC.AddonPlayer, "reset")
    resetModule("companion gifts", SC.CompanionGifts, "reset")
    resetModule("key spotting", SC.KeySpotter, "reset")
    resetModule("view control", SC.ViewControl, "reset")
    resetModule("steering", SC.Steering, "reset")
    resetModule("camp firefighting", SC.CampFireResponse, "reset")
    resetModule("base work", SC.BaseWork, "reset")
    resetModule("fishing", SC.Fishing, "reset")
    resetModule("base life", SC.BaseLife, "reset")
    resetModule("infection crisis", SC.InfectionCrisis, "reset")
    resetModule("autonomy", SC.Autonomy, "reset")
    resetModule("dialogue", SC.Dialogue, "reset")
    resetModule("guidance UI", SC.UIGuidance, "reset")
    resetModule("guidance", SC.Guidance, "reset")
    resetModule("vitals trace", SC.VitalsTrace, "reset")
    resetModule("community", SC.Community, "reset")
    resetModule("diary", SC.Diary, "reset")
    resetModule("life events", SC.LifeEvents, "reset")
    resetModule("expedition", SC.Expedition, "reset")
    resetModule("expedition notes", SC.ExpeditionNotes, "reset")
    resetModule("expedition forests", SC.ExpeditionForests, "reset")
    resetModule("expedition map", SC.ExpeditionMap, "reset")
    resetModule("expedition targets", SC.ExpeditionTargets, "reset")
    resetModule("work voice", SC.WorkVoice, "reset")
    resetModule("logging claims", SC.LoggingWork, "reset")
    resetModule("taxi booking", SC.TaxiBooking, "reset")
    resetModule("taxi cab", SC.TaxiCab, "reset")
    resetModule("taxi fares", SC.TaxiFares, "reset")
    resetModule("taxi service", SC.TaxiService, "reset")
    resetModule("trader visits", SC.TraderVisits, "reset")
    resetModule("camp pickup", SC.PickupService, "reset")
    resetModule("pickup panel", SC.PickupUI, "reset")
    resetModule("vehicle hotwire", SC.VehicleHotwire, "reset")
    resetModule("base watch", SC.BaseWatch, "reset")
    resetModule("companion view", SC.ViewSession, "reset")

    local schedulerReset = false
    if #resetFailures == 0 then
        schedulerReset = resetModule("scheduler", SC.Scheduler, "reset", true)
        resetModule("vehicle", SC.Vehicle, "reset")
        resetModule("spawn", SC.Spawn, "reset")
        resetModule("first meeting", SC.FirstMeeting, "reset")
        -- Actor and registry ledgers are the final ownership boundary. Do not
        -- erase either after a scheduler/world adapter has rejected cleanup.
        if #resetFailures == 0 then
            resetModule("actor", SC.Actor, "reset", true)
        end
        if #resetFailures == 0 then
            resetModule("Bandits adapter", SC.BanditsAdapter, "reset")
            resetModule("A-Life adapter", SC.ALifeAdapter, "reset")
            resetModule("Stay With Me adapter", SC.StayWithMeAdapter, "reset")
            resetModule("PZOptimizer adapter", SC.PZOptimizerAdapter, "reset")
            resetModule("registry", SC.Registry, "reset")
        end
        -- Diagnostics is deliberately last. If any earlier cleanup rejects,
        -- retain the evidence and append the aggregate failure below.
        if #resetFailures == 0 then
            resetModule("diagnostics", SC.Diagnostics, "reset")
        end
    end
    if schedulerReset then tasksRegistered = false end
    if #resetFailures > 0 then
        local detail = "runtime subsystem reset was incomplete: "
            .. table.concat(resetFailures, "; ")
        pcall(SC.Diagnostics.report, "runtime", nil,
            "subsystem teardown was incomplete", detail)
        SC.State.active = false
        SC.State.disabledReason = detail
        running = false
        lastStartReady = false
        lastStartReason = detail
        startupCommitted = false
        restoreCommitted = false
        startupFailureReason = detail
        teardownPending = true
        return false, detail
    end
    SC.State.generation = (SC.State.generation or 0) + 1
    SC.State.active = false
    SC.State.disabledReason = nil
    tasksRegistered = false
    running = false
    lastStartReady = false
    lastStartReason = nil
    startupCommitted = false
    restoreCommitted = false
    startupFailureReason = "runtime has not started"
    teardownPending = false
    decisionCursor = 1
    criticalCursor = 1
    criticalDecisionActive = setmetatable({}, { __mode = "k" })
    decisionServiceEstimateMs = 0.5
    vitalsCursor = 1
    lastPlayerVehicle = nil
    lastDebugSpawnReportAt = -math.huge
    lastDebugSpawnReason = nil
    return true
end

-- Kahlua ignores Lua's weak-table mode, so every supervisor map entry survives
-- until something calls the explicit release path. A teardown that rejected part
-- way (runtime.reset returns false and retains ownership on purpose) can
-- therefore leave supervisor state behind for actors the registry has already
-- given up on. Report that, and force-clear only the actors the registry no
-- longer recognises -- a live owner is never swept.
function runtime.sweepOrphanSupervisorState(reason)
    local supervisor = SC.ActionSupervisor
    if type(supervisor) ~= "table" or type(supervisor.health) ~= "function" then
        return false, "action_supervisor_unavailable"
    end
    local healthOk, health = pcall(supervisor.health)
    if not healthOk or type(health) ~= "table" then
        return false, "action_supervisor_health_unavailable"
    end
    local result = {
        leakedReservations = tonumber(health.leakedReservations) or 0,
        invariantViolations = tonumber(health.invariantViolations) or 0,
        rollbackQuarantined = tonumber(health.rollbackQuarantined) or 0,
        swept = 0,
    }
    if type(supervisor.releaseActor) == "function"
        and SC.Registry ~= nil and type(SC.Registry.records) == "function" then
        local known = {}
        local recordsOk, records = pcall(SC.Registry.records)
        if recordsOk and type(records) == "table" then
            for _, record in ipairs(records) do
                if record.actor ~= nil
                    and not (type(record.runtime) == "table"
                        and record.runtime.inactive == true) then
                    known[record.actor] = true
                end
            end
            -- Only actors the registry reported as retired are eligible, and the
            -- registry has to have answered at all: an unavailable adapter must
            -- never be read as "nothing is alive".
            local orphans = nil
            if type(supervisor.trackedActors) == "function" then
                local trackedOk, tracked = pcall(supervisor.trackedActors)
                if trackedOk then orphans = tracked end
            end
            if type(orphans) == "table" then
                for _, actor in ipairs(orphans) do
                    if known[actor] ~= true then
                        local sweptOk = pcall(supervisor.releaseActor, actor,
                            reason or "orphan_supervisor_sweep")
                        if sweptOk then result.swept = result.swept + 1 end
                    end
                end
            end
        end
    end
    if result.leakedReservations > 0 or result.invariantViolations > 0
        or result.rollbackQuarantined > 0 or result.swept > 0 then
        local detail = "leaked=" .. tostring(result.leakedReservations)
            .. " invariants=" .. tostring(result.invariantViolations)
            .. " quarantined=" .. tostring(result.rollbackQuarantined)
            .. " swept=" .. tostring(result.swept)
        pcall(SC.Diagnostics.report, "supervisor-leak",
            tostring(reason or "sweep"),
            "orphaned action-supervisor state observed at a teardown boundary",
            detail)
        result.reported = true
    end
    return true, result
end

function runtime.onMainMenuEnter()
    local expedition = SC.Expedition
    local hasExpeditionState = expedition ~= nil
        and (expedition.current() ~= nil or expedition.export() ~= nil)
    local baseWatch = SC.BaseWatch
    local hasBaseWatchState = baseWatch ~= nil
        and (baseWatch.current() ~= nil or baseWatch.export() ~= nil)
    local hasPickupState=SC.PickupService and SC.PickupService.current()~=nil
    if hasExpeditionState or hasBaseWatchState or hasPickupState then
        local saved, saveReason = runtime.save()
        if not saved then return false, "expedition menu save failed: "
            .. tostring(saveReason) end
        if SCSplitScreenProbe == nil then
            return false, "expedition menu native save owner unavailable"
        end
        local flushed, flushResult = pcall(
            SCSplitScreenProbe.flushGlobalModDataForWorldExit)
        if not flushed or flushResult ~= true then
            return false, "expedition menu native save failed: "
                .. tostring(flushResult)
        end
    end
    local ok, reason = runtime.reset(true)
    if SCSplitScreenProbe ~= nil then
        local flushed, value = pcall(
            SCSplitScreenProbe.finalizeCorpseChunksAfterWorldExit)
        if not flushed or value ~= true then
            ok = false
            reason = "native corpse world-exit save failed: "
                .. tostring(value)
        end
    end
    if not ok then
        pcall(SC.Diagnostics.report, "runtime", nil,
            "main-menu teardown failed", reason)
    end
    -- Runs on both paths: a clean reset should observe nothing, and a rejected
    -- one is exactly when orphaned supervisor state is left behind.
    runtime.sweepOrphanSupervisorState(ok and "main_menu" or "main_menu_retained")
    return ok, reason
end

function runtime.isTickAttached()
    return tickAttached
end

function runtime.tasksRegistered()
    return tasksRegistered
end

function runtime.containerHookState()
    local page = type(ISInventoryPage) == "table" and ISInventoryPage or nil
    return {
        selectInstalled = originalSelectContainer ~= nil
            and page ~= nil and page.selectContainer == selectContainerWrapper,
        selectDeferred = originalSelectContainer ~= nil
            and (page == nil or page.selectContainer ~= selectContainerWrapper),
        setNewInstalled = originalSetNewContainer ~= nil
            and page ~= nil and page.setNewContainer == setNewContainerWrapper,
        setNewDeferred = originalSetNewContainer ~= nil
            and (page == nil or page.setNewContainer ~= setNewContainerWrapper),
    }
end

return runtime
