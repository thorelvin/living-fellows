-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows

SC.NativeVisualActions = SC.NativeVisualActions or {}
local Visual = SC.NativeVisualActions
local context
local loopedEmoteSince = setmetatable({}, { __mode = "k" })
local LOOPED_EMOTE_DURATION_MS = { clap = 1800, surrender = 2500 }

function Visual.configure(value)
    assert(type(value) == "table", "native visual context is required")
    context = value
    return Visual
end

local function invoke(object, name, ...)
    return context.invoke(object, name, ...)
end

function Visual.buildClothingVisual(actor, intent)
    if not ISWearClothing or not intent.item or type(intent.validate) ~= "function" then
        return nil, "native_clothing_context_required"
    end
    local action
    if intent.unwear == true then
        if not ISUnequipAction then return nil, "native_unequip_unavailable" end
        if type(isForceDropHeavyItem) == "function" and isForceDropHeavyItem(intent.item) then
            return nil, "native_clothing_heavy_item_protected"
        end
        -- The stock constructor queries getPlayerHotbar(playerNum). These are
        -- its ordinary non-hotbar fields on a stock action instance; no player
        -- UI or attachment ownership is borrowed for an NPC wardrobe action.
        action = ISBaseTimedAction.new(ISUnequipAction, actor)
        action.item, action.maxTimeInit, action.reason = intent.item, 50, "clothing"
        action.maxTime = actor:isTimedActionInstant() and 1 or 50
        action.stopOnAim, action.stopOnRun = false, true
        action.stopOnWalk = ISWearClothing.isStopOnWalk(intent.item)
        action.ignoreHandsWounds, action.clothingAction = true, true
        action.hotbar, action.fromHotbar, action.animSpeed = nil, false, 1
        action.animEvent = function() end -- attachConnect belongs to the player's hotbar.
        action.stopSound = function(self)
            if not self.sound then return end
            if self.soundNoTrigger then actor:getEmitter():stopSound(self.sound)
            else actor:stopOrTriggerSound(self.sound) end
            self.sound = nil
        end
    else action = ISWearClothing:new(actor, intent.item) end
    action.scUnequip = intent.unwear == true
    local _, activatedBefore = invoke(intent.item, "isActivated")
    local effect, valid, stop = action.complete, action.isValid, action.stop
    -- Keep the existing inventory transaction's commit boundary. The stock
    -- action owns the pose and sound; its stock complete() runs only once
    -- logistics has verified the finished action and staged the exact item.
    action.complete = function() return true end
    action.isValid = function(self)
        if self.character ~= actor or self.item ~= intent.item or intent.validate() ~= true then return false end
        local root = SC.GameplayUtil.inventory(actor)
        local _, source = invoke(self.item, "getContainer")
        local _, outer = invoke(self.item, "getOutermostContainer")
        return (source == root or outer == root)
            and SC.GameplayUtil.containerContainsIdentity(source, self.item) == true
            and (not self.scUnequip or valid(self) == true)
            and (self.scUnequip or select(2, invoke(self.item, "isBroken")) ~= true)
    end
    action.scCancelClothing = function(self)
        self.scStopped = true
        self:stopSound()
        invoke(self.item, "setJobDelta", 0)
        if self.scUnequip and not self.scNativeCommitted and activatedBefore == true
            and select(2, invoke(actor, "isEquippedClothing", self.item)) == true
            and SC.GameplayUtil.containerContainsIdentity(SC.GameplayUtil.inventory(actor), self.item) == true then
            invoke(self.item, "setActivated", true)
            if type(syncItemActivated) == "function" then syncItemActivated(actor, self.item) end
        end
    end
    action.stop = function(self)
        self:scCancelClothing()
        return stop(self)
    end
    action.perform = function(self)
        self.scCompleted = true
        self:stopSound()
        if self.scUnequip then
            local sound = self.item:getUnequipSound()
            if sound then actor:getEmitter():playSound(sound) end
        end
        self.item:setJobDelta(0)
        -- The stock bag perform() refreshes a local player's backpack UI.
        -- Only that UI housekeeping is omitted for this NPC-owned instance.
        return ISBaseTimedAction.perform(self)
    end
    action.scApplyClothing = function(self, fittedItem)
        if self.scNativeCommitted then
            return self.scNativeCommitResult == true and fittedItem == self.scClothingFit
        end
        if self.scStopped or not self:isValid() then return false end
        local original = self.item
        if fittedItem then
            -- A spare pad keeps its original identity through the pose. Only
            -- the stock wear effect receives the staged, opposite variant.
            local utility = SC.GameplayUtil
            if self.scUnequip or intent.location
                or utility.containerContainsIdentity(utility.inventory(actor), fittedItem) ~= true then
                return false
            end
            self.item = fittedItem
        end
        if not valid(self) then self.item = original; return false end
        self.scNativeCommitted = true
        self.scClothingFit = fittedItem
        if intent.location and not self.scUnequip then
            -- A shower receipt records the authoritative worn slot, which can
            -- differ from an item's preferred slot. Delegate only this native
            -- effect's slot lookup/write; every Java call still uses the actor.
            self.character = setmetatable({
                getWornItem = function() return actor:getWornItem(intent.location) end,
                setWornItem = function(_, _, item)
                    if item ~= intent.item then error("native clothing item changed") end
                    return actor:setWornItem(intent.location, item)
                end,
            }, { __index = function(_, key)
                return function(_, ...)
                    local okay, value = invoke(actor, key, ...)
                    if not okay then error(value) end
                    return value
                end
            end })
        end
        local okay, result = pcall(effect, self)
        self.character = actor
        self.item = original
        self.scNativeCommitResult = okay and result == true
        return self.scNativeCommitResult
    end
    action.scCommitClothing = function(self, fittedItem)
        return self.scCompleted == true and self:scApplyClothing(fittedItem)
    end
    return action
end

function Visual.commitClothingVisual(actor, token, item, unwear, fittedItem)
    local action = context.visualToken(actor)
    if not action or action ~= token or action.character ~= actor or action.item ~= item
        or unwear ~= nil and action.scUnequip ~= unwear
        or type(action.scCommitClothing) ~= "function"
        or context.visualStatus(actor, "wear_clothing") ~= "completed" then
        return false, "native_clothing_action_unverified"
    end
    local okay = action:scCommitClothing(fittedItem)
    return okay == true, okay and (action.scUnequip and "native_clothing_removed" or "native_clothing_equipped")
        or "native_clothing_commit_failed"
end

function Visual.startClothing(actor, item, unwear, validate, location)
    return context.startVerifiedVisual(actor, "wear_clothing", {
        item = item, unwear = unwear == true, validate = validate, location = location,
    }, { directNative = true })
end

-- Emergency shower rollback uses the stock effect synchronously, without
-- queuing dressing animations ahead of combat, a new order or save capture.
function Visual.restoreClothingNow(actor, item, location, validate)
    if type(validate) ~= "function" or validate() ~= true then return false end
    if actor:getWornItem(location) == item then return true end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local _, native = invoke(actor, "getCharacterActions")
    local known, count = invoke(native, "size")
    if not queue or queue.current or #queue.queue > 0 or not known or count ~= 0 then return false end
    local action = Visual.buildClothingVisual(actor, {item=item, location=location, validate=validate})
    return action ~= nil and action:scApplyClothing() == true
        and actor:getWornItem(location) == item
end

function Visual.handSignal(actor, intent, provider)
    local requestedEmote = intent.emote or "freeze"
    local emote = context.emoteAliases[requestedEmote] or requestedEmote
    if context.humanEmotes[requestedEmote] ~= true then return false, "unsupported human emote" end
    if intent.faceTargetBeforeEmote == true then
        local target = intent.facingTarget or intent.target
        if target == nil then return false, "hand signal facing target is unavailable" end
        local stopped = context.stopDirect(actor, { preservePosture = true })
        if stopped ~= true then return false, "hand signal could not stop active movement" end
        local facingIntent = {}
        for key, value in pairs(intent) do facingIntent[key] = value end
        facingIntent.action = "face_alert"
        facingIntent.targetPosition = target
        facingIntent.targetSquare = nil
        local faced, facingReason = Visual.faceTarget(
            actor, facingIntent, provider, "hand_signal_facing_started")
        if not faced then return false, facingReason end
    end
    local handled, reason = context.useProvider(provider, "emote", actor, emote, intent)
    if handled ~= nil then
        if handled and LOOPED_EMOTE_DURATION_MS[emote] then
            loopedEmoteSince[actor] = { emote = emote, startedAt = context.nowMs() }
        end
        return handled, reason
    end
    if not provider.directNative then return false, reason end
    local lowered, lowerReason = context.setWeaponReady(actor, false)
    if not lowered then return false, lowerReason end
    local played, failure = invoke(actor, "playEmote", emote)
    if not played then return false, failure end
    if LOOPED_EMOTE_DURATION_MS[emote] then
        loopedEmoteSince[actor] = { emote = emote, startedAt = context.nowMs() }
    end
    return true, "hand_signal_started"
end

-- Vanilla clap and surrender inherit player/emote/looped.xml. EmoteLooped
-- does not clear EmotePlaying, and a companion cannot press the player's cancel
-- key. Poll only the actors on the bounded runtime pulse; this also recovers a
-- looped emote left in a loaded save by an older version of the mod.
function Visual.releaseLoopedEmote(actor, current)
    if actor == nil then return false, "no_actor" end
    local emoteOk, emote = invoke(actor, "getVariableString", "emote")
    local playingOk, playing = invoke(actor, "getVariableBoolean", "EmotePlaying")
    if not emoteOk or not playingOk then return false, "emote_state_unavailable" end
    local duration = LOOPED_EMOTE_DURATION_MS[emote]
    if duration == nil or playing ~= true then
        loopedEmoteSince[actor] = nil
        return false, "no_looped_emote"
    end
    local now = tonumber(current) or context.nowMs()
    local observed = loopedEmoteSince[actor]
    if observed == nil or observed.emote ~= emote or now < observed.startedAt then
        loopedEmoteSince[actor] = { emote = emote, startedAt = now }
        return false, "looped_emote_observed"
    end
    if now - observed.startedAt < duration then return false, "looped_emote_active" end
    local ended = invoke(actor, "setVariable", "EmotePlaying", false)
    if not ended then return false, "looped_emote_release_failed" end
    invoke(actor, "clearVariable", "emote")
    loopedEmoteSince[actor] = nil
    return true, "looped_emote_released"
end

-- Build 42 "Ext" idle animations (AnimSets/player/ext and sitext): a short
-- yawn, stretch, sneeze or cough. The graph picks the seated variant itself,
-- so a gesture never stands a sitting companion up.
Visual.EXT_GESTURES = { Yawn = true, TiredStretch = true, Sneeze1 = true, Sneeze2 = true,
    Cough = true,
    -- Small idle movements (SCIdle). "PullAtColar" is the game's own spelling.
    ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true, ShiftWeight = true,
    BridgeNose = true, PullAtColar = true, ChewNails = true, WipeBrow = true,
    WipeHead = true, WipeArmL = true, WipeTorso1 = true,
    -- The head turns to the side and stays free to follow someone (SCGaze).
    LFLook = true,
    -- A hand held to the side of the head: pressing a headphone closer.
    PainHead1 = true,
    -- Cold, and a hand on what hurts (SCBodyLanguage ends these itself).
    Shiver = true, PainArmL = true, PainArmR = true, PainHandL = true, PainHandR = true,
    PainLegL = true, PainLegR = true, PainTorso = true }
-- The stock voice for a sneeze or cough (VoiceMale/VoiceFemale + name); the
-- Ext animations themselves carry no sound. Heard only; no world noise.
Visual.EXT_VOICES = { Sneeze1 = "SneezeLight", Sneeze2 = "SneezeHeavy", Cough = "Cough" }

local extSince = setmetatable({}, { __mode = "k" })
local extName = setmetatable({}, { __mode = "k" })

function Visual.extGesture(actor, intent, provider)
    local name = intent.ext
    if Visual.EXT_GESTURES[name] ~= true then return false, "unsupported ext gesture" end
    -- One at a time: the next movement waits until the head is back.
    if Visual.extPlaying(actor) == "LFLook" then return false, "looking_at_someone" end
    local handled, reason = context.useProvider(provider, "ext", actor, name, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    local set, failure = invoke(actor, "setVariable", "Ext", name)
    if not set then return false, failure end
    local reported, reportFailure = invoke(actor, "reportEvent", "EventDoExt")
    if not reported then return false, reportFailure end
    local voice = Visual.EXT_VOICES[name]
    if voice ~= nil then invoke(actor, "playerVoiceSound", voice) end
    extSince[actor], extName[actor] = context.nowMs(), name
    return true, "ext_gesture_started"
end

-- The movement that plays now, or nil. The game does not say when one is over,
-- so this counts on the longest of them.
function Visual.extPlaying(actor)
    local since = extSince[actor]
    return since ~= nil and context.nowMs() - since <= 8000 and extName[actor] or nil
end

-- Someone who has to go must not finish a stretch first. The graph holds the
-- body back for as long as the gesture plays.
function Visual.endExtGesture(actor)
    local since = extSince[actor]
    if since == nil then return false end
    extSince[actor] = nil
    if context.nowMs() - since > 15000 then return false end
    return (invoke(actor, "reportEvent", "ExtFinishing"))
end

function Visual.roomSweep(actor, intent, provider)
    local handled, reason = context.useProvider(provider, "look", actor, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end

    local ready, readyReason = context.setWeaponReady(actor, intent.weaponReady == true,
        intent.targetSquare)
    if not ready then return false, readyReason end

    local x, y = context.position(actor)
    if x == nil then return false, "actor position is unavailable for room sweep" end
    local forwardX, forwardY = tonumber(intent.sweepForwardX), tonumber(intent.sweepForwardY)
    local forwardXOk, forwardYOk = context.finite(forwardX), context.finite(forwardY)
    if not forwardXOk or not forwardYOk then
        forwardXOk, forwardX = invoke(actor, "getForwardDirectionX")
        forwardYOk, forwardY = invoke(actor, "getForwardDirectionY")
    end
    if not forwardXOk or not forwardYOk or not context.finite(forwardX)
        or not context.finite(forwardY)
        or (forwardX * forwardX + forwardY * forwardY) < 0.000001 then
        forwardX, forwardY = 1, 0
    end
    local side = intent.sweepSide == "right" and -1 or 1
    local lookX, lookY = -forwardY * side, forwardX * side
    local requested, turningRequested = invoke(
        actor, "faceLocationF", x + lookX * 2, y + lookY * 2)
    if not requested or turningRequested ~= true then
        return false, "native room-check facing request was rejected"
    end

    local turningOk, turning = invoke(actor, "isTurning")
    local afterXOk, afterX = invoke(actor, "getForwardDirectionX")
    local afterYOk, afterY = invoke(actor, "getForwardDirectionY")
    local facing = afterXOk and afterYOk and context.finite(afterX)
        and context.finite(afterY) and (afterX * lookX + afterY * lookY) >= 0.75
    if (not turningOk or turning ~= true) and not facing then
        return false, "native room-check facing did not start"
    end
    return true, "room_sweep_facing_started"
end

function Visual.faceTarget(actor, intent, provider, successReason)
    local handled, reason = context.useProvider(provider, "look", actor, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    local target = intent.targetPosition or intent.targetSquare or intent
    local x, y = context.position(target)
    if x == nil then return false, "alert facing target is unavailable" end
    if context.centerTargetOnTile(
        intent, intent.targetSquare ~= nil and intent.targetPosition == nil) then
        x, y = x + 0.5, y + 0.5
    end
    if intent.weaponReady ~= nil then
        local ready, readyReason = context.setWeaponReady(
            actor, intent.weaponReady == true, target)
        if not ready then return false, readyReason end
    end
    local requested, turningRequested = invoke(actor, "faceLocationF", x, y)
    if not requested or turningRequested ~= true then
        return false, "native alert facing request was rejected"
    end
    local actorX, actorY = context.position(actor)
    if actorX == nil then return false, "actor position is unavailable for alert facing" end
    local forwardXOk, forwardX = invoke(actor, "getForwardDirectionX")
    local forwardYOk, forwardY = invoke(actor, "getForwardDirectionY")
    local dx, dy = x - actorX, y - actorY
    local length = math.sqrt(dx * dx + dy * dy)
    local facing = length <= 0.001 or (forwardXOk and forwardYOk
        and context.finite(forwardX) and context.finite(forwardY)
        and (forwardX * dx + forwardY * dy) / length >= 0.75)
    local turningOk, turning = invoke(actor, "isTurning")
    if (not turningOk or turning ~= true) and not facing then
        return false, "native alert facing did not start"
    end
    return true, successReason or "facing_started"
end

-- Physical storage and floor items share the tile-facing rule. Car trunks
-- and worn inventories retain their own interaction geometry.
function Visual.lootFacingTarget(actor, container, owner, worldItem)
    if container ~= nil then
        local partOk, vehiclePart = invoke(container, "getVehiclePart")
        if partOk and vehiclePart ~= nil then return nil end
        if owner == nil then
            local found, parent = invoke(container, "getParent")
            if found then owner = parent end
        end
    else
        owner = worldItem
    end
    if owner == nil or owner == actor or type(instanceof) == "function"
        and (instanceof(owner, "IsoGameCharacter") or instanceof(owner, "BaseVehicle")) then return nil end
    local square = SC.GameplayUtil.squareOf(owner)
    local x, y, z = context.position(square)
    if x == nil then return nil end
    return { owner = owner, square = square, x = math.floor(x) + 0.5,
        y = math.floor(y) + 0.5, z = z }
end

function Visual.faceLootContainer(actor, target, verifyBody)
    if verifyBody and SC.GameplayUtil.squareOf(target.owner) ~= target.square then return nil end
    local x, y, z = context.position(actor)
    if x == nil or math.floor(z) ~= math.floor(target.z) then return nil end
    local dx, dy = target.x - x, target.y - y
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.001 then return true end
    local requested, accepted = invoke(actor, "faceLocationF", target.x, target.y)
    if not requested or accepted ~= true then return nil end
    if not verifyBody then return true end

    -- The logical direction changes immediately. Wait for the animation
    -- player's body angle before requesting the reaching animation.
    local observed, angle = invoke(actor, "getAnimAngleRadians")
    if observed and context.finite(angle) then
        return (math.cos(angle) * dx + math.sin(angle) * dy) / length >= 0.92
    end
    local turningKnown, turning = invoke(actor, "shouldBeTurning")
    return turningKnown and turning == false
end

function Visual.syncPlayerPosture(actor, intent)
    local sneaking = intent.sneaking == true
    local stopped = context.stopDirect(actor, { preservePosture = true })
    if stopped ~= true then return false, "copy_posture_stop_rejected" end
    local checked, actual = invoke(actor, "isSneaking")
    if not checked or actual ~= sneaking then
        local setOk, setResult = invoke(actor, "setSneaking", sneaking)
        if not setOk or setResult == false then return false, "copy_posture_rejected" end
        checked, actual = invoke(actor, "isSneaking")
    end
    if checked and actual ~= sneaking then return false, "copy_posture_not_verified" end
    return true, sneaking and "copy_posture_crouched" or "copy_posture_standing"
end

function Visual.conversationPose(actor, intent, provider)
    local faced, facingReason = Visual.faceTarget(
        actor, intent, provider, "conversation_facing_started")
    if not faced then return false, facingReason end
    if type(intent.emote) ~= "string" or intent.emote == "" then return true, facingReason end
    local gestured, gestureReason = Visual.handSignal(actor, intent, provider)
    if not gestured then return false, gestureReason end
    return true, "conversation_pose_started"
end

return Visual
