-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCConfig"
require "SCDiagnostics"
require "SCActor"
require "SCRegistry"
require "SCScheduler"
require "SCPerformance"
require "SCActionSupervisor"

local SC = LivingFellows
SC.Support = SC.Support or {}

local support = SC.Support

local function safeCall(callback, fallback)
    if type(callback) ~= "function" then return fallback end
    local ok, value = pcall(callback)
    if not ok or value == nil then return fallback end
    return value
end

local function gameVersion()
    return tostring(safeCall(function()
        local core = getCore and getCore() or nil
        if core ~= nil and type(core.getVersionNumber) == "function" then
            return core:getVersionNumber()
        end
        return nil
    end, SC.Identity.gameVersion or "unknown"))
end

local function recordCount()
    local records = safeCall(function()
        return SC.Registry and SC.Registry.records and SC.Registry.records() or nil
    end, {})
    return type(records) == "table" and #records or 0
end

local function factionCount()
    local groups = safeCall(function()
        return SC.Factions and SC.Factions.list and SC.Factions.list() or nil
    end, {})
    return type(groups) == "table" and #groups or 0
end

local function diagnosticSummary()
    local snapshot = safeCall(function()
        return SC.Diagnostics.snapshot()
    end, {})
    local result = {
        keys = {},
        entries = snapshot,
        reports = 0,
        open = 0,
        recoveries = 0,
    }
    for key, entry in pairs(snapshot) do
        result.keys[#result.keys + 1] = key
        result.reports = result.reports + (tonumber(entry.count) or 0)
        result.recoveries = result.recoveries + (tonumber(entry.recoveries) or 0)
        if entry.state == "open" or entry.state == "half_open" then
            result.open = result.open + 1
        end
    end
    table.sort(result.keys)
    return result
end

local function bridgeAdvice(status)
    local editions = status and status.editions
    if type(editions) == "table" and (editions.mixed == true or editions.standaloneRelease) then
        local copy = editions.luaSource == "staging"
            and "A Workshop upload copy in Zomboid\\Workshop" or "The Steam Workshop copy"
        local action = editions.luaSource == "staging"
            and "Move the upload folder out of Zomboid\\Workshop" or "Unsubscribe from the Steam Workshop copy"
        local standalone = editions.mixed == true
            and " is loading with the standalone bridge (" .. tostring(editions.bridgeRelease) .. "). "
            or " is active alongside a local standalone copy (" .. tostring(editions.standaloneRelease) .. "). "
        return copy .. " of Living Fellows (" .. tostring(editions.luaRelease) .. ")" .. standalone
            .. action .. " or run Uninstall.bat from the standalone download, then restart."
    end
    local code = status and status.code or "unavailable"
    if code == "ready" then return "Native companion bridge is ready." end
    if code == "test_provider" then return "A test-only actor provider is active." end
    if code == "experimental_provider" then
        return "An experimental actor provider is active; do not use this save for release testing."
    end
    if code == "unsupported_multiplayer" then
        return "Living Fellows currently supports single-player only."
    end
    if code == "bridge_missing" then
        return "Enable ZombieBuddy 2.3.3 or newer and Living Fellows, then restart the game."
    end
    if code == "protocol_mismatch" then
        return "The installed native bootstrap does not match this Living Fellows release. Update both mods and restart."
    end
    return "The native bridge did not become ready. Restart once, then copy this report if the problem remains."
end

-- The same advice before a save opens (SCLoadWarning).
function support.bridgeHelp(status)
    if type(status) == "table" and status.editions == nil and SC.Actor.editionStatus then
        status.editions = safeCall(SC.Actor.editionStatus, nil)
    end
    return bridgeAdvice(status)
end

local function redact(value)
    local text = tostring(value or "")
    text = string.gsub(text, "[A-Za-z]:[\\/][^\r\n]*", "<local-path>")
    text = string.gsub(text, "/[Uu]sers/[^/\r\n]+/[^\r\n]*", "<local-path>")
    text = string.gsub(text, "/home/[^/\r\n]+/[^\r\n]*", "<local-path>")
    text = string.gsub(text, "file:[^%s]+", "<local-path>")
    return text
end

local function companionActionEvidence()
    local result = {}
    if not SC.Registry or type(SC.Registry.living) ~= "function"
        or not SC.ActionSupervisor or type(SC.ActionSupervisor.summary) ~= "function" then
        return result
    end
    local living = safeCall(function() return SC.Registry.living() end, {})
    local maximum = math.max(1, SC.Config.get("maxCompanions"))
    for index = 1, math.min(#living, maximum) do
        local actor = living[index]
        local id = safeCall(function() return SC.Registry.idOf(actor) end, "unknown")
        local name = safeCall(function()
            if type(actor.getDisplayName) == "function" then return actor:getDisplayName() end
            return id
        end, id)
        -- Read persisted controls directly: Commands.peek initializes command
        -- state and personal items. Copying a diagnostic must not do that.
        local saved = safeCall(function() return actor:getModData() end, {})
        local resident = safeCall(function()
            return SC.BaseLife and SC.BaseLife.resident and SC.BaseLife.resident(id)
        end, {})
        local decision = safeCall(function()
            return SC.Decision and SC.Decision.peek and SC.Decision.peek(actor)
        end, {})
        local pendingOrder = safeCall(function()
            if not SC.Commands or type(SC.Commands.pendingBaseOrder) ~= "function" then return end
            local pending, command, blocker = SC.Commands.pendingBaseOrder(actor)
            if pending then return { command = command, blocker = blocker and redact(blocker) } end
        end)
        saved = type(saved) == "table" and saved or {}
        resident = type(resident) == "table" and resident or {}
        decision = type(decision) == "table" and decision or {}
        result[#result + 1] = {
            id = tostring(id),
            name = redact(name),
            control = {
                order = saved.SC_Order, commandSerial = saved.SC_CommandSerial,
                duty = resident.duty, role = resident.role,
                decision = decision.current, intent = decision.intent,
                pendingOrder = pendingOrder,
                seating = safeCall(function()
                    return SC.NativeActions and SC.NativeActions.seatingStatus
                        and SC.NativeActions.seatingStatus(actor)
                end, "unavailable"),
                context = safeCall(function()
                    return actor:getCurrentActionContextStateName()
                end, "unavailable"),
                skillTraining = safeCall(function()
                    local failure = actor:getCompanionSkillTrainingFailure()
                    return failure == "" and "yes" or failure
                end, "unavailable"),
            },
            summary = SC.ActionSupervisor.summary(actor),
            downtime = safeCall(function()
                return SC.Downtime and SC.Downtime.status and SC.Downtime.status(actor)
            end, {}),
            position = safeCall(function()
                local x, y, z = actor:getX(), actor:getY(), actor:getZ()
                return string.format("%.2f:%.2f:%d", x, y, math.floor(z))
            end, "unavailable"),
            navigation = safeCall(function()
                return SC.Navigation and SC.Navigation.status
                    and SC.Navigation.status(actor) or nil
            end, {}),
            logistics = safeCall(function()
                return SC.Logistics and SC.Logistics.progress
                    and SC.Logistics.progress(actor) or nil
            end, {}),
            baseJob = safeCall(function()
                return SC.BaseLife and SC.BaseLife.jobFor
                    and SC.BaseLife.jobFor(id) or nil
            end, nil),
            history = type(SC.ActionSupervisor.history) == "function"
                and SC.ActionSupervisor.history(actor, 20) or {},
        }
    end
    table.sort(result, function(left, right) return left.id < right.id end)
    return result
end

local function persistenceEvidence()
    local pendingSnapshot = safeCall(function()
        return SC.Persistence and SC.Persistence.pendingSnapshot
            and SC.Persistence.pendingSnapshot() or nil
    end, {})
    local quarantineSnapshot = safeCall(function()
        return SC.Persistence and SC.Persistence.quarantineSnapshot
            and SC.Persistence.quarantineSnapshot() or nil
    end, { companions = {}, factionActors = {}, subsystems = {} })
    local pendingCount, quarantineCount = 0, 0
    for _ in pairs(pendingSnapshot) do pendingCount = pendingCount + 1 end
    for _, bucket in pairs(quarantineSnapshot) do
        for _ in pairs(bucket) do quarantineCount = quarantineCount + 1 end
    end
    return {
        pending = pendingSnapshot, pendingCount = pendingCount,
        quarantine = quarantineSnapshot, quarantineCount = quarantineCount,
    }
end

local function expeditionEvidence()
    local current = SC.Expedition and SC.Expedition.current
    local active = safeCall(current, nil)
    if type(active) ~= "table" then return { active = false } end
    local scout = active.scout
    local trip = scout and scout.vehicle
    return {
        active = true,
        phase = scout and scout.phase or nil,
        returnHandoff = active.returnHandoff or active.technicalIssue and active.technicalIssue.reason,
        targetSource = scout and scout.mapTarget and "manual map" or "automatic/nearby",
        targetName = scout and scout.mapTarget and scout.mapTarget.label or nil,
        targetKind = scout and scout.mapTarget and scout.mapTarget.kind or nil,
        vehicleState = trip and trip.state or nil,
        vehicleLeg = trip and trip.leg or nil,
        vehicleBlocker = trip and trip.blocker or active.vehicleRestoreIssue,
    }
end

function support.snapshot(force)
    local bridge = safeCall(function()
        return SC.Actor.bridgeStatus(force == true)
    end, {
        ready = false,
        provider = nil,
        expectedProtocol = SC.Identity.bridgeProtocol,
        code = "unavailable",
        reason = "SC.Actor.bridgeStatus is unavailable",
    })
    bridge.editions = safeCall(function()
        return SC.Actor.editionStatus and SC.Actor.editionStatus() or nil
    end, nil)
    bridge.advice = bridgeAdvice(bridge)
    local actionHealth = safeCall(function()
        return SC.ActionSupervisor.health()
    end, {})
    -- A leak count on its own is not actionable. Name the stuck resources and
    -- the owners sitting in supervisor (not persistence) quarantine so a copied
    -- report identifies which action failed to release.
    local actionLeaks = safeCall(function()
        return SC.ActionSupervisor.leakedReservationDetails
            and SC.ActionSupervisor.leakedReservationDetails(20) or nil
    end, {})
    local actionQuarantine = safeCall(function()
        return SC.ActionSupervisor.quarantineSnapshot
            and SC.ActionSupervisor.quarantineSnapshot(20) or nil
    end, { owners = {}, events = {} })
    return {
        release = tostring(SC.Identity.release or "unknown"),
        gameVersion = gameVersion(),
        expectedGameVersion = tostring(SC.Identity.gameVersion or "unknown"),
        saveSchema = tonumber(SC.Identity.saveSchema) or 0,
        runtimeActive = SC.State and SC.State.active == true or false,
        disabledReason = SC.State and SC.State.disabledReason or nil,
        companions = recordCount(),
        factions = factionCount(),
        bridge = bridge,
        scheduler = safeCall(function()
            return SC.Scheduler.getStats()
        end, {}),
        performance = safeCall(function()
            return SC.Performance.snapshot()
        end, {}),
        diagnostics = diagnosticSummary(),
        bandits = safeCall(function() return SC.BanditsAdapter.status() end,
            { state = "absent", reason = "Adapter unavailable" }),
        alife = safeCall(function() return SC.ALifeAdapter.status() end,
            { state = "absent", reason = "Adapter unavailable" }),
        stayWithMe = safeCall(function() return SC.StayWithMeAdapter.status() end,
            { state = "absent", reason = "Adapter unavailable" }),
        pzoptimizer = safeCall(function() return SC.PZOptimizerAdapter.status() end,
            { state = "absent", reason = "Adapter unavailable" }),
        actionSupervisor = actionHealth,
        actionLeaks = actionLeaks,
        actionQuarantine = actionQuarantine,
        companionActions = companionActionEvidence(),
        persistence = persistenceEvidence(),
        expedition = expeditionEvidence(),
        pickup = safeCall(function() return SC.PickupService.describe() end,{active=false}),
        view = {
            owner = safeCall(function() return SC.ViewSession.owner() or "none" end, "unavailable"),
            restore = safeCall(function() return SC.ViewSession.primaryRestoreDiagnostic() end, {}),
            native = safeCall(function() return SCSplitScreenProbe.releaseDiagnostics() end, "unavailable"),
        },
        sandbox = safeCall(function()
            return SC.Config.sandboxSnapshot()
        end, {}),
    }
end

local function booleanText(value)
    return value == true and "yes" or "no"
end

function support.summary(force)
    local data = support.snapshot(force == true)
    local bridge = data.bridge or {}
    local scheduler = data.scheduler or {}
    local diagnostics = data.diagnostics or {}
    local performance = data.performance or {}
    local persistence = data.persistence or {}
    local expedition = data.expedition or {}
    local view = data.view or {}
    local editions = type(bridge.editions) == "table" and bridge.editions or {}
    local lines = {
        "Living Fellows support report",
        "First-hour guidance: " .. (SC.Guidance and SC.Guidance.summary() or "unavailable"),
        "Release: " .. data.release,
        "Game build: " .. data.gameVersion .. " (target " .. data.expectedGameVersion .. ")",
        "Save schema: " .. tostring(data.saveSchema),
        "Runtime active: " .. booleanText(data.runtimeActive),
        "Companion view owner: " .. tostring(view.owner or "none"),
        "Primary view restore: " .. tostring(view.restore and view.restore.status or "unavailable")
            .. " | " .. tostring(view.native or "unavailable"),
        "Bridge: " .. tostring(bridge.code or "unknown"),
        "Bridge provider: " .. tostring(bridge.provider or "none"),
        "Install/bridge mode: " .. tostring(bridge.provider or bridge.code or "unknown"),
        "Bridge protocol: " .. tostring(bridge.observedProtocol or "unavailable")
            .. " (expected " .. tostring(bridge.expectedProtocol or "unknown") .. ")",
        "Bridge detail: " .. tostring(bridge.reason or "none"),
        "Companion skill training: " .. (bridge.skillTraining == true and "yes"
            or bridge.skillTraining == false
                and "unavailable (" .. tostring(bridge.skillTrainingFailure or "unknown") .. ")"
            or "unknown"),
        "Editions: mod " .. tostring(editions.luaSource or "unknown") .. " "
            .. tostring(editions.luaRelease or "unknown") .. " | bridge "
            .. tostring(editions.bridgeOrigin or "unknown") .. " "
            .. tostring(editions.bridgeRelease or "unknown")
            .. (editions.mixed == true and " | two editions mixed"
                or editions.standaloneRelease and " | standalone install " .. editions.standaloneRelease
                    .. " | two editions installed" or ""),
        "Suggested action: " .. tostring(bridge.advice or "none"),
        "Active companions: " .. tostring(data.companions),
        "Bandits adapter: " .. tostring(data.bandits and data.bandits.state or "absent")
            .. " | " .. tostring(data.bandits and data.bandits.reason or "unavailable"),
        "A-Life adapter: " .. tostring(data.alife and data.alife.state or "absent")
            .. " | " .. tostring(data.alife and data.alife.reason or "unavailable"),
        "PZOptimizer: " .. tostring(data.pzoptimizer and data.pzoptimizer.state or "absent")
            .. " | " .. tostring(data.pzoptimizer and data.pzoptimizer.reason or "unavailable"),
        "Known households: " .. tostring(data.factions),
        "Scheduler: " .. tostring(scheduler.taskCount or 0) .. " tasks, "
            .. tostring(scheduler.exceptions or 0) .. " exceptions, "
            .. tostring(scheduler.deferredFrames or 0) .. " deferred frames",
        string.format("AI performance: load %d, frame p95 %.2f ms, max %.2f ms, %d yielded jobs",
            tonumber(performance.loadLevel) or 0,
            tonumber(performance.p95FrameMs) or 0,
            tonumber(performance.maxFrameMs) or 0,
            tonumber(performance.yieldedJobs) or 0),
        "Diagnostics: " .. tostring(diagnostics.reports or 0) .. " reports, "
            .. tostring(diagnostics.open or 0) .. " open circuits, "
            .. tostring(diagnostics.recoveries or 0) .. " recoveries",
        "Action supervisor: " .. tostring(data.actionSupervisor.active or 0) .. " active, "
            .. tostring(data.actionSupervisor.reservations or 0) .. " reservations, "
            .. tostring(data.actionSupervisor.leakedReservations or 0) .. " leaked, "
            .. tostring(data.actionSupervisor.coolingDown or 0) .. " cooling down, "
            .. tostring(data.actionSupervisor.invariantViolations or 0) .. " invariant violations",
        "Action rollback: " .. tostring(data.actionSupervisor.rollbackPending or 0)
            .. " recovering, " .. tostring(data.actionSupervisor.rollbackQuarantined or 0)
            .. " quarantined, " .. tostring(data.actionSupervisor.forceReleases or 0)
            .. " force-released",
        "Persistence: " .. tostring(persistence.pendingCount or 0) .. " pending, "
            .. tostring(persistence.quarantineCount or 0) .. " quarantined",
    }
    local folkReturns = safeCall(SC.Trade and SC.Trade.pendingFolkReturns, {})
    for _, entry in ipairs(folkReturns) do
        local group = safeCall(function()
            return SC.Factions and SC.Factions.group and SC.Factions.group(entry.factionId)
        end)
        local folk = group and group.oddball and group.oddball.id
        local faction = redact(entry.factionId):gsub("[%c]", "")
        local label = folk and (redact(folk) .. " (" .. faction .. ")") or faction
        lines[#lines + 1] = "Folk return pending: " .. label
            .. " | item " .. redact(entry.itemType or "unknown")
            .. " | attempts " .. tostring(entry.attempts)
    end
    for _, entry in ipairs(safeCall(SC.Trade and SC.Trade.pendingCompanionReturns, {})) do
        lines[#lines + 1] = "Companion exchange return pending: "
            .. redact(tostring(entry.factionId)):gsub("[%c]", "")
            .. " | item " .. redact(entry.itemType or "unknown")
            .. " | attempts " .. tostring(entry.attempts)
    end
    if expedition.active then
        lines[#lines + 1] = "Expedition: active"
            .. (expedition.phase and " | phase " .. tostring(expedition.phase) or "")
        if expedition.returnHandoff then
            lines[#lines + 1] = "Expedition handoff: " .. tostring(expedition.returnHandoff)
        end
        if expedition.targetName then
            lines[#lines + 1] = "Expedition target: " .. tostring(expedition.targetName)
                .. " (" .. tostring(expedition.targetKind) .. ", " .. tostring(expedition.targetSource) .. ")"
        end
        if expedition.vehicleState then
            lines[#lines + 1] = "Expedition car: "
                .. tostring(expedition.vehicleState) .. "/"
                .. tostring(expedition.vehicleLeg or "unknown")
                .. ", blocker " .. tostring(expedition.vehicleBlocker or "none")
        elseif expedition.vehicleBlocker then
            lines[#lines + 1] = "Expedition car issue: "
                .. tostring(expedition.vehicleBlocker)
        end
    end
    if data.disabledReason ~= nil then
        lines[#lines + 1] = "Runtime disabled reason: " .. tostring(data.disabledReason)
    end
    for _, key in ipairs(diagnostics.keys or {}) do
        local entry = diagnostics.entries[key] or {}
        lines[#lines + 1] = "Diagnostic " .. key .. ": "
            .. tostring(entry.state or "closed") .. ", count "
            .. tostring(entry.count or 0) .. ", last "
            .. tostring(entry.lastMessage or "none")
    end
    for _, metric in ipairs(performance.topSystems or {}) do
        lines[#lines + 1] = string.format("Performance %s: p95 %.2f ms, max %.2f ms, yields %d",
            tostring(metric.label or metric.key), tonumber(metric.p95Ms) or 0,
            tonumber(metric.maxMs) or 0, tonumber(metric.yielded) or 0)
    end
    for id, entry in pairs(persistence.pending or {}) do
        lines[#lines + 1] = "Restore " .. tostring(id) .. ": "
            .. tostring(entry.status or "pending") .. ", class "
            .. tostring(entry.failureClass or "none") .. ", attempts "
            .. tostring(entry.attempts or 0) .. ", next "
            .. tostring(entry.nextAt or "manual") .. ", reason "
            .. tostring(entry.reason or "none")
    end
    for bucket, entries in pairs(persistence.quarantine or {}) do
        for id, entry in pairs(entries) do
            lines[#lines + 1] = "Save quarantine " .. tostring(bucket) .. "/"
                .. tostring(id) .. ": " .. tostring(entry.path or "unknown path")
                .. ", " .. tostring(entry.reason or "unknown reason")
        end
    end
    for _, entry in ipairs(data.actionLeaks or {}) do
        lines[#lines + 1] = "Leaked reservation " .. tostring(entry.actorId)
            .. ": " .. tostring(entry.resource or "unknown resource")
            .. " held by " .. tostring(entry.owner or "unknown") .. "/"
            .. tostring(entry.action or "unknown") .. "/"
            .. tostring(entry.phase or "unknown")
            .. ", reason " .. tostring(entry.reason or "none")
    end
    for _, entry in ipairs((data.actionQuarantine or {}).owners or {}) do
        lines[#lines + 1] = "Action quarantine " .. tostring(entry.actorId)
            .. ": " .. tostring(entry.owner or "unknown") .. "/"
            .. tostring(entry.action or "unknown")
            .. ", rollback " .. tostring(entry.attempts or 0) .. "/"
            .. tostring(entry.maximumAttempts or 0)
            .. ", reason " .. tostring(entry.reason or "none")
            .. ", detail " .. tostring(entry.error or "none")
    end
    for _, entry in ipairs((data.actionQuarantine or {}).events or {}) do
        lines[#lines + 1] = "Action recovery " .. tostring(entry.actorId)
            .. ": " .. tostring(entry.event or "unknown") .. " "
            .. tostring(entry.owner or "unknown") .. "/"
            .. tostring(entry.action or "unknown")
            .. ", reason " .. tostring(entry.reason or "none")
    end
    for _, actor in ipairs(data.companionActions or {}) do
        local current = actor.summary or {}
        local navigation = actor.navigation or {}
        local control = actor.control or {}
        local rest = actor.downtime or {}
        lines[#lines + 1] = "Companion control " .. tostring(actor.id)
            .. ": order " .. tostring(control.order or "unavailable")
            .. ", serial " .. tostring(control.commandSerial or "unavailable")
            .. ", base duty " .. tostring(control.duty)
            .. "/" .. tostring(control.role or "none")
            .. ", decision " .. tostring(control.decision or "none")
            .. "/" .. tostring(control.intent or "none")
            .. ", seating " .. tostring(control.seating or "unavailable")
            .. ", native context " .. tostring(control.context or "unavailable")
            .. ", skill training " .. tostring(control.skillTraining or "unavailable")
        if control.pendingOrder then
            lines[#lines + 1] = "Pending camp order " .. tostring(actor.id)
                .. ": " .. tostring(control.pendingOrder.command)
                .. ", blocker " .. tostring(control.pendingOrder.blocker or "none")
        end
        lines[#lines + 1] = "Companion rest " .. tostring(actor.id)
            .. ": " .. tostring(rest.kind or "unavailable") .. "/" .. tostring(rest.phase or "idle")
            .. ", elapsed " .. tostring(math.floor((tonumber(rest.elapsedMs) or 0)/1000)) .. "s"
            .. ", planned " .. tostring(rest.durationMs and math.floor(rest.durationMs/1000) or "none") .. "s"
            .. ", game hours " .. tostring(rest.elapsedGameHours or "none")
            .. "/" .. tostring(rest.durationGameHours or "none")
            .. ", clock " .. tostring(rest.clock or "unavailable")
            .. ", fatigue " .. tostring(rest.fatigue or "unavailable")
            .. ", endurance " .. tostring(rest.endurance or "unavailable")
            .. ", follow pause " .. tostring(rest.followPause or "none")
            .. ", sit cooldown " .. tostring(math.floor((tonumber(rest.sitCooldownMs) or 0)/1000)) .. "s"
            .. ", sleep check " .. tostring(rest.sleepReason or "not checked")
        lines[#lines + 1] = "Companion action " .. tostring(actor.id) .. " ("
            .. tostring(actor.name) .. "): " .. tostring(current.owner or "none") .. "/"
            .. tostring(current.action or "idle") .. "/" .. tostring(current.phase or "idle")
            .. ", target " .. tostring(current.targetLabelKey or current.targetLabel or "none")
            .. ", age " .. tostring(math.floor((tonumber(current.ageMs) or 0) / 1000))
            .. "s, reservations " .. tostring(current.reservationCount or 0)
        lines[#lines + 1] = "Companion navigation " .. tostring(actor.id)
            .. ": position " .. tostring(actor.position or "unavailable")
            .. ", phase " .. tostring(navigation.phase or "idle")
            .. ", action " .. tostring(navigation.action or "none")
            .. ", target " .. tostring(navigation.target or "none")
            .. ", blocker " .. tostring(navigation.blockerType or "none")
            .. "@" .. tostring(navigation.blockerSquare or "none")
            .. ", path " .. tostring(navigation.pathFailureClass
                or navigation.pathReason or "none")
            .. ", search " .. tostring(navigation.pathSearchAgeMs or "none")
            .. " ms/" .. tostring(navigation.expandedNodes or 0) .. " nodes"
            .. ", recovery " .. tostring(navigation.stuckAttempts or 0)
            .. ", last plan " .. tostring(navigation.lastPlanDurationMs or "none")
            .. " ms, move " .. tostring(navigation.lastMovementReason or "none")
            .. ", terminal " .. tostring(navigation.terminalReason or "none")
        local logistics = actor.logistics or {}
        if logistics.phase and logistics.phase ~= "idle" then
            lines[#lines + 1] = "Companion logistics " .. tostring(actor.id)
                .. ": " .. tostring(logistics.phase) .. ", item " .. tostring(logistics.itemType or "none")
                .. ", category " .. tostring(logistics.category or "none")
                .. ", age " .. tostring(logistics.ageMs or 0) .. " ms"
                .. ", no progress " .. tostring(logistics.progressAgeMs or 0) .. " ms"
                .. ", choices " .. tostring(logistics.candidates or 0)
                .. ", expanded " .. tostring(logistics.expandedNodes or 0)
                .. ", yield " .. tostring(logistics.yieldReason or "none")
                .. ", failure " .. tostring(logistics.failure or "none")
        end
        if type(actor.baseJob) == "table" then
            local kind = actor.baseJob.type
            local label = SC.CampJobs and SC.CampJobs.label and SC.CampJobs.label(kind)
            lines[#lines + 1] = "Companion base job " .. tostring(actor.id)
                .. ": " .. tostring(actor.baseJob.id or "unknown")
                .. "/" .. tostring(kind or "unknown") .. (label and " (" .. label .. ")" or "")
                .. "/" .. tostring(actor.baseJob.state or "unknown")
        end
        local failure = current.lastFailure
        if type(failure) == "table" then
            local stable = SC.StableValue
            local label = stable and stable.isAddonKind and stable.isAddonKind(failure.action)
                and type(failure.targetLabel) == "string" and failure.targetLabel ~= "" and failure.targetLabel
            label = failure.targetLabelKey or label
            lines[#lines + 1] = "Companion last failure " .. tostring(actor.id) .. ": "
                .. tostring(failure.action or "unknown") .. (label and " (" .. label .. ")" or "") .. "/"
                .. tostring(failure.failureCategory or "unknown") .. "/"
                .. tostring(failure.reason or "unknown")
        end
        local retry = current.retry
        if type(retry) == "table" and (tonumber(retry.remainingMs) or 0) > 0 then
            lines[#lines + 1] = "Companion retry " .. tostring(actor.id) .. ": "
                .. tostring(retry.action or "unknown") .. " in "
                .. tostring(math.ceil((tonumber(retry.remainingMs) or 0) / 1000)) .. "s"
        end
        for _, transition in ipairs(actor.history or {}) do
            lines[#lines + 1] = "Action transition " .. tostring(actor.id) .. ": "
                .. tostring(transition.event or "unknown") .. "/"
                .. tostring(transition.action or "unknown") .. "/"
                .. tostring(transition.phase or "unknown") .. "/"
                .. tostring(transition.reason or "none")
        end
    end
    if SC.API and SC.ApiHost and SC.ApiHost.appendSupportSummary then
        SC.ApiHost.appendSupportSummary(lines)
    end
    for index, line in ipairs(lines) do lines[index] = redact(line) end
    return table.concat(lines, "\n"), data
end

function support.copySummary(force)
    local report = support.summary(force == true)
    if Clipboard == nil or type(Clipboard.setClipboard) ~= "function" then
        return false, "The game clipboard service is unavailable.", report
    end
    local ok, reason = pcall(Clipboard.setClipboard, report)
    if not ok then return false, tostring(reason), report end
    return true, "Support report copied to the clipboard.", report
end

function support.copyPerformance()
    if not SC.Performance or type(SC.Performance.summary) ~= "function" then
        return false, "AI performance diagnostics are unavailable."
    end
    local report = SC.Performance.summary()
    if Clipboard == nil or type(Clipboard.setClipboard) ~= "function" then
        return false, "The game clipboard service is unavailable.", report
    end
    local ok, reason = pcall(Clipboard.setClipboard, report)
    if not ok then return false, tostring(reason), report end
    return true, "AI performance report copied to the clipboard.", report
end

function support.resetPerformance()
    if not SC.Performance or type(SC.Performance.reset) ~= "function" then
        return false, "AI performance diagnostics are unavailable."
    end
    SC.Performance.reset()
    return true, "AI performance samples reset."
end

function support.copyMovement(actor)
    if not SC.Locomotion or type(SC.Locomotion.report) ~= "function" then
        return false, "Movement diagnostics are unavailable."
    end
    if actor == nil then return false, "Select a companion first." end
    local report = SC.Locomotion.report(actor)
    if Clipboard == nil or type(Clipboard.setClipboard) ~= "function" then
        return false, "The game clipboard service is unavailable.", report
    end
    local ok, reason = pcall(Clipboard.setClipboard, report)
    if not ok then return false, tostring(reason), report end
    return true, "Movement report copied to the clipboard.", report
end

function support.clearMovement(actor)
    if not SC.Locomotion or type(SC.Locomotion.reset) ~= "function" then
        return false, "Movement diagnostics are unavailable."
    end
    if actor == nil then return false, "Select a companion first." end
    SC.Locomotion.reset(actor)
    return true, "Movement history cleared."
end

function support.retryFailures()
    local diagnostics = diagnosticSummary()
    local retried = 0
    for _, key in ipairs(diagnostics.keys) do
        local entry = diagnostics.entries[key]
        if entry and (entry.state == "open" or entry.state == "half_open") then
            local subsystem, companionId = string.match(key, "^([^:]+):(.*)$")
            if subsystem ~= nil then
                if companionId == "global" then companionId = nil end
                SC.Diagnostics.retry(subsystem, companionId)
                retried = retried + 1
            end
        end
    end
    if SC.Actor and type(SC.Actor.checkBridge) == "function" then
        SC.Actor.checkBridge(true)
    end
    if SC.Persistence and type(SC.Persistence.pendingSnapshot) == "function"
        and type(SC.Persistence.retry) == "function" then
        for id, entry in pairs(SC.Persistence.pendingSnapshot()) do
            if entry.status == "quarantined" and SC.Persistence.retry(id) == true then
                retried = retried + 1
            end
        end
    end
    if SC.Persistence and type(SC.Persistence.quarantineSnapshot) == "function"
        and type(SC.Persistence.retrySubsystem) == "function" then
        local quarantine = SC.Persistence.quarantineSnapshot()
        for field in pairs(quarantine.subsystems or {}) do
            if SC.Persistence.retrySubsystem(field) == true then retried = retried + 1 end
        end
    end
    return true, retried
end

return support
