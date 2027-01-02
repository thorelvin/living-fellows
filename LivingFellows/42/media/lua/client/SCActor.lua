-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCCall"
require "SCConfig"
require "SCDiagnostics"
require "SCRegistry"
require "SCLifecycle"
require "SCNativeActions"
require "SCBackground"

local SC = LivingFellows
SC.Actor = SC.Actor or {}

local actorService = SC.Actor
local cachedProvider = nil
local cachedReady = false
local cachedReason = "actor provider has not been checked"
local experimentalOwned = setmetatable({}, { __mode = "k" })
local experimentalDisabledReason = nil
local nativeOwned = setmetatable({}, { __mode = "k" })
-- Pending native work is an ownership ledger, not a cache.  Strong references
-- are intentional: losing the caller's last ticket/actor reference must not
-- make an unfinished bridge transaction impossible to retry.
local spawnTickets = {}
local actorCleanupPending = {}
local spawnCleanupPendingPrefix = "spawn_cleanup_pending:"
local expectedNativeProtocol = SC.Identity.bridgeProtocol
local providerKinds = SC.Identity.providers

-- Some supported Build 42 Kahlua paths omit Lua's global next(). Ownership
-- ledgers must remain inspectable during teardown even in that environment.
local function tableHasEntries(value)
    if type(value) ~= "table" then return false end
    for _ in pairs(value) do return true end
    return false
end

local function method(object, name)
    local ok, callback = SC.Call.resolve(object, name)
    return ok and callback or nil
end

local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end

local function staticInvoke(object, name, ...)
    return SC.Call.static(object, name, ...)
end

local function multiplayerActive()
    local client = false
    local server = false
    if type(isClient) == "function" then
        local ok, value = pcall(isClient)
        client = ok and value == true
    end
    if type(isServer) == "function" then
        local ok, value = pcall(isServer)
        server = ok and value == true
    end
    return client or server
end

local function nativeComponents(actor)
    local required = { "getBodyDamage", "getMoodles", "getXp", "getEmitter", "getVisual" }
    for _, name in ipairs(required) do
        local ok, value = invoke(actor, name)
        if not ok or value == nil then
            return false, "native actor component is unavailable: " .. name
        end
    end
    local deadOk, dead = invoke(actor, "isDead")
    local squareOk, square = invoke(actor, "getCurrentSquare")
    if not deadOk or dead == true or not squareOk or square == nil then
        return false, "native actor is not alive on a valid square"
    end
    return true
end

local function globalValue(name)
    if type(_G) ~= "table" then
        return nil
    end
    return rawget(_G, name)
end

local function readStaticPlayerState()
    local playerClass = globalValue("IsoPlayer")
    if playerClass == nil then
        return nil, "IsoPlayer is not exposed to Kahlua"
    end
    local specificPlayer = globalValue("getSpecificPlayer")
    local activePlayerCount = globalValue("getNumActivePlayers")
    if type(specificPlayer) ~= "function" or type(activePlayerCount) ~= "function" then
        return nil, "safe local-player accessors are not exposed to Kahlua"
    end
    local ok, state = pcall(function()
        local instanceOk, instance = staticInvoke(playerClass, "getInstance")
        if not instanceOk then
            error("IsoPlayer.getInstance is unavailable: " .. tostring(instance))
        end
        local result = {
            instance = instance,
            numPlayers = playerClass.numPlayers,
            activePlayers = activePlayerCount(),
            slots = {},
            indexes = {},
        }
        -- IsoPlayer.players is a Java array in the live B42 Kahlua runtime.
        -- Direct Lua indexing (players[index]) throws before pcall can turn it
        -- into a quiet provider rejection, so use the vanilla accessors only.
        for index = 0, 3 do
            local value = specificPlayer(index)
            result.slots[index] = value
            if value ~= nil then
                local indexOk, playerIndex = invoke(value, "getPlayerNum")
                if not indexOk then
                    error("local player index is unavailable at slot " .. tostring(index))
                end
                result.indexes[index] = playerIndex
            end
        end
        return result
    end)
    if not ok then
        return nil, "IsoPlayer singleton invariants cannot be observed: " .. tostring(state)
    end
    return state
end

local function samePlayerState(before, after, candidate)
    if before == nil or after == nil then
        return false, "local-player snapshot is unavailable"
    end
    if before.instance ~= after.instance then
        return false, "IsoPlayer singleton changed"
    end
    if before.numPlayers ~= after.numPlayers then
        return false, "IsoPlayer.numPlayers changed from " .. tostring(before.numPlayers)
            .. " to " .. tostring(after.numPlayers)
    end
    if before.activePlayers ~= after.activePlayers then
        return false, "active-player count changed from " .. tostring(before.activePlayers)
            .. " to " .. tostring(after.activePlayers)
    end
    for index = 0, 3 do
        if after.slots[index] == candidate then
            return false, "candidate occupied local-player slot " .. tostring(index)
        end
        if before.slots[index] ~= after.slots[index] then
            return false, "local-player slot " .. tostring(index) .. " changed"
        end
        if before.indexes[index] ~= after.indexes[index] then
            return false, "player number changed in local slot " .. tostring(index)
        end
    end
    return true, nil
end

local function removeExperimental(actor)
    invoke(actor, "StopAllActionQueue")
    local existsBeforeOk, existedBefore = invoke(actor, "isExistInTheWorld")
    local worldRemoved, worldReason = true, nil
    if not existsBeforeOk or existedBefore == true then
        worldRemoved, worldReason = invoke(actor, "removeFromWorld")
    end
    local squareRemoved, squareReason = invoke(actor, "removeFromSquare")
    local squareCleared, clearReason = invoke(actor, "setCurrentSquare", nil)
    local existsOk, exists = invoke(actor, "isExistInTheWorld")
    local currentOk, current = invoke(actor, "getCurrentSquare")
    local squareOk, square = invoke(actor, "getSquare")
    if not worldRemoved or not squareRemoved or not squareCleared
        or not existsOk or exists == true
        or not currentOk or current ~= nil or not squareOk or square ~= nil then
        return false, "native removal postcondition failed: "
            .. tostring(worldReason or squareReason or clearReason or "world/square membership remains")
    end
    experimentalOwned[actor] = nil
    return true
end

local function translatedExperimentalFailure(reason)
    local fallback = "Experimental NPC-player provider failed and was disabled: " .. tostring(reason)
    if type(getText) == "function" then
        local ok, value = pcall(getText, "UI_SC_ExperimentalProviderFailed", tostring(reason))
        if ok and type(value) == "string" and value ~= "UI_SC_ExperimentalProviderFailed" then
            return value
        end
    end
    return fallback
end

local function rejectExperimental(actor, reason)
    if actor ~= nil then
        local removed, cleanupReason = removeExperimental(actor)
        if not removed then
            reason = tostring(reason) .. "; candidate cleanup was not verified: "
                .. tostring(cleanupReason)
        end
    end
    experimentalDisabledReason = translatedExperimentalFailure(reason)
    cachedProvider = nil
    cachedReady = false
    cachedReason = experimentalDisabledReason
    SC.Diagnostics.report("actor-provider", nil, "experimental provider disabled",
        experimentalDisabledReason)
    return nil, experimentalDisabledReason
end

local function experimentalProvider()
    if SC.Config.get("experimentalNpcPlayerActor") ~= true then
        return nil, "native actor bridge unavailable; experimental IsoPlayer NPC fallback is disabled"
    end
    if experimentalDisabledReason ~= nil then
        return nil, experimentalDisabledReason
    end
    local playerClass = globalValue("IsoPlayer")
    local factory = globalValue("SurvivorFactory")
    if playerClass == nil or factory == nil or method(playerClass, "new") == nil then
        return nil, "experimental IsoPlayer constructor is not exposed to Kahlua"
    end
    local observable, observationReason = readStaticPlayerState()
    if observable == nil then
        return rejectExperimental(nil, observationReason)
    end

    local provider = {
        kind = providerKinds.experimental,
        directNative = true,
    }

    function provider:isActor(actor)
        return experimentalOwned[actor] == true
    end

    function provider:spawn(square, identity)
        if experimentalDisabledReason ~= nil then
            return nil, experimentalDisabledReason
        end
        local before, beforeReason = readStaticPlayerState()
        if before == nil then
            return rejectExperimental(nil, beforeReason)
        end
        local cellOk, cell = invoke(square, "getCell")
        local xOk, x = invoke(square, "getX")
        local yOk, y = invoke(square, "getY")
        local zOk, z = invoke(square, "getZ")
        if not cellOk or cell == nil or not xOk or not yOk or not zOk then
            return rejectExperimental(nil, "spawn square is not fully loaded")
        end

        local descriptorOk, descriptor = staticInvoke(factory, "CreateSurvivor")
        if not descriptorOk or descriptor == nil then
            return rejectExperimental(nil, "SurvivorFactory did not create a descriptor")
        end
        local female = identity.gender == "female" or identity.gender == "woman"
        local genderOk = invoke(descriptor, "setFemale", female)
        local voiceOk = invoke(descriptor, "setVoicePrefix", female and "VoiceFemale" or "VoiceMale")
        if not genderOk or not voiceOk then
            return rejectExperimental(nil, "SurvivorDesc voice identity could not be initialized")
        end
        invoke(descriptor, "setForename", tostring(identity.forename or "Fellow"))
        invoke(descriptor, "setSurname", tostring(identity.surname or "Survivor"))
        if identity.outfit ~= nil and tostring(identity.outfit) ~= "" then
            invoke(descriptor, "dressInNamedOutfit", tostring(identity.outfit))
        end

        local constructed, actor = staticInvoke(playerClass, "new", cell, descriptor, x, y, z, false)
        if not constructed or actor == nil then
            return rejectExperimental(nil, "IsoPlayer construction failed: " .. tostring(actor))
        end
        invoke(actor, "setCurrentSquare", square)
        invoke(actor, "setNpc", true)

        local npcOk, npc = invoke(actor, "isNpc")
        local localOk, isLocal = invoke(actor, "isLocalPlayer")
        local afterConstruction, afterConstructionReason = readStaticPlayerState()
        local constructionStable, constructionReason = samePlayerState(before, afterConstruction, actor)
        if not npcOk or npc ~= true or not localOk or isLocal == true then
            return rejectExperimental(actor, "IsoPlayer did not remain a non-local NPC")
        end
        if not constructionStable then
            return rejectExperimental(actor, "IsoPlayer construction mutated local-player state: "
                .. tostring(afterConstructionReason or constructionReason))
        end

        local componentsOk, componentReason = nativeComponents(actor)
        if not componentsOk then
            return rejectExperimental(actor, componentReason)
        end

        local updated, updateReason = invoke(actor, "update")
        if not updated then
            return rejectExperimental(actor, "IsoPlayer failed native update: " .. tostring(updateReason))
        end
        local afterUpdate, afterUpdateReason = readStaticPlayerState()
        local updateStable, updateMutation = samePlayerState(before, afterUpdate, actor)
        if not updateStable then
            return rejectExperimental(actor, "IsoPlayer update mutated local-player state: "
                .. tostring(afterUpdateReason or updateMutation))
        end

        local added, addReason = invoke(actor, "addToWorld")
        if not added then
            return rejectExperimental(actor, "IsoPlayer could not enter the world: " .. tostring(addReason))
        end
        experimentalOwned[actor] = true
        local afterWorld, afterWorldReason = readStaticPlayerState()
        local worldStable, worldMutation = samePlayerState(before, afterWorld, actor)
        if not worldStable then
            return rejectExperimental(actor, "IsoPlayer world insertion mutated local-player state: "
                .. tostring(afterWorldReason or worldMutation))
        end
        local indexOk, playerIndex = invoke(actor, "getPlayerNum")
        if indexOk and tonumber(playerIndex) == 0 then
            SC.Diagnostics.report("actor-provider", nil,
                "experimental provider risk", "NPC actor has duplicate playerIndex=0")
        end
        return actor
    end

    function provider:remove(actor)
        if experimentalOwned[actor] ~= true then
            return false, "actor is not owned by the experimental provider"
        end
        return removeExperimental(actor)
    end

    function provider:retireDead(actor)
        if experimentalOwned[actor] ~= true then
            return false, "actor is not owned by the experimental provider"
        end
        local deadOk, dead = invoke(actor, "isDead")
        local doneOk, done = invoke(actor, "isOnDeathDone")
        if not deadOk or dead ~= true then return false, "actor is still alive" end
        if not doneOk or done ~= true then return false, "death_pending" end
        experimentalOwned[actor] = nil
        return true
    end

    function provider:stop(actor)
        return SC.NativeActions.stopDirect(actor), nil
    end

    return provider
end

local function nativeBridgeProvider()
    local bridge = globalValue("SCBridge")
    if bridge == nil then
        if globalValue("PZOEngine") ~= nil then
            return nil, "SCBridge is not exposed; PZO is running, but the Living Fellows Java bridge is unavailable. "
                .. "In PZO's F10 > JAVA settings, check that third-party Java mods are enabled. "
                .. "On the next full game launch, allow the Living Fellows bridge if PZO asks. "
                .. "A new Living Fellows version needs approval again."
        end
        return nil, "SCBridge is not exposed; install or repair the native companion bootstrap"
    end
    local protocolOk, protocol = staticInvoke(bridge, "getProtocol")
    if not protocolOk or protocol ~= expectedNativeProtocol then
        return nil, "native bridge protocol mismatch: expected " .. expectedNativeProtocol
            .. ", received " .. tostring(protocol)
    end
    local readyOk, readyReason = staticInvoke(bridge, "checkReady")
    if not readyOk then
        return nil, "native bridge readiness check failed: " .. tostring(readyReason)
    end
    if type(readyReason) ~= "string" or readyReason ~= "" then
        return nil, tostring(readyReason or "native bridge is not ready")
    end

    local provider = {
        kind = providerKinds.native,
        directNative = true,
    }
    local awaitingForget = {}
    local cleanupPendingPrefix = spawnCleanupPendingPrefix .. " "

    local function lastBridgeFailure(fallback)
        local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
        return reasonOk and tostring(reason) or tostring(fallback)
    end

    local function forgetRequest(requestId)
        local ok, forgot = staticInvoke(bridge, "forgetSpawnRequest", requestId)
        if ok and forgot == true then return true end
        return false, lastBridgeFailure(forgot)
    end

    local function cancelRequest(requestId)
        local ok, cancelled = staticInvoke(bridge, "cancelSpawnRequest", requestId)
        if ok and cancelled == true then return true end
        return false, lastBridgeFailure(cancelled)
    end

    function provider:isActor(actor)
        if actor == nil or nativeOwned[actor] ~= true then return false end
        local ok, result = staticInvoke(bridge, "isCompanion", actor)
        return ok and result == true
    end

    function provider:validate(actor)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, reason = staticInvoke(bridge, "checkActor", actor)
        if not ok then return false, tostring(reason) end
        if type(reason) ~= "string" or reason ~= "" then return false, tostring(reason) end
        return true
    end

    function provider:reveal(actor)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, revealed = staticInvoke(bridge, "reveal", actor)
        if not ok or revealed ~= true then
            return false, lastBridgeFailure(revealed)
        end
        return true
    end

    function provider:recover(actor, square)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, recovered = staticInvoke(bridge, "recover", actor, square)
        if not ok or recovered ~= true then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            return false, reasonOk and reason or recovered
        end
        return true
    end

    function provider:recoverBedExit(actor, bed, square)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        if not method(bridge, "recoverBedExit") then return self:recover(actor, square) end
        local ok, recovered = staticInvoke(bridge, "recoverBedExit", actor, bed, square)
        if not ok or recovered ~= true then return false, lastBridgeFailure(recovered) end
        return true
    end

    function provider:requestSpawn(square, identity, bare)
        identity = type(identity) == "table" and identity or {}
        -- `bare` means this companion arrives with saved clothes of its own,
        -- so the survivor factory's outfit is noise the player would watch it
        -- change out of. A new companion keeps what the factory gave it.
        local ok, requestId = staticInvoke(bridge, "requestSpawn", square,
            tostring(identity.forename or "Fellow"),
            tostring(identity.surname or "Survivor"),
            identity.gender == "female" or identity.gender == "woman",
            tostring(identity.outfit or ""), bare == true)
        if not ok or tonumber(requestId) == nil or tonumber(requestId) < 1 then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            return nil, reasonOk and reason or requestId
        end
        return tonumber(requestId)
    end

    function provider:pollSpawn(requestId)
        local deferred = awaitingForget[requestId]
        if deferred ~= nil then
            local forgot, forgetReason = forgetRequest(requestId)
            if not forgot then
                return nil, cleanupPendingPrefix .. tostring(forgetReason)
            end
            awaitingForget[requestId] = nil
            if deferred.actor ~= nil then return deferred.actor end
            return nil, tostring(deferred.reason or "native companion spawn failed")
        end
        local stateOk, state = staticInvoke(bridge, "getSpawnState", requestId)
        if not stateOk then
            local cancelled, cancelReason = cancelRequest(requestId)
            if not cancelled then
                return nil, cleanupPendingPrefix .. tostring(cancelReason)
            end
            return nil, "native spawn state query failed"
        end
        state = tostring(state or "unknown")
        if state == "pending" then return nil, "spawn_pending" end
        if state == "failed" then
            local reasonOk, reason = staticInvoke(bridge, "getSpawnFailure", requestId)
            local failure = reasonOk and tostring(reason) or "native companion spawn failed"
            local forgot, forgetReason = forgetRequest(requestId)
            if not forgot then
                awaitingForget[requestId] = { reason = failure }
                return nil, cleanupPendingPrefix .. tostring(forgetReason)
            end
            return nil, failure
        end
        if state == "cleanup_pending" then
            local cancelled, cancelReason = cancelRequest(requestId)
            if not cancelled then
                return nil, cleanupPendingPrefix .. tostring(cancelReason)
            end
            return nil, "native spawn cleanup completed after a failed request"
        end
        if state ~= "ready" then
            return nil, "native spawn request is unknown"
        end

        local resultOk, actor = staticInvoke(bridge, "getSpawnResult", requestId)
        if not resultOk or actor == nil then
            local cancelled, cancelReason = cancelRequest(requestId)
            if not cancelled then
                return nil, cleanupPendingPrefix .. tostring(cancelReason)
            end
            return nil, "native spawn result is unavailable"
        end
        nativeOwned[actor] = true
        local healthy, healthReason = self:validate(actor)
        if not healthy then
            local removeOk, removed = staticInvoke(bridge, "remove", actor)
            if not removeOk or removed ~= true then
                return nil, cleanupPendingPrefix .. lastBridgeFailure(removed)
            end
            nativeOwned[actor] = nil
            local forgot, forgetReason = forgetRequest(requestId)
            if not forgot then
                awaitingForget[requestId] = { reason = healthReason }
                return nil, cleanupPendingPrefix .. tostring(forgetReason)
            end
            return nil, healthReason
        end
        local forgot, forgetReason = forgetRequest(requestId)
        if not forgot then
            awaitingForget[requestId] = { actor = actor }
            return nil, cleanupPendingPrefix .. tostring(forgetReason)
        end
        return actor
    end

    function provider:cancelSpawn(requestId)
        local cancelled, reason = cancelRequest(requestId)
        if cancelled then awaitingForget[requestId] = nil end
        return cancelled, reason
    end

    function provider:spawn()
        return nil, "synchronous native spawn is disabled"
    end

    function provider:remove(actor)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, removed = staticInvoke(bridge, "remove", actor)
        if not ok or removed ~= true then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            return false, reasonOk and reason or removed
        end
        nativeOwned[actor] = nil
        return true
    end

    function provider:retireDead(actor)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, retired = staticInvoke(bridge, "retireDead", actor)
        if not ok or retired ~= true then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            reason = reasonOk and tostring(reason) or tostring(retired)
            if string.find(reason, "death is not finalized", 1, true) ~= nil then
                return false, "death_pending"
            end
            return false, reason
        end
        nativeOwned[actor] = nil
        return true
    end

    function provider:stop(actor)
        if not self:isActor(actor) then return false, "actor is not owned by SCBridge" end
        local ok, stopped = staticInvoke(bridge, "stop", actor)
        if not ok or stopped ~= true then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            return false, reasonOk and reason or stopped
        end
        return true
    end

    function provider:disposeAll()
        local ok, removed = staticInvoke(bridge, "removeAll")
        if not ok or removed ~= true then
            local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
            return false, reasonOk and reason or removed
        end
        nativeOwned = setmetatable({}, { __mode = "k" })
        return true
    end

    return provider
end

local function resolveProvider()
    local native, nativeReason = nativeBridgeProvider()
    if native ~= nil then
        return native, "native IsoCompanion provider ready"
    end
    local experimental, experimentalReason = experimentalProvider()
    if experimental ~= nil then
        return experimental, "experimental private-test provider ready"
    end
    return nil, tostring(nativeReason) .. "; fallback: " .. tostring(experimentalReason)
end

function actorService.checkBridge(force)
    if not force and (cachedReady or cachedProvider ~= nil) then
        return cachedReady, cachedReason
    end
    cachedProvider = nil
    cachedReady = false
    if multiplayerActive() then
        cachedReason = "Living Fellows is single-player only"
        return false, cachedReason
    end
    cachedProvider, cachedReason = resolveProvider()
    cachedReady = cachedProvider ~= nil
    return cachedReady, cachedReason
end

-- Public, read-only bridge health used by the in-game support report.  Keep
-- this independent from the provider implementation so a missing or outdated
-- bootstrap can still explain itself without throwing another Lua error.
function actorService.bridgeStatus(force)
    local ready, reason = actorService.checkBridge(force == true)
    local status = {
        ready = ready == true,
        provider = cachedProvider and cachedProvider.kind or nil,
        expectedProtocol = expectedNativeProtocol,
        observedProtocol = nil,
        code = ready == true and "ready" or "unavailable",
        reason = tostring(reason or "actor provider status is unavailable"),
    }

    if multiplayerActive() then
        status.code = "unsupported_multiplayer"
        return status
    end
    if ready == true then
        if status.provider == providerKinds.experimental then
            status.code = "experimental_provider"
        elseif status.provider == providerKinds.test then
            status.code = "test_provider"
        end
        -- Surface the swing/floor collision capability (review 4.3). The bridge can
        -- report ready while the combat collision reflection is missing, which
        -- silently leaves a combat companion swinging without ever landing a hit.
        -- Report it (and warn once) so the support view and combat gate can see a
        -- degraded state instead of a phantom-ready one.
        local bridge = globalValue("SCBridge")
        if bridge ~= nil then
            local protocolOk, protocol = staticInvoke(bridge, "getProtocol")
            if protocolOk then status.observedProtocol = tostring(protocol) end
            local combatOk, combatReady = staticInvoke(bridge, "isCombatCollisionReady")
            if combatOk then status.combatCollision = combatReady == true end
            local floorOk, floorReady = staticInvoke(bridge, "isFloorAttackReady")
            if floorOk then status.floorAttack = floorReady == true end
            if combatOk and combatReady ~= true then
                status.combatCapability = "degraded"
                if not actorService._combatCapabilityWarned then
                    actorService._combatCapabilityWarned = true
                    local failOk, failure = staticInvoke(bridge, "getCombatCapabilityFailure")
                    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                        pcall(SC.Diagnostics.report, "actor-provider", "combat",
                            "native combat collision capability is degraded",
                            failOk and tostring(failure) or "unknown")
                    end
                end
            end
            -- Companions still spawn without it, but the game's short XP awards
            -- (combat, weapon wear and most work) then drop their XP.
            local skillOk, skillReady = staticInvoke(bridge, "isSkillTrainingReady")
            if skillOk then
                status.skillTraining = skillReady == true
                if skillReady ~= true then
                    local failOk, failure = staticInvoke(bridge, "getSkillTrainingFailure")
                    status.skillTrainingFailure = failOk and tostring(failure) or "unknown"
                    if not actorService._skillTrainingWarned then
                        actorService._skillTrainingWarned = true
                        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
                            pcall(SC.Diagnostics.report, "actor-provider", "skills",
                                "companion skill training unavailable", status.skillTrainingFailure)
                        end
                    end
                end
            end
        end
        return status
    end

    local bridge = globalValue("SCBridge")
    if bridge == nil then
        status.code = "bridge_missing"
        return status
    end
    local protocolOk, protocol = staticInvoke(bridge, "getProtocol")
    if protocolOk then status.observedProtocol = tostring(protocol) end
    if not protocolOk then
        status.code = "bridge_error"
    elseif protocol ~= expectedNativeProtocol then
        status.code = "protocol_mismatch"
    else
        status.code = "bridge_not_ready"
    end
    return status
end

-- Which Living Fellows copy this Lua came from, and which one supplied the
-- bridge. Project Zomboid loads one copy's Lua by folder order (upload staging,
-- then the Steam Workshop, then Zomboid\mods), but the standalone launcher
-- loads its own bridge before any mod. A Workshop or staging copy running on
-- the standalone bridge is two editions mixed, whatever their versions.
local editionCache, luaSourceCache, standaloneReleaseCache
local luaSources = { Mods = "mods", Steam = "workshop", Workshop = "staging" }
local standaloneIds = { livingfellows = "LivingFellows", survivorcompanion = "SurvivorCompanion" }

local function luaSource()
    if luaSourceCache then return luaSourceCache end
    local lookup = globalValue("getModInfoByID")
    if type(lookup) ~= "function" then return "unknown" end
    local ok, source = pcall(function()
        local info = lookup(SC.Identity.modId)
        return info and info:getSource() or nil
    end)
    local value = ok and source ~= nil and luaSources[tostring(source)] or nil
    if value then luaSourceCache = value end
    return value or "unknown"
end

local function installedStandaloneRelease()
    if standaloneReleaseCache ~= nil then return standaloneReleaseCache or nil end
    local folders, details = globalValue("getModDirectoryTable"), globalValue("getModInfo")
    if type(folders) ~= "function" or type(details) ~= "function" then return nil end
    local ok, release = pcall(function()
        for _, path in ipairs(folders()) do
            local leaf = type(path) == "string" and path:lower():match("[/\\]([^/\\]+)[/\\]?$")
            local id = standaloneIds[leaf]
            if id then
                local info = details(path)
                if info and info:getSource() == "Mods" and info:getId() == id then
                    -- Both installers mark their local mod.info. Stock getModInfo
                    -- reads this exact folder while respecting the game's load order.
                    local description = info:getDescription()
                    if type(description) == "string" and (
                        description:find("Uses the bundled standalone bridge installer.", 1, true)
                        or description:find("Uses the local development bridge launcher.", 1, true)) then
                        local version = info:getModVersion()
                        return type(version) == "string" and version:match("^%d+%.%d+%.%d+$") or "unknown"
                    end
                end
            end
        end
        return false
    end)
    if ok then standaloneReleaseCache = release end
    return ok and release or nil
end

function actorService.editionStatus()
    if editionCache then return editionCache end
    local status = {
        luaSource = luaSource(),
        luaRelease = tostring(SC.Identity and SC.Identity.release or "unknown"),
        bridgeOrigin = "unknown",
        bridgeRelease = "unknown",
        mixed = false,
    }
    local bridge = globalValue("SCBridge")
    if bridge then
        local originOk, origin = staticInvoke(bridge, "getBridgeOrigin")
        if originOk and type(origin) == "string" then status.bridgeOrigin = origin end
        local releaseOk, release = staticInvoke(bridge, "getBridgeRelease")
        if releaseOk and type(release) == "string" then status.bridgeRelease = release end
    end
    if status.luaSource == "workshop" or status.luaSource == "staging" then
        status.mixed = status.bridgeOrigin == "launcher"
        if not status.mixed then status.standaloneRelease = installedStandaloneRelease() end
    end
    -- Both Lua selection and the bridge can become available during startup.
    if bridge and status.luaSource ~= "unknown" then editionCache = status end
    return status
end

function actorService._resetEditionStatus()
    editionCache, luaSourceCache, standaloneReleaseCache = nil, nil, nil
end

function actorService._isSurvivor(actor)
    if actor == nil or type(instanceof) ~= "function" then
        return false
    end
    local ok, result = pcall(instanceof, actor, "IsoSurvivor")
    return ok and result == true
end

function actorService._isRegistryActor(actor)
    if actorService._isSurvivor(actor) then
        return true
    end
    return cachedProvider ~= nil and type(cachedProvider.isActor) == "function"
        and cachedProvider:isActor(actor)
end

function actorService.validateNative(actor, requireNative)
    if requireNative and (not cachedProvider or cachedProvider.kind ~= providerKinds.native
        or type(cachedProvider.validate) ~= "function") then return false, "native provider required" end
    if cachedProvider == nil or type(cachedProvider.validate) ~= "function" then
        return true
    end
    local ok, healthy, reason = pcall(cachedProvider.validate, cachedProvider, actor)
    if not ok or healthy ~= true then
        return false, tostring(reason or healthy)
    end
    return true
end

function actorService.isCompanion(actor)
    if not actorService._isRegistryActor(actor) then
        return false
    end
    local ok, data = invoke(actor, "getModData")
    if not ok or type(data) ~= "table" or not SC.Registry.isValidId(data.SC_Id) then
        return false
    end
    local record = SC.Registry.byId(data.SC_Id)
    return SC.Registry.isActive(actor, data.SC_Id) and record ~= nil
        and not (type(record.runtime) == "table" and record.runtime.inactive == true)
end

local function reportOwnership(summary, detail, id)
    if SC.Diagnostics ~= nil and type(SC.Diagnostics.report) == "function" then
        pcall(SC.Diagnostics.report, "actor-ownership", id, summary, detail)
    end
end

local function registryRecordFor(actor)
    if actor == nil then return nil, nil, true end
    if SC.Registry == nil or type(SC.Registry.idOf) ~= "function" then
        return nil, nil, false, "registry ownership adapter is unavailable"
    end
    local id = nil
    local idOk, idValue = pcall(SC.Registry.idOf, actor)
    if not idOk then return nil, nil, false, tostring(idValue) end
    id = idValue
    local record = nil
    if id ~= nil and type(SC.Registry.byId) == "function" then
        local ok, value = pcall(SC.Registry.byId, id)
        if not ok then return nil, id, false, tostring(value) end
        record = value
    elseif id ~= nil then
        return nil, id, false, "registry record adapter is unavailable"
    end
    return record, id, true
end

local function releaseActionOwnership(actor, reason, preserveVehicleBoardCommit)
    local service = SC.ActionSupervisor
    if actor == nil or type(service) ~= "table" then
        return true, "action_supervisor_unavailable"
    end
    if preserveVehicleBoardCommit == true and type(service.current) == "function" then
        local token = service.current(actor)
        if token and token.owner == "vehicle" and token.action == "board_vehicle"
            and token.phase == "committing" then
            if type(service.discardUrgent) == "function" then service.discardUrgent(actor) end
            return true, "vehicle_board_commit_retained", true
        end
    end
    local callback = type(service.releaseActor) == "function"
        and service.releaseActor or service.reset
    if type(callback) == "function" then
        local ok, released, releaseReason = pcall(callback, actor,
            reason or "actor_removed")
        if not ok or released == false then
            return false, tostring(releaseReason or released)
        end
    end
    return true, reason or "actor_removed", false
end

local runtimeReleaseHooks = {
    { "BaseWork", "reset" }, { "Encounter", "reset" }, { "Logistics", "reset" },
    { "Downtime", "reset" }, { "Medical", "releaseActor" },
    { "Combat", "releaseActor" }, { "Navigation", "reset" },
    { "NavTraffic", "releaseActor" }, { "NavTraversal", "releaseActor" },
    { "Decision", "reset" }, { "NativeActions", "releaseActor" },
    { "Positioning", "releaseActor" }, { "Commands", "reset" },
    { "Autonomy", "reset" }, { "Dialogue", "reset" },
    { "FactionBehavior", "releaseActor" }, { "FactionLife", "reset" },
    { "FactionContracts", "reset" }, { "ZombieAttack", "reset" },
    { "ZombieTargeting", "reset" }, { "Senses", "reset" },
    { "Vehicle", "releaseActor" }, { "Runtime", "releaseActor" },
    { "GameplayUtil", "clearActorState" },
}

local function releaseRuntimeState(entry)
    local actor = entry and entry.actor or nil
    if actor == nil then return false, "runtime release actor is missing" end
    local actionOk, actionReason, deferred = releaseActionOwnership(actor,
        entry.reason or "actor_released", entry.preserveVehicleBoardCommit == true)
    if not actionOk then return false, actionReason end
    entry.actionOwnershipDeferred = deferred == true
    for _, hook in ipairs(runtimeReleaseHooks) do
        local service = SC[hook[1]]
        local callback = type(service) == "table" and service[hook[2]] or nil
        if type(callback) == "function" then
            local ok, released, reason = pcall(callback, actor)
            if not ok or released == false then
                return false, tostring(hook[1]) .. "." .. tostring(hook[2])
                    .. " failed: " .. tostring(reason or released)
            end
        end
    end
    entry.runtimeReleased = true
    return true, actionReason
end

local function retainActorCleanup(actor, provider, options)
    if actor == nil or provider == nil then
        return nil, "cleanup ownership cannot be retained without actor and provider"
    end
    options = type(options) == "table" and options or {}
    local entry = actorCleanupPending[actor]
    if entry == nil then
        entry = {
            actor = actor,
            provider = provider,
            operation = options.operation or "remove",
            runtimeReleased = options.runtimeReleased == true,
            nativeReleased = options.nativeReleased == true,
            preserveVehicleBoardCommit = options.preserveVehicleBoardCommit == true,
            unregister = options.unregister == true,
            permadead = options.permadead == true,
            record = options.record,
            reason = tostring(options.reason or "native actor cleanup is pending"),
            attempts = 0,
        }
        actorCleanupPending[actor] = entry
    else
        -- Never weaken an existing cleanup obligation.  In particular, an
        -- already-released native actor must not be removed a second time.
        entry.provider = entry.provider or provider
        entry.unregister = entry.unregister == true or options.unregister == true
        entry.permadead = entry.permadead == true or options.permadead == true
        entry.record = entry.record or options.record
        entry.preserveVehicleBoardCommit = entry.preserveVehicleBoardCommit == true
            or options.preserveVehicleBoardCommit == true
        if options.runtimeReleased == true then entry.runtimeReleased = true end
        if options.nativeReleased == true then entry.nativeReleased = true end
        if options.reason ~= nil then entry.reason = tostring(options.reason) end
    end
    local record, id, registryObserved, registryReason = registryRecordFor(actor)
    record = entry.record or record
    entry.record = record
    if entry.unregister and not registryObserved then
        entry.registryObservationFailure = tostring(registryReason)
    end
    if entry.unregister and type(record) == "table" then
        record.runtime = type(record.runtime) == "table" and record.runtime or {}
        record.runtime.inactive = true
        record.runtime.unrecoverable = true
        record.runtime.removalPending = true
        record.runtime.removalFailure = entry.reason
    end
    reportOwnership("native actor cleanup retained for retry", entry.reason, id)
    return entry
end

local function attemptActorCleanup(actor)
    local entry = actorCleanupPending[actor]
    if entry == nil then return true, "no actor cleanup is pending" end
    entry.attempts = (entry.attempts or 0) + 1

    if entry.runtimeReleased ~= true then
        local released, reason = releaseRuntimeState(entry)
        if not released then
            entry.reason = tostring(reason or "actor runtime cleanup failed")
            reportOwnership("actor runtime cleanup retry failed", entry.reason)
            return false, entry.reason
        end
    end

    if entry.nativeReleased ~= true then
        local callback = entry.provider.remove
        if entry.operation == "retireDead" then
            callback = entry.provider.retireDead
        end
        if type(callback) ~= "function" then
            entry.reason = "actor provider has no " .. tostring(entry.operation)
                .. " cleanup adapter"
            reportOwnership("native actor cleanup retry failed", entry.reason)
            return false, entry.reason
        end
        local ok, removed, reason = pcall(callback, entry.provider, actor)
        if not ok or removed ~= true then
            entry.reason = tostring(reason or removed or "actor cleanup failed")
            local _, id = registryRecordFor(actor)
            if type(entry.record) == "table" then
                entry.record.runtime = type(entry.record.runtime) == "table"
                    and entry.record.runtime or {}
                entry.record.runtime.removalFailure = entry.reason
            end
            reportOwnership("native actor cleanup retry failed", entry.reason, id)
            return false, entry.reason
        end
        entry.nativeReleased = true
    end

    local releasedRecord = entry.record
    if entry.unregister == true then
        local record, id, observed, observationReason = registryRecordFor(actor)
        releasedRecord = releasedRecord or record
        if not observed then
            entry.reason = "registry ownership could not be observed: "
                .. tostring(observationReason)
            reportOwnership("registry cleanup retained for retry", entry.reason, id)
            return false, entry.reason
        end
        if id ~= nil then
            if SC.Registry == nil or type(SC.Registry.unregister) ~= "function" then
                entry.reason = "registry unregister adapter is unavailable"
                reportOwnership("registry cleanup retained for retry", entry.reason, id)
                return false, entry.reason
            end
            local ok, unregistered, reason = pcall(SC.Registry.unregister, actor)
            if not ok or unregistered == nil then
                -- A throwing adapter may have committed before it threw.  Only
                -- retry when the registry still proves ownership.
                local remaining, remainingId, remainingObserved, remainingReason =
                    registryRecordFor(actor)
                if not remainingObserved or remainingId ~= nil or remaining ~= nil then
                    entry.reason = tostring(reason or unregistered
                        or remainingReason or "registry cleanup failed")
                    reportOwnership("registry cleanup retained for retry",
                        entry.reason, id)
                    return false, entry.reason
                end
            else
                releasedRecord = unregistered
            end
        end
    end

    if type(releasedRecord) == "table" then
        releasedRecord.runtime = {}
        if entry.permadead == true then releasedRecord.permadead = true end
    end
    actorCleanupPending[actor] = nil
    reportOwnership("native actor cleanup completed after retry",
        "attempts=" .. tostring(entry.attempts))
    if entry.permadead == true and releasedRecord and releasedRecord.recruited == true then
        local state = releasedRecord.state
        SC.Lifecycle.publishDeparture(releasedRecord.id, "retired", releasedRecord.source, state and state.folk)
    end
    return true, releasedRecord
end

local function rollbackSpawn(actor, provider, reason, unregister, record)
    provider = provider or cachedProvider
    if actor == nil then return true end
    local entry, retainReason = retainActorCleanup(actor, provider, {
        operation = "remove",
        unregister = unregister == true,
        record = record,
        reason = reason or "spawn finalization rollback",
    })
    if entry == nil then
        cachedReady = false
        cachedReason = "actor rollback ownership could not be retained: "
            .. tostring(retainReason)
        reportOwnership("actor provider disabled", cachedReason)
        return false, cachedReason
    end
    local cleaned, cleanupReason = attemptActorCleanup(actor)
    if not cleaned then
        cachedReady = false
        cachedReason = "actor rollback was not verified; provider disabled: "
            .. tostring(cleanupReason)
        reportOwnership("actor provider disabled", cachedReason)
        return false, cleanupReason
    end
    return true
end

local function quarantineRecord(record, reason)
    if type(record) ~= "table" then return end
    -- Quarantine is reached when cleanup could not be verified, which includes
    -- the case where releaseRuntimeState() itself failed and supervisor ownership
    -- is still held. Kahlua does not honour weak tables, so marking the record
    -- inactive without releasing would strand the actor's supervisor maps for the
    -- rest of the session ("leaked reservations" in the support report). Release
    -- is best-effort and never masks the original cleanup failure.
    record.runtime = type(record.runtime) == "table" and record.runtime or {}
    local actor = record.actor
    if actor ~= nil then
        -- Honour the same vehicle-board exemption the retained cleanup used: a
        -- board transaction that has entered its commit phase owns the native
        -- body, and tearing it down here would apply the seat change without a
        -- verified commit.
        local pending = actorCleanupPending[actor]
        local preserveBoardCommit = type(pending) == "table"
            and pending.preserveVehicleBoardCommit == true
        local released, releaseReason = releaseActionOwnership(actor,
            "actor_removal_quarantine", preserveBoardCommit)
        record.runtime.ownershipReleased = released == true
        if released ~= true then
            record.runtime.ownershipReleaseFailure = tostring(releaseReason)
        end
    end
    record.runtime.inactive = true
    record.runtime.unrecoverable = true
    record.runtime.removalPending = true
    record.runtime.removalFailure = tostring(reason)
    SC.Diagnostics.report("actor-removal", record.id,
        "actor quarantined inactive after unverified removal", reason)
end

local function validateSpawnRequest(square, profile)
    local ready, reason = actorService.checkBridge(false)
    if not ready then return nil, reason end
    if square == nil then return nil, "spawn square is required" end
    profile = type(profile) == "table" and profile or {}
    if profile.id ~= nil and (not SC.Registry.isValidId(profile.id)
        or SC.Registry.byId(profile.id) ~= nil) then
        return nil, "restore companion id is invalid or already active"
    end
    return profile
end

local function wornItem(actor, fullType)
    local wornOk, worn = invoke(actor, "getWornItems")
    if not wornOk or not worn then return nil end
    local sizeOk, size = invoke(worn, "size")
    for index = 0, sizeOk and math.min(tonumber(size) or 0, 64) - 1 or -1 do
        local entryOk, entry = invoke(worn, "get", index)
        local itemOk, item = false, nil
        if entryOk then itemOk, item = invoke(entry, "getItem") end
        local typeOk, itemType = false, nil
        if itemOk then typeOk, itemType = invoke(item, "getFullType") end
        if typeOk and itemType == fullType then return item end
    end
end

local function applyIdentityHair(actor, hair)
    if type(hair) ~= "table" then return false end
    local found, visual = invoke(actor, "getHumanVisual")
    if not found or visual == nil then return false end
    local changed = false
    if type(hair.model) == "string" then changed = invoke(visual, "setHairModel", hair.model) end
    if type(hair.beard) == "string" then
        changed = invoke(visual, "setBeardModel", hair.beard) or changed
    end
    local gray = tonumber(hair.gray)
    if gray and gray >= 0 and gray <= 1 then
        local immutable = type(_G) == "table" and rawget(_G, "ImmutableColor") or nil
        local made, color = staticInvoke(immutable, "new", gray, gray, gray, 1)
        if made and color then
            for _, setter in ipairs({ "setHairColor", "setNaturalHairColor",
                "setBeardColor", "setNaturalBeardColor" }) do
                changed = invoke(visual, setter, color) or changed
            end
        end
    end
    return changed
end

local function clothingTextureInRange(values, index)
    local counted, count = invoke(values, "size")
    return counted and type(count) == "number" and index < count
end

local function applyStyledClothing(item, style)
    local clothingOk, clothing = invoke(item, "getClothingItem")
    local visualOk, visual = invoke(item, "getVisual")
    if not clothingOk or not clothing or not visualOk or not visual then
        return false, "folk_clothing_visual_unavailable"
    end
    if style.baseTexture ~= nil then
        local found, textures = invoke(clothing, "getBaseTextures")
        if not found or not clothingTextureInRange(textures, style.baseTexture) then
            return false, "folk_clothing_base_texture_unavailable"
        end
    end
    if style.texture ~= nil then
        local found, choices = invoke(clothing, "getTextureChoices")
        if not found or not clothingTextureInRange(choices, style.texture) then
            return false, "folk_clothing_texture_unavailable"
        end
    end
    local color
    if style.tint ~= nil then
        local allows, tintable = invoke(clothing, "getAllowRandomTint")
        if not allows or tintable ~= true then return false, "folk_clothing_tint_unavailable" end
        local immutable = type(_G) == "table" and rawget(_G, "ImmutableColor") or nil
        local made, tint = staticInvoke(immutable, "new", style.tint[1], style.tint[2], style.tint[3], 1)
        if not made or not tint then return false, "folk_clothing_tint_unavailable" end
        color = tint
    end
    if style.baseTexture ~= nil and not invoke(visual, "setBaseTexture", style.baseTexture)
        or style.texture ~= nil and not invoke(visual, "setTextureChoice", style.texture)
        or color and not invoke(visual, "setTint", color)
        or not invoke(item, "synchWithVisual") then
        return false, "folk_clothing_style_rejected"
    end
    if style.baseTexture ~= nil then
        local read, actual = invoke(visual, "getBaseTexture")
        if not read or actual ~= style.baseTexture then return false, "folk_clothing_style_unverified" end
    end
    if style.texture ~= nil then
        local read, actual = invoke(visual, "getTextureChoice")
        if not read or actual ~= style.texture then return false, "folk_clothing_style_unverified" end
    end
    if color then
        local read, actual = invoke(visual, "getTint")
        if not read or actual ~= color then return false, "folk_clothing_style_unverified" end
    end
    return true
end

function actorService.wearArrivalClothes(actor, clothes)
    local found, inventory = invoke(actor, "getInventory")
    if not found or inventory == nil then return false, 1 end
    for index, entry in ipairs(clothes) do
        local item = wornItem(actor, entry.type)
        if not item then
            local added, created = invoke(inventory, "AddItem", entry.type)
            if not added or not created then return false, index end
            local foundLocation, location = invoke(created, "getBodyLocation")
            if not foundLocation or not location then return false, index end
            local wore, result = invoke(actor, "setWornItem", location, created)
            if not wore or result == false or wornItem(actor, entry.type) ~= created then return false, index end
            item = created
        end
        if (entry.tint or entry.texture ~= nil or entry.baseTexture ~= nil)
            and not applyStyledClothing(item, entry) then return false, index end
    end
    for index, entry in ipairs(clothes) do
        if not wornItem(actor, entry.type) then return false, index end
    end
    return invoke(actor, "resetModelNextFrame")
end

local function applyAppearanceDetails(actor, identity, restored, clothingStyles)
    if restored == true or type(identity) ~= "table" then return end
    local changed = applyIdentityHair(actor, identity.hair)
    if type(identity.extras) == "table" then
        local inventoryOk, inventory = invoke(actor, "getInventory")
        if inventoryOk and inventory then
            for index = 1, math.min(#identity.extras, 8) do
                local fullType = identity.extras[index]
                if type(fullType) == "string" and (fullType:match("^Base%.[%w_]+$")
                    or clothingStyles and clothingStyles[fullType]) then
                    local item = wornItem(actor, fullType)
                    if not item then
                        local added, created = invoke(inventory, "AddItem", fullType)
                        if added then
                            local locationOk, location = invoke(created, "getBodyLocation")
                            if locationOk and location then
                                local equippedOk, equipped = invoke(actor, "setWornItem", location, created)
                                if equippedOk and equipped ~= false then item, changed = created, true end
                            end
                        end
                    end
                    local style = clothingStyles and clothingStyles[fullType]
                    if style then
                        local applied, reason = applyStyledClothing(item, style)
                        if not applied then return false, reason .. ":" .. fullType end
                        changed = true
                    else
                        local texture = identity.baseTextures and identity.baseTextures[fullType]
                        if item and type(texture) == "number" then
                            local found, visual = invoke(item, "getVisual")
                            if found and invoke(visual, "setBaseTexture", texture) then
                                invoke(item, "synchWithVisual")
                                changed = true
                            end
                        end
                    end
                end
            end
        end
    end
    if clothingStyles then
        for kind in pairs(clothingStyles) do
            if not wornItem(actor, kind) then return false, "folk_clothing_not_worn:" .. kind end
        end
    end
    local gore = math.max(0, math.min(1, tonumber(identity.gore) or 0))
    local dirt = math.max(0, math.min(1, tonumber(identity.dirt) or 0))
    local holes = math.max(0, math.min(1, tonumber(identity.holes) or 0))
    if gore > 0 or dirt > 0 or holes > 0 then
        local enum = type(_G) == "table" and rawget(_G, "BloodBodyPartType") or nil
        local maxOk, maximum = false, nil
        if enum then maxOk, maximum = pcall(function() return enum.MAX end) end
        maximum = maxOk and maximum or nil
        local countOk, count = invoke(maximum, "index")
        if countOk and tonumber(count) then
            local seed = math.floor(math.abs(tonumber(identity.visualSeed) or 17))
            for index = 0, math.min(math.floor(count), 64) - 1 do
                local partOk, part = staticInvoke(enum, "FromIndex", index)
                if partOk and part then
                    if (seed + index * 37) % 100 < gore * 100 then
                        local ok = invoke(actor, "addBlood", part, false, false, true)
                        changed = changed or ok
                    end
                    if (seed + index * 53) % 100 < dirt * 100 then
                        local ok = invoke(actor, "addDirt", part, nil, false)
                        changed = changed or ok
                    end
                    -- Torn clothes: the same share of body parts, the same
                    -- ones every time for the same seed.
                    if (seed + index * 41) % 100 < holes * 100 then
                        local ok = invoke(actor, "addHole", part)
                        changed = changed or ok
                    end
                end
            end
        end
    end
    if changed then invoke(actor, "resetModelNextFrame") end
end

local function finalizeSpawn(actor, profile, provider)
    local initialized, nativeReason = nativeComponents(actor)
    if not initialized then
        local cleaned, cleanupReason = rollbackSpawn(actor, provider, nativeReason)
        local failure = tostring(nativeReason)
        if not cleaned then
            failure = failure .. "; cleanup pending: " .. tostring(cleanupReason)
        end
        return nil, failure, not cleaned and actor or nil
    end
    local background
    if SC.Background and type(SC.Background.prepareProfile) == "function" then
        profile, background = SC.Background.prepareProfile(profile)
    end
    if background and SC.Background and type(SC.Background.applyNative) == "function" then
        local applied, backgroundReason = SC.Background.applyNative(actor, background)
        if not applied and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("background", profile.id,
                "native companion background could not be applied", backgroundReason)
        end
    end
    local identity = type(profile.identity) == "table" and profile.identity or profile
    local recordInput = {
        id = profile.id,
        recruited = profile.recruited == true,
        identity = identity,
        source = profile.source,
        key = profile.key,
        personStayUntil = profile.personStayUntil,
        personPost = profile.personPost,
        personRecruitGuarded = profile.personRecruitGuarded,
        personLeaving = profile.personLeaving,
        personGreeting = profile.personGreeting,
        personRefusal = profile.personRefusal,
        addonBody = profile.addonBody,
        nickname = profile.nickname,
        nicknameMeta = profile.nicknameMeta,
        speechColorKey = profile.speechColorKey,
        state = profile.state,
        restored = profile.restored == true,
        debugSpawn = profile.debugSpawn == true,
        debugDiscovered = profile.debugDiscovered == true,
        factionId = profile.factionId,
        factionRole = profile.factionRole,
        factionLeader = profile.factionLeader == true,
    }
    if type(profile.initialize) == "function" then
        local ok, result, initializeReason = pcall(profile.initialize, actor, recordInput)
        if not ok or result == false then
            local failure = "actor initialization failed: "
                .. tostring(initializeReason or result)
            local cleaned, cleanupReason = rollbackSpawn(actor, provider, failure)
            if not cleaned then
                failure = failure .. "; cleanup pending: " .. tostring(cleanupReason)
            end
            return nil, failure, not cleaned and actor or nil
        end
    end

    if SC.Names and type(SC.Names.ensureIntro) == "function" then
        SC.Names.ensureIntro(recordInput, actor)
    end

    local styled, appearanceReason = applyAppearanceDetails(actor, identity,
        profile.restored == true, profile.clothingStyles)
    if styled == false then
        local cleaned, cleanupReason = rollbackSpawn(actor, provider, appearanceReason)
        if not cleaned then appearanceReason = appearanceReason .. "; cleanup pending: " .. tostring(cleanupReason) end
        return nil, appearanceReason, not cleaned and actor or nil
    end

    local record, registerReason = SC.Registry.register(actor, recordInput)
    if record == nil then
        local cleanupRecord, cleanupId, cleanupObserved = registryRecordFor(actor)
        local failure = tostring(registerReason)
        local cleaned, cleanupReason = rollbackSpawn(actor, provider, failure,
            cleanupObserved ~= true or cleanupId ~= nil, cleanupRecord)
        if not cleaned then
            failure = failure .. "; cleanup pending: " .. tostring(cleanupReason)
        end
        return nil, failure, not cleaned and actor or nil
    end
    -- Some setup requires the exact registered actor. Keep it inside the
    -- transaction, before orders restore or the provider reveals this actor.
    local failure
    if profile.afterRegister then
        local ok, accepted, reason = pcall(profile.afterRegister, actor, record)
        if not ok or accepted ~= true then
            failure = "registered actor initialization failed: " .. tostring(reason or accepted)
        end
    end
    if not failure and SC.role("orders") and type(SC.role("orders").restore) == "function" then
        local restoredOk, restored, characterReason = pcall(SC.role("orders").restore, actor, record)
        if not restoredOk or restored ~= true then
            failure = "character-depth initialization failed: " .. tostring(characterReason or restored)
        end
    end
    if failure then
        local cleaned, cleanupReason = rollbackSpawn(actor, provider, failure, true, record)
        if not cleaned then failure = failure .. "; cleanup pending: " .. tostring(cleanupReason) end
        return nil, failure, not cleaned and actor or nil
    end
    -- Built. A companion is hidden from the moment it is constructed until
    -- here, because between those two points it is wearing whatever the
    -- survivor factory dressed it in and has whatever face it was born with.
    -- Best-effort on purpose: the actor is real and registered either way,
    -- and the bridge un-hides it on its own after a few seconds, so a failure
    -- here is a companion that appears late rather than one that never does.
    if type(provider) == "table" and type(provider.reveal) == "function" then
        local shown, revealReason = provider:reveal(actor)
        if not shown and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("actor", profile.id,
                "spawned companion could not be revealed", revealReason)
        end
    end
    return actor, record
end

local function safelyFinalizeSpawn(actor, profile, provider)
    local ok, finalized, result, cleanupActor = pcall(
        finalizeSpawn, actor, profile, provider)
    if ok then return finalized, result, cleanupActor end

    -- Finalization calls adapters owned by several subsystems.  An exception
    -- may happen before or after registry publication, so conservatively
    -- observe registry ownership and retain both cleanup phases when the
    -- observation itself is unavailable.
    local record, id, observed = registryRecordFor(actor)
    local failure = "actor finalization threw: " .. tostring(finalized)
    local cleaned, cleanupReason = rollbackSpawn(actor, provider, failure,
        observed ~= true or id ~= nil, record)
    if not cleaned then
        failure = failure .. "; cleanup pending: " .. tostring(cleanupReason)
    end
    return nil, failure, not cleaned and actor or nil
end

function actorService.spawn(square, profile)
    local checked, reason = validateSpawnRequest(square, profile)
    if checked == nil then return nil, reason end
    profile = checked
    if type(cachedProvider.requestSpawn) == "function" then
        return nil, "native provider requires deferred spawn"
    end
    if type(cachedProvider.spawn) ~= "function" then
        return nil, "actor provider has no spawn entry point"
    end
    local identity = type(profile.identity) == "table" and profile.identity or profile
    local spawnOk, actorOrReason, providerReason = pcall(cachedProvider.spawn,
        cachedProvider, square, identity)
    if not spawnOk or actorOrReason == nil then
        return nil, "actor provider spawn failed: " .. tostring(providerReason or actorOrReason)
    end
    return safelyFinalizeSpawn(actorOrReason, profile, cachedProvider)
end

function actorService.beginSpawn(square, profile)
    local checked, reason = validateSpawnRequest(square, profile)
    if checked == nil then return nil, reason end
    profile = checked

    if type(cachedProvider.requestSpawn) ~= "function" then
        local actor, result = actorService.spawn(square, profile)
        local ticket = {
            state = actor and "ready" or "failed",
            actor = actor,
            reason = (not actor) and result or nil,
            provider = cachedProvider,
            profile = profile,
        }
        spawnTickets[ticket] = true
        return ticket, actor and "spawn_ready" or result
    end

    local identity = type(profile.identity) == "table" and profile.identity or profile
    -- A restored companion brings its own clothes, applied below in
    -- profile.initialize. Ask for it undressed so the player never sees the
    -- survivor factory's outfit on it first.
    local ok, requestOrReason, providerReason = pcall(cachedProvider.requestSpawn,
        cachedProvider, square, identity, profile.restored == true or profile.dressFromAppearance == true)
    if not ok or requestOrReason == nil then
        return nil, "actor provider spawn request failed: "
            .. tostring(providerReason or requestOrReason)
    end
    local ticket = {
        state = "pending",
        request = requestOrReason,
        provider = cachedProvider,
        profile = profile,
    }
    spawnTickets[ticket] = true
    return ticket, "spawn_pending"
end

local function cancelTicketRequest(ticket, context)
    if type(ticket) ~= "table" or ticket.provider == nil
        or type(ticket.provider.cancelSpawn) ~= "function" then
        return false, tostring(context or "spawn cleanup")
            .. ": spawn cancellation is unavailable"
    end
    local ok, cancelled, reason = pcall(ticket.provider.cancelSpawn,
        ticket.provider, ticket.request)
    if not ok or cancelled ~= true then
        return false, tostring(context or "spawn cleanup") .. ": "
            .. tostring(reason or cancelled)
    end
    return true
end

function actorService.pollSpawn(ticket)
    if type(ticket) ~= "table" or spawnTickets[ticket] ~= true then
        return nil, "invalid spawn ticket"
    end
    if ticket.state == "ready" then
        local actor = ticket.actor
        ticket.state = "consumed"
        ticket.actor = nil
        spawnTickets[ticket] = nil
        return actor, "spawn_ready"
    end
    if ticket.state == "failed" or ticket.state == "cancelled" then
        spawnTickets[ticket] = nil
        return nil, tostring(ticket.reason or "actor spawn failed")
    end
    if ticket.state == "cleanup_pending" and ticket.actor ~= nil then
        local cleaned, cleanupReason = attemptActorCleanup(ticket.actor)
        if not cleaned then
            ticket.reason = tostring(ticket.failureReason or "actor spawn failed")
                .. "; cleanup pending: " .. tostring(cleanupReason)
            reportOwnership("spawn ticket cleanup is still pending", ticket.reason)
            return nil, "spawn_pending", ticket.reason
        end
        ticket.actor = nil
        ticket.state = "failed"
        ticket.reason = tostring(ticket.failureReason or "actor spawn failed")
        spawnTickets[ticket] = nil
        return nil, ticket.reason
    end
    if ticket.state ~= "pending" or ticket.provider == nil
        or type(ticket.provider.pollSpawn) ~= "function" then
        local cancelled, cancelReason = cancelTicketRequest(ticket,
            "spawn ticket cannot be polled")
        if not cancelled then
            ticket.reason = tostring(cancelReason)
            reportOwnership("spawn ticket retained for cancellation retry", ticket.reason)
            return nil, "spawn_pending", ticket.reason
        end
        ticket.state = "failed"
        ticket.reason = "spawn ticket could not be polled and was cancelled"
        spawnTickets[ticket] = nil
        return nil, ticket.reason
    end

    local ok, actor, reason = pcall(ticket.provider.pollSpawn,
        ticket.provider, ticket.request)
    if not ok then
        local cancelled, cancelReason = cancelTicketRequest(ticket,
            "spawn provider failed")
        if not cancelled then
            ticket.reason = "spawn provider failed and cleanup is pending: "
                .. tostring(actor) .. "; " .. tostring(cancelReason)
            reportOwnership("spawn ticket retained after provider exception", ticket.reason)
            return nil, "spawn_pending", ticket.reason
        end
        ticket.state = "failed"
        ticket.reason = tostring(actor)
        spawnTickets[ticket] = nil
        return nil, ticket.reason
    end
    if actor == nil then
        if reason == "spawn_pending"
            or string.find(tostring(reason or ""), spawnCleanupPendingPrefix,
                1, true) == 1 then
            ticket.reason = tostring(reason)
            if reason ~= "spawn_pending" then
                reportOwnership("native spawn request cleanup is pending", ticket.reason)
            end
            return nil, "spawn_pending", ticket.reason
        end
        ticket.state = "failed"
        ticket.reason = tostring(reason or "actor provider spawn failed")
        spawnTickets[ticket] = nil
        return nil, ticket.reason
    end

    local finalized, result, cleanupActor = safelyFinalizeSpawn(
        actor, ticket.profile, ticket.provider)
    if finalized == nil then
        if cleanupActor ~= nil and actorCleanupPending[cleanupActor] ~= nil then
            ticket.state = "cleanup_pending"
            ticket.actor = cleanupActor
            ticket.failureReason = tostring(result)
            ticket.reason = tostring(result)
            reportOwnership("spawn finalization retained actor and ticket", ticket.reason)
            return nil, "spawn_pending", ticket.reason
        end
        ticket.state = "failed"
        ticket.reason = tostring(result)
        spawnTickets[ticket] = nil
        return nil, ticket.reason
    end
    ticket.state = "consumed"
    spawnTickets[ticket] = nil
    return finalized, result
end

function actorService.cancelSpawn(ticket)
    if type(ticket) ~= "table" or spawnTickets[ticket] ~= true then
        return false, "invalid spawn ticket"
    end
    if ticket.state == "pending" then
        local cancelled, reason = cancelTicketRequest(ticket,
            "spawn ticket cancellation failed")
        if not cancelled then
            ticket.reason = tostring(reason)
            reportOwnership("spawn ticket cancellation retained for retry", ticket.reason)
            return false, ticket.reason
        end
    elseif ticket.state == "cleanup_pending" and ticket.actor ~= nil then
        local cleaned, reason = attemptActorCleanup(ticket.actor)
        if not cleaned then
            ticket.reason = tostring(ticket.failureReason or "actor spawn failed")
                .. "; cleanup pending: " .. tostring(reason)
            return false, ticket.reason
        end
    elseif ticket.state == "ready" and ticket.actor ~= nil then
        local removed, reason = actorService.remove(ticket.actor)
        if not removed then return false, tostring(reason) end
    elseif ticket.state ~= "failed" and ticket.state ~= "cancelled" then
        ticket.reason = "spawn ticket has an unsupported cleanup state: "
            .. tostring(ticket.state)
        reportOwnership("spawn ticket retained in unsupported state", ticket.reason)
        return false, ticket.reason
    end
    ticket.state = "cancelled"
    ticket.actor = nil
    spawnTickets[ticket] = nil
    return true
end

local function releaseAllActionOwnership(reason)
    if SC.Registry == nil or type(SC.Registry.records) ~= "function" then
        local service = SC.ActionSupervisor
        if type(service) == "table" and type(service.reset) == "function" then
            service.reset(nil, reason or "actor_unload")
        end
        return
    end
    for _, record in ipairs(SC.Registry.records()) do
        if record.actor ~= nil then releaseActionOwnership(record.actor,
            reason or "actor_unload", false) end
    end
    local service = SC.ActionSupervisor
    if type(service) == "table" and type(service.reset) == "function" then
        service.reset(nil, reason or "actor_unload")
    end
end

function actorService.finishDeferredRuntimeRelease(actor, reason)
    local service = SC.ActionSupervisor
    if actor == nil or type(service) ~= "table"
        or type(service.releaseActor) ~= "function" then return true end
    return service.releaseActor(actor, reason or "deferred_actor_release_complete")
end

function actorService.remove(actor, remoteArrivalToken)
    local pendingCleanup = actorCleanupPending[actor]
    if pendingCleanup ~= nil then
        if pendingCleanup.operation ~= "remove" then
            return false, "actor has a different cleanup operation pending: "
                .. tostring(pendingCleanup.operation)
        end
        local cleaned, result = attemptActorCleanup(actor)
        if not cleaned then
            quarantineRecord(pendingCleanup.record, result)
            return false, "actor removal cleanup is still pending: " .. tostring(result)
        end
        return true, result
    end
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active Living Fellows actor"
    end
    local ready, reason = actorService.checkBridge(false)
    if not ready then
        return false, reason
    end
    local durableSnapshot, snapshotOwner
    if remoteArrivalToken ~= nil and SC.Persistence ~= nil
        and type(SC.Persistence.remoteRemovalSnapshot) == "function" then
        -- An unresolved trade journal can change this inventory during the
        -- normal cleanup call below, so persistence proves reuse beforehand.
        durableSnapshot, snapshotOwner = SC.Persistence.remoteRemovalSnapshot(actor, remoteArrivalToken)
    end
    local released, releaseReason = SC.Lifecycle.prepare("actor-removing", actor)
    if released ~= true then return false, releaseReason end
    local id = SC.Registry.idOf(actor)
    local activeRecord = id and SC.Registry.byId(id) or nil
    if activeRecord ~= nil and (activeRecord.recruited == true
        or type(activeRecord.factionId) == "string") and SC.Persistence ~= nil
        and type(SC.Persistence.captureRecord) == "function" then
        local capturedOk, snapshot = true, durableSnapshot
        if snapshot == nil or snapshotOwner ~= activeRecord then
            capturedOk, snapshot = pcall(SC.Persistence.captureRecord, activeRecord)
        end
        if capturedOk and type(snapshot) == "table" then
            activeRecord.runtime = type(activeRecord.runtime) == "table"
                and activeRecord.runtime or {}
            activeRecord.runtime.lastStableSnapshot = snapshot
        end
    end
    retainActorCleanup(actor, cachedProvider, {
        operation = "remove",
        unregister = true,
        preserveVehicleBoardCommit = true,
        record = activeRecord,
        reason = "explicit actor removal",
    })
    local cleaned, result = attemptActorCleanup(actor)
    if not cleaned then
        quarantineRecord(activeRecord, result)
        return false, "actor removal was not verified; registry record is inactive; "
            .. "ownership retained for retry: " .. tostring(result)
    end
    return true, result
end

function actorService.retireDead(actor)
    local pendingCleanup = actorCleanupPending[actor]
    if pendingCleanup ~= nil then
        if pendingCleanup.operation ~= "retireDead" then
            return false, "actor has a different cleanup operation pending: "
                .. tostring(pendingCleanup.operation)
        end
        local cleaned, result = attemptActorCleanup(actor)
        if not cleaned then return false, tostring(result) end
        return true, result
    end
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active Living Fellows actor"
    end
    local deadOk, dead = invoke(actor, "isDead")
    if not deadOk or dead ~= true then return false, "actor is still alive" end
    if SC.Lifecycle.has("actor-death-detected") then
        SC.Lifecycle.call("actor-death-detected", SC.Registry.idOf(actor))
    end
    if cachedProvider == nil or type(cachedProvider.retireDead) ~= "function" then
        return false, "actor provider cannot finalize a permanent death"
    end
    local prepared, prepareReason = SC.Lifecycle.prepare("actor-retiring", actor)
    if prepared ~= true then return false, prepareReason end
    -- Item markers on the body can be tidied after ownership is settled.
    SC.Lifecycle.notify("actor-retired-items", actor)
    local id = SC.Registry.idOf(actor)
    retainActorCleanup(actor, cachedProvider, {
        operation = "retireDead",
        unregister = true,
        permadead = true,
        record = id and SC.Registry.byId(id) or nil,
        reason = "death roster cleanup",
    })
    local cleaned, result = attemptActorCleanup(actor)
    if not cleaned then
        if tostring(result) == "death_pending" then return false, "death_pending" end
        return false, "death cleanup ownership is retained for retry: "
            .. tostring(result or id)
    end
    return true, result
end

function actorService.setMovement(actor, mode, intent)
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active companion"
    end
    if cachedProvider == nil then
        return false, "actor provider is unavailable"
    end
    local healthy, healthReason = actorService.validateNative(actor)
    if not healthy then return false, "native companion is unhealthy: " .. tostring(healthReason) end
    if SC.TargetRules and SC.TargetRules.enabled and type(intent) == "table" then
        local action = intent.action
        if (action == "attack_melee" or action == "attack_firearm" or action == "shove" or action == "stomp")
            and SC.ZombieFacts.ignored(intent.target) then return false, "combat_target_ignored" end
    end
    local effectiveMode = mode
    local effectiveIntent = intent
    if SC.Locomotion and type(SC.Locomotion.resolveMovementMode) == "function"
        and type(intent) == "table" then
        local utility = SC.GameplayUtil
        if utility and type(utility.copyShallow) == "function" then
            effectiveIntent = utility.copyShallow(intent)
        else
            effectiveIntent = {}
            for key, value in pairs(intent) do effectiveIntent[key] = value end
        end
        local resolvedMode, overrideReason, distanceScale = SC.Locomotion.resolveMovementMode(
            mode, effectiveIntent, actor)
        effectiveMode = resolvedMode or mode
        effectiveIntent.requestedMovementMode = mode
        effectiveIntent.mode = effectiveMode
        effectiveIntent.movementSpeedOverride = overrideReason
        effectiveIntent.movementDistanceScale = distanceScale
        if overrideReason == "escape_speed_override" then
            -- Running away owns the lower body. Drop aim/corner-strafe flags
            -- which make vanilla deliberately walk even when setRunning(true).
            effectiveIntent.weaponReady = false
            effectiveIntent.tacticalCorner = nil
            effectiveIntent.tacticalStrafe = nil
            effectiveIntent.keepFacing = nil
            effectiveIntent.facingTarget = nil
        end
    end
    if SC.Locomotion and type(SC.Locomotion.authorize) == "function" then
        local authorized, locomotionReason = SC.Locomotion.authorize(
            actor, effectiveMode, effectiveIntent)
        if not authorized then return false, locomotionReason end
    elseif SC.Registry and SC.Registry.blocksMovement and SC.Registry.blocksMovement(actor) then
        -- A partial load must not bypass the locomotion guard.
        return false, "cannot_walk"
    end
    local accepted, reason = SC.NativeActions.dispatch(
        actor, effectiveMode, effectiveIntent, cachedProvider)
    if SC.Locomotion and type(SC.Locomotion.noteResult) == "function" then
        SC.Locomotion.noteResult(actor, accepted, reason, effectiveMode, effectiveIntent)
    end
    return accepted, reason
end

-- The native guard also covers path requests already held by the engine.
-- Test providers have no animation player. Their movement is still checked here.
function actorService.holdInjury(actor, right)
    if not actorService.isCompanion(actor) or not SC.Registry.blocksMovement(actor) then return false end
    if not cachedProvider or cachedProvider.kind ~= providerKinds.native then return false end
    local ok, started = pcall(function() return actor:holdCompanionInjury(right) end)
    return ok and started == true
end

-- Movement for a live rescue is confined to one native pair. No fallback
-- path request or direct position write is legal for an injured companion.
local function rescueProvider(actor)
    return cachedProvider and cachedProvider.kind == providerKinds.native
        and actorService.isCompanion(actor) and SC.Registry.blocksMovement(actor)
end

function actorService.injuryAtRest(actor)
    return rescueProvider(actor) and actor:isCompanionRestingInjured() == true
end

function actorService.bindInjuryBed(actor, foot)
    return rescueProvider(actor) and actor:bindCompanionInjuryBed(foot) == true
end

function actorService.hasInjuryBed(actor)
    return rescueProvider(actor) and actor:hasCompanionInjuryBed() == true
end

function actorService.injuryOnBed(actor)
    return rescueProvider(actor) and actor:isCompanionOnInjuryBed() == true
end

function actorService.liftPatient(actor, helper, assisted)
    if not rescueProvider(actor) then return "unavailable" end
    return actor:beginCompanionRescue(helper, assisted)
end

function actorService.supportPatient(actor, helper)
    if not rescueProvider(actor) then return "unavailable" end
    return actor:advanceCompanionRescue(helper)
end

function actorService.lowerPatient(actor, helper)
    return rescueProvider(actor) and actor:lowerCompanionRescue(helper)
end

function actorService.releasePatient(actor, helper)
    -- A just-retired actor can still own the helper's animation and pace.
    return actor:stopCompanionRescue(helper)
end

function actorService.canSavePatient(actor, helper)
    return rescueProvider(actor) and actor:companionRescueSaveReady(helper)
end

function actorService.pendingPatientPost(actor)
    if cachedProvider and cachedProvider.kind == providerKinds.test then return false end
    return actor:hasCompanionRescuePost() == true
end

local function patientPoint(xyz)
    if xyz and xyz:size() == 3 then
        return { x = xyz:get(0), y = xyz:get(1), z = xyz:get(2) }
    end
end

function actorService.patientPost(actor, helper, linked)
    if not rescueProvider(actor) then return nil end
    return patientPoint(actor:companionRescuePost(helper, linked))
end

function actorService.dormantPatientPost(actor, helper, linked, right)
    if not rescueProvider(actor) then return nil end
    return patientPoint(actor:companionDormantPost(helper, linked, right))
end

-- Both save restoration and a resident waking from hibernation must wait
-- for the exact post. Missing observations cannot certify a clear floor.
function actorService.canRestorePatient(square)
    local utility = SC.GameplayUtil
    if not square or not utility or type(utility.isClearActorSpawnSquare) ~= "function" then return false end
    local safe, clear = pcall(utility.isClearActorSpawnSquare, square)
    if not safe or clear ~= true then return false end
    local checked, stairs = invoke(square, "HasStairs")
    local solid, floor = invoke(square, "TreatAsSolidFloor")
    local seen, glass = invoke(square, "getBrokenGlass")
    local known, fire = invoke(square, "haveFire")
    local scanned, vehicle = invoke(square, "getVehicleContainer")
    local tested, overlap = invoke(square, "isVehicleIntersecting")
    if not checked or stairs ~= false or not solid or floor ~= true or not seen or glass ~= nil
        or not known or fire ~= false or not scanned or vehicle ~= nil or not tested or overlap ~= false then
        return false
    end
    local ok, moving = invoke(square, "getMovingObjects")
    if not ok or moving == nil then return false end
    local read, count = invoke(moving, "size")
    return read and count == 0
end

function actorService.walkPatient(actor, helper, x, y, z)
    return rescueProvider(actor) and actor:planSupportedWalk(helper, x, y, z)
end

function actorService.facePatient(actor, helper, x, y, z)
    return rescueProvider(actor) and actor:faceSupportedWalk(helper, x, y, z)
end

function actorService.finishPatientWalk(actor, helper)
    return rescueProvider(actor) and actor:finishSupportedWalk(helper)
end

function actorService.stop(actor)
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active companion"
    end
    if cachedProvider == nil then
        return false, "actor provider is unavailable"
    end
    if type(cachedProvider.stop) == "function" then
        local ok, stopped, reason = pcall(cachedProvider.stop, cachedProvider, actor)
        if not ok or stopped ~= true then
            return false, tostring(reason or stopped)
        end
        if SC.Locomotion and type(SC.Locomotion.noteStop) == "function" then
            SC.Locomotion.noteStop(actor, "provider_stop")
        end
        return true
    end
    if cachedProvider.directNative then
        local stopped = SC.NativeActions.stopDirect(actor)
        if stopped and SC.Locomotion and type(SC.Locomotion.noteStop) == "function" then
            SC.Locomotion.noteStop(actor, "native_stop")
        end
        return stopped, nil
    end
    return false, "provider has no verified stop adapter"
end

local function recoverActor(actor, square, bed)
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active companion"
    end
    if cachedProvider == nil or type(cachedProvider.recover) ~= "function" then
        return false, "actor provider cannot recover an unloaded companion"
    end
    local ok, recovered, reason
    if bed and type(cachedProvider.recoverBedExit) == "function" then
        ok, recovered, reason = pcall(cachedProvider.recoverBedExit, cachedProvider, actor, bed, square)
    else
        ok, recovered, reason = pcall(cachedProvider.recover, cachedProvider, actor, square)
    end
    if not ok or recovered ~= true then
        return false, tostring(reason or recovered)
    end
    -- A teleport recovery drops the actor onto a new square, but its navigation
    -- state (native path lease, computed path, goal square, route memory, blocked
    -- edges) still targets the pre-teleport route. Left in place, the companion
    -- walks that stale path from its new position -- seen in playtests as a
    -- teleport-recovered follower that "ran away in a straight line" or "does not
    -- move well." Drop the navigation state so the next decision replans fresh.
    if SC.Navigation and type(SC.Navigation.reset) == "function" then
        pcall(SC.Navigation.reset, actor)
    end
    if SC.GameplayUtil and type(SC.GameplayUtil.invalidateSpatial) == "function" then
        SC.GameplayUtil.invalidateSpatial(actor)
        SC.GameplayUtil.invalidateSpatial(square)
    end
    return true
end

function actorService.recover(actor, square)
    return recoverActor(actor, square)
end

function actorService.recoverBedExit(actor, bed, square)
    if not bed then return false, "bed exit has no furniture reference" end
    return recoverActor(actor, square, bed)
end

function actorService.endLife(actor)
    if not actorService.isCompanion(actor) then
        return false, "actor is not an active companion"
    end
    local bridge = globalValue("SCBridge")
    if bridge == nil then return false, "SCBridge is unavailable" end
    local protocolOk, protocol = staticInvoke(bridge, "getProtocol")
    if not protocolOk or protocol ~= expectedNativeProtocol then
        return false, "native bridge protocol mismatch"
    end
    local called, applied = staticInvoke(bridge, "endLife", actor)
    if called and applied == true then return true, "native fatal injury applied" end
    local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
    return false, tostring(reasonOk and reason or applied)
end

function actorService.disposeAll()
    releaseAllActionOwnership("actor_unload")
    -- Prefer the cached provider so test/alternate providers can own teardown.
    if cachedProvider ~= nil and type(cachedProvider.disposeAll) == "function" then
        local ok, removed, reason = pcall(cachedProvider.disposeAll, cachedProvider)
        if not ok or removed ~= true then return false, tostring(reason or removed) end
        nativeOwned = setmetatable({}, { __mode = "k" })
        experimentalOwned = setmetatable({}, { __mode = "k" })
        spawnTickets = {}
        actorCleanupPending = {}
        return true
    end

    -- Lua can lose its cached provider while Java still owns old-world actors.
    local bridge = globalValue("SCBridge")
    if bridge ~= nil then
        local protocolOk, protocol = staticInvoke(bridge, "getProtocol")
        if protocolOk and protocol == expectedNativeProtocol then
            local ok, removed = staticInvoke(bridge, "removeAll")
            if not ok or removed ~= true then
                local reasonOk, reason = staticInvoke(bridge, "getLastFailure")
                return false, tostring(reasonOk and reason or removed)
            end
            nativeOwned = setmetatable({}, { __mode = "k" })
            spawnTickets = {}
            actorCleanupPending = {}
            return true
        end
    end

    -- Final fallback for the disabled raw test provider.
    if cachedProvider ~= nil and type(cachedProvider.remove) == "function" then
        local clean, failure = true, nil
        local tickets = {}
        for ticket in pairs(spawnTickets) do tickets[#tickets + 1] = ticket end
        for _, ticket in ipairs(tickets) do
            local cancelled, reason = actorService.cancelSpawn(ticket)
            if not cancelled then
                clean = false
                failure = reason or failure
            end
        end
        local cleanupActors = {}
        for actor in pairs(actorCleanupPending) do
            cleanupActors[#cleanupActors + 1] = actor
        end
        for _, actor in ipairs(cleanupActors) do
            local removed, reason = attemptActorCleanup(actor)
            if not removed then
                clean = false
                failure = reason or failure
            end
        end
        for _, record in ipairs(SC.Registry.records()) do
            local actor = record.actor
            local ownedOk, owned = pcall(cachedProvider.isActor, cachedProvider, actor)
            if actor ~= nil and ownedOk and owned == true then
                local removedOk, removed, reason = pcall(
                    cachedProvider.remove, cachedProvider, actor)
                if not removedOk or removed ~= true then
                    clean = false
                    failure = reason or removed
                end
            end
        end
        if clean then
            experimentalOwned = setmetatable({}, { __mode = "k" })
            spawnTickets = {}
            actorCleanupPending = {}
        end
        return clean, failure
    end
    if tableHasEntries(spawnTickets) or tableHasEntries(actorCleanupPending) then
        return false, "actor ownership remains but no cleanup provider is available"
    end
    return true
end

function actorService.ownershipSnapshot()
    local tickets = 0
    local ticketStates = {}
    for ticket in pairs(spawnTickets) do
        tickets = tickets + 1
        local state = tostring(ticket.state or "unknown")
        ticketStates[state] = (ticketStates[state] or 0) + 1
    end
    local cleanups = 0
    local cleanupDetails = {}
    for actor, entry in pairs(actorCleanupPending) do
        cleanups = cleanups + 1
        cleanupDetails[#cleanupDetails + 1] = {
            actor = actor,
            operation = entry.operation,
            runtimeReleased = entry.runtimeReleased == true,
            actionOwnershipDeferred = entry.actionOwnershipDeferred == true,
            nativeReleased = entry.nativeReleased == true,
            unregister = entry.unregister == true,
            attempts = entry.attempts or 0,
            reason = entry.reason,
        }
    end
    return {
        tickets = tickets,
        ticketStates = ticketStates,
        actorCleanups = cleanups,
        cleanupDetails = cleanupDetails,
    }
end

actorService._appearanceForTests = applyAppearanceDetails

function actorService._setProviderForTests(provider)
    if type(provider) ~= "table" or provider.testOnly ~= true then
        return false
    end
    cachedProvider = provider
    cachedReady = true
    cachedReason = "test provider"
    return true
end

function actorService.reset(allowDisposedRecords)
    local snapshot = actorService.ownershipSnapshot()
    local activeRecords = 0
    if SC.Registry ~= nil and type(SC.Registry.records) == "function" then
        local ok, records = pcall(SC.Registry.records)
        if ok and type(records) == "table" then activeRecords = #records end
    end
    -- Runtime has already committed disposeAll before it asks the actor
    -- service to reset. Registry records remain until its final reset step;
    -- ordinary direct callers must still prove that no records remain.
    if snapshot.tickets > 0 or snapshot.actorCleanups > 0
        or (activeRecords > 0 and allowDisposedRecords ~= true) then
        local reason = "actor service reset refused while ownership remains: tickets="
            .. tostring(snapshot.tickets) .. ", cleanups="
            .. tostring(snapshot.actorCleanups) .. ", records=" .. tostring(activeRecords)
        reportOwnership("actor service reset retained live ownership", reason)
        return false, reason
    end
    local service = SC.ActionSupervisor
    if type(service) == "table" and type(service.reset) == "function" then
        service.reset(nil, "actor_service_reset")
    end
    cachedProvider = nil
    cachedReady = false
    cachedReason = "actor provider has not been checked"
    experimentalOwned = setmetatable({}, { __mode = "k" })
    experimentalDisabledReason = nil
    nativeOwned = setmetatable({}, { __mode = "k" })
    spawnTickets = {}
    actorCleanupPending = {}
    return true
end

return actorService
