-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Life = {}
SC.CompanionLife = Life

local dismissals, turning, departed = {}, {}, {}
local lastTurnHour, nextPulse = nil, 0
local minimumInfection = 0.001
local resumeTurning
local Call = SC.Call

local function U() return SC.GameplayUtil end

local function worldHour()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local okay, hours = Call.method(time, "getWorldAgeHours")
    if okay and SC.StableValue.isFinite(hours) and hours >= 0 then return hours end
end

local function loadedRecruit(id)
    if not SC.Registry.isValidId(id) then return nil, "companion_not_found" end
    local record = SC.Registry.byId(id)
    if SC.Vehicle and SC.Vehicle.contains(id)
        or SC.Expedition and SC.Expedition.isMemberId(id)
        or not record and SC.Persistence.pendingRestoreStatus(id) then
        return nil, "companion_unavailable"
    end
    if not record or record.recruited ~= true or SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return nil, "companion_not_found"
    end
    local actor = record.actor
    if not actor or record.runtime and (record.runtime.inactive or record.runtime.adjustmentPending)
        or U().isDead(actor)
        or not SC.Actor.validateNative(actor) or not U().squareOf(actor) then
        return nil, "companion_unavailable"
    end
    local checked, seat = Call.method(actor, "getVehicle")
    if not checked or seat ~= nil then return nil, "companion_unavailable" end
    return record
end

local function matches(entry, record)
    return entry and record and (entry.actor == nil or entry.actor == record.actor)
        and entry.source == (record.source or "builtin") and entry.key == record.key
end

function Life.ownsDeparture(record)
    return matches(record and dismissals[record.id], record) == true
end

function Life.ownsTurning(record)
    return matches(record and turning[record.id], record) == true
end

function Life.departurePhase(record)
    local row = record and dismissals[record.id]
    return matches(row, record) and row.phase or nil
end

function Life.departureData(record)
    local row = record and dismissals[record.id]
    if not matches(row, record) then return nil end
    return { phase = row.phase, source = row.source, key = row.key, reason = row.reason }
end

function Life.turnedData(record)
    local row = record and turning[record.id]
    if not matches(row, record) or not row.accepted then return nil end
    return { source = row.source, key = row.key, accepted = true }
end

local function validatedProvenance(saved, source, key)
    return type(saved) == "table" and saved.source == (source or "builtin") and saved.key == key
end

function Life.copyDeparture(saved, source, key)
    if not validatedProvenance(saved, source, key)
        or saved.phase ~= "dismiss" and saved.phase ~= "walk" then return nil end
    local reason = saved.reason
    if reason ~= nil and (type(reason) ~= "string" or #reason > 120
        or string.find(reason, "[%z\1-\31\127]")) then return nil end
    return { phase = saved.phase, source = saved.source, key = saved.key, reason = reason }
end

function Life.copyTurning(saved, source, key)
    if not validatedProvenance(saved, source, key) or saved.accepted ~= true then return nil end
    return { source = saved.source, key = saved.key, accepted = true }
end

function Life.bindRestored(record, departure, transformed)
    if departure then
        departure.actor = record.actor
        dismissals[record.id] = departure
    end
    if transformed then
        transformed.actor, transformed.resume = record.actor, true
        turning[record.id] = transformed
    end
end

local function publishDeparture(record)
    local people = SC.People
    if record.source and record.key and people and people.personFate(record) ~= "left"
        and not people.markFate(record, "left") then
        departed[record.id] = record
        return
    end
    departed[record.id] = nil
    SC.Lifecycle.publishDeparture(record.id, "sent_away", record.source, record.state and record.state.folk)
end

function Life.sendAway(id, reason)
    local old = type(id) == "string" and dismissals[id] or nil
    if old and matches(old, SC.Registry.byId(id)) then return true end
    local record, refusal = loadedRecruit(id)
    if not record then return false, refusal end
    local origin = SC.FactionRecruitment and SC.FactionRecruitment.originForActor(id)
    local watch = SC.BaseWatch
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if origin and origin.status == "trial" or record.factionId ~= nil or Life.ownsTurning(record)
        or SC.Registry.blocksMovement and SC.Registry.blocksMovement(record.actor)
        or watch and (watch.isLeader and watch.isLeader(record.actor)
            or watch.isRemoteResident and watch.isRemoteResident(record.actor, player))
        or SC.TraderVisits and SC.TraderVisits.isActor(record.actor) then
        return false, "companion_unavailable"
    end
    local row = Life.copyDeparture({
        phase = "dismiss", source = record.source or "builtin", key = record.key, reason = reason,
    }, record.source, record.key)
    if not row then return false, "send_away_invalid", "reason" end
    row.actor = record.actor
    dismissals[id] = row
    return true
end

local function anyViewerSees(player, actor)
    if not U().isDead(player) and U().canSee(player, actor) then return true end
    if type(getSpecificPlayer) ~= "function" then return false end
    for slot = 0, 3 do
        local viewer = getSpecificPlayer(slot)
        if viewer and viewer ~= player and not U().isDead(viewer) and U().canSee(viewer, actor) then
            return true
        end
    end
    return false
end

local function advanceDismissal(record, row, player, now)
    local actor = record.actor
    if not matches(row, record) or U().isDead(actor) then return end
    if row.phase == "dismiss" then
        if not player then return end
        local moved, result = SC.Commands.dismissForDeparture(record.id, player)
        if moved == true and result == "dismissed" then row.phase = "walk" end
        return
    end
    if not row.removing then
        if not player or U().isDead(player) then return end
        local ready
        row.unseenAt, ready = U().unseenDepartureDelay(anyViewerSees(player, actor), row.unseenAt, now)
        if not ready then return end
        row.removing = true
    end
    if SC.Actor.remove(actor) ~= true then
        -- A release refusal may occur before native removal began. In that
        -- case a returning viewer gets the full grace period again.
        if not record.runtime or not record.runtime.inactive then row.removing = nil end
        return
    end
    dismissals[record.id] = nil
    if SC.BaseLife and SC.BaseLife.forgetGoneResident then SC.BaseLife.forgetGoneResident(record.id) end
    publishDeparture(record)
end

function Life.pulse(player, now)
    if now < nextPulse or SC.Persistence.restoreStatus() ~= true then return end
    nextPulse = now + 250
    for _, record in pairs(departed) do publishDeparture(record) end
    for id, row in pairs(dismissals) do
        local record = SC.Registry.byId(id)
        if record then advanceDismissal(record, row, player, now) end
    end
    for id, row in pairs(turning) do
        if row.resume then
            local record = SC.Registry.byId(id)
            if matches(row, record) then resumeTurning(record, row) end
        end
    end
end

local function transmissionAllows(body)
    local options = type(getSandboxOptions) == "function" and getSandboxOptions() or nil
    local option = U().call(options, "getOptionByName", "ZombieLore.Transmission")
    local mode = U().call(option, "getValue")
    if mode == 3 then return true end
    if mode ~= 1 and mode ~= 2 then return false end
    local read, fake = Call.method(body, "IsFakeInfected")
    return read and fake == false
end

local function infectionTools(actor)
    local body = U().call(actor, "getBodyDamage")
    if not body or not transmissionAllows(body) then return nil end
    local stats = U().call(actor, "getStats")
    local stat = CharacterStat and CharacterStat.ZOMBIE_INFECTION
    local original = stat and U().call(stats, "get", stat)
    if not SC.StableValue.isFinite(original) then return nil end
    return stats, stat, original, body
end

local function applyInfection(stats, stat, value)
    if not Call.method(stats, "set", stat, value) then return false end
    local measured, okay = U().call(stats, "get", stat)
    return okay and type(measured) == "number" and math.abs(measured - value) < 0.000001
end

resumeTurning = function(record, row)
    local actor = record.actor
    if not actor or U().isDead(actor) or not SC.Actor.validateNative(actor) then return end
    local stats, stat, original = infectionTools(actor)
    if not stats or not applyInfection(stats, stat, math.max(original, minimumInfection)) then return end
    -- The save contained an accepted native injury before its death/corpse
    -- update. Finish only this receipt and leave the stock death in charge.
    row.resume = nil
    local called, result = pcall(SC.Actor.endLife, actor)
    if not called or result ~= true then
        SC.Diagnostics.report("companion-life", record.id, "restored fatal injury requires observation", result)
    end
end

function Life.zombify(id, owner)
    local record = loadedRecruit(id)
    local hour = worldHour()
    if not record or Life.ownsDeparture(record) or Life.ownsTurning(record)
        or not hour or lastTurnHour and hour < lastTurnHour + 1 then return false, "zombify_unavailable" end
    local actor = record.actor
    if U().call(actor, "isGodMod") == true or U().call(actor, "isInvincible") == true
        or record.state and record.state.folk == "bitten_hershel_combs" then
        return false, "zombify_unavailable"
    end
    local stats, stat, original, body = infectionTools(actor)
    if not stats then return false, "zombify_unavailable" end

    local row = { actor = actor, source = record.source or "builtin", key = record.key }
    turning[id] = row
    local before = U().call(body, "getOverallBodyHealth")
    if type(before) ~= "number" or before <= 0 then
        turning[id] = nil
        return false, "zombify_unavailable"
    end
    if not applyInfection(stats, stat, math.max(original, minimumInfection)) then
        if applyInfection(stats, stat, original) then turning[id] = nil
        else SC.Diagnostics.report("companion-life", id, "unverified infection compensation", "zombify_unavailable") end
        return false, "zombify_unavailable"
    end

    local previousHour = lastTurnHour
    lastTurnHour = hour
    local called, injured = pcall(SC.Actor.endLife, actor)
    if not called or injured ~= true then
        local recalculated = Call.method(body, "calculateOverallHealth")
        local after = U().call(body, "getOverallBodyHealth")
        if recalculated and after == before and applyInfection(stats, stat, original) then
            turning[id], lastTurnHour = nil, previousHour
            return false, "zombify_unavailable"
        end
        SC.Diagnostics.report("companion-life", id, "native fatal injury requires observation", injured)
    end
    row.accepted = true
    print("[LivingFellows][companion-life] native fatal injury accepted for " .. id
        .. " from " .. tostring(owner or "builtin"))
    return true
end

function Life.deathCause(record)
    local row = record and turning[record.id]
    if matches(row, record) and row.accepted then return "zombified" end
end

function Life.retired(record)
    if Life.ownsDeparture(record) then dismissals[record.id] = nil end
    if Life.ownsTurning(record) then turning[record.id] = nil end
end

function Life.export()
    if lastTurnHour ~= nil then return { lastTurnHour = lastTurnHour } end
end

function Life.restore(saved)
    local hour = type(saved) == "table" and saved.lastTurnHour or nil
    if saved ~= nil and (not SC.StableValue.isFinite(hour) or hour < 0) then return false end
    lastTurnHour, dismissals, turning, departed, nextPulse = hour, {}, {}, {}, 0
    return true
end

function Life.reset() return Life.restore(nil) end

SC.SaveSections.publish("CompanionLife", Life)
return Life
