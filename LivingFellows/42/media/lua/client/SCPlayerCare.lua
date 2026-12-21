-- SPDX-License-Identifier: MIT
--
-- The local player's explicit command owns one stock first-aid action at a time.
-- The exact wound and supply survive the approach and dirty-dressing removal.

require "TimedActions/ISBaseTimedAction"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.PlayerCare = SC.PlayerCare or {}
local PlayerCare = SC.PlayerCare
local pending = setmetatable({}, { __mode = "k" })

local function note(patient, message)
    local utility = SC.GameplayUtil
    if utility and type(utility.diagnostic) == "function" then
        pcall(utility.diagnostic, "player-care", patient, message)
    end
end

local function localPlayer(player)
    if not SC.GameplayUtil.isValidActor(player) then return false end
    local localFlag, read = SC.GameplayUtil.call(player, "isLocalPlayer")
    if not read or localFlag ~= true then return false end
    if type(getSpecificPlayer) ~= "function" then return true end
    local index, known = SC.GameplayUtil.call(player, "getPlayerNum")
    return known and type(index) == "number" and getSpecificPlayer(index) == player
end

local function release(state)
    if pending[state.player] ~= state then return false end
    pending[state.player] = nil
    SC.Medical.clearReceivingCare(state.patient, state.player)
    SC.Medical.releasePatient(state.player, state.patient)
    return true
end

local function finish(state, applied, reason)
    if not release(state) then return end
    note(state.patient, "action=bandage_" .. (applied and "applied" or "failed")
        .. " reason=" .. tostring(reason))
    if applied and SC.Diary and type(SC.Diary.noteBandage) == "function" then
        pcall(SC.Diary.noteBandage, state.player, state.patient, state.player, state.wound.name, {
            bleeding = state.wound.bleeding == true,
        })
    end
    if SC.UI and type(SC.UI.refresh) == "function" then pcall(SC.UI.refresh) end
end

local function queueFor(player)
    local queue = ISTimedActionQueue.queues[player]
    if queue and type(queue.queue) == "table" then return queue end
end

local function canContinue(state)
    return pending[state.player] == state and localPlayer(state.player)
        and SC.GameplayUtil.isValidActor(state.patient)
        and SC.Medical.treatmentHolder(state.patient) == state.player
end

local function refreshHold(state)
    local now = SC.GameplayUtil.nowMs()
    if now < (state.refreshAt or 0) then return end
    if SC.Medical.claimPatient(state.player, state.patient, now) then
        SC.Medical.noteReceivingCare(state.patient, state.player, now)
        state.refreshAt = now + 500
    end
end

local function contact(player, patient)
    local accepted, reason = SC.Medical.inContact(player, patient)
    if accepted or reason ~= "out_of_range" then return accepted, reason end
    local utility = SC.GameplayUtil
    if utility.distance(player, patient) > (utility.config("medicalPlayerBandageRange")) then
        return false, reason
    end
    -- A real adjacent diagonal can be slightly beyond the companion's normal
    -- hands-on range. The local player's stock approach also accepts that tile.
    local from, to = utility.squareOf(player), utility.squareOf(patient)
    local x, y = utility.position(from)
    local tx, ty = utility.position(to)
    if x == nil or tx == nil or math.abs(x - tx) > 1 or math.abs(y - ty) > 1 then return false, reason end
    local reachable, read = utility.call(from, "canReachTo", to)
    return read and reachable == true, "boundary_blocked"
end

local function validStage(state, action, examineWound)
    if state.stage ~= "native" or (state.actionToken and state.actionToken ~= action)
        or not canContinue(state) then return false, "medical_patient_changed" end
    local adjacent, reason = contact(state.player, state.patient)
    if not adjacent then return false, reason end
    local utility, part = SC.GameplayUtil, state.wound.part
    local held = SC.MedicalMaintenance.nativeFirstAidHold(state.patient, state.wound.index, "bandage")
    if held then return false, held end
    if examineWound then
        local wound = SC.Medical.inspectWound(part, state.wound.index)
        if not wound or not (state.wound.bandaged and wound.active or wound.bleeding or wound.openWound) then
            return false, "medical_wound_changed"
        end
        if SC.PersonalItems and SC.PersonalItems.isProtected(state.item, state.player, "medical_consume") then
            return false, "medical_bandage_unavailable"
        end
    end
    local bandaged, readable = utility.call(part, "bandaged")
    if not readable then return false, "medical_wound_unreadable" end
    if state.kind == "remove_bandage" then
        local worn, readWorn = utility.call(part, "isBandageDirty")
        local fullType, readType = utility.call(part, "getBandageType")
        if bandaged ~= true or not readWorn or worn ~= true or not readType
            or fullType ~= state.previousType then return false, "medical_wound_changed" end
        return SC.NativeMedicalActions.firstAidSupplyOwned(state.player, state.item) == true,
            "medical_bandage_unavailable"
    end
    return bandaged == false, "medical_wound_changed"
end

local function startNative(state)
    local queue = queueFor(state.player)
    if queue and #queue.queue > 0 then
        finish(state, false, "player_action_busy")
        return false, "player_action_busy"
    end
    state.stage = "native"
    local valid, blocker = validStage(state, nil, true)
    if not valid then
        finish(state, false, blocker)
        return false, blocker
    end
    local native = SC.NativeMedicalActions
    local item = state.kind == "bandage" and state.item or nil
    local started, reason, action = native.startFirstAid(state.player, state.patient,
        state.wound.part, state.kind, item, {
            allowLocal = true,
            token = state,
            valid = function(token) return validStage(state, token) end,
            commit = function(effect, token)
                local ready, why = validStage(state, token, true)
                if not ready then return false, why end
                return effect()
            end,
        })
    state.actionToken = action
    if not started and action == nil then finish(state, false, reason) end
    return started == true, reason
end

-- This receives a completion callback only after the player's stock approach.
-- Its own cancellation leaves other actions in the player's queue alone.
local ApproachComplete = ISBaseTimedAction:derive("SCPlayerCareApproachComplete")
function ApproachComplete:isValid() return true end
function ApproachComplete:perform()
    ISBaseTimedAction.perform(self)
    if pending[self.character] == self.care then self.care.stage = "ready" end
end
function ApproachComplete:stop()
    finish(self.care, false, "player_approach_interrupted")
    local queue = queueFor(self.character)
    if queue and queue.current == self then queue:onCompleted(self) end
end
function ApproachComplete:forceCancel()
    finish(self.care, false, "player_approach_interrupted")
end
function ApproachComplete:new(state)
    local action = ISBaseTimedAction.new(self, state.player)
    action.care = state
    action.maxTime = 1
    return action
end

local function holdUncertain(state, reason, receipt)
    if receipt and receipt.uncertain and not state.quarantined then
        state.quarantined = true
        SC.MedicalMaintenance.quarantineNativeFirstAid(state.patient, state.wound.index, "bandage", reason)
    end
end

local function nativeTick(state)
    local native = SC.NativeMedicalActions
    local status, reason, receipt = native.firstAidStatus(state.player, state.actionToken)
    holdUncertain(state, reason, receipt)
    if status == "active" then
        if canContinue(state) then
            refreshHold(state)
        else
            local cancelled, why, terminal = native.cancelFirstAid(state.player, state.actionToken, "medical_patient_changed")
            holdUncertain(state, why, terminal)
            if cancelled then finish(state, false, why or "medical_patient_changed") end
        end
        return
    end
    if status == "completed" and state.kind == "remove_bandage" then
        state.kind, state.stage, state.actionToken = "bandage", "ready", nil
        return
    end
    finish(state, status == "completed", reason)
end

function PlayerCare.update()
    for player, state in pairs(pending) do
        if state.stage == "native" then
            nativeTick(state)
        elseif not canContinue(state) then
            finish(state, false, "medical_patient_changed")
        else
            refreshHold(state)
            if state.stage == "ready" then
                startNative(state)
            else
                local queue = queueFor(player)
                local index = queue and queue:indexOf(state.approach) or -1
                if index == -1 or SC.GameplayUtil.nowMs() >= state.approachUntil then
                    if index > 1 then queue:removeFromQueue(state.approach) end
                    finish(state, false, "player_approach_interrupted")
                end
            end
        end
    end
end

function PlayerCare.queueBandage(player, patient)
    local medical, native, maintenance = SC.Medical, SC.NativeMedicalActions, SC.MedicalMaintenance
    if not medical or type(medical.inspectWound) ~= "function"
        or not maintenance or not native or type(native.startFirstAid) ~= "function" or type(native.firstAidStatus) ~= "function"
        or type(native.cancelFirstAid) ~= "function" or type(native.firstAidSupplyOwned) ~= "function"
        or type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.queues) ~= "table" or type(luautils) ~= "table" then
        return false, "timed_actions_unavailable"
    end
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "first_aid_singleplayer_required"
    end
    if not localPlayer(player) or player == patient then return false, "invalid_player" end
    local queue = queueFor(player)
    if pending[player] or (queue and #queue.queue > 0) then return false, "player_action_busy" end
    local ready, reason, context = medical.playerBandagePreflight(patient, player)
    if not ready then
        note(patient, "action=bandage_refused reason=" .. tostring(reason))
        return false, "cannot_bandage"
    end
    local wound = context.wound
    local hold = maintenance.nativeFirstAidHold(patient, wound.index, "bandage")
    if hold then return false, hold end
    local obstruction = maintenance.pending(patient)
    if (obstruction and obstruction.index == wound.index) or medical.playerSelfCareActive(patient) then
        return false, "medical_patient_busy"
    end
    local previousType, typeRead
    if wound.bandaged then
        previousType, typeRead = SC.GameplayUtil.call(wound.part, "getBandageType")
        if not typeRead then return false, "medical_wound_unreadable" end
    end
    if not medical.claimPatient(player, patient) then return false, "medical_patient_busy" end

    local state = { player = player, patient = patient, item = context.bandage, wound = wound,
        kind = wound.bandaged and "remove_bandage" or "bandage", previousType = previousType }
    pending[player] = state
    refreshHold(state)
    if contact(player, patient) then
        local started, why = startNative(state)
        return started, started and "bandage_started" or why
    end

    local utility = SC.GameplayUtil
    local square = utility.squareOf(patient)
    if not square or not luautils.walkAdj(player, square, true, { utility.squareOf(player) }) then
        finish(state, false, "companion_unreachable")
        return false, "companion_unreachable"
    end
    state.stage = "approach"
    state.approachUntil = SC.GameplayUtil.nowMs() + 15000
    state.approach = ApproachComplete:new(state)
    ISTimedActionQueue.add(state.approach)
    queue = queueFor(player)
    if not queue or queue:indexOf(state.approach) == -1 then
        finish(state, false, "player_approach_interrupted")
        return false, "player_approach_interrupted"
    end
    return true, "bandage_started"
end

function PlayerCare.reset()
    local blocked
    for _, state in pairs(pending) do
        local cancelled, reason, receipt = true
        if state.actionToken then
            cancelled, reason, receipt = SC.NativeMedicalActions.cancelFirstAid(state.player, state.actionToken, "runtime_reset")
            holdUncertain(state, reason, receipt)
        end
        if cancelled then release(state)
        else blocked = blocked or reason or "first_aid_reset_pending" end
    end
    return blocked == nil, blocked
end

return PlayerCare
