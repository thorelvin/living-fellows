-- SPDX-License-Identifier: MIT
require "SCBedGeometry"

require "SCNamespace"
require "SCCall"
require "SCConfig"
require "SCTopology"
require "SCNativeTraversalActions"
require "SCNativeVisualActions"
require "SCNativeCombatActions"
require "SCNativeWorkActions"
require "SCNativeFireActions"
require "SCNativeFishingNets"
require "SCNativeMovementActions"
require "TimedActions/ISBaseTimedAction"
require "TimedActions/ISTimedActionQueue"
require "TimedActions/ISBarricadeAction"
require "TimedActions/ISUnbarricadeAction"
require "TimedActions/ISDismantleAction"
require "TimedActions/ISChopTreeAction"
require "TimedActions/ISForceOpen"
require "TimedActions/ISBuryCorpse"
require "TimedActions/ISFillGrave"
require "TimedActions/ISGrabCorpseAction"
require "TimedActions/ISDropCorpseAction"
require "TimedActions/ISBurnCorpseAction"
require "TimedActions/ISEatFoodAction"
require "TimedActions/ISDrinkFromBottle"
require "TimedActions/ISDrinkFluidAction"
require "TimedActions/ISTakeWaterAction"
require "TimedActions/ISAddFuel"
require "TimedActions/ISCleanBlood"
require "Fluids/ISFluidContainer"
require "Fluids/ISFluidTransferAction"
require "TimedActions/ISWearClothing"
require "TimedActions/ISUnequipAction"
require "TimedActions/ISEquipWeaponAction"
require "TimedActions/ISDryMyself"
require "Vehicles/TimedActions/ISPathFindAction"
require "Vehicles/TimedActions/ISAddGasolineToVehicle"
require "Vehicles/TimedActions/ISInflateTire"
require "Vehicles/TimedActions/ISWashVehicle"
require "TimedActions/ISRestAction"
require "TimedActions/ISGetOnBedAction"
require "Farming/ISUI/ISFarmingMenu"
require "Farming/TimedActions/ISPlowAction"
require "Farming/TimedActions/ISSeedActionNew"
require "Farming/TimedActions/ISWaterPlantAction"
require "Farming/TimedActions/ISHarvestPlantAction"
require "Farming/TimedActions/ISFertilizeAction"
require "Farming/TimedActions/ISCurePlantAction"
require "TimedActions/ISInventoryTransferAction"
require "FeedingTrough/TimedActions/ISAddWaterToTrough"
require "TimedActions/Animals/ISHutchGrabEgg"
require "TimedActions/Animals/ISToggleHutchDoor"
require "TimedActions/Animals/ISToggleHutchEggHatchDoor"
require "TimedActions/Animals/ISHutchCleanFloor"
require "TimedActions/Animals/ISHutchCleanNest"
require "TimedActions/Animals/ISMilkAnimal"
require "TimedActions/ISPickupDung"
require "TimedActions/Animals/ISShearAnimal"
require "TimedActions/Animals/ISPetAnimal"
require "BuildingObjects/TimedActions/ISBuildAction"
require "Traps/TimedActions/ISAddBaitAction"
require "Traps/TimedActions/ISCheckTrapAction"
require "TimedActions/Animals/ISKillAnimalInInventory"
require "TimedActions/Animals/ISDropAnimalCorpseAndThen"
require "TimedActions/Animals/ISButcherAnimal"
require "Entity/TimedActions/ISHandcraftAction"
require "TimedActions/ISReadABook"
require "TimedActions/ISApplyBandage"
require "TimedActions/ISSplint"

local SC = LivingFellows
SC.NativeActions = SC.NativeActions or {}

local actions = SC.NativeActions
local activeWork = setmetatable({}, { __mode = "k" })
local activeNeeds = setmetatable({}, { __mode = "k" })
local smoke = { records = setmetatable({}, { __mode = "k" }) }
local habitAction = {}
local firstAid = {
    records = setmetatable({}, { __mode = "k" }),
    splintSupports = { Plank = true, TreeBranch2 = true, WoodenStick2 = true,
        TreeBranch = true, WoodenStick = true },
}
local drink = { records = setmetatable({}, { __mode = "k" }) }
local activeFinal = setmetatable({}, { __mode = "k" })

-- Keep the stock fluid consumption and drink animation. The completion mark
-- distinguishes drinking from a cancelled queue entry when the crisis polls.
local SCCrisisDrinkBleachAction
local function crisisDrinkActionClass()
    if SCCrisisDrinkBleachAction then return SCCrisisDrinkBleachAction end
    if type(ISDrinkFluidAction) ~= "table"
        or type(ISDrinkFluidAction.derive) ~= "function" then return nil end
    local class = ISDrinkFluidAction:derive("SCCrisisDrinkBleachAction")
    function class:isValidStart()
        return self.fluidContainer ~= nil and not self.fluidContainer:isEmpty()
    end
    function class:complete()
        local completed = ISDrinkFluidAction.complete(self)
        self.scCompleted = completed ~= false
        return completed
    end
    function class:stop()
        self.scStopped = true
        ISDrinkFluidAction.stop(self)
    end
    SCCrisisDrinkBleachAction = class
    return class
end
local activeVisual = setmetatable({}, { __mode = "k" })
local activeFurnitureActions = setmetatable({}, { __mode = "k" })
local activeBedActions = setmetatable({}, { __mode = "k" })
local BedExit = { pending = setmetatable({}, { __mode = "k" }),
    probes = setmetatable({}, { __mode = "k" }),
    reports = setmetatable({}, { __mode = "k" }) }
local leavingFurniture = setmetatable({}, { __mode = "k" })
local activeGroundActions = setmetatable({}, { __mode = "k" })
local pacingStates = setmetatable({}, { __mode = "k" })
local forwardTurns = setmetatable({}, { __mode = "k" })
local resultHistory = setmetatable({}, { __mode = "k" })
local pendingCombat = setmetatable({}, { __mode = "k" })
local pendingPurdyShots = setmetatable({}, { __mode = "k" })
local pacingSequence = 0
local cancelOwnedTimedAction
local cancelSeatingRecord
local humanEmotes = {
    wavehi = true, wavebye = true, clap = true, thumbsup = true, thankyou = true,
    insult = true, stop = true, surrender = true, thumbsdown = true,
    followme = true, comehere = true, yes = true, no = true, shrug = true,
    undecided = true, ceasefire = true, signalok = true, moveout = true,
    freeze = true, followbehind = true, signalfire = true, comefront = true,
    salute = true,
}
local emoteAliases = {
    -- The stock radial menu expands this UI alias before calling playEmote().
    salute = "salutecasual",
}

local movementActions = {
    backstep = true,
    lateral_kite = true,
    move = true,
    path = true,
    ordered_move = true,
    approach_interaction = true,
    approach_player_cautiously = true,
    check_room = true,
    collision_recovery = true,
    combat_retreat = true,
    corner_escape = true,
    hide_indoors = true,
    investigate_sound = true,
    leave_group = true,
    move_to_scavenge = true,
    move_to_camp_storage = true,
    move_to_base_storage = true,
    move_to_log_yard = true,
    move_to_clean_stain = true,
    move_to_base_build = true,
    base_guard_patrol = true,
    return_to_base = true,
    move_to_quarantine = true,
    leave_base = true,
    crisis_approach = true,
    move_to_memorial = true,
    move_to_water_source = true,
    move_to_seat = true,
    move_to_light_switch = true,
    move_to_corpse = true,
    crowd_yield_order = true,
    move_to_treat = true,
    offscreen_safe_recovery = true,
    ordered_retreat = true,
}

local combatActions = {
    attack_firearm = true,
    attack_melee = true,
    shove = true,
    stomp = true,
}

local windowActions = {
    open_window = true,
    smash_window = true,
    remove_glass = true,
    climb_window = true,
    climb_window_emergency = true,
}
local fenceActions = { climb_fence = true, climb_wall = true }
local ropeActions = { climb_sheet_rope = true, climb_down_sheet_rope = true }
local ladderActions = { climb_ladder = true, climb_down_ladder = true }

-- These are effect-free, human animation adapters.  The gameplay subsystem owns
-- the associated inventory/body mutation and performs it only after this native
-- timed action has demonstrably entered the actor's native action queue.  Using
-- the real transfer/medical/craft actions here would apply each effect twice.
local visualActionSpecs = {
    -- Light add-on work uses stock clips without native item transactions.
    -- SharpenStake has standing, furniture and ground-sitting graph nodes.
    api_work_hands = { animation = "SharpenStake", apiPose = true, ticks = 120 },
    api_work_search = { animation = "Loot", lootPosition = "Mid", apiPose = true, ticks = 120 },
    api_work_kneel = { animation = "Loot", lootPosition = "Low", apiPose = true, ticks = 120 },
    api_work_read = { animation = "Read", animationEnum = true, event = "EventRead",
        readType = "book", apiPose = true, ticks = 120 },
    loot_container = { animation = "Loot", event = "EventLootItem", lootPosition = "", ticks = 180,
        sound = "RummageInInventory" },
    remove_broken_glass = { animation = "Loot", event = "EventLootItem",
        lootPosition = "Mid", ticks = 100, sound = "RemoveBrokenGlass" },
    kneel_treat = { animation = "Bandage", animationEnum = true,
        event = "EventBandage", ticks = 100, sound = "FirstAidApplyBandage" },
    apply_splint = { animation = "Loot", event = "EventLootItem",
        lootPosition = "Mid", ticks = 140, sound = "FirstAidApplySplint" },
    rip_clothing_for_bandage = { animation = "Craft", animationEnum = true, ticks = 120,
        sound = "ClothesRipping" },
    read = { animation = "Read", animationEnum = true, event = "EventRead",
        secondaryItem = true, ticks = 3600, maxTicks = 10800 },
    -- Writing in a private diary uses the same verified pose as vanilla's own
    -- ISWriteSomething (the Read animation with the book in hand). The page
    -- itself is committed by SCDiary only after this completes.
    write_diary = { animation = "Read", animationEnum = true, event = "EventRead",
        secondaryItem = true, ticks = 360 },
    repair = { animation = "Craft", animationEnum = true, primaryItem = true, ticks = 180 },
    -- A short inspection of the item already in hand. Downtime records only
    -- the observed pause; this adapter never repairs or replaces equipment.
    gear_check = { animation = "Craft", animationEnum = true,
        primaryItem = true, ticks = 140 },
    -- Inspect the real handheld radio. Downtime broadcasts the chosen check
    -- line after this verified pose and never changes the channel here.
    radio_check = { animation = "Craft", animationEnum = true,
        primaryItem = true, ticks = 150 },
    -- A short desk interaction uses the existing native hand-work pose. No
    -- fabricated book, tool, learned recipe or reward is attached to it.
    computer_use = { animation = "LF_ComputerUse",
        ticks = 1080, maxTicks = 3600 },
    -- The visible shelf routine does not duplicate the base sorting job's
    -- inventory transfers.
    tidy_camp = { animation = "Loot", event = "EventLootItem",
        lootPosition = "", ticks = 250, sound = "RummageInInventory" },
    -- A short wipe-down while sheltered. Downtime commits one vanilla towel
    -- use on completion when available; the game owns wetness and warmth.
    weather_recovery = { animation = "WashFace", event = "EventWashClothing",
        primaryItem = true, ticks = 400 },
    replace_bandage = { animation = "Bandage", animationEnum = true,
        event = "EventBandage", ticks = 100, sound = "FirstAidApplyBandage" },
    craft_supply = { animation = "Craft", animationEnum = true, ticks = 180 },
    wear_clothing = { animation = "WearClothing", event = "EventWearClothing", ticks = 90,
        sound = "RummageInInventory" },
    pee_stand = { animation = "LF_PeeStanding", ticks = 330, maxTicks = 420 },
    pee_hip = { animation = "LF_PeeHip", ticks = 330, maxTicks = 420 },
    pee_free = { animation = "LF_PeeFree", ticks = 330, maxTicks = 420 },
    pee_squat = { animation = "LF_PeeSquat", ticks = 330, maxTicks = 420 },
    -- No verified non-local projectile throw exists in Build 42.20.4. These
    -- stay effect-free; the autonomy layer applies sound/item consequences
    -- only after this human timed action reports successful completion.
    stress_bottle_smash = { animation = "Craft", animationEnum = true,
        primaryItem = true, ticks = 150 },
    stress_furniture_hit = { animation = "Craft", animationEnum = true, ticks = 150 },
    -- Effect-free household routine poses. Resource accounting remains owned
    -- by SCFactionLife; these only make meals and drinks visible to the player.
    ambient_eat = { animation = "Eat", animationEnum = true, ticks = 100, sound = "Eating" },
    ambient_drink = { animation = "Drink", animationEnum = true, ticks = 100,
        sound = "DrinkingFromBottle" },
    -- Crouched low over a zombie corpse while talking it through. Nothing on
    -- the body changes; SCDowntime only remembers that it was looked at.
    study_corpse = { animation = "Loot", lootPosition = "Low", ticks = 360 },
    -- The same crouch for a quiet moment at a body. Nothing on it is taken.
    pay_respects = { animation = "Loot", lootPosition = "Low", ticks = 360 },
    -- Visual-only workout: the stock fitness state (AnimSets/player/fitness)
    -- entered through its own variables, never through ISFitnessAction, so no
    -- fitness XP, stiffness or endurance change is applied.
    workout = { fitness = true, ticks = 1800, maxTicks = 2700 },
}

local VisualTimedAction

local function nowMs()
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

local function stableHash(text)
    local hash = 2166136261
    text = tostring(text or "")
    for index = 1, #text do
        hash = (hash * 16777619 + string.byte(text, index)) % 2147483647
    end
    return hash
end

local function actorKey(actor)
    local utility = SC.GameplayUtil
    if type(utility) == "table" and type(utility.idOf) == "function" then
        local ok, value = pcall(utility.idOf, actor)
        if ok and value ~= nil then return tostring(value) end
    end
    return tostring(actor)
end

local function commandSerial(actor)
    if SC.role("orders") and type(SC.role("orders").peek) == "function" then
        local ok, state = pcall(SC.role("orders").peek, actor)
        if ok and type(state) == "table" then return tonumber(state.commandSerial) or 0 end
    end
    return 0
end

local function isUrgentAction(action, intent)
    intent = type(intent) == "table" and intent or {}
    return intent.urgent == true or intent.emergency == true
        or intent.survivalCritical == true or combatActions[action] == true
        or action == "combat_retreat" or action == "ordered_retreat"
        or action == "corner_escape" or action == "climb_window_emergency"
        or action == "downed" or action == "recover_from_downed"
        or action == "exit_vehicle"
end

local function method(object, name)
    local ok, callback = SC.Call.resolve(object, name)
    return ok and callback or nil
end

local function invoke(object, name, ...)
    return SC.Call.method(object, name, ...)
end

local function finite(value)
    value = tonumber(value)
    return value ~= nil and value == value and value ~= math.huge and value ~= -math.huge
end

local function position(value)
    if value == nil then
        return nil
    end
    if type(value) == "table" and finite(value.x) and finite(value.y) then
        return tonumber(value.x), tonumber(value.y), tonumber(value.z) or 0
    end
    -- A world object removed from the map keeps its Lua reference but loses
    -- its square, and Build 42's IsoObject.getX() dereferences that square
    -- without checking it. The read throws inside the pcall that wraps it and
    -- still costs a full Java and Lua stack trace in the log for every target
    -- coordinate we ask for. Something that can report a square and has none
    -- is nowhere; everything else is read exactly as before.
    local squareOk, square = invoke(value, "getSquare")
    if squareOk and square == nil then return nil end
    local xOk, x = invoke(value, "getX")
    local yOk, y = invoke(value, "getY")
    local zOk, z = invoke(value, "getZ")
    if xOk and yOk and finite(x) and finite(y) then
        return tonumber(x), tonumber(y), zOk and tonumber(z) or 0
    end
    return nil
end

local function normalizeMode(mode)
    if mode == "jog" then
        return "run"
    end
    if mode == "walk" or mode == "run" or mode == "sneak" then
        return mode
    end
    return nil
end

local function heldWeapon(actor)
    local ok, item = invoke(actor, "getPrimaryHandItem")
    if not ok or item == nil then return nil end
    if type(instanceof) == "function" then
        local classOk, isWeapon = pcall(instanceof, item, "HandWeapon")
        if classOk and isWeapon == true then return item end
    end
    local categoryOk, category = invoke(item, "getCategory")
    if categoryOk and tostring(category) == "Weapon" then return item end
    if method(item, "isRanged") ~= nil or method(item, "getMaxDamage") ~= nil then return item end
    return nil
end

local function nativeAttackRange(actor, action, intent)
    if action == "attack_firearm" then return true end
    local ax, ay, az = position(actor)
    local tx, ty, tz = position(intent and intent.target)
    if ax == nil or tx == nil then return false, "attack target position is unavailable" end
    if math.floor(az or 0) ~= math.floor(tz or 0) then
        return false, "attack target is on another floor"
    end
    local dx, dy = tx - ax, ty - ay
    local distance = math.sqrt(dx * dx + dy * dy)
    local tolerance = SC.Config.get("combatMeleeOuterTolerance")

    if action == "attack_melee" then
        local weapon = intent.weapon or heldWeapon(actor)
        local minimum, maximum
        if SC.role("meleeRules") and type(SC.role("meleeRules").meleeRange) == "function" then
            local ok, minValue, maxValue = pcall(SC.role("meleeRules").meleeRange, actor, weapon)
            if ok then minimum, maximum = tonumber(minValue), tonumber(maxValue) end
        end
        if maximum == nil then
            local rangeOk, range = invoke(weapon, "getMaxRange", actor)
            maximum = rangeOk and tonumber(range) or 1.5
            local modOk, rangeMod = invoke(weapon, "getRangeMod", actor)
            rangeMod = modOk and tonumber(rangeMod) or 1.0
            maximum = maximum * (rangeMod and rangeMod > 0 and rangeMod or 1.0) + tolerance
            local minOk, minRange = invoke(weapon, "getMinRange")
            minimum = math.max(0.15, (minOk and tonumber(minRange) or 0)
                - (SC.Config.get("combatMeleeInnerTolerance")))
        end
        -- A player floor swing can reach a prone target beneath the weapon's
        -- standing minimum range. Keep the real outer reach, but do not convert
        -- that valid downward attack into a defensive shove/backstep decision.
        if intent.floorAttack ~= true and distance < (minimum or 0) then
            return false, "attack target is inside minimum melee range"
        end
        if distance > maximum then
            local lead = tonumber(intent.anticipatoryLead) or 0
            local closing = tonumber(intent.closingSpeed) or 0
            if intent.anticipatorySwing ~= true or intent.floorAttack == true
                or closing < 0.65 or lead < 0.08 or lead > 0.55
                or distance > maximum + lead then
                return false, "attack target is outside melee range"
            end
        end
        return true
    end

    local maximum = action == "stomp"
        and (SC.Config.get("combatStompDistance"))
        or (SC.Config.get("combatShoveDistance"))
    if distance > maximum + tolerance then
        return false, "attack target is outside " .. tostring(action) .. " range"
    end
    return true
end

local function attackTargetDead(target)
    if target == nil then return true end
    local deadOk, dead = invoke(target, "isDead")
    if deadOk and dead == true then return true end
    -- Build 42 can publish zero health one update before isDead. This final
    -- dispatch boundary must reject that transition for every attack kind,
    -- including standing shove/melee and firearms, not only floor attacks.
    local healthOk, health = invoke(target, "getHealth")
    return healthOk and tonumber(health) ~= nil and tonumber(health) <= 0
end

local function setTacticalMovement(actor, enabled, strafeX, strafeY)
    if method(actor, "setCompanionTacticalMovement") == nil then
        return nil, "native tactical movement is unavailable"
    end
    local changed, retained = invoke(actor, "setCompanionTacticalMovement",
        enabled == true, tonumber(strafeX) or 0, tonumber(strafeY) or 0)
    if not changed then return false, retained end
    if retained ~= true then return false, "native tactical movement was not retained" end
    return true, enabled and "tactical_movement" or "tactical_movement_cleared"
end

local function setWeaponReady(actor, enabled, target)
    enabled = enabled == true and heldWeapon(actor) ~= nil
    if not enabled then
        setTacticalMovement(actor, false, 0, 0)
        -- A completed/interrupted swing can leave the bridge's precise combat
        -- target alive after the player aiming flag has lowered. Ordinary
        -- forward movement must own facing completely; otherwise postupdate can
        -- turn the body back toward that stale target and select WalkBwdAim.
        invoke(actor, "setCompanionAimTarget", nil)
        invoke(actor, "setAimAtFloor", false)
        invoke(actor, "setCompanionFloorTarget", nil)
        invoke(actor, "setCompanionFloorAttackInput", false, false)
    end
    if enabled then
        -- faceLocationF() is only a one-frame/coarse turn. The generic update
        -- of a non-local IsoPlayer may overwrite its forward vector while the
        -- actor remains in PlayerAimState (observed live as the default
        -- southwest direction with a zombie behind the actor). Retain a real
        -- moving target in the bridge so it reapplies the exact bearing after
        -- every native update, not only during the eventual attack animation.
        -- Squares/coordinate tables are not IsoMovingObjects and therefore keep
        -- the one-shot facing path while also clearing any stale combat target.
        local persistentTarget = target ~= nil
            and method(target, "getCurrentSquare") ~= nil and target or nil
        local retained, retainReason = invoke(
            actor, "setCompanionAimTarget", persistentTarget)
        if persistentTarget ~= nil and not retained then
            return false, retainReason or "native combat-facing target is unavailable"
        end
    end
    if enabled and target ~= nil then
        local x, y = position(target)
        if x ~= nil then
            -- Character coordinates are already exact world positions. Only a
            -- square contributes a tile corner that needs centring.
            if method(target, "isFree") ~= nil and method(target, "getCurrentSquare") == nil then
                x, y = x + 0.5, y + 0.5
            end
            invoke(actor, "faceLocationF", x, y)
        end
    end
    if enabled then invoke(actor, "setAimAtFloor", false) end
    local changed, reason = invoke(actor, "setIsAiming", enabled)
    if not changed then
        if enabled then invoke(actor, "setCompanionAimTarget", nil) end
        return false, reason
    end
    local checked, aiming = invoke(actor, "isAiming")
    if checked and aiming ~= enabled then
        if enabled then invoke(actor, "setCompanionAimTarget", nil) end
        return false, enabled and "native weapon-ready state was not retained"
            or "native weapon-ready state did not clear"
    end
    if enabled then return true, "weapon_ready" end
    return true, heldWeapon(actor) and "weapon_lowered" or "unarmed_ready_skipped"
end

-- Navigation may need to release a stale aiming pose before its normal
-- movement tick reaches the stuck detector. This changes posture only; the
-- shared navigation request continues to own route and locomotion.
function actions.lowerWeaponForNavigation(actor)
    return setWeaponReady(actor, false)
end

-- restObject is the cot or bed of a furniture-pose rest, which stands up
-- through this same getup and holds its seat the same way.
local function leaveFurniture(actor, restObject)
    local leaving = leavingFurniture[actor]
    if leaving then
        local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
        local contextOk, context = invoke(actor, "getCurrentActionContextStateName")
        context = contextOk and string.lower(tostring(context or "")) or ""
        if context == "getup" then leaving.sawGetup = true end
        -- The sit state can clear its flag one update before the getup state
        -- enters. Releasing the chair in that gap makes the actor drop to the
        -- floor and then play the stand-up clip from the wrong height.
        local holding = (sittingOk and sitting == true) or context == "sitonfurniture"
            or context == "getup"
            or (not leaving.sawGetup and nowMs() - leaving.requestedAt < 1250)
        -- Every gameplay action, attacking and fleeing included, waits on this
        -- getup. If the stock clip never starts (interrupted, or the chair is
        -- gone) or never ends, clear the native seat directly instead.
        local overdue = nowMs() - leaving.requestedAt
            >= (leaving.sawGetup and 6000 or 2500)
        if holding and not overdue then
            return false, "standing_from_furniture"
        end
        leavingFurniture[actor] = nil
        if leaving.object then invoke(leaving.object, "setSatChair", false) end
        if holding then
            invoke(actor, "setSittingOnFurniture", false)
            invoke(actor, "setSitOnFurnitureObject", nil)
            local verifyOk, after = invoke(actor, "isSittingOnFurniture")
            if not verifyOk or after == true then
                return false, "native furniture-sitting state could not be cleared"
            end
            return true, "forced_stand_from_furniture"
        end
        invoke(actor, "setSitOnFurnitureObject", nil)
        return true, "stood_from_furniture"
    end
    local record = activeFurnitureActions[actor]
    local seatObject = record and record.object or restObject
    local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
    local contextOk, context = invoke(actor, "getCurrentActionContextStateName")
    context = contextOk and string.lower(tostring(context or "")) or ""
    if (sittingOk and sitting == true) or context == "sitonfurniture"
        or context == "getup" then
        local objectOk, object = invoke(actor, "getSitOnFurnitureObject")
        leavingFurniture[actor] = {
            object = objectOk and object or seatObject,
            requestedAt = nowMs(),
            sawGetup = context == "getup",
        }
        -- Stop any leftover seat-entry locomotion before asking the native
        -- furniture state to stand. Its own getup action owns root motion.
        if context ~= "getup" then
            actions.stopDirect(actor, { preservePosture = true })
            invoke(actor, "setVariable", "forceGetUp", true)
        end
        if record and cancelSeatingRecord then
            -- A failed entry may leave its BaseAction after the Lua queue is
            -- gone. A normal seated exit keeps the stock get-up clip intact.
            cancelSeatingRecord(actor, record, not (sittingOk and sitting == true))
        end
        activeFurnitureActions[actor] = nil
        return false, "standing_from_furniture"
    end
    if record and cancelSeatingRecord then cancelSeatingRecord(actor, record, true) end
    activeFurnitureActions[actor] = nil
    if seatObject then invoke(seatObject, "setSatChair", false) end
    invoke(actor, "setSitOnFurnitureObject", nil)
    return true, record and "furniture_entry_cancelled" or "already_standing"
end

local function groundSeatState(actor)
    local ok, seated = invoke(actor, "isSitOnGround")
    return ok and seated == true
end

local function requestGroundSeat(actor, seated)
    if seated then
        if groundSeatState(actor) then
            activeGroundActions[actor] = activeGroundActions[actor]
                or { startedAt = nowMs() }
            return true, "already_sitting_on_ground"
        end
        actions.stopDirect(actor)
        local requested, reason = invoke(actor, "reportEvent", "EventSitOnGround")
        if requested then
            activeGroundActions[actor] = { startedAt = nowMs(), leaving = false }
        end
        return requested, requested and "ground_sit_requested" or reason
    end
    if not groundSeatState(actor) then
        activeGroundActions[actor] = nil
        return true, "already_standing"
    end
    local requested, reason = invoke(actor, "setVariable", "forceGetUp", true)
    if requested and activeGroundActions[actor] then
        activeGroundActions[actor].leaving = true
    end
    return requested, requested and "ground_stand_requested" or reason
end

-- PlayerGetUpState.exit needs the original furniture object: it ejects the
-- body from a solid bed before clearing that reference. Clearing onbed or
-- the object early skips both the bed animation and that native ejection.
function BedExit.overlap(actor)
    local okay, square = invoke(actor, "getCurrentSquare")
    local utility = SC.GameplayUtil
    local x, y, z = position(actor)
    if x ~= nil and utility and type(utility.gridSquare) == "function" then
        -- Get-up root motion can update coordinates before the cached current
        -- square. Recover only the physical tile, never the previous mattress.
        square = utility.gridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    end
    if square == nil then return nil end
    local previous = BedExit.probes[actor]
    if previous and previous.square == square and nowMs() - previous.at < 1000 then
        if not previous.object then return nil end
        local present, current = invoke(previous.object, "getSquare")
        if present and current == square then return previous.object, square end
    end
    local probe = { square = square, at = nowMs() }
    BedExit.probes[actor] = probe
    local solidOk, solid = invoke(square, "isSolid")
    local transOk, trans = invoke(square, "isSolidTrans")
    if not (solidOk and solid == true or transOk and trans == true) then return nil end
    local listOk, objects = invoke(square, "getObjects")
    local sizeOk, size = invoke(objects, "size")
    if not listOk or not sizeOk then return nil end
    for index = 0, math.min(16, tonumber(size) or 0) - 1 do
        local _, object = invoke(objects, "get", index)
        local _, sprite = invoke(object, "getSprite")
        local _, grid = invoke(sprite, "getSpriteGrid")
        local _, name = invoke(sprite, "getName")
        local _, props = invoke(sprite, "getProperties")
        local _, custom = invoke(props, "get", "CustomName")
        local _, bedType = invoke(props, "get", "BedType")
        name, custom = string.lower(tostring(name or "")),
            string.lower(tostring(custom or "")):gsub("[%s_%-]", "")
        -- Bedding sheets also contain bedside furniture. A texture prefix
        -- alone must never turn a table into a bed-exit movement gate.
        if grid and bedType ~= nil and (name:find("furniture_bedding", 1, true)
            or custom:find("bed", 1, true) or custom == "cot"
            or custom:find("mattress", 1, true) or custom == "stretcher"
            or custom == "sleepingbag") then
            probe.object = object
            return object, square
        end
    end
    return nil
end

function BedExit.clearFootprint(actor, state)
    local object, square = BedExit.overlap(actor)
    -- Get-up may move over another segment or nearby furniture. The bed being
    -- left owns this exit; do not switch its footprint halfway through it.
    local bed = state.object or object
    if not bed then return true end
    local utility = SC.GameplayUtil
    if not utility or not SC.Actor or type(SC.Actor.recover) ~= "function"
        or type(utility.isClearActorSpawnSquare) ~= "function" then
        return false, "standing_from_bed_exit_blocked"
    end
    if nowMs() < (state.retryAt or 0) then return false, "standing_from_bed_exit_blocked" end
    state.retryAt = nowMs() + 1000
    local geometry = SC.BedGeometry
    local choices, geometric = {}, false
    if geometry and type(geometry.exitTargets) == "function" then
        local okay, targets, touching = pcall(geometry.exitTargets, bed, actor)
        if okay and type(targets) == "table" then
            if touching == false then return true end
            choices, geometric = targets, true
        end
    end
    if not geometric and not object then return true end
    -- Older providers without mattress geometry retain the conservative
    -- one-tile native collision check; missing APIs never widen the search.
    if not geometric then
        local x, y, z = utility.position(square)
        local _, room = invoke(square, "getRoom")
        if x == nil or y == nil then return false, "standing_from_bed_exit_blocked" end
        for _, offset in ipairs({ {-1,0}, {1,0}, {0,-1}, {0,1} }) do
            local target = utility.gridSquare(x + offset[1], y + offset[2], z or 0)
            local _, targetRoom = invoke(target, "getRoom")
            local edgeOk, blocked = invoke(square, "testCollideAdjacent", actor, offset[1], offset[2], 0)
            if target and targetRoom == room and edgeOk and blocked == false
                and utility.isClearActorSpawnSquare(target) == true then
                choices[#choices + 1] = target
            end
        end
        table.sort(choices, function(a, b) return utility.distance(actor, a) < utility.distance(actor, b) end)
    end
    for _, target in ipairs(choices) do
        -- One verified clear tile on the same floor and in the same room.
        -- Geometry may cross the other half of this exact mattress, never
        -- unrelated furniture. The original actor and inventory stay intact.
        local recovered
        if geometric and type(SC.Actor.recoverBedExit) == "function" then
            recovered = SC.Actor.recoverBedExit(actor, bed, target)
        else
            recovered = SC.Actor.recover(actor, target)
        end
        if recovered == true then
            BedExit.probes[actor] = nil
            if utility.sameSquare(actor, target) == true then
                if geometric then
                    local okay, _, touching = pcall(geometry.exitTargets, bed, actor)
                    if not okay or touching ~= false then return false, "standing_from_bed_exit_unverified" end
                end
                return true, "stepped_clear_of_bed"
            end
            return false, "standing_from_bed_exit_unverified"
        end
    end
    return false, "standing_from_bed_exit_blocked"
end

function BedExit.leave(actor, record)
    local _, dead = invoke(actor, "isDead")
    if dead == true then
        BedExit.pending[actor], BedExit.probes[actor] = nil, nil
        return true
    end
    local state = BedExit.pending[actor]
    local _, onBed = invoke(actor, "isOnBed")
    local _, context = invoke(actor, "getCurrentActionContextStateName")
    context = string.lower(tostring(context or ""))
    if not state then
        local object = record and record.pose == "bed" and record.fallbackGround ~= true and record.object
        if not object then
            local _, current = invoke(actor, "getSitOnFurnitureObject")
            if onBed == true or context == "onbed" then object = current end
        end
        local overlap
        if onBed ~= true and context ~= "onbed" then overlap = BedExit.overlap(actor) end
        if not object and onBed ~= true and context ~= "onbed" and not overlap then return true end
        state = { object = object or overlap, requestedAt = nowMs(),
            sawGetup = context == "getup", orphan = overlap ~= nil and not object }
        BedExit.pending[actor] = state
        if not state.orphan then
            actions.stopDirect(actor, { preservePosture = true })
            invoke(actor, "setVariable", "forceGetUp", true)
            return false, "standing_from_bed"
        end
    end
    if context == "getup" then state.sawGetup = true end
    local _, owner = invoke(actor, "getCompanionMovementOwner")
    if owner == "grapple" or owner == "traversal" or owner == "attack" or owner == "corpse_drag"
        or (owner == "reaction" and context ~= "getup") then return false, "standing_from_bed" end
    local elapsed = nowMs() - state.requestedAt
    local holding = onBed == true or context == "onbed" or context == "getup"
        or not state.orphan and not state.sawGetup and elapsed < 1250
    if holding and elapsed < (state.sawGetup and 8000 or 4000) then return false, "standing_from_bed" end
    -- Only the watchdog clears a stalled pose. Normal exits keep the bed
    -- object and onbed flag until PlayerGetUpState has finished with them.
    if holding then
        invoke(actor, "setVariable", "OnBedStarted", false)
        invoke(actor, "setOnBed", false)
        invoke(actor, "setbOnBed", false)
    end
    if method(actor, "setCollidable") then
        local restored = invoke(actor, "setCollidable", true)
        local readable, collidable = invoke(actor, "isCollidable")
        if not restored or readable and collidable ~= true then return false, "standing_from_bed" end
    end
    invoke(actor, "setIgnoreMovement", false)
    invoke(actor, "setBlockMovement", false)
    local cleared, reason = BedExit.clearFootprint(actor, state)
    if not cleared then return false, reason end
    if state.object then invoke(state.object, "setSatChair", false) end
    invoke(actor, "setSitOnFurnitureObject", nil)
    BedExit.pending[actor] = nil
    return true, reason or "stood_from_bed"
end

local function leaveSeating(actor, bedExitReason)
    if bedExitReason and SC.role("bedExitNotice") and type(SC.role("bedExitNotice").noteNativeBedExit) == "function" then
        SC.role("bedExitNotice").noteNativeBedExit(actor, bedExitReason)
    end
    local bedRecord = activeBedActions[actor]
    if bedRecord and cancelSeatingRecord then cancelSeatingRecord(actor, bedRecord, true) end
    activeBedActions[actor] = nil
    -- A bed or cot taken in the furniture pose stands through the chair's getup.
    -- Releasing its seat or furniture object first drops the companion to
    -- the floor before the stand-up clip plays.
    local restObject = bedRecord and bedRecord.pose == "furniture"
        and bedRecord.object or nil
    if restObject == nil then
        local standing, reason = BedExit.leave(actor, bedRecord)
        if not standing then return false, reason end
    end
    local standing, reason = leaveFurniture(actor, restObject)
    if not standing then return false, reason end
    if groundSeatState(actor) then
        local requested, standReason = requestGroundSeat(actor, false)
        if not requested then return false, standReason end
        -- The animation graph clears isSitOnGround asynchronously. Refuse the
        -- requested gameplay action this tick so it is retried only after the
        -- native character is actually standing.
        return false, "standing_from_ground"
    end
    local report = BedExit.reports[actor]
    if report then
        BedExit.reports[actor] = nil
        print(report)
    end
    return true, reason
end

local function targetOf(intent)
    return intent.nextSquare or intent.targetSquare or intent.targetPosition
end

local function vectorFor(actor, intent)
    local dx = tonumber(intent.dx)
    local dy = tonumber(intent.dy)
    if finite(dx) and finite(dy) then
        return dx, dy
    end

    local ax, ay = position(actor)
    if ax == nil then
        return nil, nil, "actor position is unavailable"
    end

    local destination = targetOf(intent)
    if destination ~= nil then
        local tx, ty = position(destination)
        if tx == nil then
            return nil, nil, "target square position is unavailable"
        end
        return tx + 0.5 - ax, ty + 0.5 - ay
    end

    local away = intent.awayFrom
    if away ~= nil then
        local tx, ty = position(away)
        if tx == nil then
            return nil, nil, "avoidance target position is unavailable"
        end
        dx = ax - tx
        dy = ay - ty
        if intent.lateral == true then
            dx, dy = -dy, dx
        end
        return dx, dy
    end

    if finite(intent.x) and finite(intent.y) then
        return tonumber(intent.x) - ax, tonumber(intent.y) - ay
    end
    return nil, nil, "movement intent has no direction or target"
end

function actions.inspectMovementBlocker(actor)
    local utility = SC.GameplayUtil
    if type(utility) == "table" and type(utility.movementStateBlocker) == "function" then
        return utility.movementStateBlocker(actor)
    end
    local knockedOk, knocked = invoke(actor, "isKnockedDown")
    if knockedOk and knocked == true then return "knocked_down" end
    local climbingOk, climbing = invoke(actor, "isCompanionTraversalActive")
    if not climbingOk then climbingOk, climbing = invoke(actor, "isClimbing") end
    if climbingOk and climbing == true then return "climbing" end
    local blockedOk, blocked = invoke(actor, "isBlockMovement")
    if blockedOk and blocked == true then return "movement_locked" end
    return nil
end

local function movementReady(actor, mode, intent)
    local blocker = actions.inspectMovementBlocker(actor)
    local serviceWalk = SC.NativeCombatActions.permitsServiceWalk(actor, mode, intent)
    if blocker and not (serviceWalk
        and (blocker == "unfinished_action" or blocker == "action_animation_state")) then
        return false, "actor_state_blocked:" .. tostring(blocker)
    end
    return true
end

local function publicField(object, name)
    if object == nil then return false, nil end
    local ok, value = pcall(function() return object[name] end)
    if not ok then return false, nil end
    return true, value
end

-- Read-only engine path state used by the Lua planner.  PathFindBehavior2 can
-- legitimately spend several updates waiting for PolygonalMap2, turning to an
-- obstacle, or handing movement to a climb/open animation.  Those states are
-- progress even when the actor's world position has not changed yet.
function actions.pathTelemetry(actor)
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    if not behaviorOk or behavior == nil then return { available = false } end
    local telemetry = { available = true, behavior = behavior }
    local methods = {
        shouldBeMoving = "shouldBeMoving",
        hasStartedMoving = "hasStartedMoving",
        turningToObstacle = "isTurningToObstacle",
        movingUsingPathFind = "isMovingUsingPathFind",
        allowTurnAnimation = "allowTurnAnimation",
        strafing = "isStrafing",
    }
    for key, name in pairs(methods) do
        local ok, value = invoke(behavior, name)
        if ok then telemetry[key] = value == true end
    end
    local fieldOk, field = publicField(behavior, "pathNextIsSet")
    if fieldOk then telemetry.pathNextIsSet = field == true end
    fieldOk, field = publicField(behavior, "pathNextX")
    if fieldOk and finite(field) then telemetry.pathNextX = tonumber(field) end
    fieldOk, field = publicField(behavior, "pathNextY")
    if fieldOk and finite(field) then telemetry.pathNextY = tonumber(field) end
    telemetry.active = telemetry.movingUsingPathFind == true
        or telemetry.turningToObstacle == true
        or (telemetry.movingUsingPathFind == nil and telemetry.shouldBeMoving == true)
    telemetry.pending = telemetry.active == true
        and telemetry.hasStartedMoving == false
    local statusOk, status = invoke(actor, "getCompanionPathStatus")
    if statusOk and (status == "none" or status == "pending" or status == "ready"
        or status == "moving" or status == "stopping") then
        -- Native ownership and visible motion differ while waiting for a route
        -- and while draining its final animation frame.
        telemetry.status = status
        telemetry.active = status ~= "none"
        telemetry.pending = status == "pending"
        telemetry.moving = status == "moving"
        telemetry.stopping = status == "stopping"
    end
    return telemetry
end

local function flattenTargets(targets)
    local locations, firstX, firstY, firstZ = {}, nil, nil, nil
    local seen = {}
    for _, target in ipairs(type(targets) == "table" and targets or {}) do
        local x, y, z = position(target)
        if x ~= nil then
            x, y, z = math.floor(x) + 0.5, math.floor(y) + 0.5, math.floor(z or 0)
            local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z)
            if not seen[key] then
                seen[key] = true
                locations[#locations + 1] = x
                locations[#locations + 1] = y
                locations[#locations + 1] = z
                if firstX == nil then firstX, firstY, firstZ = x, y, z end
            end
        end
    end
    return locations, firstX, firstY, firstZ
end

-- The owned native actor exposes a narrow wrapper that pairs
-- PathFindBehavior2.pathToNearestTable() with the same player path-state setup
-- used by pathToLocationF().  External Workshop providers may not expose it;
-- callers must retain a normal single-target fallback.
function actions.pathToNearest(actor, targets, mode)
    local ready, readyReason = movementReady(actor)
    if not ready then return false, readyReason end
    local locations, firstX, firstY, firstZ = flattenTargets(targets)
    if #locations < 3 then return false, "nearest path has no valid targets" end
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    if not behaviorOk or behavior == nil then
        return false, "native path behavior is unavailable"
    end
    setTacticalMovement(actor, false, 0, 0)
    local weaponReady, weaponReason = setWeaponReady(actor, false)
    if not weaponReady then return false, weaponReason end
    invoke(actor, "setRunning", mode == "run" or mode == "jog")
    invoke(actor, "setSprinting", false)
    invoke(actor, "setSneaking", mode == "sneak")
    local started, reason = invoke(actor, "bridgePathToNearest",
        locations, firstX, firstY, firstZ)
    if not started or reason ~= true then
        return false, started and "native nearest path request was rejected" or reason
    end
    local telemetry = actions.pathTelemetry(actor)
    if telemetry.available and telemetry.active == false then
        -- bridgePathToNearest already mutated native locomotion.  Roll back the
        -- complete owned state, not just PathFindBehavior2's route.
        actions.stopDirect(actor, { preservePosture = true })
        return false, "native nearest path request did not become active"
    end
    return true, "nearest_path_started"
end

-- Decide whether a native path/face target must be centred on its tile (review
-- 3.4). A tile/square reports integer corner coords and needs +0.5; a world
-- position is already exact and must never be shifted. An explicit
-- intent.targetKind = "square" | "world" is authoritative; otherwise the caller's
-- own inference (whether the resolved target is the world-position field) decides,
-- so existing callers keep their current behaviour.
local function centerTargetOnTile(intent, inferredDefault)
    local kind = type(intent) == "table" and intent.targetKind or nil
    if kind == "square" then return true end
    if kind == "world" then return false end
    return inferredDefault == true
end
actions._centerTargetOnTileForTests = centerTargetOnTile

local function directPath(actor, target, mode, intent)
    local stateReady, stateReason = movementReady(actor)
    if not stateReady then return false, stateReason end
    local x, y, z = position(target)
    if x == nil then
        return false, "path target position is unavailable"
    end
    -- Center on the tile unless the resolved target is an exact world position
    -- (a fractional world coord must not be pushed half a tile off). targetOf()
    -- returns intent.targetPosition only when no square field was set, so a square
    -- target still centers exactly as before.
    local worldTarget = type(intent) == "table" and intent.targetPosition ~= nil
        and target == intent.targetPosition
    if centerTargetOnTile(intent, not worldTarget) then
        x = x + 0.5
        y = y + 0.5
    end
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    if not behaviorOk or behavior == nil then
        return false, "native path behavior is unavailable"
    end
    -- Engine paths may turn at doors, vegetation and stairs. Do not hold a
    -- stale strafe vector while PathFindBehavior2 owns those turns.
    setTacticalMovement(actor, false, 0, 0)
    local ready, readyReason = setWeaponReady(actor, false)
    if not ready then return false, readyReason end
    invoke(actor, "setRunning", mode == "run")
    invoke(actor, "setSprinting", false)
    invoke(actor, "setSneaking", mode == "sneak")
    local retainedOk, retained = invoke(behavior, "isTargetLocation", x, y, z)
    local activeOk, active = invoke(behavior, "shouldBeMoving")
    if type(intent) == "table" and intent.action == "steer" then
        -- PFB can retain coordinates and report shouldBeMoving after a stop.
        -- The bridge owns the definitive lifecycle of a steered stair path.
        local statusOk, status = invoke(actor, "getCompanionPathStatus")
        if statusOk and type(status) == "string" then
            activeOk, active = true, status ~= "none"
        end
    end
    if retainedOk and retained == true and activeOk and active == true then
        return true, "path_continues"
    end
    -- Use the character entry point, not PathFindBehavior2 directly. Vanilla
    -- pathToLocationF also selects bPathfind/direct movement and updates the
    -- same locomotion state that the player animation graph consumes.
    local started, reason = invoke(actor, "pathToLocationF", x, y, z)
    if not started then
        return false, reason
    end
    local verified, matches = invoke(behavior, "isTargetLocation", x, y, z)
    if not verified or matches ~= true then
        -- The native entry point has already selected path locomotion and may
        -- have changed posture/speed.  Structured cleanup is required here.
        actions.stopDirect(actor, { preservePosture = true })
        return false, "native path request did not retain its target"
    end
    return true, "path_started"
end

-- Manual player-track movement translates the actor directly after the native
-- animation update. Starting that translation during a sharp rendered turn
-- makes the feet continue along the old facing for a frame or two. Let the
-- stock player turn animation own sharp changes first; straight and shallow
-- bends still start in the same pulse.
local function prepareForwardTurn(actor, actorX, actorY, nx, ny, tactical, intent,
        remaining)
    if tactical or type(intent) == "table" and (intent.allowMovingTurn == true
        or intent.urgent == true or intent.survivalCritical == true) then
        forwardTurns[actor] = nil
        return nil
    end
    -- A final fractional step must never wait for a turn. Within a fraction of
    -- a tile the direction vector is dominated by numerical noise, so the
    -- facing test below fails on almost every tick and the actor turns instead
    -- of stepping. That is the Bob_IdleTurn90L loop seen in the 0.23.0
    -- playtest: a companion stalled 0.036 tiles short of its goal square for
    -- 1500 frames until the scavenge approach timed out, while following --
    -- which has a generous arrival tolerance and a moving goal -- looked fine.
    -- Facing is still applied by the caller immediately after this returns; all
    -- that is skipped is waiting for the turn animation to finish.
    local skipDistance = SC.Config.get("movementTurnSkipDistance")
    if finite(remaining) and remaining <= skipDistance then forwardTurns[actor] = nil return nil end
    -- A follower keeps walking through a turn already underway; only a change
    -- sharper than the continuous threshold below stops it. Stopping for every
    -- native turn made followers run, stop and run again.
    -- Cruising: a follow, or a walk across a room to a container. Both keep
    -- walking through a turn; only a tactical reposition stops for one.
    local continuous = type(intent) == "table"
        and (intent.continuousFollow == true or intent.continuousApproach == true)
    local turningOk, turning = invoke(actor, "isTurning")

    local forwardXOk, forwardX = invoke(actor, "getForwardDirectionX")
    local forwardYOk, forwardY = invoke(actor, "getForwardDirectionY")
    if not forwardXOk or not forwardYOk or not finite(forwardX) or not finite(forwardY) then
        return nil
    end
    local forwardLength = math.sqrt(forwardX * forwardX + forwardY * forwardY)
    if forwardLength <= 0.000001 then return nil end
    local facingDot = (forwardX * nx + forwardY * ny) / forwardLength
    local thresholdKey = continuous
        and "movementContinuousTurnBeforeMoveDot" or "movementTurnBeforeMoveDot"
    local threshold = SC.Config.get(thresholdKey)
    threshold = math.max(-1, math.min(1, threshold))
    local modelOk, model = invoke(actor, "hasAnimationPlayer")
    local angleOk, angle = invoke(actor, "getAnimAngle")
    local bodyKnown = modelOk and model == true and angleOk and finite(angle)
    local bodyDot = bodyKnown and math.cos(math.rad(angle)) * nx
        + math.sin(math.rad(angle)) * ny or facingDot
    if continuous and facingDot >= threshold or not continuous and bodyDot >= threshold
        and (bodyKnown or not turningOk or turning ~= true) then
        forwardTurns[actor] = nil
        return nil
    end

    local current = nowMs()
    local pending = forwardTurns[actor]
    if pending and pending.x * nx + pending.y * ny < 0.985 then pending = nil end
    if pending and (pending.failed or current - pending.at >= (SC.Config.get("movementTurnMaxWaitMs"))) then
        pending.failed = true
        forwardTurns[actor] = pending
        return false, "movement_turn_timeout"
    end

    -- setMoving(false) cancels a retained vector from the previous segment.
    -- Without it that vector keeps translating the actor during the new turn.
    invoke(actor, "setMoving", false)
    invoke(actor, "setRunning", false)
    invoke(actor, "setSprinting", false)
    if not pending then
        -- Reissuing the stock turn on every decision restarts its animation.
        -- Retain one request and its deadline while the real body catches up.
        if facingDot < threshold or not turningOk or turning ~= true then
            local requested, accepted = invoke(actor, "faceLocationF", actorX + nx * 2, actorY + ny * 2)
            if not requested or accepted ~= true then return false, "movement_turn_rejected" end
        end
        forwardTurns[actor] = { x = nx, y = ny, at = current }
    end
    -- faceLocationF may retain only the coarse native direction. Supply the
    -- exact logical target too; rendered alignment, rather than that input
    -- vector alone, decides when this turn is ready for translation.
    invoke(actor, "setForwardDirection", nx, ny)
    return true, "turning_for_movement"
end
actions._prepareForwardTurnForTests = prepareForwardTurn

local function directMove(actor, mode, dx, dy, intent)
    local lengthSquared = dx * dx + dy * dy
    if lengthSquared < 0.000001 then
        actions.stopDirect(actor)
        return true, "already_at_target"
    end

    local length = math.sqrt(lengthSquared)
    local nx = dx / length
    local ny = dy / length
    local tacticalCorner = type(intent) == "table" and intent.tacticalCorner == true
    local effectiveMode = tacticalCorner and "sneak" or mode
    local distance = SC.Config.get(effectiveMode .. "Distance")
    if not finite(distance) or distance <= 0 then
        return false, "movement distance is invalid"
    end
    local distanceScale = type(intent) == "table"
        and tonumber(intent.movementDistanceScale) or nil
    if finite(distanceScale) then
        distance = distance * math.max(0.25, math.min(1, distanceScale))
    end

    local x, y, z = position(actor)
    if x == nil then
        return false, "actor position is unavailable"
    end
    local endpointX, endpointY, endpointZ, arrivalTolerance, targetTtlMs
    if intent.doorwayAlignment == true or intent.fenceAlignment == true
        or intent.movementTarget == true then
        endpointX, endpointY, endpointZ = position(intent.targetPosition)
        if not finite(endpointX) or not finite(endpointY) or not finite(endpointZ)
            or math.floor(endpointZ) ~= math.floor(z) then
            actions.stopDirect(actor)
            return false, "manual_movement_target_invalid"
        end
        arrivalTolerance = tonumber(intent.movementArrivalTolerance) or 0.06
        targetTtlMs = tonumber(intent.movementTargetTtlMs) or 750
    elseif finite(tonumber(intent.combatMinimumDistance)) then
        local tx, ty, tz = position(intent.target)
        if not finite(tx) or not finite(ty) or not finite(tz)
            or math.floor(tz) ~= math.floor(z) then
            actions.stopDirect(actor)
            return false, "combat_movement_target_invalid"
        end
        local minimum = math.max(0, tonumber(intent.combatMinimumDistance))
        local gap = math.sqrt((tx - x) ^ 2 + (ty - y) ^ 2) - minimum
        if gap <= 0.01 then
            local stopped
            if type(actions.holdCombatPosition) == "function" then
                stopped = actions.holdCombatPosition(actor)
            else
                stopped = actions.stopDirect(actor, { preservePosture = true })
            end
            if stopped ~= true then return false, "combat_position_hold_failed" end
            local ready, readyReason = setWeaponReady(actor, true, intent.target)
            return ready == true, ready and "combat_spacing_reached" or readyReason
        end
        -- Preserve the collision-checked steering direction. A target endpoint
        -- at the zombie itself would undo a lateral detour chosen by navigation.
        -- Travelling no farther than the remaining range gap is safe in any
        -- direction and cannot carry the actor inside the requested range.
        local travel = math.min(gap, SC.Config.get("combatSteeringProbeDistance"))
        endpointX, endpointY, endpointZ = x + nx * travel, y + ny * travel, z
        arrivalTolerance, targetTtlMs = math.min(0.02, travel * 0.25), 250
    end
    if endpointX ~= nil then
        if not finite(arrivalTolerance) or not finite(targetTtlMs) then
            actions.stopDirect(actor)
            return false, "manual_movement_bounds_invalid"
        end
        arrivalTolerance = math.max(0.001, math.min(0.15, arrivalTolerance))
        targetTtlMs = math.floor(math.max(1, math.min(1000, targetTtlMs)))
    end
    local toX, toY = x + nx * distance, y + ny * distance
    local stateReady, stateReason = movementReady(actor, mode, intent)
    if not stateReady then return false, stateReason end
    local collisionOk, movementClear = invoke(
        actor, "isCompanionMovementClear", toX, toY, z)
    if not collisionOk then
        return false, "native_continuous_collision_probe_unavailable"
    end
    if movementClear ~= true then
        return false, "continuous_collision_blocked"
    end

    -- Vanilla's BwdDrag grapple walks backward while the survivor faces the
    -- body. Facing along travel makes the corpse appear to be pushed ahead.
    local draggingBody = type(intent) == "table" and intent.draggingBody == true
    local facingX, facingY = draggingBody and -nx or nx,
        draggingBody and -ny or ny
    local facingTarget = type(intent) == "table" and intent.facingTarget or nil
    if facingTarget == nil and type(intent) == "table" and intent.keepFacing == true then
        facingTarget = intent.target or intent.awayFrom
    end
    if facingTarget == nil and type(intent) == "table" and intent.weaponReady == true then
        facingTarget = intent.observationTarget or intent.nextSquare or intent.targetSquare
    end
    if facingTarget ~= nil and not draggingBody then
        local targetX, targetY = position(facingTarget)
        if targetX ~= nil then
            local lookX, lookY = targetX - x, targetY - y
            local lookLength = math.sqrt(lookX * lookX + lookY * lookY)
            if lookLength > 0.000001 then facingX, facingY = lookX / lookLength, lookY / lookLength end
        end
    end

    -- The stock directional strafe blend must drive the animation whenever the
    -- actor travels off its facing axis (strafing, backpedaling, kiting). The real
    -- condition is simply that facing differs from the travel direction; relying on
    -- a caller to flag it left off-axis moves playing the forward walk/run cycle
    -- while the body slid backward or sideways -- the moonwalk. Detect the angle
    -- directly (facing == travel gives dot 1; only an overridden facing can differ),
    -- and keep the explicit flags for the aligned-advance-with-weapon-ready case.
    local facingDot = facingX * nx + facingY * ny
    local tactical = not draggingBody and type(intent) == "table" and (facingDot < 0.985
        or (facingTarget ~= nil and (intent.tacticalStrafe == true
            or intent.tacticalStair == true or intent.tacticalRetreat == true
            or intent.keepFacing == true or intent.weaponReady == true)))
    local ready, readyReason = setWeaponReady(actor, intent.weaponReady == true, facingTarget)
    if not ready then return false, readyReason end
    if tactical then
        -- Tactical locomotion owns its look direction even without a weapon.
        -- Lowering a weapon must not leave the per-frame native actor without
        -- the moving target that this same step asks it to keep facing.
        if facingTarget and method(facingTarget, "getCurrentSquare") ~= nil then
            local retained, failure = invoke(actor, "setCompanionAimTarget", facingTarget)
            if not retained then return false, failure end
        end
        -- Convert the world-space translation into the stock player's local
        -- strafe blend axes. Negative Y selects backward walking; X selects a
        -- lateral or diagonal step while the upper body faces the threat.
        local localX = nx * -facingY + ny * facingX
        local localY = nx * facingX + ny * facingY
        local tacticalSet, tacticalReason = setTacticalMovement(
            actor, true, localX, localY)
        if tacticalSet == false then return false, tacticalReason end
    else
        setTacticalMovement(actor, false, 0, 0)
    end
    -- Never let PathFindBehavior2 and manual MoveForward own the same frame.
    -- Their competing vectors cause sliding and frozen-foot moonwalking.
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    if behaviorOk and behavior ~= nil then invoke(behavior, "cancel") end
    local waitingForTurn, turnReason = prepareForwardTurn(
        actor, x, y, nx, ny, tactical or draggingBody, intent, length)
    if waitingForTurn ~= nil then return waitingForTurn, turnReason end
    invoke(actor, "setForwardDirection", facingX, facingY)
    invoke(actor, "setRunning", mode == "run" and not tactical and intent.weaponReady ~= true)
    invoke(actor, "setSprinting", false)
    invoke(actor, "setSneaking", effectiveMode == "sneak")
    invoke(actor, "setMoving", true)
    local moved, reason = invoke(actor, "MoveForward", distance, nx, ny,
        SC.Config.get("movementSoundDelta"))
    if not moved then
        actions.stopDirect(actor)
        return false, reason
    end
    if endpointX ~= nil then
        local bounded, accepted = invoke(actor, "setCompanionMovementTarget",
            endpointX, endpointY, endpointZ, arrivalTolerance, targetTtlMs)
        if not bounded or accepted ~= true then
            actions.stopDirect(actor)
            return false, "native_bounded_movement_rejected"
        end
    end
    -- MoveForward owns the translation vector. Reapply the observation vector
    -- afterwards so a corner step is a true sidestep rather than a blind turn.
    if draggingBody or tactical and facingTarget ~= nil then
        invoke(actor, "setForwardDirection", facingX, facingY)
    end

    local movingOk, moving = invoke(actor, "isMoving")
    local newX, newY = position(actor)
    local changed = newX ~= nil and (math.abs(newX - x) > 0.000001 or math.abs(newY - y) > 0.000001)
    if not changed and (not movingOk or moving ~= true) then
        actions.stopDirect(actor)
        return false, "native movement did not start"
    end
    return true, "moving"
end

-- PathFindBehavior2 owns door alignment, but its travel bearing can turn a
-- BwdDrag survivor toward the destination. Restore the backward grapple
-- bearing on each retained native-path update as well as manual open steps.
function actions.faceDraggedCorpse(actor, target)
    if not actions.isDraggingCorpse(actor) then return false end
    local ax, ay = position(actor)
    local tx, ty = position(target)
    if ax == nil or tx == nil then return false end
    local dx, dy = tx - ax, ty - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length <= 0.001 then return false end
    local changed = invoke(actor, "setForwardDirection", -dx / length, -dy / length)
    return changed == true
end

local function useProvider(provider, operation, ...)
    if type(provider) ~= "table" or type(provider[operation]) ~= "function" then
        return nil, "provider operation is unavailable: " .. tostring(operation)
    end
    local values = SC.Call.pack(pcall(provider[operation], provider, ...))
    if not values[1] then
        return false, tostring(values[2])
    end
    if values[2] ~= true then
        return false, values[3] or "native operation did not start"
    end
    return true, values[3]
end

SC.NativeTraversalActions.configure({
    invoke = invoke,
    useProvider = useProvider,
    stopDirect = function(actor) return actions.stopDirect(actor) end,
})
SC.NativeVisualActions.configure({
    invoke = invoke,
    nowMs = nowMs,
    useProvider = useProvider,
    setWeaponReady = setWeaponReady,
    position = position,
    finite = finite,
    centerTargetOnTile = centerTargetOnTile,
    stopDirect = function(actor, options) return actions.stopDirect(actor, options) end,
    humanEmotes = humanEmotes,
    emoteAliases = emoteAliases,
})

local fitnessExercises = { pushups = true, situp = true, burpees = true, squats = true }

-- Leave the stock fitness state the way ISFitnessAction does in single
-- player: end the loop and mark the exercise finished. forceStop does not
-- always reach the Lua stop callback, so cancellation calls this as well.
local function endFitnessPose(timedAction)
    if type(timedAction) ~= "table" or timedAction.fitness ~= true
        or timedAction.scFitnessEnded == true then return end
    timedAction.scFitnessEnded = true
    local character = timedAction.character
    invoke(character, "setVariable", "ExerciseStarted", false)
    invoke(character, "setVariable", "ExerciseEnded", true)
    invoke(character, "SetVariable", "FitnessFinished", "true")
end

-- The sounds the vanilla timed action makes for the same pose. The stand-in
-- action carries none of its own, so washing, reading, bandaging and
-- rummaging would otherwise be silent. Stock sounds only; they are heard,
-- not noise that draws zombies.
local function playActionSound(character, name)
    if type(name) ~= "string" or name == "" then return nil end
    local ok, handle = invoke(character, "playSound", name)
    return ok and handle ~= nil and handle ~= 0 and handle or nil
end

local function itemTypeOf(item)
    local ok, itemType = invoke(item, "getType")
    return ok and tostring(itemType or "") or ""
end

-- ISReadABook tells books from magazines by the item type.
local function isBook(item)
    return string.match(itemTypeOf(item), "Book") ~= nil
end

-- ISWashClothing cleans bandages and rags with a different sound.
local function isRag(item)
    local name = string.lower(itemTypeOf(item))
    return string.find(name, "bandage", 1, true) ~= nil
        or string.find(name, "rippedsheets", 1, true) ~= nil
        or string.find(name, "strips", 1, true) ~= nil
end

local function containerSound(container, getter)
    local ok, name = invoke(container, getter)
    return ok and type(name) == "string" and name ~= "" and name or nil
end

local function startActionSounds(timedAction)
    local character = timedAction.character
    local name = timedAction.actionName
    if name == "read" then
        playActionSound(character, isBook(timedAction.soundItem) and "OpenBook" or "OpenMagazine")
        return
    end
    if name == "write_diary" then
        playActionSound(character, "OpenBook")
        return
    end
    if name == "loot_container" and timedAction.soundContainer ~= nil then
        playActionSound(character, containerSound(timedAction.soundContainer, "getOpenSound"))
    end
    local sound = timedAction.sound
    if name == "wash_equipment" and isRag(timedAction.soundItem) then sound = "FirstAidCleanRag" end
    timedAction.scSound = playActionSound(character, sound)
end

-- Stop the running sound once, on completion, stop or cancellation (forceStop
-- does not always reach the Lua callbacks), then play the closing sound.
local function endActionSounds(timedAction, completed)
    if type(timedAction) ~= "table" or timedAction.scSoundsEnded == true then return end
    timedAction.scSoundsEnded = true
    local character = timedAction.character
    if timedAction.scSound ~= nil then
        invoke(character, "stopOrTriggerSound", timedAction.scSound)
        timedAction.scSound = nil
    end
    local name = timedAction.actionName
    if timedAction.scSoundsStarted ~= true then return end
    if name == "read" then
        playActionSound(character, isBook(timedAction.soundItem) and "CloseBook" or "CloseMagazine")
    elseif name == "write_diary" then
        playActionSound(character, "CloseBook")
    elseif name == "loot_container" and timedAction.soundContainer ~= nil then
        playActionSound(character, containerSound(timedAction.soundContainer, "getCloseSound"))
    elseif name == "wear_clothing" and completed and timedAction.soundItem ~= nil then
        local ok, equip = invoke(timedAction.soundItem, "getEquipSound")
        if ok then playActionSound(character, equip) end
    end
end

local function visualActionClass()
    if VisualTimedAction ~= nil then
        return VisualTimedAction
    end
    if type(ISBaseTimedAction) ~= "table" or type(ISBaseTimedAction.derive) ~= "function" then
        return nil
    end

    local class = ISBaseTimedAction:derive("SCVerifiedVisualTimedAction")

    function class:isValid()
        if self.character == nil then return false end
        local deadOk, dead = invoke(self.character, "isDead")
        return not deadOk or dead ~= true
    end

    -- Only the idle state has a transition into the fitness state. Wait for it
    -- briefly, as ISFitnessAction does, then start regardless.
    function class:waitToStart()
        if self.lootFacingTarget then
            local facing = SC.NativeVisualActions.faceLootContainer(
                self.character, self.lootFacingTarget, true)
            if facing == true then return false end
            self.scWaitTicks = (self.scWaitTicks or 0) + 1
            if facing == nil or self.scWaitTicks > 90 then
                self.scLootFacingFailed = true
                self:forceStop()
            end
            return true
        end
        if not self.fitness then return false end
        self.scWaitTicks = (self.scWaitTicks or 0) + 1
        if self.scWaitTicks > 90 then return false end
        local ok, idle = pcall(function()
            return self.character:isCurrentState(IdleState.instance())
        end)
        return ok and idle == false
    end

    function class:start()
        if self.lootFacingTarget and (self.scLootFacingFailed
            or not SC.NativeVisualActions.faceLootContainer(self.character, self.lootFacingTarget, true)) then
            self:forceStop()
            return
        end
        if self.fitness then
            self:setOverrideHandModels(nil, nil)
            invoke(self.character, "setVariable", "FitnessStruggle", self.struggle == true)
            invoke(self.character, "setVariable", "ExerciseType", self.exercise)
            invoke(self.character, "reportEvent", "EventFitness")
            invoke(self.character, "clearVariable", "ExerciseStarted")
            invoke(self.character, "clearVariable", "ExerciseEnded")
            invoke(self.character, "reportEvent", "EventUpdateFitness")
            return
        end
        local animation = self.animation
        if self.animationEnum then
            local resolved, enumValue = pcall(function()
                return CharacterActionAnims[self.animation]
            end)
            animation = resolved and enumValue or nil
        end
        if animation == nil then
            self.scAnimationMissing = true
            self:forceStop()
            return
        end
        self:setActionAnim(animation)
        if self.lootPosition ~= nil then
            self:setAnimVariable("LootPosition", self.lootPosition)
        end
        if self.wearLocation ~= nil then
            local animation = type(WearClothingAnimations) == "table"
                and WearClothingAnimations[self.wearLocation] or ""
            self:setAnimVariable("WearClothingLocation", animation or "")
        end
        if self.readType ~= nil then self:setAnimVariable("ReadType", self.readType) end
        if self.bandageType ~= nil then self:setAnimVariable("BandageType", self.bandageType) end
        if self.primaryItem ~= nil or self.secondaryItem ~= nil then
            self:setOverrideHandModels(self.primaryItem, self.secondaryItem)
        else
            self:setOverrideHandModels(nil, nil)
        end
        if self.event ~= nil then
            invoke(self.character, "reportEvent", self.event)
        end
        if self.reading then invoke(self.character, "setReading", true) end
        self.scSoundsStarted = true
        startActionSounds(self)
    end

    function class:update()
        if self.lootFacingTarget then
            SC.NativeVisualActions.faceLootContainer(self.character, self.lootFacingTarget, false)
        elseif self.faceTarget ~= nil and self.faceTarget ~= self.character then
            invoke(self.character, "faceThisObject", self.faceTarget)
        end
    end

    -- The read animation reports its page turns, as it does for ISReadABook.
    function class:animEvent(event, parameter)
        if event ~= "PageFlip" or self.actionName ~= "read" then return end
        if type(getGameSpeed) == "function" and getGameSpeed() ~= 1 then return end
        playActionSound(self.character, isBook(self.soundItem) and "PageFlipBook" or "PageFlipMagazine")
    end

    function class:stop()
        self.scStopped = true
        endActionSounds(self, false)
        endFitnessPose(self)
        if self.reading then invoke(self.character, "setReading", false) end
        ISBaseTimedAction.stop(self)
    end

    function class:perform()
        self.scCompleted = true
        endActionSounds(self, true)
        endFitnessPose(self)
        if self.reading then invoke(self.character, "setReading", false) end
        if not self.apiPose and SC.InventoryIndex and type(SC.InventoryIndex.touch) == "function" then
            SC.InventoryIndex.touch(self.character)
        end
        ISBaseTimedAction.perform(self)
    end

    function class:new(character, actionName, spec, intent)
        local value = ISBaseTimedAction.new(self, character)
        value.actionName = actionName
        value.apiPose = spec.apiPose
        value.animation = spec.animation
        value.animationEnum = spec.animationEnum == true
        value.event = spec.event
        value.lootPosition = spec.lootPosition
        if actionName == "loot_container" then
            value.lootFacingTarget = SC.NativeVisualActions.lootFacingTarget(
                character, intent.container, intent.object, intent.floorSort and intent.worldItem)
            if intent.lootPosition ~= nil then
                value.lootPosition = tostring(intent.lootPosition)
            elseif intent.container ~= nil then
                local positionOk, containerPosition = invoke(intent.container, "getContainerPosition")
                if positionOk and containerPosition ~= nil and tostring(containerPosition) ~= "" then
                    value.lootPosition = tostring(containerPosition)
                end
                local typeOk, containerType = invoke(intent.container, "getType")
                local loweredType = typeOk and string.lower(tostring(containerType or "")) or ""
                if loweredType == "freezer" then
                    local freezerOk, freezerPosition = invoke(intent.container, "getFreezerPosition")
                    if freezerOk and freezerPosition ~= nil and tostring(freezerPosition) ~= "" then
                        value.lootPosition = tostring(freezerPosition)
                    end
                end
                local parentOk, parent = invoke(intent.container, "getParent")
                local corpse = false
                if parentOk and parent ~= nil and type(instanceof) == "function" then
                    local classOk, isCorpse = pcall(instanceof, parent, "IsoDeadBody")
                    corpse = classOk and isCorpse == true
                end
                local itemOk, containingItem = invoke(intent.container, "getContainingItem")
                local worldItemOk, worldItem = invoke(containingItem, "getWorldItem")
                if loweredType == "floor" or corpse
                    or (itemOk and worldItemOk and worldItem ~= nil) then
                    value.lootPosition = "Low"
                end
            end
        end
        value.wearLocation = actionName == "wear_clothing" and intent.wearLocation or nil
        if actionName == "wear_clothing" and value.wearLocation == nil and intent.item ~= nil then
            local clothingOk, clothing = invoke(intent.item, "IsClothing")
            local locationOk, location
            if clothingOk and clothing == true then
                locationOk, location = invoke(intent.item, "getBodyLocation")
            else
                locationOk, location = invoke(intent.item, "canBeEquipped")
            end
            if locationOk then value.wearLocation = location end
        end
        if actionName == "read" then
            local typeOk, readType = invoke(intent.item, "getReadType")
            value.readType = typeOk and tostring(readType or "book") or "book"
            value.reading = true
        elseif actionName == "write_diary" or spec.readType then
            value.readType = spec.readType or "book"
            value.reading = true
        end
        if actionName == "kneel_treat" or actionName == "replace_bandage"
            or actionName == "apply_splint" then
            -- Vanilla ISApplyBandage and ISSplint reach toward another patient
            -- with Loot/Mid. Bandage is the actor's self-care pose and visibly
            -- dresses the helper's own body when used for a rescue.
            local treatingOther = intent.patient ~= nil and intent.patient ~= character
            value.faceTarget = treatingOther and intent.patient or nil
            if treatingOther and actionName ~= "apply_splint" then
                value.animation = "Loot"
                value.animationEnum = false
                value.event = "EventLootItem"
                value.lootPosition = "Mid"
            elseif not treatingOther and actionName ~= "apply_splint" then
                if type(ISHealthPanel) == "table" and type(ISHealthPanel.getBandageType) == "function"
                    and intent.bodyPart ~= nil then
                    local ok, bandageType = pcall(ISHealthPanel.getBandageType, intent.bodyPart)
                    if ok then value.bandageType = bandageType end
                end
                value.bandageType = value.bandageType or "LeftLeg"
            end
        end
        if actionName == "study_corpse" or actionName == "pay_respects"
            or actionName == "pee_stand" or actionName == "pee_hip"
            or actionName == "pee_free" or actionName == "shower" then
            value.faceTarget = intent.object
        end
        value.sound = spec.sound
        value.soundItem = intent.item
        value.soundContainer = actionName == "loot_container" and intent.container or nil
        value.fitness = spec.fitness == true
        if value.fitness then
            value.exercise = fitnessExercises[intent.exercise] and intent.exercise or "pushups"
            value.struggle = intent.struggle == true
        end
        value.primaryItem = spec.primaryItem and intent.item or nil
        value.secondaryItem = spec.secondaryItem and intent.item or nil
        value.ignoreHandsWounds = true
        value.stopOnWalk = true
        value.stopOnRun = true
        value.stopOnAim = true
        local requestedTicks = tonumber(intent.durationTicks)
        if requestedTicks == nil and tonumber(intent.durationMs) then
            requestedTicks = tonumber(intent.durationMs) * 60 / 1000
        end
        local minimum = value.apiPose and 1 or SC.Config.get("actionVisualMinTicks")
        local maximum = value.apiPose and 1800 or tonumber(spec.maxTicks)
            or SC.Config.get("actionVisualMaxTicks")
        value.maxTime = math.max(minimum, math.min(maximum,
            math.floor((requestedTicks or spec.ticks or 90) + 0.5)))
        return value
    end

    VisualTimedAction = class
    return class
end

-- Cancel exactly one timed-action instance owned by Living Fellows, leaving any
-- unrelated third-party action queued on the companion untouched. Never clear the
-- whole queue (ISTimedActionQueue.clear(actor)) -- on a companion an unknown mod's
-- action can be sharing the queue.
cancelOwnedTimedAction = function(queue, timedAction)
    if timedAction ~= nil and timedAction.character ~= nil and timedAction.action ~= nil then
        -- SCNativeCompanion defers StartAction until the originating Lua call has
        -- unwound. Cancellation must revoke that hand-off as well as stopping an
        -- action which has already entered the native stack.
        invoke(timedAction.character, "cancelCompanionPendingAction", timedAction.action)
    end
    if timedAction ~= nil and timedAction.action ~= nil then
        SC.Call.checked("native-actions", "cancel-owned-timed-action", timedAction.forceStop, timedAction)
    end
    if type(queue) == "table" and type(queue.removeFromQueue) == "function" then
        pcall(queue.removeFromQueue, queue, timedAction)
        if queue.current == timedAction then queue.current = nil end
    end
end

cancelSeatingRecord = function(actor, record, finishNative)
    if type(record) ~= "table" then return end
    local queue = type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.getTimedActionQueue) == "function"
        and ISTimedActionQueue.getTimedActionQueue(actor) or nil
    local actionsToCancel = type(record.actions) == "table"
        and record.actions or { record.timedAction }
    for _, timedAction in ipairs(actionsToCancel) do
        cancelOwnedTimedAction(queue, timedAction)
    end
    if finishNative ~= true then return end
    -- forceStop marks a BaseAction for removal on the engine's next action
    -- update. A failed bed or chair entry can leave that update stranded after its Lua
    -- queue has already been removed. Use the stock native stop only when the
    -- remaining native actions are exactly the seating actions we just cancelled.
    -- A foreign action in either queue must keep its own cancellation contract.
    local luaQueueEmpty = type(queue) == "table" and queue.current == nil
        and type(queue.queue) == "table" and #queue.queue == 0
    local listOk, list = invoke(actor, "getCharacterActions")
    if not listOk or list == nil then return end
    local sizeOk, size = invoke(list, "size")
    if not sizeOk or tonumber(size) == nil or size <= 0 then return end
    local ownedNative, allOwned = {}, true
    for index = 0, size - 1 do
        local itemOk, nativeAction = invoke(list, "get", index)
        if not itemOk then return end
        local owned = false
        for _, timedAction in ipairs(actionsToCancel) do
            if timedAction.action ~= nil and timedAction.action == nativeAction then
                owned = true
                break
            end
        end
        if owned then
            ownedNative[#ownedNative + 1] = nativeAction
        else
            allOwned = false
        end
    end
    if #ownedNative == 0 then return end
    if allOwned and luaQueueEmpty then
        invoke(actor, "StopAllActionQueue")
        return
    end
    -- A separate mod can enqueue an action while seating is failing. In that
    -- case remove only our stopped BaseActions, leaving its native/Lua queues
    -- intact. The seat's pathfinding is no longer a valid movement owner.
    local pathOk, behavior = invoke(actor, "getPathFindBehavior2")
    if pathOk and behavior then invoke(behavior, "cancel") end
    invoke(actor, "setPath2", nil)
    for _, nativeAction in ipairs(ownedNative) do
        invoke(list, "remove", nativeAction)
    end
end

local function removeRejectedVisual(queue, timedAction)
    cancelOwnedTimedAction(queue, timedAction)
end

local function retireNativeVisual(timedAction)
    local actor, nativeAction = timedAction.character, timedAction.action
    if not actor or not nativeAction then return end
    local listOk, list = invoke(actor, "getCharacterActions")
    if not listOk or not list then return end
    local owns, contains = invoke(list, "contains", nativeAction)
    if not owns or contains ~= true then return end

    -- forceStop is only a flag until the native actor processes the action.
    -- The Lua queue can already be gone at that point. Remove only this
    -- exact BaseAction so an interrupted visual cannot hold locomotion.
    local sizeOk, size = invoke(list, "size")
    if sizeOk and size == 1 then invoke(nativeAction, "stopTimedActionAnim") end
    invoke(list, "removeElement", nativeAction)
end

local function nativeClothingVisual(actor, intent)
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

function actions.commitClothingVisual(actor, token, item, unwear, fittedItem)
    local record = activeVisual[actor]
    local action = record and record.timedAction
    if not action or action ~= token or action.character ~= actor or action.item ~= item
        or unwear ~= nil and action.scUnequip ~= unwear
        or type(action.scCommitClothing) ~= "function"
        or actions.visualStatus(actor, "wear_clothing") ~= "completed" then
        return false, "native_clothing_action_unverified"
    end
    local okay = action:scCommitClothing(fittedItem)
    return okay == true, okay and (action.scUnequip and "native_clothing_removed" or "native_clothing_equipped")
        or "native_clothing_commit_failed"
end

local function startVerifiedVisual(actor, actionName, intent, provider)
    -- Never replace an unclaimed completed visual record with a second visual.
    -- The owning gameplay subsystem needs that record to know whether it may
    -- commit its inventory/body effect exactly once.
    if type(actions.visualStatus) == "function" then
        local priorState, priorName, priorAt = actions.visualStatus(actor)
        if priorState == "active" then
            return false, "visual_action_active:" .. tostring(priorName)
        elseif priorState == "completed" then
            local grace = SC.Config.get("visualEffectClaimMs")
            if nowMs() - (tonumber(priorAt) or 0) < grace then
                return false, "visual_effect_pending:" .. tostring(priorName)
            end
            actions.clearVisual(actor)
        elseif priorState ~= "none" then
            actions.clearVisual(actor)
        end
    end

    -- Navigation owns locomotion until an interaction takes over.  Reaching a
    -- container does not automatically cancel PathFindBehavior2, so the next
    -- native update could advance one more step and trip stopOnWalk on Loot (or
    -- another interaction pose).  Hand ownership to the timed action
    -- atomically: cancel the path, clear retained bridge movement/strafe, and
    -- verify the actor is stationary before anything is queued.
    if actions.stopDirect(actor) ~= true then
        return false, "visual_action_could_not_acquire_stationary_actor"
    end

    local handled, reason = useProvider(provider, "animate", actor, actionName, intent)
    if handled ~= nil then
        return handled, reason
    end
    if not provider.directNative then
        return false, reason
    end

    local lowered, lowerReason = setWeaponReady(actor, false)
    if not lowered then return false, lowerReason end

    local spec = visualActionSpecs[actionName]
    if spec == nil then
        return false, "no validated human timed-action mapping for " .. actionName
    end
    if type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function"
        or type(ISTimedActionQueue.add) ~= "function" then
        return false, "native timed-action queue is unavailable"
    end

    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil or type(queue.queue) ~= "table"
        or #queue.queue ~= 0 then
        return false, "actor already has a native timed action"
    end
    local class = visualActionClass()
    if class == nil then
        return false, "native timed-action base is unavailable"
    end
    local created, timedAction
    if actionName == "wear_clothing" then
        created, timedAction = pcall(nativeClothingVisual, actor, intent)
    else
        created, timedAction = pcall(class.new, class, actor, actionName, spec, intent)
    end
    if not created or timedAction == nil then
        return false, created and "visual timed action was not created" or tostring(timedAction)
    end
    local record = { actionName = actionName, timedAction = timedAction, startedAt = nowMs(),
        apiPose = spec.apiPose }
    -- Even a rejected enqueue can leave an exact native instance behind.
    local trackBeforeEnqueue = actionName == "loot_container" or spec.apiPose == true
    if trackBeforeEnqueue then activeVisual[actor] = record end
    local queued, failure = pcall(ISTimedActionQueue.add, timedAction)
    if not queued then
        if trackBeforeEnqueue then
            actions.cancelVisual(actor, spec.apiPose and "api_pose_enqueue_failed" or "loot_enqueue_failed")
        end
        return false, tostring(failure)
    end

    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local nativeActionsOk, nativeActions = invoke(actor, "getCharacterActions")
    local containedOk, contained = invoke(nativeActions, "contains", timedAction.action)
    local startedOk, started = pcall(timedAction.isStarted, timedAction)
    local pendingOk, pending = invoke(actor, "isCompanionActionStartPending", timedAction.action)
    local retained = type(queue) == "table" and queue.current == timedAction
        and type(queue.queue) == "table" and queue.queue[1] == timedAction
    local nativeStarted = timedAction.action ~= nil and nativeActionsOk and containedOk
        and contained == true and startedOk and started == true
    nativeStarted = nativeStarted or (pendingOk and pending == true)
    if not retained or not nativeStarted then
        if trackBeforeEnqueue then
            actions.cancelVisual(actor, spec.apiPose and "api_pose_start_rejected" or "loot_start_rejected")
        else
            removeRejectedVisual(queue, timedAction)
        end
        return false, "native visual timed action did not start"
    end
    activeVisual[actor] = record
    return true, "visual_timed_action_started:" .. actionName
end

function actions.startClothing(actor, item, unwear, validate, location)
    return startVerifiedVisual(actor, "wear_clothing", {
        item = item, unwear = unwear == true, validate = validate, location = location,
    }, { directNative = true })
end

-- Emergency shower rollback uses the stock effect synchronously, without
-- queuing dressing animations ahead of combat, a new order or save capture.
function actions.restoreClothingNow(actor, item, location, validate)
    if type(validate) ~= "function" or validate() ~= true then return false end
    if actor:getWornItem(location) == item then return true end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local _, native = invoke(actor, "getCharacterActions")
    local known, count = invoke(native, "size")
    if not queue or queue.current or #queue.queue > 0 or not known or count ~= 0 then return false end
    local action = nativeClothingVisual(actor, {item=item, location=location, validate=validate})
    return action ~= nil and action:scApplyClothing() == true
        and actor:getWornItem(location) == item
end

-- Traversal owns the portal and commits glass removal only after this
-- effect-free native pose has completed. This is the same Loot/Mid animation
-- vanilla ISRemoveBrokenGlass uses.
function actions.startGlassRemovalVisual(actor, window, provider)
    return startVerifiedVisual(actor, "remove_broken_glass",
        { faceTarget = window }, provider)
end

local function nativeListSize(list)
    if list == nil then return 0 end
    if type(list) == "table" then return #list end
    local ok, size = invoke(list, "size")
    return ok and tonumber(size) or 0
end

local function nativeListGet(list, index)
    if type(list) == "table" then return list[index + 1] end
    local ok, value = invoke(list, "get", index)
    return ok and value or nil
end

local function trackedActionIsActive(actor, record)
    if type(record) ~= "table" then return false end
    local tracked = type(record.actions) == "table" and record.actions or nil
    local queue = type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.getTimedActionQueue) == "function"
        and ISTimedActionQueue.getTimedActionQueue(actor) or nil
    local slot, timedAction = 1, record.timedAction
    if tracked then timedAction = tracked[slot] end
    while timedAction ~= nil do
        if type(queue) == "table" then
            if queue.current == timedAction then return true end
            if type(queue.indexOf) == "function" then
                local ok, index = pcall(queue.indexOf, queue, timedAction)
                if ok and tonumber(index) and tonumber(index) >= 0 then return true end
            elseif type(queue.queue) == "table" then
                for _, queued in ipairs(queue.queue) do
                    if queued == timedAction then return true end
                end
            end
        end
        local nativeOk, nativeActions = invoke(actor, "getCharacterActions")
        local containedOk, contained = invoke(nativeActions, "contains", timedAction.action)
        if nativeOk and containedOk and contained == true then return true end
        if (record.actionName == "loot_container" or record.kind == "first_aid" or record.kind == "weapon_equip"
            or record.kind == "camp_fire_action" or record.kind == "fishing_net" or record.apiPose)
            and timedAction.action ~= nil then
            local pendingOk, pending = invoke(actor, "isCompanionActionStartPending", timedAction.action)
            if pendingOk and pending == true then return true end
        end
        if not tracked then break end
        slot = slot + 1
        timedAction = tracked[slot]
    end
    return false
end

local function emptyTimedActionQueue(actor)
    if type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function"
        or type(ISTimedActionQueue.add) ~= "function" then
        return nil, "native timed-action queue is unavailable"
    end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil
        or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return nil, "actor already has a native timed action"
    end
    return queue
end

local function fallbackSeatingToGround(actor, record, reason, cancelActions)
    if type(record) ~= "table" or record.fallbackAttempted == true then return false end
    record.fallbackAttempted = true
    if cancelActions == true then cancelSeatingRecord(actor, record) end
    if record.object then invoke(record.object, "setSatChair", false) end
    invoke(actor, "setSitOnFurnitureObject", nil)
    local requested, requestReason = requestGroundSeat(actor, true)
    if requested == true then
        record.failed = false
        record.fallbackGround = true
        record.failure = reason
        record.startedAt = nowMs()
        return true
    end
    record.failed = true
    record.failure = requestReason or reason
    return false
end

local function furniturePathFailed(actor, record)
    if SC.Config and SC.Config.get("debugSpawnEnabled") == true then
        local x = select(2, invoke(actor, "getX"))
        local y = select(2, invoke(actor, "getY"))
        local z = select(2, invoke(actor, "getZ"))
        local object = record and record.object
        local square = object and select(2, invoke(object, "getSquare"))
        print("[LivingFellows][furniture] path_failed action="
            .. tostring(record and record.actionName)
            .. " actor=" .. tostring(x) .. "," .. tostring(y) .. ","
                .. tostring(z)
            .. " object=" .. tostring(object)
            .. " square=" .. tostring(square)
            .. " furniture_status=" .. tostring(record and record.failure))
    end
    -- This is the stock context-menu behavior: when a furniture seat has no
    -- usable path (missing data or every entry blocked), sit on the ground
    -- instead of silently abandoning the rest request.
    fallbackSeatingToGround(actor, record, "furniture_path_failed", true)
end

local boundSeatingTurn

local function furniturePathComplete(actor, pathAction, record)
    if type(record) ~= "table" or record.cancelled == true then return end
    local object = record.bedEntry and record.object
        or pathAction and pathAction.goalFurnitureObject or record.object
    if SC.Config and SC.Config.get("debugSpawnEnabled") == true then
        print("[LivingFellows][furniture] path_complete action="
            .. tostring(record.actionName)
            .. " goal=" .. tostring(pathAction and pathAction.goalFurnitureObject)
            .. " object=" .. tostring(record.object))
    end
    local restAction = record.queuedRest
    if object == nil or restAction == nil then
        record.failed = true
        return
    end
    restAction.bed = object
    record.object = object
    record.timedAction = restAction
    if SC.Config and SC.Config.get("debugSpawnEnabled") == true then
        local queue = ISTimedActionQueue.getTimedActionQueue(actor)
        print("[LivingFellows][furniture] rest_queued action="
            .. tostring(record.actionName) .. " prequeued=true failed=" .. tostring(record.failed)
            .. " reason=" .. tostring(record.failure)
            .. " current=" .. tostring(queue and queue.current)
            .. " index=" .. tostring(queue and queue:indexOf(restAction)))
    end
end

-- Companion actors can remain in shouldBeTurning() after reaching the exact
-- SeatingManager entry point. Vanilla ISRestAction can wait without a bound,
-- leaving the timed action alive until
-- SCDowntime's outer twelve-second watchdog fired.  Keep vanilla's alignment
-- attempt, but let the action start after a short bounded turn settle.  The
-- action's own start() applies the final seated/bed facing before requesting
-- the animation state.
boundSeatingTurn = function(action)
    if type(action) ~= "table" or type(action.waitToStart) ~= "function" then
        return action
    end
    local original = action.waitToStart
    action.waitToStart = function(self)
        local ok, waiting = pcall(original, self)
        if not ok then
            self.scSeatingWaitFailure = tostring(waiting)
            return false
        end
        if waiting ~= true then return false end
        self.scSeatingWaitStartedAt = tonumber(self.scSeatingWaitStartedAt) or nowMs()
        local maximum = SC.Config.get("furnitureTurnTimeoutMs")
        if nowMs() - self.scSeatingWaitStartedAt >= math.max(250, maximum) then
            self.scSeatingTurnBounded = true
            return false
        end
        return true
    end
    return action
end

local function startFurnitureRest(actor, object, registry, actionName)
    local spriteOk, sprite = invoke(object, "getSprite")
    local gridOk, grid = false, nil
    if spriteOk and sprite ~= nil then
        gridOk, grid = invoke(sprite, "getSpriteGrid")
    end
    -- Get On Bed uses a sprite grid to position the actor on a mattress.
    -- A single-tile cot still uses the stock furniture rest pose.
    local sleepSeat = SC.BedGeometry and SC.BedGeometry.sleepPriority
        and SC.BedGeometry.sleepPriority(object) == 3
    local useBedPose = actionName == "rest_bed" and gridOk and grid ~= nil
        and not sleepSeat
    if type(ISPathFindAction) ~= "table"
        or type(ISPathFindAction.pathToSitOnFurniture) ~= "function"
        or type(ISRestAction) ~= "table" or type(ISRestAction.new) ~= "function"
        or useBedPose and (type(ISGetOnBedAction) ~= "table"
            or type(ISGetOnBedAction.new) ~= "function") then
        return false, "native furniture-rest actions are unavailable"
    end
    local queue, queueReason = emptyTimedActionQueue(actor)
    if not queue then return false, queueReason end
    local bedEntry
    if useBedPose then
        if SC.BedGeometry and type(SC.BedGeometry.entry) == "function" then
            local normalized, entry, why = SC.BedGeometry.entry(object, actor)
            if not normalized or not entry then return false, why or "bed_entry_blocked" end
            object, bedEntry = normalized, entry
            if type(ISPathFindAction.pathToLocationF) ~= "function" then
                return false, "native bed entry path is unavailable"
            end
        end
        -- Stock OnBed only renders its settled body for Awake/Asleep. Start
        -- awake; Downtime switches to the lying pose once real sleep begins.
        local animationSet = invoke(actor, "setVariable", "OnBedAnim", "Awake")
        if not animationSet then return false, "native bed animation is unavailable" end
    end
    local created, pathAction
    if bedEntry then
        created, pathAction = pcall(ISPathFindAction.pathToLocationF,
            ISPathFindAction, actor, bedEntry.x, bedEntry.y, bedEntry.z)
    else
        created, pathAction = pcall(ISPathFindAction.pathToSitOnFurniture,
            ISPathFindAction, actor, object, true)
    end
    if not created or pathAction == nil then
        return false, created and "furniture path action was not created" or tostring(pathAction)
    end
    local actionClass = useBedPose
        and ISGetOnBedAction or ISRestAction
    local restCreated, restAction = pcall(actionClass.new, actionClass,
        actor, object, true)
    if not restCreated or restAction == nil then
        return false, restCreated and "furniture-rest action was not created"
            or tostring(restAction)
    end
    if bedEntry and SC.BedGeometry and SC.BedGeometry.configureEntryAction then
        SC.BedGeometry.configureEntryAction(restAction, bedEntry)
    end
    boundSeatingTurn(restAction)
    local record = {
        timedAction = pathAction,
        actions = { pathAction, restAction },
        queuedRest = restAction,
        object = object,
        actionName = actionName,
        pose = useBedPose and "bed" or "furniture",
        bedEntry = bedEntry,
        startedAt = nowMs(),
    }
    if actionName == "rest_bed" then
        local stockStart = restAction.start
        restAction.start = function(self)
            record.entryStarted = true
            if bedEntry then
                -- LocationF leaves a walking flag at its handoff. OnBed treats
                -- that flag as a request to get straight back up.
                actions.stopDirect(actor, { preservePosture = true })
            end
            if type(stockStart) == "function" then return stockStart(self) end
        end
    end
    if bedEntry then
        local stockWait = restAction.waitToStart
        restAction.waitToStart = function(self)
            local xOk, x = invoke(actor, "getX")
            local yOk, y = invoke(actor, "getY")
            local zOk, z = invoke(actor, "getZ")
            if not xOk or not yOk or not zOk or math.floor(z) ~= math.floor(bedEntry.z)
                or math.abs(x-bedEntry.x) > 0.45 or math.abs(y-bedEntry.y) > 0.45 then return true end
            return type(stockWait) == "function" and stockWait(self) or false
        end
    end
    if type(pathAction.setOnComplete) ~= "function"
        or type(pathAction.setOnFail) ~= "function" then
        return false, "native furniture path callbacks are unavailable"
    end
    pathAction:setOnComplete(furniturePathComplete, actor, pathAction, record)
    pathAction:setOnFail(furniturePathFailed, actor, record)
    registry[actor] = record
    local queued, failure = pcall(ISTimedActionQueue.add, pathAction)
    if not queued then
        registry[actor] = nil
        return false, tostring(failure)
    end
    local queuedRest, restFailure = pcall(ISTimedActionQueue.add, restAction)
    if not queuedRest then
        cancelSeatingRecord(actor, record, true)
        registry[actor] = nil
        return false, tostring(restFailure)
    end
    -- SCNativeCompanion starts the next native action after the Lua callback
    -- unwinds. Vanilla's queue tick can see the prequeued action first and
    -- mistake that short pending handoff for a lost action. Keep this queue's
    -- normal tick from discarding our furniture action until the bridge has
    -- finished its pending start; restore the stock method immediately after.
    local normalTick = queue.tick
    queue.tick = function(self)
        if self.current == pathAction then return normalTick(self) end
        if self.current == restAction and restAction.action then
            local pendingOk, pending = invoke(actor,
                "isCompanionActionStartPending", restAction.action)
            if pendingOk and pending == true then return end
        end
        self.tick = normalTick
        return normalTick(self)
    end
    if not trackedActionIsActive(actor, record) then
        cancelSeatingRecord(actor, record)
        registry[actor] = nil
        return false, "native furniture path action was not retained"
    end
    return true, actionName == "rest_bed" and "getting_on_bed" or "taking_seat"
end

-- Reach the bed through the stock furniture path, then use the player's
-- Get On Bed pose for sprite-grid beds before SCDowntime starts native sleep.
local function startBedRest(actor, object)
    return startFurnitureRest(actor, object, activeBedActions, "rest_bed")
end

local function refreshShelfVisuals(container)
    local utility = SC.GameplayUtil
    if utility and type(utility.refreshContainerVisuals) == "function" then
        utility.refreshContainerVisuals(container)
    end
end

local function moveItemToRoot(actor, item)
    if item == nil then return true, nil end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "actor inventory is unavailable" end
    local containerOk, container = invoke(item, "getContainer")
    if containerOk and container == inventory then return true, nil end
    if not containerOk or container == nil then return false, "needs item has no source container" end
    local removedOk, removed = invoke(container, "Remove", item)
    if not removedOk or removed == false then return false, "needs item could not leave its container" end
    local addedOk, added = invoke(inventory, "AddItem", item)
    local currentOk, current = invoke(item, "getContainer")
    if not addedOk or added == false or not currentOk or current ~= inventory then
        invoke(inventory, "Remove", item)
        invoke(container, "AddItem", item)
        return false, "needs item could not enter the main inventory"
    end
    refreshShelfVisuals(container)
    return true, container
end

local function restoreNeedsItem(actor, record)
    if type(record) ~= "table" or record.item == nil or record.originalContainer == nil then
        return true, "no_needs_item_restore"
    end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "actor inventory is unavailable" end
    local containerOk, current = invoke(record.item, "getContainer")
    if not containerOk or current == nil then return true, "needs_item_consumed" end
    if current ~= inventory then return current == record.originalContainer, "needs_item_already_moved" end
    local removedOk, removed = invoke(inventory, "Remove", record.item)
    if not removedOk or removed == false then return false, "needs item could not be restored" end
    local addedOk, added = invoke(record.originalContainer, "AddItem", record.item)
    local afterOk, after = invoke(record.item, "getContainer")
    if not addedOk or added == false or not afterOk or after ~= record.originalContainer then
        invoke(record.originalContainer, "Remove", record.item)
        invoke(inventory, "AddItem", record.item)
        return false, "needs item restoration rolled back"
    end
    refreshShelfVisuals(record.originalContainer)
    return true, "needs_item_restored"
end

local function queueNeedsAction(actor, kind, timedAction, item, originalContainer)
    if type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function"
        or type(ISTimedActionQueue.add) ~= "function" then
        return false, "native timed-action queue is unavailable"
    end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil or type(queue.queue) ~= "table"
        or #queue.queue ~= 0 then
        return false, "actor already has a native timed action"
    end
    if timedAction == nil then return false, "needs timed action was not created" end
    if type(timedAction.isValidStart) == "function" then
        local ok, valid = pcall(timedAction.isValidStart, timedAction)
        if not ok or valid ~= true then return false, "needs timed action rejected its start" end
    end
    if type(timedAction.isValid) == "function" then
        local ok, valid = pcall(timedAction.isValid, timedAction)
        if not ok or valid ~= true then return false, "needs timed action rejected its item or source" end
    end
    local queued, failure = pcall(ISTimedActionQueue.add, timedAction)
    if not queued then return false, tostring(failure) end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local retained = type(queue) == "table" and queue.current == timedAction
        and type(queue.queue) == "table" and queue.queue[1] == timedAction
    if not retained then
        removeRejectedVisual(queue, timedAction)
        return false, "native needs action did not enter the queue"
    end
    activeNeeds[actor] = {
        kind = kind,
        timedAction = timedAction,
        item = item,
        originalContainer = originalContainer,
        startedAt = nowMs(),
    }
    return true, kind .. "_timed_action_started"
end

local function startNeedsAction(actor, action, intent, provider)
    if not provider.directNative then return false, "direct native needs actions are unavailable" end
    local item = intent.item
    local originalContainer
    if item ~= nil then
        local moved, sourceOrReason = moveItemToRoot(actor, item)
        if not moved then return false, sourceOrReason end
        originalContainer = sourceOrReason
    end
    local created, timedAction
    if action == "eat_food" then
        if type(ISEatFoodAction) ~= "table" or type(ISEatFoodAction.new) ~= "function" then
            created, timedAction = false, "native eat action is unavailable"
        else
            created, timedAction = pcall(ISEatFoodAction.new, ISEatFoodAction,
                actor, item, tonumber(intent.percentage) or 1)
        end
    elseif action == "drink_item" then
        if type(ISDrinkFromBottle) ~= "table" or type(ISDrinkFromBottle.new) ~= "function" then
            created, timedAction = false, "native bottle-drink action is unavailable"
        else
            created, timedAction = pcall(ISDrinkFromBottle.new, ISDrinkFromBottle,
                actor, item, math.max(1, math.floor(tonumber(intent.uses) or 1)))
        end
    elseif action == "drink_source" then
        if type(ISTakeWaterAction) ~= "table" or type(ISTakeWaterAction.new) ~= "function"
            or intent.object == nil then
            created, timedAction = false, "native water-source action is unavailable"
        else
            local taintedOk, tainted = invoke(intent.object, "isTaintedWater")
            created, timedAction = pcall(ISTakeWaterAction.new, ISTakeWaterAction,
                actor, nil, intent.object, taintedOk and tainted == true)
        end
    elseif action == "refill_drinking_water" then
        if type(ISTakeWaterAction) ~= "table" or type(ISTakeWaterAction.new) ~= "function"
            or item == nil or intent.object == nil then
            created, timedAction = false, "native bottle refill action is unavailable"
        else
            local taintedOk, tainted = invoke(intent.object, "isTaintedWater")
            if not taintedOk or tainted ~= false then
                created, timedAction = false, "refill source is not verified clean"
            else
                created, timedAction = pcall(ISTakeWaterAction.new, ISTakeWaterAction,
                    actor, item, intent.object, false)
            end
        end
    end
    if not created or timedAction == nil then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, created and "needs action was not created" or tostring(timedAction)
    end
    local kind = action == "eat_food" and "eat"
        or action == "refill_drinking_water" and "refill" or "drink"
    local queued, reason = queueNeedsAction(actor, kind, timedAction, item, originalContainer)
    if not queued then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, reason
    end
    return true, reason
end

local function workActionIsActive(actor, record)
    return trackedActionIsActive(actor, record)
end

local function restoreWorkInventory(actor, record)
    if record.noInventoryMutation then return true, "work_inventory_unchanged" end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "actor inventory is unavailable" end

    -- Clear the temporary build equipment before returning surviving items to
    -- their source container. Consumed plank/nail objects have no container and
    -- are deliberately ignored.
    invoke(actor, "setPrimaryHandItem", nil)
    invoke(actor, "setSecondaryHandItem", nil)
    local restoredAll = true
    for index = #(record.moved or {}), 1, -1 do
        local transfer = record.moved[index]
        local containerOk, current = invoke(transfer.item, "getContainer")
        local survives = true
        if record.verifySurvivingItems then
            local readable, present = invoke(inventory, "contains", transfer.item)
            survives = readable and present == true
            if not readable then restoredAll = false end
        end
        local returnAllowed = not record.washActivity or not SC.role("washReturn")
            or SC.role("washReturn").returnContainerAllowed(actor, record.washActivity, transfer.container)
        if survives and containerOk and current == inventory and transfer.container ~= nil and not returnAllowed then
            restoredAll = false
        elseif survives and containerOk and current == inventory and transfer.container ~= nil then
            local removedOk, removed = invoke(inventory, "Remove", transfer.item)
            if removedOk and removed ~= false then
                local addedOk, added = invoke(transfer.container, "AddItem", transfer.item)
                local currentOk, after = invoke(transfer.item, "getContainer")
                if not addedOk or added == false or not currentOk or after ~= transfer.container then
                    invoke(transfer.container, "Remove", transfer.item)
                    invoke(inventory, "AddItem", transfer.item)
                    restoredAll = false
                else
                    refreshShelfVisuals(transfer.container)
                end
            else
                restoredAll = false
            end
        end
    end

    local function restoreHand(setter, known, item)
        if not known then return true end
        if item == nil then
            local setOk = invoke(actor, setter, nil)
            return setOk
        end
        local containerOk, container = invoke(item, "getContainer")
        if not containerOk or container == nil then return true end
        if record.verifySurvivingItems then
            local readable, present = invoke(container, "contains", item)
            if not readable then return false end
            if present ~= true then return true end
        end
        local setOk = invoke(actor, setter, item)
        if not setOk then return false end
        local getter = setter == "setPrimaryHandItem" and "getPrimaryHandItem"
            or "getSecondaryHandItem"
        local verifyOk, equipped = invoke(actor, getter)
        return verifyOk and equipped == item
    end
    local primary = restoreHand("setPrimaryHandItem", record.oldPrimaryOk, record.oldPrimary)
    local secondary = restoreHand("setSecondaryHandItem", record.oldSecondaryOk, record.oldSecondary)
    return restoredAll and primary and secondary,
        restoredAll and primary and secondary and "work_inventory_restored"
        or "previous hand equipment could not be restored"
end

local function workTag(name)
    local itemTag = type(_G) == "table" and rawget(_G, "ItemTag") or nil
    local ok, value = pcall(function()
        if itemTag == nil then return nil end
        if name == "REMOVE_BARRICADE" then return itemTag.REMOVE_BARRICADE end
        if name == "SAW" then return itemTag.SAW end
        if name == "SCREWDRIVER" then return itemTag.SCREWDRIVER end
        if name == "CHOP_TREE" then return itemTag.CHOP_TREE end
        if name == "DIG_GRAVE" then return itemTag.DIG_GRAVE end
        if name == "BOTTLE_OPENER" then return itemTag.BOTTLE_OPENER end
        if name == "CORKSCREW" then return itemTag.CORKSCREW end
        return nil
    end)
    return ok and value or nil
end

local function prepareWorkInventory(actor, items, primary, secondary)
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return nil, "actor inventory is unavailable" end
    local oldPrimaryOk, oldPrimary = invoke(actor, "getPrimaryHandItem")
    local oldSecondaryOk, oldSecondary = invoke(actor, "getSecondaryHandItem")
    local record = {
        oldPrimaryOk = oldPrimaryOk,
        oldPrimary = oldPrimary,
        oldSecondaryOk = oldSecondaryOk,
        oldSecondary = oldSecondary,
        moved = {},
    }
    for _, item in ipairs(items or {}) do
        local moved, sourceOrReason = moveItemToRoot(actor, item)
        if not moved then
            restoreWorkInventory(actor, record)
            return nil, sourceOrReason
        end
        if sourceOrReason ~= nil then
            record.moved[#record.moved + 1] = { item = item, container = sourceOrReason }
        end
    end
    if primary ~= nil and not invoke(actor, "setPrimaryHandItem", primary) then
        restoreWorkInventory(actor, record)
        return nil, "work tool could not be equipped"
    end
    if secondary ~= nil and not invoke(actor, "setSecondaryHandItem", secondary) then
        restoreWorkInventory(actor, record)
        return nil, "secondary work tool could not be equipped"
    end
    if primary ~= nil then
        local equippedOk, equipped = invoke(actor, "getPrimaryHandItem")
        if not equippedOk or equipped ~= primary then
            restoreWorkInventory(actor, record)
            return nil, "work tool equipment was not retained"
        end
    end
    return record
end

local function queueTrackedWork(actor, timedAction, record, kind)
    if type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function"
        or type(ISTimedActionQueue.add) ~= "function" then
        restoreWorkInventory(actor, record)
        return false, "native timed-action queue is unavailable"
    end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil or type(queue.queue) ~= "table"
        or #queue.queue ~= 0 then
        restoreWorkInventory(actor, record)
        return false, "actor already has a native timed action"
    end
    if timedAction == nil then
        restoreWorkInventory(actor, record)
        return false, tostring(kind) .. " action was not created"
    end
    if type(timedAction.isValid) == "function" then
        local validOk, valid = pcall(timedAction.isValid, timedAction)
        if not validOk or valid ~= true then
            restoreWorkInventory(actor, record)
            return false, tostring(kind) .. " action rejected its tools or target"
        end
    end
    local queued, failure = pcall(ISTimedActionQueue.add, timedAction)
    if not queued then
        restoreWorkInventory(actor, record)
        return false, tostring(failure)
    end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local retained = type(queue) == "table" and queue.current == timedAction
        and type(queue.queue) == "table" and queue.queue[1] == timedAction
    if not retained then
        removeRejectedVisual(queue, timedAction)
        restoreWorkInventory(actor, record)
        return false, "native " .. tostring(kind) .. " action did not enter the queue"
    end
    record.timedAction = timedAction
    record.kind = kind
    record.startedAt = nowMs()
    activeWork[actor] = record
    return true, tostring(kind) .. "_timed_action_started"
end

-- Stock trap and animal actions own the effects. The job selects exact
-- inputs and verifies what changed, including effects whose callbacks return
-- success even when their target has gone away.
function actions.startTrapping(actor, intent)
    if not actor or type(intent) ~= "table" or type(intent.jobId) ~= "string"
        or type(intent.validate) ~= "function" or type(intent.observe) ~= "function" then
        return false, "trapping_intent_invalid"
    end
    if (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then
        return false, "trapping_native_singleplayer_required"
    end
    if activeWork[actor] then return false, "work_action_pending" end
    local operation, item, square = intent.operation, intent.item, intent.square
    local trap, body, knife = intent.trap, intent.body, intent.knife
    local validate, observe = intent.validate, intent.observe
    local function ownsIntent()
        local ok, allowed = pcall(validate)
        return ok and allowed == true
    end
    if not ownsIntent() then return false, "trapping_intent_changed" end
    local actionClass = ({ place = ISBuildAction, bait = ISAddBaitAction,
        collect = ISCheckTrapAction, kill = ISKillAnimalInInventory,
        drop = ISDropAnimalCorpseAndThen, butcher = ISButcherAnimal })[operation]
    if not actionClass or type(actionClass.new) ~= "function" then
        return false, "trapping_native_action_unavailable"
    end
    local utility = SC.GameplayUtil
    local function knifeUsable()
        local ok, condition = invoke(knife, "getCondition")
        return ok and (tonumber(condition) or 0) > 0
            and utility.itemHasTag(knife, "BUTCHER_ANIMAL") == true
    end
    local function hasLiveAnimal()
        local readable, animal = invoke(item, "getAnimal")
        return readable and animal ~= nil
    end
    -- TrapBO is loaded by the stock server Lua files during single-player startup.
    if (operation == "place" and (not item or not square or not TrapBO))
        or (operation == "bait" and (not item or not trap))
        or (operation == "collect" and not trap)
        or (operation == "kill" and (utility.itemType(item) ~= "Base.Animal"
            or not hasLiveAnimal()))
        or (operation == "drop" and (utility.itemType(item) ~= "Base.CorpseAnimal" or not square))
        or (operation == "butcher" and (not body or not knifeUsable())) then
        return false, "trapping_native_target_invalid"
    end

    local carried = operation == "butcher" and knife or item
    local record, reason = prepareWorkInventory(actor, carried and { carried } or {},
        operation == "butcher" and knife or nil, nil)
    if not record then return false, reason end
    record.baseJobId, record.verifySurvivingItems = intent.jobId, true
    local proof = {}
    record.trapping = proof
    local builder
    local created, action = pcall(function()
        if operation == "place" then
            builder = TrapBO:new(actor, item)
            if not builder then return nil end
            -- This trap builder must not clear a real player's held build cursor.
            builder.player = -1
            local duration = builder.maxTime or (200 - actor:getPerkLevel(Perks.Woodwork) * 5)
            if actor:isTimedActionInstant() then duration = 1 end
            local build = actionClass:new(actor, builder, square:getX(), square:getY(),
                square:getZ(), false, builder:getSprite(), duration)
            if build then build.maxTime = math.max(1, build.maxTime) end
            return build
        elseif operation == "bait" then
            return actionClass:new(actor, item, trap)
        elseif operation == "collect" then
            return actionClass:new(actor, trap)
        elseif operation == "kill" or operation == "drop" then
            -- A nil continuation leaves corpse discovery and the separate
            -- butchering action to the job, with no stock player movement.
            return actionClass:new(actor, item)
        end
        local butcher = actionClass:new(actor, body)
        -- Stock update faces this field, while its constructor sets body.
        if butcher then butcher.animal = body end
        return butcher
    end)
    local method = operation == "place" and "perform" or "complete"
    if not created or not action or type(action[method]) ~= "function" then
        restoreWorkInventory(actor, record)
        return false, "trapping_native_action_creation_failed"
    end
    local nativeValid, nativeEffect, nativeStop = action.isValid, action[method], action.stop
    local function exactTarget(self)
        if self.character ~= actor or proof.cancelled or not ownsIntent() then return false end
        if operation == "place" then
            return self.item == builder and builder.trap == item and self.square == square
                and builder:isValid(square, false) == true
        elseif operation == "bait" then
            return self.bait == item and self.trap == trap
        elseif operation == "collect" then
            return self.trap == trap
        elseif operation == "kill" then
            return self.animalItem == item and hasLiveAnimal()
        elseif operation == "drop" then
            return self.item == item and select(2, invoke(actor, "getCurrentSquare")) == square
        end
        local _, index = invoke(body, "getStaticMovingObjectIndex")
        return self.body == body and (tonumber(index) or -1) >= 0 and knifeUsable()
            and select(2, invoke(actor, "getPrimaryHandItem")) == knife
    end
    action.isValid = function(self)
        if proof.attempted then return proof.completed == true end
        return exactTarget(self) and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    action.stop = function(self, ...)
        proof.cancelled = true
        if type(nativeStop) == "function" then return nativeStop(self, ...) end
    end
    local function rejectEffect(self, failure)
        proof.reason = failure
        if method == "perform" then
            cancelOwnedTimedAction(ISTimedActionQueue.getTimedActionQueue(actor), self)
        end
        return false
    end
    action[method] = function(self, ...)
        if proof.attempted then return proof.completed == true end
        local valid, ready = pcall(self.isValid, self)
        proof.attempted = true
        if not valid or ready ~= true then
            return rejectEffect(self, "trapping_intent_changed")
        end
        if operation == "place" or operation == "collect" then
            -- Keep unrelated gear out of the stock build/tool and heavy-item
            -- paths. The work record restores the exact surviving hand items.
            local primary = invoke(actor, "setPrimaryHandItem", nil)
            local secondary = invoke(actor, "setSecondaryHandItem", nil)
            if not primary or not secondary then
                return rejectEffect(self, "trapping_hands_unavailable")
            end
        end
        local called, result = pcall(nativeEffect, self, ...)
        if not called or result == false then
            return rejectEffect(self, "trapping_native_effect_failed")
        end
        local checked, observed, detail = pcall(observe, self, result)
        proof.completed = checked and observed == true
        proof.reason = proof.completed and "trapping_result_verified"
            or (checked and type(detail) == "string" and detail or "trapping_result_unverified")
        return proof.completed
    end
    return queueTrackedWork(actor, action, record, "trapping_" .. operation)
end

-- The stock ISForageAction reads the player's search manager, so a companion
-- gets the same 50-tick Forage pose and pickup sound from an action of its own.
-- The pick (`intent.effect`) runs once, only when that action completes with
-- its exact intent still valid; an interrupted pick takes nothing.
local function forageActionClass()
    if actions._forageActionClass then return actions._forageActionClass end
    if type(ISBaseTimedAction) ~= "table" or type(ISBaseTimedAction.derive) ~= "function" then return nil end
    local class = ISBaseTimedAction:derive("SCCompanionForageAction")
    function class:isValid()
        local ok, allowed = pcall(self.scOwns)
        return not self.scProof.cancelled and ok and allowed == true
    end
    function class:waitToStart()
        invoke(self.character, "faceLocation", self.spotX, self.spotY)
        self.scWaitTicks = (self.scWaitTicks or 0) + 1
        if self.scWaitTicks > 60 then return false end
        local ok, turning = invoke(self.character, "shouldBeTurning")
        return ok and turning == true
    end
    function class:update()
        invoke(self.character, "faceLocation", self.spotX, self.spotY)
        if Metabolics then invoke(self.character, "setMetabolicTarget", Metabolics.LightWork) end
    end
    function class:start()
        self:setActionAnim("Forage")
        self:setOverrideHandModels(nil, nil)
        playActionSound(self.character, "ForagingPickup")
    end
    function class:stop()
        self.scProof.cancelled = true
        ISBaseTimedAction.stop(self)
    end
    function class:perform()
        local proof = self.scProof
        if not proof.attempted then
            proof.attempted = true
            if not self:isValid() then
                proof.reason = "foraging_intent_changed"
            else
                local called, done, detail = pcall(self.scEffect)
                proof.completed = called and done == true
                proof.reason = proof.completed and "foraging_result_verified"
                    or (called and type(detail) == "string" and detail or "foraging_effect_failed")
            end
        end
        ISBaseTimedAction.perform(self)
    end
    function class:new(character, square, owns, effect, proof)
        local value = ISBaseTimedAction.new(self, character)
        value.spotX, value.spotY = square:getX(), square:getY()
        value.scOwns, value.scEffect, value.scProof = owns, effect, proof
        value.stopOnWalk, value.stopOnRun, value.stopOnAim = true, true, true
        local _, instant = invoke(character, "isTimedActionInstant")
        value.maxTime = instant == true and 1 or 50
        return value
    end
    actions._forageActionClass = class
    return class
end

function actions.startForaging(actor, intent)
    if not actor or type(intent) ~= "table" or type(intent.jobId) ~= "string" or intent.square == nil
        or type(intent.validate) ~= "function" or type(intent.effect) ~= "function" then
        return false, "foraging_intent_invalid"
    end
    if (type(isClient) == "function" and isClient())
        or (type(isServer) == "function" and isServer()) then
        return false, "foraging_native_singleplayer_required"
    end
    if activeWork[actor] then return false, "work_action_pending" end
    local validate = intent.validate
    local function owns()
        local ok, allowed = pcall(validate)
        return ok and allowed == true
    end
    if not owns() then return false, "foraging_intent_changed" end
    local class = forageActionClass()
    if not class then return false, "foraging_native_action_unavailable" end
    local record, reason = prepareWorkInventory(actor, {}, nil, nil)
    if not record then return false, reason end
    record.baseJobId, record.verifySurvivingItems = intent.jobId, true
    local proof = {}
    -- Work status reads this proof for every tracked camp work action.
    record.trapping = proof
    local created, action = pcall(class.new, class, actor, intent.square, owns, intent.effect, proof)
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "foraging_native_action_creation_failed"
    end
    return queueTrackedWork(actor, action, record, "foraging")
end

-- Fuel trips use the native actions without borrowing a camp job or changing
-- global player/queue bindings. Every callback retains its exact mission guard.
function actions.startExpeditionFuel(actor, intent)
    if not actor or type(intent) ~= "table" or type(intent.validate) ~= "function"
        or intent.validate() ~= true then return false, "fuel_action_stale" end
    local paths = { pump_can="TimedActions/ISTakeFuel", pump_car="Vehicles/TimedActions/ISRefuelFromGasPump",
        can_car="Vehicles/TimedActions/ISAddGasolineToVehicle", generator_fuel="TimedActions/ISAddFuel",
        generator_start="TimedActions/ISActivateGenerator", generator_stop="TimedActions/ISActivateGenerator",
        generator_connect="TimedActions/ISPlugGenerator", generator_disconnect="TimedActions/ISPlugGenerator",
        starter="Fluids/ISFluidTransferAction" }
    if paths[intent.kind] and type(require)=="function" then pcall(require,paths[intent.kind]) end
    local item, donor = intent.item, intent.donor
    local record, reason = prepareWorkInventory(actor, donor and {item,donor} or item and {item} or {}, item, donor)
    if not record then return false,reason end
    local okay, action
    if intent.kind=="pump_can" and ISTakeFuel then
        okay,action=pcall(ISTakeFuel.new,ISTakeFuel,actor,intent.pump,item)
        if okay and action then
            -- ISTakeFuel's final remainder currently adds to pump stock. Its
            -- integer pump API also needs cumulative, rather than per-beat,
            -- rounding. Only this LF-owned instance uses the corrected path.
            action.lfDelivered,action.lfCharged=0,0
            action.updateUse=function(self,delta)
                if intent.validate()~=true then self:forceStop() return end
                local fc=item:getFluidContainer()
                local present=fc:getAmount()
                local desired=math.min(self.itemTarget,self.itemStart+self.amount*math.max(0,math.min(1,delta)))
                local stock=intent.pump:getPipedFuelAmount()
                local infinite=SandboxVars and SandboxVars.FuelStationGasInfinite==true
                local available=infinite and desired-present or stock+self.lfCharged-self.lfDelivered
                local amount=math.min(math.max(0,desired-present),math.max(0,available),fc:getFreeCapacity())
                if amount>0 then
                    fc:addFluid(Fluid.Petrol,amount)
                    local actual=math.max(0,fc:getAmount()-present)
                    self.lfDelivered=self.lfDelivered+actual
                    local charged=math.ceil(self.lfDelivered-0.00001)
                    if not infinite and charged>self.lfCharged then
                        intent.pump:setPipedFuelAmount(math.max(0,stock-(charged-self.lfCharged)))
                    end
                    self.lfCharged=charged
                    item:syncItemFields()
                    if sendItemStats then sendItemStats(item) end
                end
            end
            action.complete=function(self)
                self:updateUse(1)
                return true
            end
        end
    elseif intent.kind=="pump_car" and ISRefuelFromGasPump then
        okay,action=pcall(ISRefuelFromGasPump.new,ISRefuelFromGasPump,actor,intent.part,intent.pump)
        if okay and action then
            -- The checked LF approach uses the same 1.6-tile fuel inlet reach
            -- as camp refuelling, rather than requiring a tile centre to fit
            -- inside the vehicle script's narrow area rectangle.
            action.isValid=function(self) return self.character==actor and intent.validate()==true end
        end
    elseif intent.kind=="can_car" and ISAddGasolineToVehicle then
        okay,action=pcall(ISAddGasolineToVehicle.new,ISAddGasolineToVehicle,actor,intent.part,item)
    elseif intent.kind=="generator_fuel" and ISAddFuel then
        okay,action=pcall(ISAddFuel.new,ISAddFuel,actor,intent.generator,item)
        if okay and action then
            action.complete=function(self)
                if intent.validate()~=true then return false end
                local fc=item:getFluidContainer()
                local amount=math.min(fc:getAmount(),math.max(0,(intent.targetFuel or 2)-intent.generator:getFuel()),
                    math.max(0,intent.generator:getMaxFuel()-intent.generator:getFuel()))
                if amount>0 then
                    fc:adjustAmount(fc:getAmount()-amount)
                    item:syncItemFields()
                    intent.generator:setFuel(intent.generator:getFuel()+amount)
                    intent.generator:sync()
                end
                return true
            end
        end
    elseif (intent.kind=="generator_start" or intent.kind=="generator_stop") and ISActivateGenerator then
        okay,action=pcall(ISActivateGenerator.new,ISActivateGenerator,actor,intent.generator,intent.kind=="generator_start")
    elseif (intent.kind=="generator_connect" or intent.kind=="generator_disconnect") and ISPlugGenerator then
        okay,action=pcall(ISPlugGenerator.new,ISPlugGenerator,actor,intent.generator,intent.kind=="generator_connect")
    elseif intent.kind=="starter" and ISFluidTransferAction and ISFluidContainer then
        local source,target=donor:getFluidContainer(),item:getFluidContainer()
        okay,action=pcall(ISFluidTransferAction.new,ISFluidTransferAction,actor,
            ISFluidContainer:new(source),source,ISFluidContainer:new(target),target,intent.amount)
        if okay and action then
            action.isValid=function(self)
                return self.character==actor and intent.validate()==true
                    and self.source:getOwner()==donor and self.target:getOwner()==item
                    and FluidContainer.CanTransfer(source,target)==true
            end
            action.start=function(self)
                self:setActionAnim("MixFluids")
                self:setOverrideHandModels(donor:getStaticModel(),item:getStaticModel())
                self.sound=actor:playSound("TransferLiquid")
            end
        end
    end
    if not okay or not action then restoreWorkInventory(actor,record) return false,"fuel_native_action_unavailable" end
    local valid,complete=action.isValid,action.complete
    action.isValid=function(self)
        if self.character~=actor or intent.validate()~=true then return false end
        -- The stock stop validator also rejects an empty/damaged generator.
        -- Shutting down our exact generator must still work in those states.
        if intent.kind=="generator_stop" then return intent.generator:isActivated() end
        return not valid or valid(self)==true
    end
    action.complete=function(self)
        if intent.validate()~=true then return false end
        local running=intent.generator and intent.generator:isActivated()
        local connected=intent.generator and intent.generator:isConnected()
        if intent.kind=="generator_start" or intent.kind=="generator_connect" then
            if self:isValid()~=true then return false end
        end
        local result=complete(self)
        if result~=false and intent.completed then intent.completed(running,connected) end
        return result
    end
    return queueTrackedWork(actor,action,record,"expedition_fuel")
end

-- Use the same stock timed action as a player. Its fluid and tank updates are
-- performed by the game; VehicleRefuel verifies both readings afterwards.
function actions.startVehicleRefuel(actor, vehicle, part, item, jobId)
    if actor == nil or vehicle == nil or part == nil or item == nil
        or type(ISAddGasolineToVehicle) ~= "table"
        or type(ISAddGasolineToVehicle.new) ~= "function" then
        return false, "vehicle_refuel_action_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, { item }, item, nil)
    if not record then return false, reason end
    local created, timedAction = pcall(ISAddGasolineToVehicle.new,
        ISAddGasolineToVehicle, actor, part, item)
    if not created or not timedAction then
        restoreWorkInventory(actor, record)
        return false, "vehicle_refuel_action_creation_failed"
    end
    local nativeValid = timedAction.isValid
    timedAction.isValid = function(self)
        if not SC.role("vehicleFuelling") or type(SC.role("vehicleFuelling").canContinue) ~= "function"
            or SC.role("vehicleFuelling").canContinue(actor, vehicle, part, item, jobId) ~= true then
            return false
        end
        return type(nativeValid) ~= "function" or nativeValid(self) == true
    end
    return queueTrackedWork(actor, timedAction, record, "vehicle_refuel")
end

-- The stock generator action owns the fluid transfer. Snapshot its immediate
-- completion rather than comparing distant tank readings: an activated
-- generator burns fuel while the companion is pouring.
function actions.startGeneratorService(actor, generator, operation, jobId)
    local class = operation == "repair" and ISFixGenerator or ISActivateGenerator
    if not class or not class.new then return false, "generator_service_action_unavailable" end
    local items={}
    if operation=="repair" then
        local inventory=SC.ControlUtil.inventory(actor)
        local scrap=SC.ControlUtil.call(inventory,"getFirstTypeRecurse","ElectronicsScrap")
        if not scrap then return false,"missing_supply:Base.ElectronicsScrap" end
        items[1]=scrap
    end
    local record, reason = prepareWorkInventory(actor, items, nil, nil)
    if not record then return false, reason end
    local okay, action = pcall(class.new, class, actor, generator, operation == "start")
    if not okay or not action then restoreWorkInventory(actor, record) return false, "generator_service_action_creation_failed" end
    local valid, complete = action.isValid, action.complete
    -- The base job owns repair continuation, cancellation and retry, rather
    -- than allowing stock repair to enqueue untracked follow-up actions.
    if operation == "repair" then action.continueFixing = function() end end
    action.isValid = function(self)
        return SC.role("generatorServicing").canContinue(actor, generator, jobId) == true and valid(self) == true
    end
    action.complete = function(self)
        if not self:isValid() then return false end
        return complete(self)
    end
    return queueTrackedWork(actor, action, record, "generator_service")
end

function actions.startGeneratorRefuel(actor, generator, item, jobId)
    if actor == nil or generator == nil or item == nil
        or type(ISAddFuel) ~= "table" or type(ISAddFuel.new) ~= "function" then
        return false, "generator_refuel_action_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, { item }, item, nil)
    if not record then return false, reason end
    local created, timedAction = pcall(ISAddFuel.new,
        ISAddFuel, actor, generator, item)
    if not created or not timedAction or type(timedAction.complete) ~= "function" then
        restoreWorkInventory(actor, record)
        return false, "generator_refuel_action_creation_failed"
    end
    local nativeValid, nativeComplete = timedAction.isValid, timedAction.complete
    timedAction.isValid = function(self)
        if not SC.role("generatorFuelling")
            or type(SC.role("generatorFuelling").canContinue) ~= "function"
            or SC.role("generatorFuelling").canContinue(actor, generator, item, jobId) ~= true then
            return false
        end
        return type(nativeValid) ~= "function" or nativeValid(self) == true
    end
    timedAction.complete = function(self)
        local fluidOkay, fluid = invoke(item, "getFluidContainer")
        local fuelOkay, fuelBefore = invoke(generator, "getFuel")
        local canOkay, canBefore = false, nil
        if fluidOkay then canOkay, canBefore = invoke(fluid, "getAmount") end
        local result = nativeComplete(self)
        local afterFuelOkay, fuelAfter = invoke(generator, "getFuel")
        local afterCanOkay, canAfter = invoke(fluid, "getAmount")
        if fuelOkay and canOkay and afterFuelOkay and afterCanOkay
            and SC.role("generatorFuelling")
            and type(SC.role("generatorFuelling").recordTransfer) == "function" then
            SC.role("generatorFuelling").recordTransfer(jobId, generator, item,
                fuelBefore, canBefore, fuelAfter, canAfter)
        end
        return result
    end
    return queueTrackedWork(actor, timedAction, record, "generator_refuel")
end

function actions.startTireInflation(actor, vehicle, part, pump, jobId, targetPsi)
    if not actor or not part or not pump or not targetPsi
        or type(ISInflateTire) ~= "table"
        or type(ISInflateTire.new) ~= "function" then
        return false, "tire_inflation_action_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, { pump }, pump, nil)
    if not record then return false, reason end
    local created, action = pcall(ISInflateTire.new, ISInflateTire,
        actor, part, pump, targetPsi)
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "tire_inflation_action_creation_failed"
    end
    local nativeValid = action.isValid
    action.isValid = function(self)
        return SC.role("vehicleUpkeep")
            and SC.role("vehicleUpkeep").canContinue(actor, vehicle, pump, jobId,
                part:getArea(), part) == true
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    return queueTrackedWork(actor, action, record, "inflate_tires")
end

function actions.startVehicleAreaApproach(actor, vehicle, area, jobId)
    if not actor or not vehicle or not area
        or type(ISPathFindAction) ~= "table"
        or type(ISPathFindAction.pathToVehicleArea) ~= "function" then
        return false, "vehicle_area_path_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, {}, nil, nil)
    if not record then return false, reason end
    local created, action = pcall(ISPathFindAction.pathToVehicleArea,
        ISPathFindAction, actor, vehicle, area)
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "vehicle_area_path_creation_failed"
    end
    -- The companion queue treats the player's unlimited (-1) duration as
    -- immediately complete. The path action still force-completes on arrival.
    action.maxTime = 5400
    local nativeValid = action.isValid
    action.isValid = function(self)
        return SC.role("vehicleUpkeep")
            and SC.role("vehicleUpkeep").canApproach(actor, vehicle, jobId) == true
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    return queueTrackedWork(actor, action, record, "vehicle_area_approach")
end

function actions.startVehicleWash(actor, vehicle, areaId, area, item, jobId)
    if not actor or not vehicle or not item or not areaId or not area
        or type(ISWashVehicle) ~= "table"
        or type(ISWashVehicle.new) ~= "function" then
        return false, "vehicle_wash_action_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, { item }, nil, nil)
    if not record then return false, reason end
    local created, action = pcall(ISWashVehicle.new, ISWashVehicle,
        actor, vehicle, areaId, area)
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "vehicle_wash_action_creation_failed"
    end
    -- The stock action uses maxTime=-1 for a player. The native companion
    -- queue completes that duration immediately, before updateWashing runs.
    -- A bounded segment still uses the stock animation and wash updates;
    -- VehicleUpkeep reads back progress and queues another segment if needed.
    local instantOkay, instant = invoke(actor, "isTimedActionInstant")
    action.maxTime = instantOkay and instant == true and 1 or 1800
    local nativeValid, nativeRemove = action.isValid, action.removeBlood
    action.isValid = function(self)
        return SC.role("vehicleUpkeep")
            and SC.role("vehicleUpkeep").canContinue(actor, vehicle, item, jobId, area)
                == true
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    -- Vanilla scans every water container in the actor's inventory. The job
    -- has borrowed one exact container and must never spend personal water.
    action.useWater = function(_, units)
        local okay, fluid = invoke(item, "getFluidContainer")
        if not okay or not fluid then return end
        local hasAmount, amount = invoke(fluid, "getAmount")
        if not hasAmount then return end
        local spent = math.min(tonumber(units) or 0, tonumber(amount) or 0)
        if spent <= 0 then return end
        invoke(fluid, "adjustAmount", amount - spent)
        if type(sendItemStats) == "function" then pcall(sendItemStats, item) end
    end
    action.removeBlood = function(self, bloodRemoved, waterUsed)
        local okay, fluid = invoke(item, "getFluidContainer")
        local hasAmount, amount = false, nil
        if okay and fluid then
            hasAmount, amount = invoke(fluid, "getAmount")
        end
        local units = hasAmount and math.min(math.floor(tonumber(amount) or 0),
            tonumber(waterUsed) or 0) or 0
        if units < 1 then
            if type(self.forceStop) == "function" then self:forceStop() end
            return
        end
        return nativeRemove(self, math.min(tonumber(bloodRemoved) or 0,
            units * ISWashVehicle.BLOOD_PER_WATER), units)
    end
    -- The native perform() automatically queues the next car side, which
    -- escapes the base-job receipt. This job selects and verifies each side.
    action.perform = function(self)
        if self.sound then self.character:stopOrTriggerSound(self.sound) end
        return ISBaseTimedAction.perform(self)
    end
    return queueTrackedWork(actor, action, record, "wash_vehicle")
end

-- Fill the job's borrowed empty vessel from a fixed clean source. The native
-- take-water action accounts for both the sink and container fluid exactly.
function actions.startVehicleWashFill(actor, item, source, jobId)
    if not actor or not item or not source
        or type(ISTakeWaterAction) ~= "table"
        or type(ISTakeWaterAction.new) ~= "function" then
        return false, "wash_sink_action_unavailable"
    end
    local record, reason = prepareWorkInventory(actor, { item }, nil, nil)
    if not record then return false, reason end
    local created, action = pcall(ISTakeWaterAction.new, ISTakeWaterAction,
        actor, item, source, false)
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "wash_sink_action_creation_failed"
    end
    if (tonumber(action.waterUnit) or 0) < 1 then
        restoreWorkInventory(actor, record)
        return false, "wash_sink_carry_capacity_low"
    end
    local nativeValid = action.isValid
    action.isValid = function(self)
        return SC.role("vehicleUpkeep") and SC.role("vehicleUpkeep").canFill(
            actor, item, source, jobId) == true
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    return queueTrackedWork(actor, action, record, "wash_vehicle_fill")
end

-- Queue one stock Build 42 farming action while retaining the same exclusive
-- timed-action ownership and hand/inventory restoration used by production.
-- The caller selects policy and supplies; this adapter only validates and
-- starts the native action. Real Farming skill remains the source of yield.
function actions.startFarmFluidDeposit(actor,item,object,amount,jobId,validate,observe)
    if not actor or type(validate)~="function" or type(observe)~="function"
        or validate()~=true or not amount or amount<=0 then return false,"farm_fluid_invalid" end
    local record,reason=prepareWorkInventory(actor,{item},item,nil)
    if not record then return false,reason end
    local _,donor=invoke(item,"getFluidContainer")
    local _,receiver=invoke(object,"getFluidContainer")
    local made,action=pcall(ISFluidTransferAction.new,ISFluidTransferAction,actor,
        ISFluidContainer:new(donor),donor,ISFluidContainer:new(receiver),receiver,amount)
    if not made or not action then restoreWorkInventory(actor,record) return false,"farm_fluid_unavailable" end
    action.isValid=function(self)
        return self.character==actor and self.source:getOwner()==item and self.target:getOwner()==object
            and validate()==true and FluidContainer.CanTransfer(donor,receiver)==true
    end
    local update,complete=action.update,action.complete
    local function effect(self,fn)
        if not self:isValid() then self:forceStop() return false end
        local a,b=donor:getAmount(),receiver:getAmount()
        local result=fn(self)
        if observe(a,b)~=true then self:forceStop() return false end
        return result
    end
    action.update=function(self) return effect(self,update) end
    action.complete=function(self) return effect(self,complete) end
    record.baseJobId=jobId
    return queueTrackedWork(actor,action,record,"farm_milk_store")
end

function actions.startMedicKitTransfer(actor,item,source,destination,kit,validate)
    if type(validate)~="function" or validate()~=true
        or not SC.GameplayUtil.inventoryContains(source,item) then return false,"medic_kit_transfer_changed" end
    local record,reason=prepareWorkInventory(actor,{},nil,nil)
    if not record then return false,reason end
    local made,action=pcall(ISInventoryTransferAction.new,ISInventoryTransferAction,
        actor,item,source,destination,100)
    if not made or not action then restoreWorkInventory(actor,record) return false,"medic_kit_action_missing" end
    local original,start=action.isValid,action.start
    action.canMergeAction=function() return false end
    action.isValid=function(self)
        return self.character==actor and validate()==true and SC.GameplayUtil.inventoryContains(source,item)
            and SC.GameplayUtil.containerHasRoom(destination,actor,item)==true and original(self)==true
    end
    action.start=function(self)
        start(self)
        self.selectedContainer=nil
        local model=select(2,invoke(kit,"getStaticModel"))
        if model then self:setOverrideHandModels(nil,model) end
    end
    return queueTrackedWork(actor,action,record,"medic_kit")
end

function actions.startFarmManure(actor,tool,square,jobId,validate,commit)
    if not actor or not ISPickupDung or type(validate)~="function" or validate(true)~=true then
        return false,"animal_manure_changed"
    end
    local record,reason=prepareWorkInventory(actor,{tool},tool,nil)
    if not record then return false,reason end
    local made,action=pcall(ISPickupDung.new,ISPickupDung,actor,tool,square,1)
    if not made or not action then restoreWorkInventory(actor,record) return false,"animal_manure_action_missing" end
    local original=action.complete
    action.isValid=function(self) return self.character==actor and self.item==tool and validate(false)==true end
    action.complete=function(self)
        if not self:isValid() or validate(true)~=true then return false end
        local result=original(self)
        if result~=true then return false end
        return commit()==true
    end
    record.baseJobId=jobId
    return queueTrackedWork(actor,action,record,"farm_animal_manure")
end

function actions.startAnimal(actor, intent)
    if not actor or type(intent) ~= "table" or type(intent.validate) ~= "function"
        or intent.validate() ~= true then return false, "animal_action_invalid" end
    local item, object = intent.item, intent.object
    local record, reason = prepareWorkInventory(actor, intent.items or (item and { item } or {}), item, nil)
    if not record then return false, reason end
    local action, created
    if intent.operation == "animal_water" and ISFluidTransferAction and ISFluidContainer then
        local _, donor = invoke(item, "getFluidContainer")
        local _, receiver = invoke(object, "getFluidContainer")
        if donor and receiver then
            local amount = math.min(donor:getAmount(), math.max(0, intent.high - receiver:getAmount()))
            if amount > 0 then
                created, action = pcall(ISFluidTransferAction.new, ISFluidTransferAction,
                    actor, ISFluidContainer:new(donor), donor, ISFluidContainer:new(receiver), receiver, amount)
            end
        end
        if created and action then
            -- The stock UI validator consults getPlayer(). Bind this instance
            -- to its real companion, item and trough instead.
            action.isValid = function(self)
                return self.character == actor and self.source:getOwner() == item
                    and self.target:getOwner() == object and intent.validate() == true
                    and FluidContainer.CanTransfer(donor, receiver) == true
            end
            action.start = function(self)
                self:setActionAnim("MixFluids")
                self:setOverrideHandModels(item:getStaticModel(), nil)
                self.sound = actor:playSound("AnimalFeederAddWater")
            end
        end
    elseif intent.operation == "animal_feed" and ISInventoryTransferAction then
        local okay, destination = invoke(object, "getContainer")
        if okay and destination then
            created, action = pcall(ISInventoryTransferAction.new, ISInventoryTransferAction,
                actor, item, actor:getInventory(), destination, 100)
            if created and action then
                action.canMergeAction = function() return false end
                local start, update = action.start, action.update
                action.start = function(self)
                    start(self)
                    -- Stock transfer animation selects the local player's loot
                    -- panel. Companions have no such panel; retain the native
                    -- transfer and animation without that UI-only binding.
                    self.selectedContainer = nil
                end
                action.update = function(self)
                    actor:faceThisObject(object)
                    return update(self)
                end
            end
        end
    elseif intent.operation=="animal_milk" and ISMilkAnimal
        and type(intent.milkGuard)=="function" and type(intent.milkCommit)=="function"
        and type(intent.milkResult)=="table" then
        created,action=pcall(ISMilkAnimal.new,ISMilkAnimal,actor,object,item,intent.right==true,false)
        if created and action then
            local milk=action.milk
            action.milk=function(self)
                if self.character~=actor or self.animal~=object or self.bucket~=item
                    or intent.validate()~=true then
                    intent.milkResult.reason="animal_milk_interrupted" self:forceStop() return
                end
                local allowed,detail=intent.milkGuard()
                if not allowed then
                    intent.milkResult.reason=detail self:forceStop() return
                end
                local donor=object:getData():getMilkQuantity()
                local amount=item:getFluidContainer():getAmount()
                local okay=pcall(milk,self)
                -- Native milk() retains animation, stress, XP, sync and its
                -- measured animal transfer. Never replay or compensate it.
                if not okay or self.bucket~=item or intent.milkCommit(donor,amount)~=true then
                    intent.milkResult.reason="animal_milk_uncertain" self:forceStop()
                end
            end
        end
    elseif intent.operation=="animal_shear" and ISShearAnimal and type(intent.shearResult)=="table"
        and type(intent.shearResult.before)=="function" and type(intent.shearResult.after)=="function"
        and type(intent.shearOwns)=="function" then
        created,action=pcall(ISShearAnimal.new,ISShearAnimal,actor,object,item)
        if created and action then
            local update=action.update
            local result=intent.shearResult
            local function cleanup(self)
                if self.character~=actor or self.animal~=object then return end
                pcall(self.stopSound,self)
                invoke(actor,"setVariable","shearanimal",false)
                if intent.shearOwns() then
                    local _,behavior=invoke(object,"getBehavior")
                    invoke(behavior,"setBlockMovement",false)
                end
            end
            result.cleanup=function() cleanup(action) end
            for _,method in ipairs({"stop","forceStop","perform","complete"}) do
                local native=action[method]
                action[method]=function(self,...)
                    local okay,value
                    if intent.shearOwns() then okay,value=pcall(native,self,...)
                    elseif method=="complete" then okay,value=true,true
                    else okay,value=pcall(ISBaseTimedAction[method],self,...) end
                    cleanup(self)
                    if not okay then result.reason="animal_shear_uncertain" return false end
                    return value
                end
            end
            action.update=function(self)
                if self.character~=actor or self.animal~=object or self.shear~=item
                    or intent.validate()~=true then result.reason="animal_shear_interrupted" self:forceStop() return end
                local due=math.floor((self.timer+getGameTime():getMultiplier())/self.timePerLiter)>self.lastTimer
                local proof,why
                if due then
                    local checked
                    checked,proof,why=pcall(result.before)
                    if not checked or not proof then
                        result.reason=checked and why or "animal_shear_uncertain"
                        self:forceStop() return
                    end
                end
                local okay=pcall(update,self)
                if proof then
                    local checked,captured,reason=pcall(result.after,proof)
                    if not checked or not captured then
                        result.reason="animal_shear_uncertain" okay=false
                    end
                end
                if not okay then result.reason="animal_shear_uncertain" self:forceStop() end
            end
        end
    elseif intent.operation == "animal_soothe" and ISPetAnimal
        and type(intent.sootheResult) == "table" and type(intent.shearOwns) == "function" then
        -- Empty real hands before stock forceDropHeavyItems: retain bags/tools
        -- in their inventory and restore them using the ordinary work record.
        local a = invoke(actor, "setPrimaryHandItem", nil)
        local b = invoke(actor, "setSecondaryHandItem", nil)
        if a and b then created, action = pcall(ISPetAnimal.new, ISPetAnimal, actor, object) end
        if created and action then
            local result, nativeComplete = intent.sootheResult, action.complete
            local attempted = false
            local function cleanup()
                if not intent.shearOwns() then return end
                invoke(actor, "setVariable", "petanimal", false)
                invoke(object, "clearVariable", "idleAction")
                local _, behavior = invoke(object, "getBehavior")
                invoke(behavior, "setBlockMovement", false)
            end
            result.cleanup = cleanup
            local start = action.start
            action.start = function(self)
                if intent.validate() ~= true then self:forceStop() return end
                return start(self)
            end
            action.complete = function(self)
                if attempted then return result.applied == true end
                if self.character ~= actor or self.animal ~= object or intent.validate() ~= true then return false end
                attempted = true -- A failed native call is never replayed.
                local okay, value = pcall(nativeComplete, self)
                result.applied = okay and value == true
                if not result.applied then result.reason = "animal_soothe_uncertain" end
                cleanup()
                return result.applied
            end
            -- Stock petting can commit from both the animation event and
            -- complete(). Route both through that same once-only native call.
            action.animEvent = function(self, event)
                if event == "pettingFinished" then self:complete() self:forceStop() end
            end
            for _, method in ipairs({ "stop", "forceStop", "perform" }) do
                action[method] = function(self, ...)
                    cleanup()
                    return ISBaseTimedAction[method](self, ...)
                end
            end
        end
    elseif intent.operation == "animal_egg" and ISHutchGrabEgg and intent.nest then
        created, action = pcall(ISHutchGrabEgg.new, ISHutchGrabEgg, actor, intent.nest, object)
        if created and action then
            action.tree = object -- stock waitToStart otherwise faces an unset field
            action.maxTime = action.timePerEgg + 5
        end
    elseif (intent.operation == "animal_open" or intent.operation == "animal_close")
        and ISToggleHutchDoor and type(ISToggleHutchDoor.new)=="function" then
        created, action = pcall(ISToggleHutchDoor.new, ISToggleHutchDoor, actor, object)
    elseif intent.operation == "animal_hatch_open" and ISToggleHutchEggHatchDoor then
        created, action = pcall(ISToggleHutchEggHatchDoor.new, ISToggleHutchEggHatchDoor, actor, object)
    elseif intent.operation == "animal_clean_floor" and ISHutchCleanFloor then
        created, action = pcall(ISHutchCleanFloor.new, ISHutchCleanFloor,
            actor, object, intent.water, item, intent.cleaner)
        if created and action then action.tree = object end
    elseif intent.operation == "animal_clean_nest" and ISHutchCleanNest then
        created, action = pcall(ISHutchCleanNest.new, ISHutchCleanNest, actor, object, nil)
        if created and action then action.tree = object end
    end
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "animal_native_action_unavailable"
    end
    local valid = action.isValid
    action.isValid = function(self)
        return self.character == actor and intent.validate() == true
            and (type(valid) ~= "function" or valid(self) == true)
    end
    -- Native actions can change resources during update or perform. Validate
    -- this instance at every effect boundary, never a global vanilla wrapper.
    local committed=false
    for _, method in ipairs({ "update", "perform", "complete" }) do
        local native = action[method]
        if type(native) == "function" then
            action[method] = function(self, ...)
                if method=="complete" and committed then return true end
                local milkCleanup=(intent.operation=="animal_milk" or intent.operation=="animal_shear"
                    or intent.operation=="animal_soothe") and method~="update"
                if not milkCleanup and not (method=="perform" and committed) and (intent.validate() ~= true
                    or method=="complete" and intent.beforeCommit and intent.beforeCommit()~=true) then
                    if intent.operation=="animal_milk" then intent.milkResult.reason="animal_milk_interrupted" end
                    self:forceStop() return false
                end
                local result=native(self, ...)
                if method=="complete" and result==true then committed=true end
                return result
            end
        end
    end
    return queueTrackedWork(actor, action, record, "farm_" .. intent.operation)
end

-- Water weighs a kilogram per litre, including tainted water. The stock
-- action uses inventory capacity (often 50), rather than safe carry weight.
-- Cap its own transfers; never remove fluid or replay a partially filled can.
function actions.limitWorkWaterFill(actor, action, maximum, validate)
    local U = SC.GameplayUtil
    if not U or not U.projectedCarryLoad or not action.item then return false end
    -- Native hand models still show the bucket. Keep its real weight in the
    -- root inventory until completion, without a temporary equipped discount.
    if select(2, invoke(actor, "getPrimaryHandItem")) == action.item then
        invoke(actor, "setPrimaryHandItem", nil)
    end
    if select(2, invoke(actor, "getSecondaryHandItem")) == action.item then
        invoke(actor, "setSecondaryHandItem", nil)
    end
    local function room()
        local weight, limit = U.projectedCarryLoad(actor, false)
        return math.max(0, (tonumber(limit) or 0) - (tonumber(weight) or math.huge) - 0.15)
    end
    action.waterUnit = math.min(tonumber(action.waterUnit) or 0,
        tonumber(maximum) or math.huge, room())
    if action.waterUnit < math.min(tonumber(maximum) or 0.2, 0.2) - 0.0001 then return false end
    action.endUsedAmount = (tonumber(action.startUsedAmount) or 0) + action.waterUnit
    action.maxTime = action:getDuration()
    local transfer, valid = action.transferFluid, action.isValid
    local item, source = action.item, action.waterObject
    local function current(self)
        return self.character == actor and self.item == item and self.waterObject == source
            and U.inventoryContains(U.inventory(actor), item)
            and select(2, invoke(actor, "isDead")) ~= true
            and (not validate or validate() == true)
    end
    action.isValid = function(self)
        return current(self) and valid(self) == true
    end
    action.transferFluid = function(self, amount)
        if not current(self) then return end
        local _, fluid = invoke(item, "getFluidContainer")
        local _, present = invoke(fluid, "getAmount")
        if not present then return end
        local remaining = math.max(0, self.endUsedAmount - present)
        amount = math.min(math.max(0, tonumber(amount) or 0), remaining, room())
        if amount > 0 then return transfer(self, amount) end
    end
    return true
end

-- Camp crops are shared. Vanilla gives harvest XP only to the character whose
-- player number planted the crop: 0 for the player, 3 for every companion. A
-- companion harvesting the player's crop, or the player harvesting one a
-- companion sowed, earned nothing. These two wrappers make whoever harvests a
-- camp crop earn vanilla's own harvest XP, exactly once.
local function serverPlant(plant)
    local system = type(SFarmingSystem) == "table" and SFarmingSystem.instance or nil
    if system == nil or type(plant) ~= "table" then return nil, nil end
    local found, server = pcall(system.getLuaObjectAt, system, plant.x, plant.y, plant.z)
    return found and type(server) == "table" and server or nil, system
end

local function campOwner()
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    local number = player and select(2, invoke(player, "getPlayerNum"))
    return tonumber(number) or 0
end

-- Grants vanilla's SFarmingSystem:gainXp after a successful harvest that the
-- stock complete() skipped because someone else in this game planted the crop.
function actions.shareHarvestXp(actor, timedAction)
    local native = timedAction.complete
    if type(native) ~= "function" then return false end
    timedAction.complete = function(self, ...)
        local server, system = serverPlant(self.plant)
        local _, number = invoke(self.character, "getPlayerNum")
        local mine = tonumber(number)
        local owner = server and tonumber(server.owner) or nil
        local share
        if server and owner ~= nil and mine ~= nil and owner ~= mine and server.hasVegetable == true then
            share = { health = tonumber(server.health) or 0, badCare = server.badCare == true }
        end
        local result = native(self, ...)
        if share and server.hasVegetable ~= true and type(system.gainXp) == "function" then
            pcall(system.gainXp, system, self.character, share)
        end
        return result
    end
    return true
end

-- Records a crop a companion sows as the player's, so the player's own harvest
-- of it earns vanilla XP as well. The owner field has no other use.
function actions.recordCampSowing(actor, timedAction)
    local native = timedAction.complete
    if type(native) ~= "function" then return false end
    timedAction.complete = function(self, ...)
        local result = native(self, ...)
        local server = serverPlant(self.plant)
        local _, number = invoke(self.character, "getPlayerNum")
        local mine = tonumber(number)
        if server and mine ~= nil and tonumber(server.owner) == mine then
            local owner = campOwner()
            if owner ~= mine then
                server.owner = owner
                pcall(server.saveData, server)
            end
        end
        return result
    end
    return true
end

function actions.startFarm(actor, intent)
    if actor == nil or type(intent) ~= "table" then
        return false, "farm intent is required"
    end
    local operation = tostring(intent.operation or "")
    local item = intent.item
    local items = item and { item } or {}
    local primary = item
    local record, prepareReason = prepareWorkInventory(actor, items, primary, nil)
    if not record then return false, prepareReason end

    local created, timedAction
    if operation == "plow" and type(ISPlowAction) == "table"
        and type(ISPlowAction.new) == "function" and intent.square ~= nil then
        created, timedAction = pcall(ISPlowAction.new, ISPlowAction,
            actor, intent.square, item)
    elseif operation == "sow" and type(ISSeedActionNew) == "table"
        and type(ISSeedActionNew.new) == "function" and item ~= nil
        and intent.cropType ~= nil and intent.plant ~= nil then
        created, timedAction = pcall(ISSeedActionNew.new, ISSeedActionNew,
            actor, item, intent.cropType, intent.plant)
    elseif operation == "water" and type(ISWaterPlantAction) == "table"
        and type(ISWaterPlantAction.new) == "function" and item ~= nil
        and intent.square ~= nil then
        local uses = math.max(1, math.floor(tonumber(intent.uses) or 1))
        created, timedAction = pcall(ISWaterPlantAction.new, ISWaterPlantAction,
            actor, item, uses, intent.square, 20 + 6 * uses)
    elseif operation == "harvest" and type(ISHarvestPlantAction) == "table"
        and type(ISHarvestPlantAction.new) == "function" and intent.plant ~= nil then
        created, timedAction = pcall(ISHarvestPlantAction.new, ISHarvestPlantAction,
            actor, intent.plant, 100)
    elseif operation == "compost" and type(ISFertilizeAction) == "table"
        and type(ISFertilizeAction.new) == "function" and item ~= nil
        and intent.plant ~= nil then
        created, timedAction = pcall(ISFertilizeAction.new, ISFertilizeAction,
            actor, item, intent.plant, 100)
    elseif operation == "cure" and type(ISCurePlantAction) == "table"
        and type(ISCurePlantAction.new) == "function" and item ~= nil
        and intent.plant ~= nil and intent.cure ~= nil then
        local uses = math.max(1, math.floor(tonumber(intent.uses) or 1))
        created, timedAction = pcall(ISCurePlantAction.new, ISCurePlantAction,
            actor, item, uses, intent.plant, 10 * uses * 10, intent.cure)
    elseif operation == "fill_water" and type(ISTakeWaterAction) == "table"
        and type(ISTakeWaterAction.new) == "function" and item ~= nil
        and intent.object ~= nil then
        local taintedOk, tainted = invoke(intent.object, "isTaintedWater")
        created, timedAction = pcall(ISTakeWaterAction.new, ISTakeWaterAction,
            actor, item, intent.object, taintedOk and tainted == true)
    else
        restoreWorkInventory(actor, record)
        return false, "native farm action is unavailable or incomplete: " .. operation
    end
    if not created or timedAction == nil then
        restoreWorkInventory(actor, record)
        return false, created and "farm action was not created" or tostring(timedAction)
    end
    if operation == "fill_water" and not actions.limitWorkWaterFill(
        actor, timedAction, intent.amount, intent.validate) then
        restoreWorkInventory(actor, record)
        return false, "farm_water_carry_capacity_low"
    end
    if operation == "harvest" then actions.shareHarvestXp(actor, timedAction)
    elseif operation == "sow" then actions.recordCampSowing(actor, timedAction) end
    if intent.farmerRole == true and tonumber(timedAction.maxTime) ~= nil
        and tonumber(timedAction.maxTime) > 1 then
        local multiplier = SC.Config.get("farmFarmerDurationMultiplier")
        timedAction.maxTime = math.max(1, math.floor(timedAction.maxTime * multiplier))
        if tonumber(timedAction.maxTimeInit) ~= nil then
            timedAction.maxTimeInit = timedAction.maxTime
        end
    end
    return queueTrackedWork(actor, timedAction, record, "farm_" .. operation)
end

-- Stock Build 42 cleaning chooses its own wall/floor scrub pose and commits
-- the bleach/cleaning-liquid cost and stain removal. Keep its native queue
-- ownership and restore the companion's previous hand items afterward.
function actions.startCleaningFluidTransfer(actor, source, bucket, amount, jobId, fromWorld, proof)
    amount = tonumber(amount)
    if not actor or not source or not bucket or not amount or amount ~= amount
        or amount <= 0 or amount > 2.001 or not SC.role("cleaningWork")
        or SC.role("cleaningWork").canMixCleaning(actor, jobId, source, bucket, fromWorld) ~= true then
        return false, "cleaning_transfer_invalid"
    end
    local items = fromWorld and { bucket } or { source, bucket }
    local record, reason = prepareWorkInventory(actor, items, bucket, nil)
    if not record then return false, reason end
    local action, created
    if fromWorld then
        created, action = pcall(ISTakeWaterAction.new, ISTakeWaterAction,
            actor, bucket, source, select(2, invoke(source, "isTaintedWater")) == true)
        if created and action then
            if not actions.limitWorkWaterFill(actor, action, amount, function()
                return SC.role("cleaningWork").canMixCleaning(actor, jobId, source, bucket, true)
            end) or action.waterUnit + 0.0001 < amount then
                restoreWorkInventory(actor, record)
                return false, "cleaning_carry_capacity_low"
            end
        end
    elseif type(ISFluidContainer) == "table" and type(ISFluidTransferAction) == "table" then
        local _, donor = invoke(source, "getFluidContainer")
        local _, receiver = invoke(bucket, "getFluidContainer")
        if donor and receiver then
            local a, b = ISFluidContainer:new(donor), ISFluidContainer:new(receiver)
            created, action = pcall(ISFluidTransferAction.new, ISFluidTransferAction,
                actor, a, donor, b, receiver, amount)
        end
    end
    if not created or not action then
        restoreWorkInventory(actor, record)
        return false, "cleaning_transfer_action_unavailable"
    end
    -- ISFluidUtil's UI validator falls back to getPlayer(). This instance is
    -- owned by the exact LF actor and never changes that global validator.
    action.isValid = function(self)
        if self.character ~= actor or not SC.role("cleaningWork") or SC.role("cleaningWork").canMixCleaning(
            actor, jobId, source, bucket, fromWorld) ~= true then return false end
        if fromWorld then
            return self.item == bucket and self.waterObject == source
                and select(2, invoke(source, "hasFluid")) == true
        end
        if self.source:getOwner() ~= source or self.target:getOwner() ~= bucket then return false end
        return FluidContainer.CanTransfer(self.source:getFluidContainer(), self.target:getFluidContainer()) == true
    end
    if proof then
        -- Observe native accounting at each effect boundary, without changing
        -- its transfer algorithm or replacing fluid lost between callbacks.
        proof.observed = type(action.update) == "function" and type(action.complete) == "function"
        for _, method in ipairs({ "update", "complete" }) do
            local native = action[method]
            if type(native) == "function" then
                action[method] = function(self, ...)
                    if proof.uncertain or proof.inFlight or not self:isValid() then
                        self:forceStop() return false
                    end
                    local before = SC.role("cleaningSupplies").inspect(bucket)
                    local donor = not fromWorld and SC.role("cleaningSupplies").inspect(source) or nil
                    if not before or not fromWorld and not donor then proof.uncertain = true return false end
                    proof.inFlight = true
                    local okay, result = pcall(native, self, ...)
                    local after = SC.role("cleaningSupplies").inspect(bucket)
                    local debit = not fromWorld and SC.role("cleaningSupplies").inspect(source) or nil
                    local credit = after and after.amount - before.amount
                    if not okay or not credit or credit < -0.0001
                        or credit > amount + 0.001
                        or not fromWorld and (not debit or math.abs(donor.amount - debit.amount - credit) > 0.001) then
                        proof.uncertain = true
                    else proof.observed = true proof.credit = (proof.credit or 0) + credit end
                    proof.inFlight = nil
                    if proof.uncertain then self:forceStop() return false end
                    return result
                end
            end
        end
    end
    record.baseJobId = jobId
    return queueTrackedWork(actor, action, record, fromWorld and "cleaning_fill" or "cleaning_mix")
end

function actions.startCleanBlood(actor, square, tool, cleaner)
    if actor == nil or square == nil or tool == nil or cleaner == nil then
        return false, "cleaning target and supplies are required"
    end
    if type(ISCleanBlood) ~= "table" or type(ISCleanBlood.new) ~= "function" then
        return false, "native cleaning action is unavailable"
    end
    local twoHanded, checked = invoke(tool, "isTwoHandWeapon")
    local secondary = checked and twoHanded == true and tool or cleaner
    local record, prepareReason = prepareWorkInventory(actor,
        { tool, cleaner }, tool, secondary)
    if not record then return false, prepareReason end
    local created, action = pcall(ISCleanBlood.new, ISCleanBlood,
        actor, square, cleaner)
    if not created or action == nil then
        restoreWorkInventory(actor, record)
        return false, created and "native cleaning action was not created"
            or tostring(action)
    end
    return queueTrackedWork(actor, action, record, "clean_base")
end

local function removeBarricadeTool(actor, object)
    local barricadeOk, barricade = invoke(object, "getBarricadeForCharacter", actor)
    if not barricadeOk or barricade == nil then
        return nil, nil, "companion cannot reach the selected barricade side"
    end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then
        return nil, nil, "actor inventory is unavailable"
    end
    local metalOk, metal = invoke(barricade, "isMetal")
    local barsOk, metalBars = invoke(barricade, "isMetalBar")
    local tool
    if (metalOk and metal == true) or (barsOk and metalBars == true) then
        local foundOk
        foundOk, tool = invoke(inventory, "getFirstTypeEvalRecurse", "BlowTorch", function(item)
            local usesOk, uses = invoke(item, "getCurrentUses")
            return usesOk and tonumber(uses) and tonumber(uses) >= 1
        end)
        if not foundOk or tool == nil then
            return barricade, nil, "companion needs a fueled blowtorch"
        end
    else
        local removeTag = workTag("REMOVE_BARRICADE")
        if removeTag == nil then
            return barricade, nil, "native remove barricade item tag is unavailable"
        end
        local foundOk
        foundOk, tool = invoke(inventory, "getFirstTagEvalRecurse", removeTag, function(item)
            local brokenOk, broken = invoke(item, "isBroken")
            return not brokenOk or broken ~= true
        end)
        if not foundOk or tool == nil then
            return barricade, nil, "companion needs a pry or remove-barricade tool"
        end
    end
    return barricade, tool
end
actions._removeBarricadeToolForTests = removeBarricadeTool

local function startRemoveBarricade(actor, intent, provider)
    if intent.object == nil then return false, "remove barricade intent has no object" end
    local handled, reason = useProvider(provider, "removeBarricade", actor, intent.object, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISUnbarricadeAction) ~= "table"
        or type(ISUnbarricadeAction.new) ~= "function" then
        return false, "native remove barricade action is unavailable"
    end
    local _, tool, toolReason = removeBarricadeTool(actor, intent.object)
    if tool == nil then return false, toolReason end
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool, nil)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(
        ISUnbarricadeAction.new, ISUnbarricadeAction, actor, intent.object)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "remove_barricade")
end

local function startDismantle(actor, intent, provider)
    if intent.object == nil then return false, "dismantle intent has no object" end
    local handled, reason = useProvider(provider, "dismantle", actor, intent.object, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISDismantleAction) ~= "table" or type(ISDismantleAction.new) ~= "function" then
        return false, "native dismantle action is unavailable"
    end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "actor inventory is unavailable" end
    local sawTag, screwdriverTag = workTag("SAW"), workTag("SCREWDRIVER")
    if sawTag == nil or screwdriverTag == nil then
        return false, "native dismantle item tags are unavailable"
    end
    local function notBroken(item)
        local brokenOk, broken = invoke(item, "isBroken")
        return not brokenOk or broken ~= true
    end
    local sawOk, saw = invoke(inventory, "getFirstTagEvalRecurse", sawTag, notBroken)
    local driverOk, screwdriver = invoke(
        inventory, "getFirstTagEvalRecurse", screwdriverTag, notBroken)
    if not sawOk or saw == nil then return false, "companion needs a saw" end
    if not driverOk or screwdriver == nil then
        return false, "companion needs a screwdriver"
    end
    local record, prepareReason = prepareWorkInventory(actor, { saw, screwdriver }, nil, nil)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(
        ISDismantleAction.new, ISDismantleAction, actor, intent.object)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "dismantle")
end

local function unbrokenItem(item)
    if item == nil then return false end
    local brokenOk, broken = invoke(item, "isBroken")
    return not brokenOk or broken ~= true
end

local function taggedWorkTool(actor, supplied, tagName)
    if supplied ~= nil then return unbrokenItem(supplied) and supplied or nil end
    local tag = workTag(tagName)
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if tag == nil or not inventoryOk or inventory == nil then return nil end
    local foundOk, found = invoke(inventory, "getFirstTagEvalRecurse", tag, unbrokenItem)
    return foundOk and found or nil
end

function actions.doorBashTool(actor)
    return taggedWorkTool(actor, nil, "CHOP_TREE")
end

local function newJavaList(values)
    local listClass = type(_G) == "table" and rawget(_G, "ArrayList") or nil
    if type(listClass) ~= "table" and type(listClass) ~= "userdata" then return nil end
    local created, list = pcall(function() return listClass.new() end)
    if not created or list == nil then return nil end
    for _, value in ipairs(values or {}) do
        local added = invoke(list, "add", value)
        if not added then return nil end
    end
    return list
end

-- Build 42 resolves handcraft recipes by their script name. Keep the lookup
-- here so the production layer never touches ScriptManager directly.
local function craftRecipe(name)
    local manager = type(_G) == "table" and rawget(_G, "getScriptManager") or nil
    if type(manager) ~= "function" then return nil end
    local managerOk, scripts = pcall(manager)
    if not managerOk or scripts == nil then return nil end
    for _, candidate in ipairs({ name, string.match(name, "[^%.]+$") }) do
        local found, recipe = invoke(scripts, "getCraftRecipe", candidate)
        if found and recipe ~= nil then return recipe end
    end
    return nil
end

-- Habit actions own the exact carried supplies until their receipts settle.
function habitAction.ownsContainer(record, container)
    if not container or not record.inventory then return false end
    for _ = 1, 12 do
        if container == record.inventory then return true end
        local bagRead, bag = invoke(container, "getContainingItem")
        if not bagRead or not bag then return false end
        local parentRead, parent = invoke(bag, "getContainer")
        if not parentRead or not parent
            or SC.GameplayUtil.containerContainsIdentity(parent, bag) ~= true then return false end
        container = parent
    end
    return false
end

function habitAction.ownsItem(record, item)
    local read, source = invoke(item, "getContainer")
    return read and source and habitAction.ownsContainer(record, source)
        and SC.GameplayUtil.containerContainsIdentity(source, item) == true
end

function habitAction.stage(record, item)
    if not habitAction.ownsItem(record, item) then return false end
    local _, source = invoke(item, "getContainer")
    if source == record.inventory then return true end
    local moved = SC.role("verifiedTransfer") and SC.role("verifiedTransfer").transferVerified
        and SC.role("verifiedTransfer").transferVerified(source, record.inventory, item, record.actor)
    if not moved then return false end
    record.staged[#record.staged + 1] = { item = item, originalContainer = source }
    return true
end

function habitAction.restore(record)
    for index = #record.staged, 1, -1 do
        local entry = record.staged[index]
        local _, current = invoke(entry.item, "getContainer")
        if current == record.inventory and habitAction.ownsItem(record, entry.item)
            and habitAction.ownsContainer(record, entry.originalContainer) then
            local returned = restoreNeedsItem(record.actor, entry)
            if not returned then return false end
        end
        table.remove(record.staged, index)
    end
    return true
end

function habitAction.queue(record)
    local api = ISTimedActionQueue
    if not api or type(api.getTimedActionQueue) ~= "function" then return nil end
    return api.getTimedActionQueue(record.actor)
end

function habitAction.enqueue(record, action)
    local queue = habitAction.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, record.kind .. "_queue_busy"
    end
    local valid, ready = pcall(function()
        return (type(action.isValidStart) ~= "function" or action:isValidStart() == true)
            and action:isValid() == true
    end)
    if not valid or not ready then return false, record.kind .. "_inputs_changed" end
    record.timedAction = action
    local queued = pcall(ISTimedActionQueue.add, action)
    if not queued or queue.current ~= action or queue.queue[1] ~= action then
        cancelOwnedTimedAction(queue, action)
        return false, record.kind .. "_queue_rejected"
    end
    return true
end

function habitAction.stopQueueAction(record, action)
    local queue = habitAction.queue(record)
    if not queue then return end
    local wasCurrent = queue.current == action
    cancelOwnedTimedAction(queue, action)
    -- A vanilla stop clears unrelated entries. Advance the remaining queue
    -- the normal way once our own deferred or active native action is stopped.
    if wasCurrent and queue.current == nil and queue.queue[1] and type(queue.onCompleted) == "function" then
        queue:onCompleted(action)
    end
end

function firstAid.rootOwns(record, item)
    local okay, container = invoke(item, "getContainer")
    return okay and container == record.inventory
        and SC.GameplayUtil.containerContainsIdentity(record.inventory, item) == true
end

function firstAid.consumed(record, item)
    local okay, container = invoke(item, "getContainer")
    return okay and container == nil
        and SC.GameplayUtil.containerContainsIdentity(record.inventory, item) == false
end

function firstAid.partMatches(record)
    local read, body = invoke(record.patient, "getBodyDamage")
    local typed, partType = invoke(record.part, "getType")
    if not read or not typed or not partType then return false end
    local found, current = invoke(body, "getBodyPart", partType)
    return found and current == record.part
end

function firstAid.observe(record)
    local xpRead, xpModel = invoke(record.actor, "getXp")
    local earned, score = invoke(xpModel, "getXP", Perks.Doctor)
    if not xpRead or not earned or not tonumber(score) then return nil end
    local part = record.part
    if record.splint then
        local stateRead, active = invoke(part, "isSplint")
        local amountRead, factor = invoke(part, "getSplintFactor")
        local typeRead, fullType = invoke(part, "getSplintItem")
        local flagRead, eligible = invoke(part, "isGetSplintXp")
        if not stateRead or not amountRead or not typeRead or not flagRead
            or type(active) ~= "boolean" or type(eligible) ~= "boolean"
            or not tonumber(factor) then return nil end
        return { attached = active, amount = tonumber(factor), fullType = fullType,
            eligible = eligible, xp = tonumber(score) }
    end
    local stateRead, active = invoke(part, "bandaged")
    local amountRead, life = invoke(part, "getBandageLife")
    local typeRead, fullType = invoke(part, "getBandageType")
    local bleedRead, bleeding = invoke(part, "bleeding")
    local flagRead, eligible = invoke(part, "isGetBandageXp")
    if not stateRead or not amountRead or not typeRead or not bleedRead or not flagRead
        or type(active) ~= "boolean" or type(bleeding) ~= "boolean"
        or type(eligible) ~= "boolean" or not tonumber(life) then return nil end
    return { attached = active, amount = tonumber(life), fullType = fullType,
        eligible = eligible, bleeding = bleeding, xp = tonumber(score) }
end

function firstAid.actualItems(inventory)
    local read, items = invoke(inventory, "getItems")
    if not read or items == nil then return nil end
    local count
    if type(items) == "table" then
        count = #items
    else
        local sizeRead, size = invoke(items, "size")
        if sizeRead then count = tonumber(size) end
    end
    if not count or count < 0 then return nil end
    local entries = {}
    for index = 0, count - 1 do
        local item = nativeListGet(items, index)
        if not item then return nil end
        entries[item] = true
    end
    return entries
end

function firstAid.removalOutputs(record, before)
    local fullType = before.fullType
    if not fullType then return {} end
    if record.splint then
        local expected = { [fullType] = 1 }
        if fullType ~= "Base.Splint" then expected["Base.RippedSheets"] = (expected["Base.RippedSheets"] or 0) + 1 end
        return expected
    end
    if before.amount > 0 then return { [fullType] = 1 } end

    local reusableRead, reusable = invoke(record.removalScript, "hasTag",
        ItemTag and ItemTag.REUSABLE_BANDAGE)
    local disappearRead, disappears = invoke(record.removalScript, "isDisappearOnUse")
    if not reusableRead or type(reusable) ~= "boolean" or not disappearRead
        or type(disappears) ~= "boolean" then return nil end
    if reusable or not disappears then return { [fullType] = 1 } end

    -- The game calls UseAndSync on a spent clean dressing and may create
    -- its script-declared dirty replacement. A dirty dressing already tagged
    -- as reusable is returned unchanged.
    local replacementRead, replacement = invoke(record.removalScript, "getReplaceOnUse")
    if not replacementRead then return nil end
    local expected = {}
    if type(replacement) == "string" and replacement ~= "" then
        if not string.find(replacement, ".", 1, true) then
            local moduleRead, module = invoke(record.removalScript, "getModuleName")
            if not moduleRead or type(module) ~= "string" or module == "" then return nil end
            replacement = module .. "." .. replacement
        end
        expected[replacement] = 1
    end
    return expected
end

function firstAid.verify(record, before, after, returned, expected)
    local xpDelta = after.xp - before.xp
    local expectedXp = record.apply and before.eligible and not record.dirty
    local xpOkay = xpDelta >= 0 and (expectedXp
        and (record.doctorLevel >= 10 or xpDelta > 0) or not expectedXp and xpDelta == 0)
    if not xpOkay or after.eligible ~= (not record.apply and before.eligible) then
        return false, "first_aid_xp_unverified"
    end
    if not record.apply then
        if after.attached or after.amount ~= 0 then return false, "first_aid_removal_unverified" end
        for _, item in ipairs(returned) do
            local _, fullType = invoke(item, "getFullType")
            if not expected[fullType] or expected[fullType] == 0 then
                return false, "first_aid_return_unverified"
            end
            expected[fullType] = expected[fullType] - 1
        end
        for _, count in pairs(expected) do
            if count ~= 0 then return false, "first_aid_return_unverified" end
        end
        return true, record.splint and "splint_removed" or "bandage_removed"
    end
    if not firstAid.consumed(record, record.item)
        or record.sheet and not firstAid.consumed(record, record.sheet) then
        return false, "first_aid_consumption_unverified"
    end
    if not after.attached or after.fullType ~= record.itemType then
        return false, "first_aid_attachment_unverified"
    end
    if record.splint then
        if math.abs(after.amount - (record.timedAction.doctorLevel + 1) / 2) > 0.01 then
            return false, "first_aid_splint_factor_unverified"
        end
        return true, "splinted"
    end
    if after.bleeding then return false, "first_aid_bleeding_unverified" end
    if record.dirty and after.amount ~= 0 or not record.dirty and (after.amount <= 0
            or after.amount < record.bandagePower + (record.timedAction.doctorLevel + 1) * 0.5 - 0.01
            or after.amount > record.bandagePower + record.timedAction.doctorLevel + 1 + 0.01) then
        return false, "first_aid_bandage_life_unverified"
    end
    return true, "bandaged"
end

function firstAid.clearPresentation(record, action)
    if record.presentationCleared or not record.startAttempted then return end
    record.presentationCleared = true
    invoke(action, "stopSound")
    for _, item in ipairs(record.inputs) do invoke(item, "setJobDelta", 0) end
    if record.clearPresentation then pcall(record.clearPresentation, action) end
    if ISHealthPanel and type(ISHealthPanel.setBodyPartActionForPlayer) == "function" then
        pcall(ISHealthPanel.setBodyPartActionForPlayer, record.patient, record.part, nil, nil, nil)
    end
end

function firstAid.snapshot(record)
    return {
        actionToken = record.timedAction, ownerToken = record.ownerToken, helper = record.actor,
        patient = record.patient, part = record.part, kind = record.operation, item = record.item,
        sheet = record.sheet, started = record.started == true, startAttempted = record.startAttempted == true,
        attempted = record.attempted == true,
        invoked = record.invoked == true, achieved = record.achieved == true,
        uncertain = record.invoked == true and record.achieved ~= true,
        changed = record.changed == true, before = record.before, after = record.after,
        returnedItems = record.returnedItems, clinical = record.clinicalReceipt,
    }
end

function firstAid.keepsInputs(record)
    for _, item in ipairs(record.inputs) do
        if not firstAid.rootOwns(record, item) then return false end
    end
    return true
end

function firstAid.wrap(record, action, options)
    local stockValid, stockStart, stockComplete, stockPerform =
        action.isValid, action.start, action.complete, action.perform

    action.isValid = function(self)
        if record.cancelled then return false end
        if record.achieved then return true end
        if record.reason or self.character ~= record.actor
            or self.otherPlayer ~= record.patient or self.bodyPart ~= record.part
            or not firstAid.keepsInputs(record)
            or not record.clinicalEffect and (self.doIt ~= record.apply
                or not record.splint and self.item ~= record.item
                or record.splint and (self.plank ~= record.item or self.rippedSheet ~= record.sheet)) then
            return false
        end
        local read, manipulating = invoke(record.part, "manipulatingUsername")
        if not read or manipulating ~= nil then
            record.reason = "first_aid_part_busy"
            return false
        end
        local checked, valid, reason = pcall(options.valid, self)
        if not checked or valid ~= true then
            record.reason = checked and reason or "first_aid_context_changed"
            return false
        end
        local stockChecked, stockReady = pcall(stockValid, self)
        if not stockChecked then record.reason = "first_aid_native_validation_failed" end
        return stockChecked and stockReady == true
    end

    action.start = function(self)
        if record.startAttempted or not self:isValid() then return end
        record.startAttempted = true
        local okay = pcall(stockStart, self)
        record.started = okay
        if not okay then record.reason = "first_aid_native_start_failed" end
    end

    action.complete = function(self)
        if record.attempted then return record.achieved == true end
        record.attempted = true
        if not record.started or not trackedActionIsActive(record.actor, record)
            or not self:isValid() or not firstAid.partMatches(record) then
            record.reason = record.reason or "first_aid_inputs_changed"
            return false
        end
        local function effect()
            if record.invoked or not trackedActionIsActive(record.actor, record)
                or not self:isValid() or not firstAid.partMatches(record) then
                return false, record.reason or "first_aid_inputs_changed", firstAid.snapshot(record)
            end
            if record.clinicalEffect then
                -- Latch at the native call boundary, even if the verifier
                -- throws before returning physical proof.
                local function completeStock(currentAction)
                    if record.invoked then return false end
                    record.invoked = true
                    return stockComplete(currentAction)
                end
                local ok, verified, why, result = pcall(record.clinicalEffect, completeStock, self)
                if ok then record.clinicalReceipt = result end
                record.changed = record.clinicalReceipt and record.clinicalReceipt.changed == true
                record.achieved = ok and verified == true and record.invoked == true
                record.reason = ok and why or "medical_native_effect_unverified"
                SC.GameplayUtil.touchInventoryIndex(record.inventory)
                return record.achieved, record.reason, firstAid.snapshot(record)
            end
            local before = firstAid.observe(record)
            if not before or before.attached == record.apply
                or not record.apply and before.fullType ~= record.removalType then
                return false, "first_aid_effect_precondition_changed", firstAid.snapshot(record)
            end
            local expected, inventoryBefore
            if not record.apply then
                expected = firstAid.removalOutputs(record, before)
                if not expected then
                    return false, "first_aid_return_type_unavailable", firstAid.snapshot(record)
                end
                inventoryBefore = firstAid.actualItems(record.inventory)
                if not inventoryBefore then
                    return false, "first_aid_return_inventory_unavailable", firstAid.snapshot(record)
                end
            end
            record.before, record.invoked = before, true
            local called, completed = pcall(stockComplete, self)
            local after = firstAid.observe(record)
            local returned = {}
            local inventoryAfter = inventoryBefore and firstAid.actualItems(record.inventory)
            for added in pairs(inventoryAfter or {}) do
                if not inventoryBefore[added] then returned[#returned + 1] = added end
            end
            record.after, record.returnedItems = after, returned
            record.changed = #returned > 0 or record.item ~= nil and not firstAid.rootOwns(record, record.item)
                or record.sheet ~= nil and not firstAid.rootOwns(record, record.sheet)
                or after ~= nil and (after.attached ~= before.attached or after.fullType ~= before.fullType
                    or after.amount ~= before.amount or after.bleeding ~= before.bleeding or after.xp ~= before.xp)
            SC.GameplayUtil.touchInventoryIndex(record.inventory)
            if not called or completed ~= true or not after or inventoryBefore and not inventoryAfter then
                record.reason = "first_aid_native_effect_unverified"
                return false, record.reason, firstAid.snapshot(record)
            end
            record.achieved, record.reason = firstAid.verify(record, before, after, returned, expected)
            return record.achieved, record.reason, firstAid.snapshot(record)
        end
        local called, accepted, reason = pcall(options.commit, effect, self)
        if not called or accepted ~= true or not record.invoked or not record.achieved then
            if record.achieved then record.reason = nil end
            record.achieved = false
            record.reason = record.reason or (called and reason) or "first_aid_commit_failed"
            return false
        end
        return true
    end

    action.stop = function(self)
        firstAid.clearPresentation(record, self)
        record.reason = record.reason or "first_aid_interrupted"
        -- Stock stop resets every entry in the doctor's queue.
        habitAction.stopQueueAction(record, self)
    end

    action.perform = function(self)
        if not pcall(stockPerform, self) then
            firstAid.clearPresentation(record, self)
            habitAction.stopQueueAction(record, self)
            record.reason = record.reason or "first_aid_native_perform_failed"
        else
            record.presentationCleared = true
        end
    end
end


function actions.firstAidSupplyOwned(helper, item)
    local read, inventory = invoke(helper, "getInventory")
    return read and inventory ~= nil and habitAction.ownsItem({ inventory = inventory }, item) == true
end

function firstAid.canStart(helper, options)
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "first_aid_singleplayer_required"
    end
    local localRead, localDoctor = invoke(helper, "isLocalPlayer")
    if not localRead or localDoctor == true and options.allowLocal ~= true then
        return false, "first_aid_companion_required"
    end
    local prior = firstAid.records[helper]
    if prior and not prior.cleaned then return false, "first_aid_busy" end
    local occupied = actions.activityStatus(helper)
    if occupied ~= "none" then return false, "first_aid_busy" end
    return true
end

function firstAid.launch(record, action, options)
    if not action or not tonumber(action.maxTime) or tonumber(action.maxTime) <= 0
        or type(action.complete) ~= "function" or type(action.isValid) ~= "function"
        or type(action.start) ~= "function" or type(action.perform) ~= "function" then
        return false, "first_aid_native_creation_failed"
    end
    local helper = record.actor
    record.timedAction = action
    firstAid.wrap(record, action, options)
    firstAid.records[helper] = record
    for _, item in ipairs(record.inputs) do
        if not habitAction.stage(record, item) then
            record.reason = "first_aid_inventory_stage_failed"
            break
        end
    end
    if not record.reason and options.afterStaging then
        local ok, valid, why = pcall(options.afterStaging, action)
        if not ok or valid ~= true then record.reason = why or "first_aid_inputs_invalid" end
    end
    if not record.reason then
        local queued, reason = habitAction.enqueue(record, action)
        if queued then return true, "first_aid_started", action end
        record.reason = record.reason or reason
    end
    if trackedActionIsActive(helper, record) then
        record.cancelled = true
        return false, record.reason, action
    end
    firstAid.clearPresentation(record, action)
    if habitAction.restore(record) then
        if record.startAttempted then
            record.cleaned = true
            return false, record.reason, action
        end
        firstAid.records[helper] = nil
        return false, record.reason
    end
    return false, "first_aid_inventory_restore_pending", action
end

function actions.startOwnedFirstAid(helper, patient, part, kind, action, inputs, options)
    if not helper or not patient or not part or type(kind) ~= "string"
        or type(action) ~= "table" or type(inputs) ~= "table" or type(options) ~= "table"
        or type(options.valid) ~= "function" or type(options.commit) ~= "function"
        or type(options.performEffect) ~= "function" then return false, "first_aid_intent_invalid" end
    local ready, why = firstAid.canStart(helper, options)
    if not ready then return false, why end
    local read, inventory = invoke(helper, "getInventory")
    if not read or not inventory then return false, "first_aid_doctor_unavailable" end
    local record = { actor = helper, patient = patient, part = part, operation = kind,
        kind = "first_aid", inputs = inputs, inventory = inventory, staged = {},
        ownerToken = options.token, clinicalEffect = options.performEffect,
        clearPresentation = options.clearPresentation, startedAt = nowMs() }
    if not firstAid.partMatches(record) then return false, "first_aid_part_unavailable" end
    return firstAid.launch(record, action, options)
end

function actions.startFirstAid(helper, patient, part, kind, item, options)
    local apply = kind == "bandage" or kind == "splint"
    local splint = kind == "splint" or kind == "remove_splint"
    if not helper or not patient or not part or not (apply or kind == "remove_bandage" or splint)
        or type(options) ~= "table" or type(options.valid) ~= "function"
        or type(options.commit) ~= "function" or (item ~= nil) ~= apply then
        return false, "first_aid_intent_invalid"
    end
    local ready, why = firstAid.canStart(helper, options)
    if not ready then return false, why end
    local stock = splint and ISSplint or ISApplyBandage
    if type(stock) ~= "table" or type(stock.new) ~= "function"
        or not ISHealthPanel or not ISMedicalCheckAction or not Perks or not Perks.Doctor then
        return false, "first_aid_native_unavailable"
    end
    local inventoryRead, inventory = invoke(helper, "getInventory")
    local levelRead, level = invoke(helper, "getPerkLevel", Perks.Doctor)
    if not inventoryRead or not inventory or not levelRead or not tonumber(level) then
        return false, "first_aid_doctor_unavailable"
    end
    local sheet = options.rippedSheet
    if sheet and (kind ~= "splint" or sheet == item) then return false, "first_aid_inputs_invalid" end
    local record = { actor = helper, patient = patient, part = part, operation = kind,
        kind = "first_aid", item = item, sheet = sheet, inventory = inventory,
        apply = apply, splint = splint, staged = {}, inputs = { item, sheet }, ownerToken = options.token,
        doctorLevel = tonumber(level), startedAt = nowMs() }
    local before = firstAid.partMatches(record) and firstAid.observe(record) or nil
    if not before or before.attached == apply then return false, "first_aid_part_unavailable" end
    if apply then
        local typeRead, itemType = invoke(item, "getType")
        local fullTypeRead, fullType = invoke(item, "getFullType")
        if not typeRead or type(itemType) ~= "string" or not fullTypeRead or type(fullType) ~= "string" then
            return false, "first_aid_inputs_invalid"
        end
        record.itemType = fullType
        if splint then
            local sheetRead, sheetType = invoke(sheet, "getType")
            if (not sheet and fullType ~= "Base.Splint")
                or sheet and (not firstAid.splintSupports[itemType] or not sheetRead or sheetType ~= "RippedSheets") then
                return false, "first_aid_inputs_invalid"
            end
        else
            local powerRead, power = invoke(item, "getBandagePower")
            if not powerRead or not tonumber(power) or tonumber(power) <= 0 then
                return false, "first_aid_inputs_invalid"
            end
            record.bandagePower, record.dirty = tonumber(power), string.find(itemType, "Dirty", 1, true) ~= nil
        end
    else
        record.removalType = before.fullType
        if splint or before.fullType ~= nil then
            local scripts = type(getScriptManager) == "function" and getScriptManager()
            local found, script = invoke(scripts, "FindItem", before.fullType)
            if type(before.fullType) ~= "string" or before.fullType == "" or not found or not script then
                return false, "first_aid_return_type_unavailable"
            end
            record.removalScript = script
        end
    end
    local created, action
    if splint then created, action = pcall(stock.new, stock, helper, patient, sheet, item, part, apply)
    else created, action = pcall(stock.new, stock, helper, patient, item, part, apply) end
    if not created then return false, "first_aid_native_creation_failed" end
    return firstAid.launch(record, action, options)
end

function actions.firstAidStatus(helper, actionToken)
    local record = helper and firstAid.records[helper] or nil
    if not record then return "none" end
    if actionToken ~= nil and actionToken ~= record.timedAction then return "different" end
    if trackedActionIsActive(helper, record) then return "active", record.reason, firstAid.snapshot(record) end
    if not record.cleaned then
        firstAid.clearPresentation(record, record.timedAction)
        if not habitAction.restore(record) then return "active", "first_aid_inventory_restore_pending", firstAid.snapshot(record) end
        record.cleaned = true
    end
    return record.achieved and "completed" or "failed",
        record.reason or "first_aid_interrupted", firstAid.snapshot(record)
end

function actions.cancelFirstAid(helper, actionToken, reason)
    local record = helper and firstAid.records[helper] or nil
    if not record or actionToken ~= nil and actionToken ~= record.timedAction then
        return true, "first_aid_no_longer_owned"
    end
    if not record.cleaned then
        record.cancelled = true
        record.reason = record.reason or reason or "first_aid_cancelled"
        if trackedActionIsActive(helper, record) then
            habitAction.stopQueueAction(record, record.timedAction)
            if trackedActionIsActive(helper, record) then return false, "first_aid_cancel_pending" end
        end
        firstAid.clearPresentation(record, record.timedAction)
        if not habitAction.restore(record) then return false, "first_aid_inventory_restore_pending" end
        record.cleaned = true
    end
    local receipt = firstAid.snapshot(record)
    -- The owner may need to quarantine a partially applied result after a
    -- generic urgent interrupt. Keep the receipt after releasing the queue.
    if reason == "runtime_reset" or reason == "actor_released" then firstAid.records[helper] = nil end
    return true, record.reason or "first_aid_no_longer_owned", receipt
end

function smoke.charge(item)
    local _, value = invoke(item, "getCurrentUsesFloat")
    return tonumber(value)
end

function smoke.igniterMatches(tobacco, igniter)
    local _, required = invoke(tobacco, "getRequireInHandOrInventory")
    local _, module = invoke(tobacco, "getModule")
    local _, fullType = invoke(igniter, "getFullType")
    for index = 0, nativeListSize(required) - 1 do
        local name = nativeListGet(required, index)
        if type(name) == "string" then
            if not string.find(name, ".", 1, true) then name = (module or "Base") .. "." .. name end
            if name == fullType then return true end
        end
    end
    return false
end

function smoke.igniterReady(record, tobacco)
    return habitAction.ownsItem(record, record.igniter) and (smoke.charge(record.igniter) or 0) > 0
        and smoke.igniterMatches(tobacco, record.igniter)
end

function smoke.cigaretteAction(record, cigarette)
    local pane, stock = ISInventoryPaneContextMenu, ISEatFoodAction
    if type(pane) ~= "table" or type(stock) ~= "table" or type(stock.new) ~= "function"
        or type(stock.start) ~= "function" or type(stock.complete) ~= "function" then
        return false, "smoke_native_unavailable"
    end
    if not smoke.igniterReady(record, cigarette) or not habitAction.stage(record, cigarette) then
        return false, "smoke_inputs_changed"
    end
    local prior = pane.hasOpenFlame
    local forCompanion = function(actor, ...)
        if actor == record.actor then return false end
        if type(prior) == "function" then return prior(actor, ...) end
    end
    pane.hasOpenFlame = forCompanion
    local created, action = pcall(stock.new, stock, record.actor, cigarette, 1)
    if pane.hasOpenFlame == forCompanion then pane.hasOpenFlame = prior end
    if not created or not action then return false, "smoke_native_creation_failed" end

    local nativeValid = action.isValid
    action.carLighter = false
    action.getRequiredItem = function(self)
        if not record.lit and smoke.igniterReady(record, self.item) then return record.igniter end
    end
    action.isValid = function(self)
        if record.consumed then return true end
        return record.reason == nil and (record.lit or self:getRequiredItem() ~= nil)
            and self.item == cigarette and habitAction.ownsItem(record, cigarette)
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    action.start = function(self)
        if record.lit then return end
        if not self:isValid() then record.reason = "smoke_inputs_changed" return end
        local before = smoke.charge(record.igniter)
        local begun = pcall(stock.start, self)
        local after = smoke.charge(record.igniter)
        record.lit = before ~= nil and after ~= nil and before - after > 0.00001
        if not begun or not record.lit then record.reason = "smoke_ignition_unverified" end
    end
    action.complete = function(self)
        if record.consumed then return true end
        if not record.lit or not self:isValid() then return false end
        local called, completed = pcall(stock.complete, self)
        local _, remaining = invoke(cigarette, "getContainer")
        record.consumed = remaining == nil
            and SC.GameplayUtil.containerContainsIdentity(record.inventory, cigarette) == false
        if not record.consumed then record.reason = "smoke_consumption_unverified" end
        return called and completed ~= false and record.consumed
    end
    action.stop = function(self)
        -- Stock stop resets the whole queue. Settle this action alone.
        for _, sound in ipairs({ self.eatAudio or 0, self.scrapeSound or 0 }) do
            if sound ~= 0 then invoke(record.actor, "stopOrTriggerSound", sound) end
        end
        invoke(cigarette, "setJobDelta", 0)
        if not record.consumed then record.reason = record.reason or "smoke_interrupted" end
        habitAction.stopQueueAction(record, self)
    end
    record.phase = "smoking"
    return habitAction.enqueue(record, action)
end

function smoke.packUses(pack)
    local _, uses = invoke(pack, "getCurrentUses")
    return tonumber(uses)
end

function smoke.extractAction(record, pack)
    local recipe = craftRecipe("TakeACigarette")
    local _, inputs = invoke(recipe, "getInputs")
    local _, outputs = invoke(recipe, "getOutputs")
    local input, output = nativeListGet(inputs, 0), nativeListGet(outputs, 0)
    local _, accepted = invoke(input, "getPossibleInputItems")
    local _, products = invoke(output, "getPossibleResultItems")
    local _, inputType = invoke(nativeListGet(accepted, 0), "getFullName")
    local product = nativeListGet(products, 0)
    local _, outputType = invoke(product, "getFullName")
    local _, inputCount = invoke(input, "getIntAmount")
    local _, outputCount = invoke(output, "getIntAmount")
    local keepRead, keep = invoke(input, "isKeep")
    local destroyRead, destroy = invoke(input, "isDestroy")
    local _, io = invoke(recipe, "getIndexForIO", input)
    if nativeListSize(inputs) ~= 1 or nativeListSize(outputs) ~= 1
        or nativeListSize(accepted) ~= 1 or nativeListSize(products) ~= 1
        or inputType ~= "Base.CigarettePack" or outputType ~= "Base.CigaretteSingle"
        or tonumber(inputCount) ~= 1 or tonumber(outputCount) ~= 1
        or not keepRead or keep or not destroyRead or destroy or tonumber(io) == nil then
        return false, "smoke_pack_recipe_unavailable"
    end
    local weightRead, weight = invoke(product, "getActualWeight")
    if not weightRead then weightRead, weight = invoke(product, "getWeight") end
    local function outputFits()
        local capacityRead, free = invoke(record.inventory, "getFreeCapacity", record.actor)
        return not (weightRead and capacityRead and type(weight) == "number" and type(free) == "number" and free < weight)
    end
    if not outputFits() then return false, "smoke_inventory_full" end
    local before = smoke.packUses(pack)
    local pinned, containers = newJavaList({ pack }), newJavaList({ record.inventory })
    if not before or before < 1 or not pinned or not containers then return false, "smoke_pack_empty" end
    local manual = { [io] = pinned }
    local created, action = pcall(function()
        local logic = HandcraftLogic.new(record.actor, nil, nil)
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setTargetVariableInputRatio(1)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        if not logic:setManualInputsFor(input, pinned) or not logic:canPerformCurrentRecipe() then return nil end
        return ISHandcraftAction:new(record.actor, recipe, containers, nil, nil, manual, nil, nil, 1, 0)
    end)
    if not created or not action or type(action.performRecipe) ~= "function" then
        return false, "smoke_pack_recipe_rejected"
    end
    local nativeValid, nativeEffect = action.isValid, action.performRecipe
    action.isValid = function(self)
        if record.extracted then return true end
        local actual = self.manualInputs and self.manualInputs[io]
        return record.reason == nil and outputFits() and habitAction.ownsItem(record, pack)
            and smoke.packUses(pack) == before
            and smoke.igniterReady(record, pack) and nativeListSize(actual) == 1
            and nativeListGet(actual, 0) == pack and nativeValid(self) == true
    end
    action.performRecipe = function(self)
        if record.extracted then return true end
        if not self:isValid() then record.reason = "smoke_pack_inputs_changed" return false end
        local called, performed = pcall(nativeEffect, self)
        local items = newJavaList({})
        local read = items and invoke(self.logic, "getCreatedOutputItems", items)
        local result = read and nativeListSize(items) == 1 and nativeListGet(items, 0) or nil
        local _, resultType = invoke(result, "getFullType")
        local remained = SC.GameplayUtil.containerContainsIdentity(record.inventory, pack)
        local after = remained == false and 0 or remained == true and smoke.packUses(pack) or nil
        if not called or performed == false or after ~= before - 1
            or resultType ~= "Base.CigaretteSingle" or not habitAction.ownsItem(record, result) then
            record.reason = "smoke_pack_extraction_unverified"
            return false
        end
        record.extracted = result
        return true
    end
    action.stop = function(self)
        invoke(self, "clearItemsProgressBar", false)
        invoke(self, "stopSound")
        if not record.extracted then record.reason = record.reason or "smoke_pack_interrupted" end
        habitAction.stopQueueAction(record, self)
    end
    record.phase = "extracting"
    return habitAction.enqueue(record, action)
end

function smoke.snapshot(record)
    return { active = record and record.active == true or false,
        lit = record and record.lit == true or false, consumed = record and record.consumed == true or false,
        reason = record and record.reason or nil }
end

function actions.startSmoke(actor, tobacco, igniter)
    if not actor or not SC.Actor or not SC.Actor.isCompanion or SC.Actor.isCompanion(actor) ~= true
        or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.add) ~= "function" then
        return false, "smoke_native_unavailable"
    end
    local prior = smoke.records[actor]
    if prior and prior.active then return false, "smoke_already_active" end
    local beverage = drink.records[actor]
    if beverage and beverage.active then return false, "smoke_queue_busy" end
    local _, inventory = invoke(actor, "getInventory")
    local _, kind = invoke(tobacco, "getFullType")
    local _, tobaccoFavorite = invoke(tobacco, "isFavorite")
    local _, igniterFavorite = invoke(igniter, "isFavorite")
    if not inventory or tobaccoFavorite == true or igniterFavorite == true
        or (kind ~= "Base.CigaretteSingle" and kind ~= "Base.CigaretteRolled" and kind ~= "Base.CigarettePack") then
        return false, "smoke_supply_unavailable"
    end
    local record = { actor = actor, inventory = inventory, igniter = igniter, staged = {}, kind = "smoke",
        startedAt = nowMs(), active = true }
    local queue = habitAction.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, "smoke_queue_busy"
    end
    smoke.records[actor] = record
    local started, reason
    if not smoke.igniterReady(record, tobacco) or not habitAction.stage(record, igniter)
        or not habitAction.stage(record, tobacco) then
        reason = "smoke_supply_unavailable"
    elseif kind == "Base.CigarettePack" then
        started, reason = smoke.extractAction(record, tobacco)
    else
        started, reason = smoke.cigaretteAction(record, tobacco)
    end
    if started then return true, "smoke_started" end
    record.reason = reason
    record.active = not habitAction.restore(record)
    return false, reason
end

function actions.smokeStatus(actor)
    local record = actor and smoke.records[actor]
    if not record or not record.active or trackedActionIsActive(actor, record) then return smoke.snapshot(record) end
    if record.phase == "extracting" and record.extracted and record.reason == nil then
        local started, reason = smoke.cigaretteAction(record, record.extracted)
        if started then return smoke.snapshot(record) end
        record.reason = reason
    end
    record.reason = record.reason or (record.consumed and "smoke_completed" or "smoke_interrupted")
    record.active = not habitAction.restore(record)
    return smoke.snapshot(record)
end

function actions.cancelSmoke(actor, reason)
    local record = actor and smoke.records[actor]
    if not record then return true, reason or "no_smoke_action", smoke.snapshot() end
    record.reason = record.reason or reason or "smoke_cancelled"
    if trackedActionIsActive(actor, record) and record.timedAction then
        local queue = habitAction.queue(record)
        if not queue then return false, "smoke_cancel_pending", smoke.snapshot(record) end
        habitAction.stopQueueAction(record, record.timedAction)
        if trackedActionIsActive(actor, record) then return false, "smoke_cancel_pending", smoke.snapshot(record) end
    end
    if not habitAction.restore(record) then return false, "smoke_restore_pending", smoke.snapshot(record) end
    record.active = false
    smoke.records[actor] = nil
    return true, record.reason, smoke.snapshot(record)
end

local function habitRecipeAction(actor, recipe, containers, manual)
    local created, action = pcall(function()
        local logic = HandcraftLogic.new(actor, nil, nil)
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setTargetVariableInputRatio(1)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        for index, items in pairs(manual) do
            if not logic:setManualInputsFor(recipe:getIOForIndex(index), items) then return nil end
        end
        if logic:canPerformCurrentRecipe() ~= true then return nil end
        return ISHandcraftAction:new(actor, recipe, containers, nil, nil, manual, nil, nil, 1, 0)
    end)
    if created and action and type(action.performRecipe) == "function" then return action end
end

drink.portableFluids = { Beer = true, Cider = true, Wine = true, Whiskey = true }
drink.openers = {
    OpenCanOfBeverage = { },
    OpenBottleOfBeer = { tool = "BOTTLE_OPENER" },
    OpenBottleOfWine = { tool = "CORKSCREW", output = "Base.Cork" },
}
drink.epsilon = 0.00001
drink.emptyRemainder = 0.00011

function drink.read(item)
    local fluidRead, fluid = invoke(item, "getFluidContainer")
    if not fluidRead or not fluid then return nil end
    local primaryRead, primary = invoke(fluid, "getPrimaryFluid")
    if not primaryRead or not primary then return nil end
    local _, name = invoke(primary, "getFluidTypeString")
    if not drink.portableFluids[name] then return nil end
    local _, capacity = invoke(fluid, "getCapacity")
    local _, amount = invoke(fluid, "getPrimaryFluidAmount")
    local _, pure = invoke(fluid, "isPureFluid", primary)
    local _, poisonous = invoke(fluid, "isPoisonous")
    local _, tainted = invoke(fluid, "isTainted")
    local _, open = invoke(fluid, "canPlayerEmpty")
    if type(capacity) ~= "number" or capacity > 3
        or type(amount) ~= "number" or amount <= drink.epsilon or pure ~= true
        or poisonous ~= false or tainted ~= false or type(open) ~= "boolean" then return nil end
    return fluid, amount, open, name
end

function drink.canReachMouth(actor)
    local inVehicle, vehicle = invoke(actor, "getVehicle")
    if not inVehicle or vehicle ~= nil then return false end
    local pane = ISInventoryPaneContextMenu
    if type(pane) ~= "table" or type(pane.getEatingMask) ~= "function" then return false end
    local read, mask = pcall(pane.getEatingMask, actor, false)
    return read and not mask
end

function drink.opener(record, item)
    local _, recipeName = invoke(item, "getOpeningRecipe")
    local _, fullType = invoke(item, "getFullType")
    if not recipeName and fullType == "Base.BeerCan" then recipeName = "OpenCanOfBeverage" end
    local spec = drink.openers[recipeName]
    if not spec then return nil end
    local recipe = craftRecipe(recipeName)
    local _, inputs = invoke(recipe, "getInputs")
    local _, outputs = invoke(recipe, "getOutputs")
    local count = spec.tool and 2 or 1
    if nativeListSize(inputs) ~= count or nativeListSize(outputs) ~= (spec.output and 1 or 0)
        or not InputFlag or not InputFlag.Unseal then return nil end
    local productItem
    if spec.output then
        local product = nativeListGet(outputs, 0)
        local _, candidates = invoke(product, "getPossibleResultItems")
        local _, name = invoke(nativeListGet(candidates, 0), "getFullName")
        local _, quantity = invoke(product, "getIntAmount")
        if nativeListSize(candidates) ~= 1 or quantity ~= 1 or name ~= spec.output then return nil end
        productItem = nativeListGet(candidates, 0)
    end
    local bottleIndex, toolIndex
    for index = 0, count - 1 do
        local input = nativeListGet(inputs, index)
        local _, keep = invoke(input, "isKeep")
        local _, destroy = invoke(input, "isDestroy")
        local _, quantity = invoke(input, "getIntAmount")
        local _, unseals = invoke(input, "hasFlag", InputFlag.Unseal)
        local _, io = invoke(recipe, "getIndexForIO", input)
        if keep ~= true or destroy ~= false or quantity ~= 1 or type(io) ~= "number" then return nil end
        if unseals == true then bottleIndex = io
        elseif unseals == false then toolIndex = io
        else return nil end
    end
    if bottleIndex == nil or (spec.tool and toolIndex == nil) then return nil end
    local tool
    if spec.tool then
        local tag = workTag(spec.tool)
        if not tag then return nil end
        local foundRead, found = invoke(record.inventory, "getFirstTagEvalRecurse", tag, function(candidate)
            local _, favorite = invoke(candidate, "isFavorite")
            return favorite ~= true and unbrokenItem(candidate) and habitAction.ownsItem(record, candidate)
        end)
        if not foundRead or not found then return nil end
        tool = found
    end
    return recipe, bottleIndex, toolIndex, tool, productItem
end

function actions.canOpenHabitDrink(actor, item, allowUnstaged)
    local _, inventory = invoke(actor, "getInventory")
    local _, favorite = invoke(item, "isFavorite")
    local record = { actor = actor, inventory = inventory }
    if not inventory or favorite == true or (allowUnstaged ~= true and not habitAction.ownsItem(record, item)) then
        return false
    end
    local fluid, _, open, name = drink.read(item)
    if not fluid or (not open and not drink.opener(record, item)) then return false end
    return true, name
end

function drink.openAction(record)
    local recipe, bottleIndex, toolIndex, tool, output = drink.opener(record, record.item)
    if not recipe or (tool and not habitAction.stage(record, tool)) then return false, "drink_opener_unavailable" end
    local weightRead, outputWeight = invoke(output, "getActualWeight")
    if not weightRead then weightRead, outputWeight = invoke(output, "getWeight") end
    local function outputFits()
        if not output then return true end
        local capacityRead, free = invoke(record.inventory, "getFreeCapacity", record.actor)
        return not (weightRead and capacityRead and type(outputWeight) == "number"
            and type(free) == "number" and free < outputWeight)
    end
    if not outputFits() then return false, "drink_inventory_full" end
    local containers = newJavaList({ record.inventory })
    local bottleList, toolList = newJavaList({ record.item }), tool and newJavaList({ tool })
    if not containers or not bottleList or (tool and not toolList) then return false, "drink_open_native_unavailable" end
    local manual = { [bottleIndex] = bottleList }
    if toolIndex then manual[toolIndex] = toolList end
    local action = habitRecipeAction(record.actor, recipe, containers, manual)
    if not action then return false, "drink_open_native_rejected" end

    local stockValid, stockEffect = action.isValid, action.performRecipe
    action.isValid = function(self)
        if record.opened then return true end
        local fluid, amount, open = drink.read(record.item)
        if record.reason or fluid ~= record.fluid or open ~= false or not outputFits()
            or math.abs(record.remaining - amount) > drink.epsilon
            or not drink.canReachMouth(record.actor) or self.craftRecipe ~= recipe then return false end
        for index, list in pairs(manual) do
            local actual = self.manualInputs and self.manualInputs[index]
            local entry = nativeListGet(list, 0)
            if nativeListSize(actual) ~= 1 or nativeListGet(actual, 0) ~= entry
                or not habitAction.ownsItem(record, entry) then return false end
        end
        return stockValid(self) == true
    end
    action.performRecipe = function(self)
        if record.opened then return true end
        if not self:isValid() then record.reason = record.reason or "drink_open_inputs_changed" return false end
        local called, performed = pcall(stockEffect, self)
        local fluid, amount, open = drink.read(record.item)
        record.opened = called and performed ~= false and fluid == record.fluid and open
            and math.abs(record.remaining - amount) <= drink.epsilon
            and habitAction.ownsItem(record, record.item)
        if not record.opened then record.reason = "drink_open_unverified" end
        return record.opened == true
    end
    action.stop = function(self)
        invoke(self, "clearItemsProgressBar", false)
        invoke(self, "stopSound")
        record.reason = record.reason or "drink_open_interrupted"
        habitAction.stopQueueAction(record, self)
    end
    record.phase = "opening"
    return habitAction.enqueue(record, action)
end

function drink.action(record)
    local stock = ISDrinkFluidAction
    if type(stock) ~= "table" or type(stock.new) ~= "function"
        or type(stock.complete) ~= "function" then return false, "drink_native_unavailable" end
    local fluid, amount, open = drink.read(record.item)
    if fluid ~= record.fluid or not open or math.abs(record.remaining - amount) > drink.epsilon
        or not habitAction.ownsItem(record, record.item) or not drink.canReachMouth(record.actor) then
        return false, "drink_inputs_changed"
    end
    local created, action = pcall(stock.new, stock, record.actor, record.item, record.targetLiters / amount)
    if not created or not action then return false, "drink_native_creation_failed" end
    local stockValid = action.isValid
    action.isValid = function(self)
        if record.reason then return false end
        if record.consumedLiters + drink.epsilon >= record.targetLiters then return true end
        local current, remaining, canDrink = drink.read(record.item)
        return self.item == record.item and self.fluidContainer == record.fluid
            and current == record.fluid and canDrink and math.abs(record.remaining - remaining) <= drink.epsilon
            and habitAction.ownsItem(record, record.item) and drink.canReachMouth(record.actor)
            and stockValid(self) == true
    end
    action.updateEat = function(self, progress)
        progress = tonumber(progress) or 0
        if progress ~= progress then return end
        progress = math.max(0, math.min(1, progress))
        if progress <= record.progress or record.consumedLiters + drink.epsilon >= record.targetLiters then return end
        local sip = record.targetLiters * progress - record.consumedLiters
        if sip <= drink.epsilon then return end
        if not self:isValid() then record.reason = record.reason or "drink_inputs_changed" return end
        -- B42 snaps getAmount/getFilledRatio to full within 1 mL of capacity.
        -- The stock animation uses our verified cumulative volume; the native
        -- effect still takes a fraction of the game's rounded denominator.
        local amountRead, stockAmount = invoke(record.fluid, "getAmount")
        if not amountRead or type(stockAmount) ~= "number" or stockAmount <= 0 then
            record.reason = "drink_consumption_unverified"
            return
        end
        local called, applied = invoke(record.actor, "DrinkFluid", self.item,
            math.min(1, sip / stockAmount), self.useUtensil == true)
        local read, remaining = invoke(record.fluid, "getPrimaryFluidAmount")
        local debit = read and type(remaining) == "number" and record.remaining - remaining or nil
        if debit and debit > 0 then
            record.consumedLiters = record.consumedLiters + debit
            record.remaining = remaining
            invoke(self.item, "syncItemFields")
        end
        record.progress = progress
        if not called or applied ~= true or not debit or debit <= 0
            or record.consumedLiters > record.targetLiters + drink.epsilon then
            record.reason = "drink_consumption_unverified"
        end
    end
    action.complete = function(self)
        if record.completed then return true end
        if not self:isValid() then return false end
        local called, completed = pcall(stock.complete, self)
        record.completed = called and completed ~= false and not record.reason
            and record.consumedLiters + drink.epsilon >= record.targetLiters
        if not record.completed then record.reason = record.reason or "drink_consumption_unverified" end
        return record.completed == true
    end
    action.stop = function(self)
        if self.eatAudio and self.eatAudio ~= 0 then invoke(record.actor, "stopOrTriggerSound", self.eatAudio) end
        invoke(record.item, "setJobDelta", 0)
        if not record.completed then record.reason = record.reason or "drink_interrupted" end
        habitAction.stopQueueAction(record, self)
    end
    record.phase = "drinking"
    return habitAction.enqueue(record, action)
end

function drink.snapshot(record)
    local liters = record and record.consumedLiters or 0
    return { active = record and record.active == true or false, consumed = liters > drink.epsilon,
        consumedLiters = liters, reason = record and record.reason or nil }
end

function actions.startHabitDrink(actor, item, capLiters)
    if not actor or not SC.Actor or not SC.Actor.isCompanion or SC.Actor.isCompanion(actor) ~= true
        or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.add) ~= "function" then
        return false, "drink_native_unavailable"
    end
    local prior = drink.records[actor]
    if prior and prior.active then return false, "drink_already_active" end
    local tobacco = smoke.records[actor]
    if tobacco and tobacco.active then return false, "drink_queue_busy" end
    local _, inventory = invoke(actor, "getInventory")
    local _, favorite = invoke(item, "isFavorite")
    local fluid, amount, open = drink.read(item)
    local cap = tonumber(capLiters)
    if not inventory or favorite == true or not fluid or not cap or cap ~= cap or cap == math.huge or cap <= drink.epsilon
        or not drink.canReachMouth(actor) then return false, "drink_supply_unavailable" end
    local target = math.min(cap, amount)
    -- Native discards a residual below 0.1 mL. Leave that residual intact
    -- when the requested serving does not include the whole bottle.
    if target < amount and amount - target < drink.emptyRemainder then
        target = amount - drink.emptyRemainder
    end
    if target <= drink.epsilon then return false, "drink_supply_unavailable" end
    local record = { actor = actor, inventory = inventory, item = item, fluid = fluid,
        staged = {}, kind = "drink", active = true, startedAt = nowMs(), consumedLiters = 0,
        targetLiters = target, remaining = amount, progress = 0 }
    local queue = habitAction.queue(record)
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue ~= 0 then
        return false, "drink_queue_busy"
    end
    drink.records[actor] = record
    local started, reason
    if not habitAction.stage(record, item) then reason = "drink_supply_unavailable"
    elseif open then started, reason = drink.action(record)
    else started, reason = drink.openAction(record) end
    if started then return true, "drink_started" end
    record.reason = reason
    record.active = not habitAction.restore(record)
    return false, reason
end

function actions.habitDrinkStatus(actor)
    local record = actor and drink.records[actor]
    if not record or not record.active or trackedActionIsActive(actor, record) then return drink.snapshot(record) end
    if record.phase == "opening" and record.opened and not record.reason then
        local started, reason = drink.action(record)
        if started then return drink.snapshot(record) end
        record.reason = reason
    end
    record.reason = record.reason or (record.completed and "drink_completed" or "drink_interrupted")
    record.active = not habitAction.restore(record)
    return drink.snapshot(record)
end

function actions.cancelHabitDrink(actor, reason)
    local record = actor and drink.records[actor]
    if not record then return true, reason or "no_drink_action", drink.snapshot() end
    record.reason = record.reason or reason or "drink_cancelled"
    if trackedActionIsActive(actor, record) and record.timedAction then
        if not habitAction.queue(record) then return false, "drink_cancel_pending", drink.snapshot(record) end
        habitAction.stopQueueAction(record, record.timedAction)
        if trackedActionIsActive(actor, record) then return false, "drink_cancel_pending", drink.snapshot(record) end
    end
    if not habitAction.restore(record) then return false, "drink_restore_pending", drink.snapshot(record) end
    record.active = false
    drink.records[actor] = nil
    return true, record.reason, drink.snapshot(record)
end

local trapCraft = {
    outputs = {
        MakeStickTrap = "Base.TrapStick", MakeWoodenBoxTrap = "Base.TrapCrate",
        MakeCageTrap = "Base.TrapCage", MakeSnareTrap = "Base.TrapSnare", MakeTrapBox = "Base.TrapBox",
    },
}

-- Resolve one identifier at a time. Some stock publications teach a named
-- meta recipe or crop season instead of a single CraftRecipe.
function actions.resolveNativeRecipe(name)
    if type(name) ~= "string" or name == "" or #name > 128 then return nil end
    local craft = craftRecipe(name)
    if craft then
        local named, canonical = invoke(craft, "getName")
        if named and type(canonical) == "string" and canonical ~= "" then return craft, canonical, "craft" end
    end
    local called, manager = pcall(getScriptManager)
    local resolved, recipe = invoke(called and manager or nil, "getRecipe", name)
    local named, canonical = invoke(resolved and recipe or nil, "getOriginalname")
    if named and type(canonical) == "string" and canonical ~= "" then return recipe, canonical, "name" end
    if name == "Herbalist" and CharacterTrait and CharacterTrait.HERBALIST then
        return CharacterTrait.HERBALIST, name, "name"
    end
    if not name:find(":", 1, true) or not Registries or not ResourceLocation then return nil end
    local found, location = pcall(ResourceLocation.of, name)
    if not found or not location then return nil end
    for _, registry in pairs({ meta = Registries.META_RECIPE, season = Registries.SEASON_RECIPE }) do
        local readable, exists = invoke(registry, "contains", location)
        if readable and exists == true then return location, tostring(location), "name" end
    end
end

function trapCraft.knownResolved(actor, recipe, canonical, kind)
    if not recipe or not actor then return false end
    if kind == "craft" then return trapCraft.known(actor, recipe) end
    if canonical == "Herbalist" and CharacterTrait then
        local _, hobby = invoke(actor, "hasTrait", CharacterTrait.HERBALIST)
        local _, profession = invoke(actor, "hasTrait", CharacterTrait.HERBALIST_PROF)
        if hobby == true or profession == true then return true end
    end
    local _, names = invoke(actor, "getKnownRecipes")
    local checked, present = invoke(names, "contains", canonical)
    return checked and present == true
end

function actions.nativeRecipeKnown(actor, name)
    local recipe, canonical, kind = actions.resolveNativeRecipe(name)
    return trapCraft.knownResolved(actor, recipe or name, canonical or name, kind)
end

function actions.recipeLiterature(actor, item)
    local utility = SC.GameplayUtil
    if not actor or not utility.instanceOf(item, "Literature") then return nil end
    local skillChecked, skill = invoke(item, "getSkillTrained")
    if skillChecked and type(skill) == "string" and skill ~= "" then return nil end
    local hasRecipes, native = invoke(item, "getLearnedRecipes")
    local _, data = invoke(item, "getModData")
    local names, seen = {}, {}
    local function include(raw, fromNativeList)
        if type(raw) ~= "string" or #raw == 0 or #raw > 128 or raw:find("%c") then return end
        local recipe, name, kind = actions.resolveNativeRecipe(raw)
        if not recipe and fromNativeList then
            -- Some stock titles teach a vehicle repair permission such as
            -- Basic Mechanics. Vanilla stores these names as recipe knowledge.
            recipe, name = raw, raw
        end
        if name and not seen[name] and not trapCraft.knownResolved(actor, recipe, name, kind) then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    if hasRecipes then
        for index = 0, math.min(64, nativeListSize(native)) - 1 do include(nativeListGet(native, index), true) end
    end
    if type(data) == "table" then include(data.learnedRecipe) end
    return #names > 0 and names or nil
end

function trapCraft.recipeName(name)
    if type(name) ~= "string" then return nil end
    local short = name:gsub("^Base%.", "")
    return trapCraft.outputs[short] and short or nil
end

function actions.isTrapRecipe(name)
    return trapCraft.recipeName(name) ~= nil
end

function trapCraft.known(actor, recipe)
    local checked, known = invoke(actor, "isRecipeActuallyKnown", recipe)
    return checked and known == true
end

function trapCraft.skillMet(actor, recipe)
    local available, count = invoke(recipe, "getRequiredSkillCount")
    count = tonumber(count)
    if not available or not count or count < 0 then return false end
    for index = 0, count - 1 do
        local _, skill = invoke(recipe, "getRequiredSkill", index)
        local _, perk = invoke(skill, "getPerk")
        local _, minimum = invoke(skill, "getLevel")
        local _, level = invoke(actor, "getPerkLevel", perk)
        level, minimum = tonumber(level), tonumber(minimum)
        if not perk or not level or not minimum or level < minimum then return false end
    end
    return true
end

function actions.trapRecipeStatus(actor, name)
    local recipeName = trapCraft.recipeName(name)
    local recipe = recipeName and craftRecipe(recipeName)
    if not actor or not recipe then return false, "trap_recipe_unavailable" end
    if not trapCraft.known(actor, recipe) then return false, "trap_recipe_unknown" end
    if not trapCraft.skillMet(actor, recipe) then return false, "trap_recipe_skill_required" end
    return true, nil, recipe
end

-- Stock Events.LevelPerk checks these when XP earns a level. A background or
-- restored skill level may instead have been set directly by the game bridge.
function actions.refreshTrapRecipeUnlocks(actor)
    if not actor then return false, "trap_recipe_actor_unavailable" end
    for name in pairs(trapCraft.outputs) do
        local recipe = craftRecipe(name)
        if not recipe then return false, "trap_recipe_unavailable" end
        if not trapCraft.known(actor, recipe)
            and not invoke(recipe, "checkAutoLearnAnySkills", actor) then
            return false, "trap_auto_learn_unavailable"
        end
    end
    return true
end

function trapCraft.validJob(actor, intent)
    return actor and type(intent) == "table" and type(intent.jobId) == "string"
        and type(intent.validate) == "function" and type(intent.observe) == "function"
        and not (type(isClient) == "function" and isClient())
        and not (type(isServer) == "function" and isServer())
end

function trapCraft.track(actor, intent, record, action, effect, exact, verify, kind)
    local nativeEffect, nativeValid, nativeStop = action[effect], action.isValid, action.stop
    local proof = {}
    record.trapping, record.baseJobId, record.verifySurvivingItems = proof, intent.jobId, true
    record.downtimeActivity = intent.activity
    local validate, observe = intent.validate, intent.observe
    local reasonPrefix = kind == "recipe_read" and "recipe_read_"
        or kind == "camp_crafting" and "camp_craft_" or "trap_craft_"
    action.isValid = function(self)
        if proof.attempted then return proof.completed == true end
        return self.character == actor and not proof.cancelled and validate() == true and exact(self)
            and (type(nativeValid) ~= "function" or nativeValid(self) == true)
    end
    action.stop = function(self, ...)
        proof.cancelled = true
        if type(nativeStop) == "function" then return nativeStop(self, ...) end
    end
    action[effect] = function(self, ...)
        if proof.attempted then return proof.completed == true end
        local checked, valid = pcall(self.isValid, self)
        proof.attempted = true
        if not checked or valid ~= true then
            proof.reason = reasonPrefix .. "intent_changed"
            return false
        end
        local called, result = pcall(nativeEffect, self, ...)
        if not called or result == false then
            proof.reason = reasonPrefix .. "native_effect_failed"
            return false
        end
        local read, evidence, detail = pcall(verify, self)
        if not read or not evidence then
            proof.reason = read and detail or reasonPrefix .. "effect_unverified"
            return false
        end
        local observed, accepted, reason = pcall(observe, evidence)
        proof.completed = observed and accepted == true
        proof.reason = proof.completed and (reasonPrefix .. "verified")
            or (observed and reason or reasonPrefix .. "effect_unverified")
        return proof.completed
    end
    return queueTrackedWork(actor, action, record, kind)
end

-- Input groups use the recipe's stock order, e.g. saw, plank, twine for a
-- snare. A spool can cover multiple uses. The native logic checks quantities.
function trapCraft.startCraft(actor, intent, readyCheck, outputType, kind, surface)
    if not trapCraft.validJob(actor, intent) or activeWork[actor] or intent.validate() ~= true then
        return false, "trap_craft_intent_invalid"
    end
    local ready, why, recipe = readyCheck(actor, intent.recipe)
    if not ready then return false, why end
    if intent.output ~= outputType or type(intent.inputs) ~= "table"
        or not HandcraftLogic or not ISHandcraftAction then return false, "trap_craft_recipe_changed" end
    local _, outputs = invoke(recipe, "getOutputs")
    local output = nativeListGet(outputs, 0)
    local _, products = invoke(output, "getPossibleResultItems")
    local _, quantity = invoke(output, "getIntAmount")
    local product = nativeListGet(products, 0)
    local _, fullName = invoke(product, "getFullName")
    if nativeListSize(outputs) ~= 1 or nativeListSize(products) ~= 1
        or fullName ~= outputType or tonumber(quantity) ~= 1 then return false, "trap_craft_recipe_changed" end

    local _, inputs = invoke(recipe, "getInputs")
    local count = nativeListSize(inputs)
    if count == 0 or count ~= #intent.inputs then return false, "trap_craft_inputs_changed" end
    local _, inventory = invoke(actor, "getInventory")
    if not inventory then return false, "trap_craft_inventory_unavailable" end
    local weightRead, weight = invoke(product, "getActualWeight")
    if not weightRead then weightRead, weight = invoke(product, "getWeight") end
    local capacityRead, free = invoke(inventory, "getFreeCapacity", actor)
    if weightRead and capacityRead and type(weight) == "number" and type(free) == "number" and free < weight then
        return false, "trap_craft_inventory_full"
    end
    local utility = SC.GameplayUtil
    local carried, seen, manual = {}, {}, {}
    for index = 1, count do
        local group = intent.inputs[index]
        if type(group) ~= "table" or #group == 0 then return false, "trap_craft_inputs_changed" end
        for _, item in ipairs(group) do
            if seen[item] or not utility.inventoryContains(inventory, item) then
                return false, "trap_craft_inputs_changed"
            end
            seen[item], carried[#carried + 1] = true, item
        end
        local _, io = invoke(recipe, "getIndexForIO", nativeListGet(inputs, index - 1))
        local list = newJavaList(group)
        if tonumber(io) == nil or not list or manual[io] then return false, "trap_craft_inputs_changed" end
        manual[io] = list
    end
    local record, reason = prepareWorkInventory(actor, carried, nil, nil)
    if not record then return false, reason end
    local containers = newJavaList({ inventory })
    local created, action = pcall(function()
        if not containers then return nil end
        local logic = HandcraftLogic.new(actor, nil, surface)
        logic:setContainers(containers)
        logic:setRecipe(recipe)
        logic:setTargetVariableInputRatio(1)
        logic:setManualSelectInputs(true)
        logic:clearManualInputs()
        for io, list in pairs(manual) do
            if not logic:setManualInputsFor(recipe:getIOForIndex(io), list) then return nil end
        end
        if logic:canPerformCurrentRecipe() ~= true then return nil end
        return ISHandcraftAction:new(actor, recipe, containers, surface, nil, manual, nil, nil, 1, 0)
    end)
    if not created or not action or type(action.performRecipe) ~= "function" then
        restoreWorkInventory(actor, record)
        return false, "trap_craft_native_requirements_unmet"
    end
    local function exact(self)
        if self.craftRecipe ~= recipe or self.isoObject ~= surface or not trapCraft.known(actor, recipe)
            or not trapCraft.skillMet(actor, recipe) then return false end
        for _, item in ipairs(carried) do
            if not utility.inventoryContains(inventory, item) then return false end
        end
        for io, list in pairs(manual) do
            local actual = self.manualInputs and self.manualInputs[io]
            if nativeListSize(actual) ~= nativeListSize(list) then return false end
            for index = 0, nativeListSize(list) - 1 do
                if nativeListGet(actual, index) ~= nativeListGet(list, index) then return false end
            end
        end
        return true
    end
    local function verified(self)
        local result = newJavaList({})
        if not result or not invoke(self.logic, "getCreatedOutputItems", result)
            or nativeListSize(result) ~= 1 then return nil, "trap_craft_output_unavailable" end
        local item = nativeListGet(result, 0)
        if seen[item] or utility.itemType(item) ~= outputType then return nil, "trap_craft_output_invalid" end
        return item
    end
    return trapCraft.track(actor, intent, record, action, "performRecipe", exact, verified, kind)
end


function actions.startTrapCraft(actor, intent)
    local name = type(intent) == "table" and trapCraft.recipeName(intent.recipe)
    return trapCraft.startCraft(actor, intent, actions.trapRecipeStatus, trapCraft.outputs[name], "trapping_craft")
end

function actions.campRecipeStatus(actor, name)
    local definition = SC.role("campRecipes") and SC.role("campRecipes").recipe(name)
    local recipe = definition and craftRecipe(name)
    if not actor or not recipe then return false, "camp_recipe_unavailable" end
    if not trapCraft.known(actor, recipe) then return false, "camp_recipe_unknown" end
    if not trapCraft.skillMet(actor, recipe) then return false, "camp_recipe_skill_required" end
    return true, nil, recipe
end

function actions.startCampCraft(actor, intent)
    local definition = SC.role("campRecipes") and type(intent) == "table" and SC.role("campRecipes").recipe(intent.recipe)
    if not definition then return false, "camp_recipe_unavailable" end
    local surface = intent.surface
    if definition.surface and not SC.role("campRecipes").validSurface(actor, surface) then
        return false, "camp_craft_surface_unavailable"
    end
    return trapCraft.startCraft(actor, intent, actions.campRecipeStatus, definition.output, "camp_crafting", surface)
end

function actions.startRecipeReading(actor, intent)
    if not trapCraft.validJob(actor, intent) or activeWork[actor] or intent.validate() ~= true then
        return false, "recipe_read_intent_invalid"
    end
    local item, utility = intent.item, SC.GameplayUtil
    local _, inventory = invoke(actor, "getInventory")
    if not inventory or not utility.inventoryContains(inventory, item) or not ISReadABook then
        return false, "recipe_literature_unavailable"
    end
    local unknown = actions.recipeLiterature(actor, item)
    if not unknown then return false, "recipe_literature_not_useful" end
    local record, reason = prepareWorkInventory(actor, { item }, nil, nil)
    if not record then return false, reason end
    local created, action = pcall(ISReadABook.new, ISReadABook, actor, item)
    if not created or not action or type(action.complete) ~= "function" then
        restoreWorkInventory(actor, record)
        return false, "recipe_read_native_action_unavailable"
    end
    local _, itemData = invoke(item, "getModData")
    if type(itemData) == "table" and itemData.printMedia then
        -- Companion reading keeps the stock learning and print-media ledger.
        -- Its action has no local player window, texture preloader or map.
        local function skipPlayerMedia() end
        action.displayPrintMedia = skipPlayerMedia
        action.startLoadingPrintMediaTextures = skipPlayerMedia
        action.revealPrintMediaLocationsOnMap = skipPlayerMedia
    end
    local function exact(self)
        local lightKnown, dark = invoke(actor, "tooDarkToRead")
        local _, illiterate = invoke(actor, "hasTrait", CharacterTrait and CharacterTrait.ILLITERATE)
        return self.item == item and lightKnown and dark ~= true and illiterate ~= true
            and utility.inventoryContains(inventory, item)
    end
    local function verify()
        local learned = {}
        for _, name in ipairs(unknown) do
            if actions.nativeRecipeKnown(actor, name) then learned[#learned + 1] = name end
        end
        if #learned == 0 then return nil, "recipe_literature_no_learning" end
        return learned
    end
    local queued, why = trapCraft.track(actor, intent, record, action, "complete", exact, verify, "recipe_read")
    return queued, why, queued and tonumber(action.maxTime) or nil
end

function actions.startSkillBookReading(actor, intent)
    if not trapCraft.validJob(actor, intent) or activeWork[actor] or intent.validate() ~= true then
        return false, "skill_book_intent_invalid"
    end
    local queue = habitAction.queue({ actor = actor })
    if not queue or queue.current ~= nil or type(queue.queue) ~= "table" or #queue.queue > 0 then
        return false, "skill_book_queue_busy"
    end
    local item, utility = intent.item, SC.GameplayUtil
    local _, inventory = invoke(actor, "getInventory")
    local _, fullType = invoke(item, "getFullType")
    local _, pages = invoke(item, "getNumberOfPages")
    local _, skill = invoke(item, "getSkillTrained")
    local data = type(SkillBook) == "table" and SkillBook[skill]
    if not inventory or not item or type(fullType) ~= "string" or not data
        or not tonumber(pages) or pages <= 0 or not ISReadABook
        or utility.containerContainsIdentity(inventory, item) ~= true then
        return false, "skill_book_unavailable"
    end
    local _, level = invoke(actor, "getPerkLevel", data.perk)
    local _, low = invoke(item, "getLvlSkillTrained")
    local _, high = invoke(item, "getMaxLevelTrained")
    local _, prior = invoke(actor, "getAlreadyReadPages", fullType)
    local _, illiterate = invoke(actor, "hasTrait", CharacterTrait and CharacterTrait.ILLITERATE)
    if not tonumber(level) or not tonumber(low) or not tonumber(high) or not tonumber(prior)
        or level + 1 < low or level + 1 > high or illiterate == true or prior >= pages then
        return false, "skill_book_not_useful"
    end
    local record = { actor = actor, noInventoryMutation = true }
    local created, action = pcall(ISReadABook.new, ISReadABook, actor, item)
    if not created or not action or type(action.complete) ~= "function"
        or not tonumber(action.maxTime) or action.maxTime <= 0 then
        return false, "skill_book_native_action_unavailable"
    end
    local stockValid, stockStart, stockUpdate, stockComplete, stockPerform =
        action.isValid, action.start, action.update, action.complete, action.perform
    local proof, lastPages = {}, prior
    record.trapping, record.baseJobId = proof, intent.jobId
    record.downtimeActivity, record.verifySurvivingItems = intent.activity, true
    -- Skill books can be modded print media. Keep the reading on its actor
    -- without opening any local-player UI or reveal-map affordances.
    action.displayPrintMedia = function() end
    action.startLoadingPrintMediaTextures = function() end
    action.revealPrintMediaLocationsOnMap = function() end

    local function publish(phase)
        local _, observed = invoke(actor, "getAlreadyReadPages", fullType)
        if not tonumber(observed) then return false end
        if phase == "active" and observed == lastPages then return true end
        lastPages = observed
        local ok, accepted = pcall(intent.observe, actor, item, phase)
        return ok and accepted == true
    end

    local function close()
        if proof.closed or not proof.started then return end
        proof.closed = true
        invoke(actor, "setReading", false)
        invoke(item, "setJobDelta", 0)
        local read, isBook = pcall(action.isBook, action, item)
        invoke(actor, "playSound", read and isBook and "CloseBook" or "CloseMagazine")
        if not proof.completed then publish("interrupted") end
    end

    action.isValid = function(self)
        if proof.completed then return true end
        if proof.cancelled or self.character ~= actor or self.item ~= item then return false end
        local valid, reason = intent.validate()
        if valid ~= true then
            proof.reason = reason or "skill_book_intent_changed"
            return false
        end
        if utility.containerContainsIdentity(inventory, item) ~= true then
            proof.reason = "skill_book_missing"
            return false
        end
        return stockValid(self) == true
    end
    action.start = function(self)
        if not self:isValid() then return end
        proof.started = true
        if not pcall(stockStart, self) then
            proof.cancelled, proof.reason = true, "skill_book_native_start_failed"
            close()
        end
    end
    action.update = function(self)
        if not proof.started or not self:isValid() then return end
        if not pcall(stockUpdate, self) then
            proof.cancelled, proof.reason = true, "skill_book_native_update_failed"
            close()
            return
        end
        publish("active")
    end
    action.complete = function(self)
        if proof.attempted then return proof.completed == true end
        proof.attempted = true
        if not proof.started or not self:isValid() then
            proof.reason = proof.reason or "skill_book_intent_changed"
            return false
        end
        local called, completed = pcall(stockComplete, self)
        local _, finalPages = invoke(item, "getAlreadyReadPages")
        if not called or completed ~= true or finalPages ~= pages then
            proof.reason = "skill_book_completion_unverified"
            return false
        end
        -- Vanilla's complete updates the physical book. Copy its proven final
        -- page onto the same reader if their last update was one page short.
        local _, nativePages = invoke(actor, "getAlreadyReadPages", fullType)
        if nativePages ~= finalPages then invoke(actor, "setAlreadyReadPages", fullType, finalPages) end
        proof.completed = publish("completed")
        proof.reason = proof.completed and "skill_book_verified" or "skill_book_progress_unverified"
        return proof.completed
    end
    action.perform = function(self)
        if pcall(stockPerform, self) then
            proof.closed = true
        else
            proof.cancelled, proof.reason = true, "skill_book_native_perform_failed"
            close()
            habitAction.stopQueueAction(record, self)
        end
    end
    action.stop = function(self)
        proof.cancelled = true
        close()
        habitAction.stopQueueAction(record, self)
    end
    record.closeSkillBook = close
    local queued, reason = queueTrackedWork(actor, action, record, "skill_book")
    return queued, reason, queued and tonumber(action.maxTime) or nil
end

-- Pin the exact receipt log and saw as manual inputs. Letting the recipe
-- choose freely could consume an unrelated or work-owned log.
local function sawManualInputs(recipe, log, saw)
    local inputsOk, inputs = invoke(recipe, "getInputs")
    if not inputsOk or inputs == nil then return nil, "saw recipe inputs are unavailable" end
    local manual, consumed, kept = {}, 0, 0
    for index = 0, nativeListSize(inputs) - 1 do
        local input = nativeListGet(inputs, index)
        local keepOk, keep = invoke(input, "isKeep")
        local ioOk, ioIndex = invoke(recipe, "getIndexForIO", input)
        if not keepOk or not ioOk or tonumber(ioIndex) == nil then
            return nil, "saw recipe input could not be classified"
        end
        local list = newJavaList({ keep == true and saw or log })
        if list == nil then return nil, "native item list is unavailable" end
        manual[math.floor(tonumber(ioIndex))] = list
        if keep == true then kept = kept + 1 else consumed = consumed + 1 end
    end
    if kept ~= 1 or consumed ~= 1 then return nil, "saw recipe inputs changed" end
    return manual
end

local function startChopTree(actor, intent, provider)
    local tree = intent.tree
    if tree == nil then return false, "chop intent has no tree" end
    local handled, reason = useProvider(provider, "chopTree", actor, tree, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISChopTreeAction) ~= "table" or type(ISChopTreeAction.new) ~= "function" then
        return false, "native chop tree action is unavailable"
    end
    local indexOk, index = invoke(tree, "getObjectIndex")
    if not indexOk or tonumber(index) == nil or tonumber(index) < 0 then
        return false, "tree is no longer in the world"
    end
    local tool = taggedWorkTool(actor, intent.tool, "CHOP_TREE")
    if tool == nil then return false, "companion needs an axe" end
    local twoOk, twoHanded = invoke(tool, "isTwoHandWeapon")
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool,
        (twoOk and twoHanded == true) and tool or nil)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(ISChopTreeAction.new, ISChopTreeAction, actor, tree)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "chop_tree")
end

-- The stock axe action sends a real ChopTree animation event for each swing.
-- IsoDoor implements the same WeaponHit contract as a tree, so it owns door
-- health, breakage, sound and weapon wear. This is deliberately an explicit
-- action; route selection decides whether bashing is justified.
local function startBashDoor(actor, intent, provider)
    local door = intent.door or intent.object
    if door == nil or not SC.GameplayUtil.instanceOf(door, "IsoDoor") then
        return false, "bash target is not a native door"
    end
    local handled, reason = useProvider(provider, "bashDoor", actor, door, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    local indexOk, index = invoke(door, "getObjectIndex")
    local healthOk, health = invoke(door, "getHealth")
    local openOk, open = invoke(door, "IsOpen")
    local barricadedOk, barricaded = invoke(door, "isBarricaded")
    local obstructedOk, obstructed = invoke(door, "isObstructed")
    if not indexOk or tonumber(index) == nil or tonumber(index) < 0
        or not healthOk or tonumber(health) == nil or tonumber(health) <= 0
        or openOk and open == true
        or barricadedOk and barricaded == true
        or obstructedOk and obstructed == true then
        return false, "door is no longer a bashable barrier"
    end
    local actorSquare = SC.GameplayUtil.squareOf(actor)
    local ownerSquare = select(2, invoke(door, "getSquare"))
    local oppositeSquare = select(2, invoke(door, "getOppositeSquare"))
    if actorSquare == nil or not (SC.GameplayUtil.sameSquare(actorSquare, ownerSquare)
        or SC.GameplayUtil.sameSquare(actorSquare, oppositeSquare)) then
        return false, "door_not_adjacent"
    end
    local topology = SC.Topology
    if type(topology) ~= "table"
        or type(topology.objectLocked) ~= "function"
        or type(topology.actorCanUnlock) ~= "function"
        or not topology.objectLocked(door)
        or topology.actorCanUnlock(actor, door, SC.GameplayUtil.squareOf(actor)) then
        return false, "door_opens_normally"
    end
    local tool = taggedWorkTool(actor, intent.tool, "CHOP_TREE")
    if tool == nil then return false, "companion needs an axe" end
    local twoOk, twoHanded = invoke(tool, "isTwoHandWeapon")
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool,
        (twoOk and twoHanded == true) and tool or nil)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(ISChopTreeAction.new, ISChopTreeAction, actor, door)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "bash_door")
end

-- Keep vanilla forcing outcomes and exertion on this exact actor. The caller
-- owns the target/tool claim; no local-player helper or global hook is used.
function actions.forceOpen(actor, intent, provider)
    local object, tool = intent.object, intent.tool
    if not actor or not object or not tool or not ISForceOpen
        or type(intent.validate) ~= "function" or intent.validate() ~= true then
        return false, "force_open_changed"
    end
    local handled, reason = useProvider(provider, "forceOpen", actor, object, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    local twoOk, twoHanded = invoke(tool, "isTwoHandWeapon")
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool,
        twoOk and twoHanded == true and tool or nil)
    if not record then return false, prepareReason end
    local weight, capacity = SC.GameplayUtil.carryLoad(actor)
    if not weight or not capacity or weight > capacity then
        restoreWorkInventory(actor, record)
        return false, "force_open_carry_limit"
    end
    local made, action = pcall(ISForceOpen.new, ISForceOpen, actor, object)
    if not made or not action then
        restoreWorkInventory(actor, record)
        return false, "force_open_action_unavailable"
    end
    local valid, attempt, complete = action.isValid, action.attempt, action.complete
    action.isValid = function(self)
        return self.character == actor and self.object == object
            and unbrokenItem(tool) and intent.validate() == true and valid(self) == true
    end
    action.attempt = function(self)
        local held, primary = invoke(actor, "getPrimaryHandItem")
        if not held or primary ~= tool or not self:isValid() then return "fail" end
        return attempt(self)
    end
    -- ForceOpenState.onSuccess applies the portal effect only to a local
    -- player. NPCs retain that flag as false. Apply the same native portal
    -- method once, only after this exact stock action rolled success.
    action.complete = function(self)
        if self.character ~= actor or self.object ~= object or self.outcome ~= "success"
            or intent.validate() ~= true then return false end
        local _, localPlayer = invoke(actor, "isLocalPlayer")
        local _, locked = invoke(object, "isLocked")
        if localPlayer ~= true and locked == true and record.forceApplied ~= true then
            record.forceApplied = true
            invoke(object, "forceOpen", actor)
            local _, stillLocked = invoke(object, "isLocked")
            local _, open = invoke(object, "IsOpen")
            if stillLocked == false and open ~= true then
                invoke(object, SC.GameplayUtil.instanceOf(object, "IsoWindow") and "ToggleWindow" or "ToggleDoor", actor)
            end
            invoke(object, "sync")
        end
        return complete(self)
    end
    return queueTrackedWork(actor, action, record, "force_open")
end

function actions.startForceToolTransfer(actor, item, source, destination, validate, commit)
    if type(validate) ~= "function" or validate() ~= true
        or not SC.GameplayUtil.inventoryContains(source, item) then
        return false, "force_tool_transfer_changed"
    end
    local record, reason = prepareWorkInventory(actor, {}, nil, nil)
    if not record then return false, reason end
    local made, action = pcall(ISInventoryTransferAction.new, ISInventoryTransferAction,
        actor, item, source, destination, 100)
    if not made or not action then
        restoreWorkInventory(actor, record)
        return false, "force_tool_transfer_unavailable"
    end
    local valid, start, complete = action.isValid, action.start, action.complete
    action.canMergeAction = function() return false end
    action.isValid = function(self)
        return self.character == actor and validate() == true
            and SC.GameplayUtil.inventoryContains(source, item)
            and SC.GameplayUtil.containerHasRoom(destination, actor, item) == true
            and valid(self) == true
    end
    action.start = function(self)
        start(self)
        self.selectedContainer = nil
    end
    action.complete = function(self)
        if not self:isValid() then return false end
        local result = complete(self)
        if not SC.GameplayUtil.inventoryContains(source, item)
            and SC.GameplayUtil.inventoryContains(destination, item) and commit then commit() end
        return result
    end
    return queueTrackedWork(actor, action, record, "force_tool_transfer")
end

-- Keep bulky recipe inputs on the ground. This private floor view contains
-- references to only this job's
-- inputs, never a local player's loot panel or inventory.
local function startLogCraft(actor, intent, unstack)
    if not actor or type(intent) ~= "table" or type(intent.validate) ~= "function"
        or intent.validate() ~= true then
        return false, "log_yard_inputs_changed"
    end
    if type(require) == "function" then pcall(require, "Entity/TimedActions/ISHandcraftAction") end
    local names = { [2] = "Two", [3] = "Three", [4] = "Four" }
    local ground, carried, recipeName
    if unstack then
        if not names[intent.count] or not intent.bundle then return false, "log_yard_inputs_changed" end
        ground, carried = { intent.bundle }, {}
        recipeName = "Base.Unstack" .. names[intent.count] .. "Logs"
    else
        if type(intent.logs) ~= "table" or #intent.logs ~= 4
            or type(intent.ropes) ~= "table" or #intent.ropes ~= 2 then
            return false, "log_yard_inputs_changed"
        end
        ground, carried, recipeName = intent.logs, intent.ropes, "Base.MakeFourLogStack"
    end
    local recipe = craftRecipe(recipeName)
    if not recipe or not ISHandcraftAction or not ItemContainer then
        return false, "log_yard_native_recipe_unavailable"
    end
    local inputsOk, inputs = invoke(recipe, "getInputs")
    if not inputsOk or nativeListSize(inputs) ~= (unstack and 1 or 2) then
        return false, "log_yard_native_recipe_changed"
    end
    local manual, seen = {}, {}
    for index = 0, nativeListSize(inputs) - 1 do
        local input = nativeListGet(inputs, index)
        local _, count = invoke(input, "getIntAmount")
        local _, keep = invoke(input, "isKeep")
        local _, io = invoke(recipe, "getIndexForIO", input)
        count = tonumber(count)
        if keep ~= false or (unstack and count ~= 1)
            or (not unstack and count ~= 4 and count ~= 2) or seen[count]
            or tonumber(io) == nil then return false, "log_yard_native_recipe_changed" end
        seen[count] = true
        manual[io] = newJavaList((unstack or count == 4) and ground or carried)
        if not manual[io] then return false, "log_yard_native_list_unavailable" end
    end
    local made, floor = pcall(ItemContainer.new, "floor", intent.square, nil)
    if not made or not floor then return false, "log_yard_floor_unavailable" end
    local _, floorItems = invoke(floor, "getItems")
    for _, item in ipairs(ground) do
        if not invoke(floorItems, "add", item) then return false, "log_yard_floor_unavailable" end
    end
    local record, why = prepareWorkInventory(actor, carried, nil, nil)
    if not record then return false, why end
    local containers = newJavaList({ actor:getInventory(), floor })
    local madeAction, action = pcall(ISHandcraftAction.new, ISHandcraftAction, actor,
        recipe, containers, nil, nil, manual, nil, nil, 1, 0)
    if not madeAction or not action then
        restoreWorkInventory(actor, record)
        return false, "log_yard_native_action_unavailable"
    end
    record.baseJobId = intent.jobId
    -- Craft consumption can leave a stale getContainer() reference. Only
    -- physically surviving rope may return to its bag or previous hand.
    record.verifySurvivingItems = true
    local valid, performRecipe = action.isValid, action.performRecipe
    action.isValid = function(self)
        return intent.validate() == true and valid(self) == true
    end
    -- Vanilla owns animations, sounds, consumption, the output and ropeItems.
    -- A persisted attempt receipt forbids replay after an ambiguous interruption.
    action.performRecipe = function(self)
        if self.lfStackAttempted or intent.validate() ~= true then return end
        self.lfStackAttempted = true
        intent.onAttempt()
        local okay, failure = pcall(performRecipe, self)
        local output = unstack and {} or nil
        if self.logic then
            local created = newJavaList({})
            if created and invoke(self.logic, "getCreatedOutputItems", created) then
                if unstack then
                    for i = 0, nativeListSize(created) - 1 do output[#output + 1] = nativeListGet(created, i) end
                elseif nativeListSize(created) == 1 then output = nativeListGet(created, 0) end
            end
        end
        intent.onResult(output, okay)
        if not okay then error(failure) end
    end
    return queueTrackedWork(actor, action, record, unstack and "unstack_logs" or "stack_logs")
end

function actions.startLogStack(actor, intent) return startLogCraft(actor, intent, false) end
function actions.startLogUnstack(actor, intent) return startLogCraft(actor, intent, true) end

-- Quiet chores use the same per-actor queue ownership as other native work.
-- Every guard and effect wrapper belongs to this action instance only.
function actions.startDowntimeAction(actor, activity, validate)
    local care = SC.role("careActions")
    if not care or not care.handles(activity.kind, activity) or type(validate) ~= "function"
        or validate() ~= true or not care.valid(actor, activity) then return false, "native_care_stale" end
    if activeWork[actor] then return false, "native_work_already_owned" end
    local record, reason = prepareWorkInventory(actor, activity.nativeInputs, nil, nil)
    if not record then return false, reason end
    record.verifySurvivingItems, record.downtimeActivity = true, activity
    if activity.kind == "wash_bandage" then record.washActivity = activity end
    local context = { recipe = craftRecipe, list = newJavaList }
    local made, action, effect = pcall(care.create, actor, activity, context)
    if not made or not action then
        restoreWorkInventory(actor, record)
        return false, made and effect or tostring(action)
    end
    local originalValid, originalEffect, originalStop = action.isValid, action[effect], action.stop
    action.stop = function(self)
        if not activity.nativeCompleted then
            local _, dark = invoke(actor, "tooDarkToRead")
            activity.nativeFailure = dark == true and "native_care_too_dark" or "native_care_interrupted"
        end
        return originalStop(self)
    end
    action.isValid = function(self)
        return validate() == true and care.valid(actor, activity)
            and originalValid(self) == true
    end
    action[effect] = function(self)
        if activity.nativeAttempted then return activity.nativeCompleted == true end
        if self.character ~= actor or not self:isValid() then activity.nativeFailure = "native_care_inputs_changed"; return false end
        activity.nativeAttempted = true
        if care.before then
            local okay, accepted = pcall(care.before, actor, activity, self)
            if not okay or accepted ~= true then activity.nativeFailure = "native_care_inputs_changed"; return false end
        end
        local logic = self.logic
        if effect == "performRecipe" then
            if not logic then activity.nativeFailure = "native_care_recipe_unavailable"; return false end
            -- Observe the stock effect's own native result. Re-running the UI
            -- preflight here can invalidate prepared recipe input data. This
            -- proxy exists only inside this synchronous action callback.
            self.logic = setmetatable({ performCurrentRecipe = function()
                local result = logic:performCurrentRecipe()
                activity.nativeRecipeSucceeded = result == true
                return result
            end }, { __index = function(_, key)
                local value = logic[key]
                if type(value) == "function" then return function(_, ...) return value(logic, ...) end end
                return value
            end })
        end
        local okay, result = pcall(originalEffect, self)
        self.logic = logic
        local afterOkay, verified = false, false
        if okay and (effect == "performRecipe" and activity.nativeRecipeSucceeded == true
            or effect ~= "performRecipe" and result == true) then
            afterOkay, verified = pcall(care.after, actor, activity, self, context)
        end
        activity.nativeCompleted = okay and afterOkay and verified == true
        if not activity.nativeCompleted then activity.nativeFailure = effect == "performRecipe"
            and activity.nativeRecipeSucceeded ~= true and "native_care_recipe_requirements_changed"
            or "native_care_effect_unverified" end
        if activity.kind == "wash_bandage" and activity.nativeOutput
            and activity.itemContainer and activity.itemContainer ~= actor:getInventory() then
            record.moved[#record.moved + 1] = { item = activity.nativeOutput, container = activity.itemContainer }
        end
        if not okay then error(result) end
        return result
    end
    if activity.kind == "weather_recovery" then
        care.guardDrying(actor, activity, action, {
            current = function() return activeWork[actor] == record end, validate = validate,
            returnReplacement = function(item)
                if activity.itemContainer and activity.itemContainer ~= actor:getInventory() then
                    record.moved[#record.moved + 1] = { item = item, container = activity.itemContainer }
                end
            end,
        })
    end
    local started, why = queueTrackedWork(actor, action, record, activity.kind)
    if started then activity.nativeStarted, activity.nativeStartedAt = true, nowMs() end
    return started, why
end

function actions.ownsDowntimeAction(actor, activity)
    local record = actor and activeWork[actor]
    return record ~= nil and record.downtimeActivity == activity
end

local function startSawLogs(actor, intent, provider)
    local log, saw = intent.log, intent.saw
    if log == nil or saw == nil then return false, "saw intent needs a log and a saw" end
    local handled, reason = useProvider(provider, "sawLogs", actor, log, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISHandcraftAction) ~= "table" or type(ISHandcraftAction.new) ~= "function" then
        return false, "native handcraft action is unavailable"
    end
    if not unbrokenItem(saw) then return false, "companion needs a saw" end
    local recipe = craftRecipe("Base.SawLogs")
    if recipe == nil then return false, "saw logs recipe is unavailable" end
    local manual, manualReason = sawManualInputs(recipe, log, saw)
    if not manual then return false, manualReason end
    local record, prepareReason = prepareWorkInventory(actor, { log, saw }, nil, nil)
    if not record then return false, prepareReason end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    local containers = inventoryOk and newJavaList({ inventory }) or nil
    if containers == nil then
        restoreWorkInventory(actor, record)
        return false, "native craft container list is unavailable"
    end
    local created, timedAction = pcall(ISHandcraftAction.new, ISHandcraftAction, actor,
        recipe, containers, nil, nil, manual, nil, nil, 1, 0)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "saw_logs")
end

-- ISEmptyGraves:create() reads the builder from the action, but vanilla
-- start/perform helpers may still resolve getSpecificPlayer(self.player).
-- Companions own no local-player slot, so bridge that lookup only while the
-- grave action runs (the same seam SCBaseWork uses for construction).
local CompanionGraveAction

local function graveActionClass()
    if CompanionGraveAction then return CompanionGraveAction end
    if type(ISBuildAction) ~= "table" or type(ISBuildAction.derive) ~= "function" then
        return nil
    end
    CompanionGraveAction = ISBuildAction:derive("SCCompanionGraveAction")
    local function withCompanionPlayer(action, callback)
        local original = getSpecificPlayer
        local companion = action.character
        getSpecificPlayer = function(index)
            local numberOk, number = invoke(companion, "getPlayerNum")
            if numberOk and tonumber(index) == tonumber(number) then return companion end
            return original and original(index) or nil
        end
        local ok, failure = pcall(callback)
        getSpecificPlayer = original
        if not ok then error(failure) end
    end
    function CompanionGraveAction:start()
        withCompanionPlayer(self, function() ISBuildAction.start(self) end)
    end
    function CompanionGraveAction:perform()
        withCompanionPlayer(self, function() ISBuildAction.perform(self) end)
    end
    return CompanionGraveAction
end

local GRAVE_SPRITES = {
    "location_community_cemetary_01_33", "location_community_cemetary_01_32",
    "location_community_cemetary_01_34", "location_community_cemetary_01_35",
}

local function startDigGrave(actor, intent, provider)
    local square = intent.square
    if square == nil then return false, "dig intent has no grave square" end
    local handled, reason = useProvider(provider, "digGrave", actor, square, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISEmptyGraves) ~= "table" or type(ISEmptyGraves.new) ~= "function" then
        return false, "native grave digging is unavailable"
    end
    local class = graveActionClass()
    if class == nil then return false, "native build action is unavailable" end
    local tool = taggedWorkTool(actor, intent.tool, "DIG_GRAVE")
    if tool == nil then return false, "companion needs a shovel" end
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool, tool)
    if not record then return false, prepareReason end
    local created, graves = pcall(ISEmptyGraves.new, ISEmptyGraves,
        GRAVE_SPRITES[1], GRAVE_SPRITES[2], GRAVE_SPRITES[3], GRAVE_SPRITES[4], tool)
    if not created or type(graves) ~= "table" then
        restoreWorkInventory(actor, record)
        return false, created and "grave builder was not created" or tostring(graves)
    end
    local numberOk, playerNumber = invoke(actor, "getPlayerNum")
    graves.player = numberOk and playerNumber or nil
    graves.character = actor
    graves.north = intent.north == true
    local validOk, valid = pcall(graves.isValid, graves, square)
    if not validOk or valid ~= true then
        restoreWorkInventory(actor, record)
        return false, "grave site is not diggable"
    end
    local xOk, x = invoke(square, "getX")
    local yOk, y = invoke(square, "getY")
    local zOk, z = invoke(square, "getZ")
    local spriteOk, sprite = invoke(graves, "getSprite")
    if not xOk or not yOk or not zOk then
        restoreWorkInventory(actor, record)
        return false, "grave square position is unavailable"
    end
    local normalTicks = tonumber(graves.maxTime) or 150
    -- A story helper may shorten the real vanilla build action. Never extend it
    -- or bypass ISEmptyGraves/ISBuildAction's placement and inventory checks.
    local requestedTicks = tonumber(intent.durationTicks)
    local actionTicks = requestedTicks and math.min(normalTicks,
        math.max(30, requestedTicks)) or normalTicks
    local actionCreated, timedAction = pcall(class.new, class, actor, graves, x, y, z,
        graves.north, spriteOk and sprite or GRAVE_SPRITES[1], actionTicks)
    if not actionCreated then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "dig_grave")
end

local function startBuryBody(actor, intent, provider)
    if intent.grave == nil or intent.bodySquare == nil then
        return false, "bury intent needs a grave and a body square"
    end
    local handled, reason = useProvider(provider, "buryBody", actor, intent.grave, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISBuryCorpse) ~= "table" or type(ISBuryCorpse.new) ~= "function" then
        return false, "native burial action is unavailable"
    end
    local record, prepareReason = prepareWorkInventory(actor, {}, nil, nil)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(ISBuryCorpse.new, ISBuryCorpse, actor,
        intent.grave, nil, intent.bodySquare)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "bury_body")
end

local function startFillGrave(actor, intent, provider)
    if intent.grave == nil then return false, "fill intent has no grave" end
    local handled, reason = useProvider(provider, "fillGrave", actor, intent.grave, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISFillGrave) ~= "table" or type(ISFillGrave.new) ~= "function" then
        return false, "native grave filling is unavailable"
    end
    local tool = taggedWorkTool(actor, intent.tool, "DIG_GRAVE")
    if tool == nil then return false, "companion needs a shovel" end
    local record, prepareReason = prepareWorkInventory(actor, { tool }, tool, tool)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(ISFillGrave.new, ISFillGrave, actor, intent.grave, tool)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    return queueTrackedWork(actor, timedAction, record, "fill_grave")
end

-- Corpse dragging uses the stock grapple: ISGrabCorpseAction writes
-- lastPlayerGrabbed and calls pickUpCorpse(body, "BwdDrag"). Hands must be
-- empty while grappling; the previous hand items are remembered per actor
-- and re-equipped only after the body has been let go.
local dragSessions = setmetatable({}, { __mode = "k" })

local function dragHandsRecord()
    -- The grapple owns the hands until the drop, so finishing the grab or
    -- drop action must not re-equip anything.
    return { oldPrimaryOk = false, oldSecondaryOk = false, moved = {} }
end

local function startGrabBody(actor, intent, provider)
    local body = intent.body
    if body == nil then return false, "grab intent has no body" end
    local handled, reason = useProvider(provider, "grabBody", actor, body, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISGrabCorpseAction) ~= "table" or type(ISGrabCorpseAction.new) ~= "function" then
        return false, "native corpse grab is unavailable"
    end
    local draggingOk, dragging = invoke(actor, "isDraggingCorpse")
    if not draggingOk then return false, "native corpse dragging is unavailable" end
    if dragging == true then return false, "companion is already dragging a body" end
    local _, primary = invoke(actor, "getPrimaryHandItem")
    local _, secondary = invoke(actor, "getSecondaryHandItem")
    if dragSessions[actor] == nil then
        dragSessions[actor] = { primary = primary, secondary = secondary, startedAt = nowMs() }
    end
    invoke(actor, "setPrimaryHandItem", nil)
    invoke(actor, "setSecondaryHandItem", nil)
    local created, timedAction = pcall(ISGrabCorpseAction.new, ISGrabCorpseAction, actor, body)
    if not created then return false, tostring(timedAction) end
    return queueTrackedWork(actor, timedAction, dragHandsRecord(), "grab_body")
end

local function startDropBody(actor, intent, provider)
    local handled, reason = useProvider(provider, "dropBody", actor, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISDropCorpseAction) ~= "table" or type(ISDropCorpseAction.new) ~= "function" then
        return false, "native corpse drop is unavailable"
    end
    local draggingOk, dragging = invoke(actor, "isDraggingCorpse")
    if not draggingOk or dragging ~= true then return false, "companion is not dragging a body" end
    local created, timedAction = pcall(ISDropCorpseAction.new, ISDropCorpseAction, actor,
        intent.targetSquare)
    if not created then return false, tostring(timedAction) end
    return queueTrackedWork(actor, timedAction, dragHandsRecord(), "drop_body")
end

-- ISThrowCorpseThroughWindow calls throwGrappledTargetOutWindow: the stock
-- window-climb positioning slides the survivor into the opening and the
-- grapple lets go on the far side. Only an open or broken, unbarricaded
-- window passes canClimbThrough.
local function startThrowBodyWindow(actor, intent, provider)
    local window = intent.window
    if window == nil then return false, "throw intent has no window" end
    local handled, reason = useProvider(provider, "throwBodyWindow", actor, window, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISThrowCorpseThroughWindow) ~= "table"
        or type(ISThrowCorpseThroughWindow.new) ~= "function" then
        return false, "native corpse throw is unavailable"
    end
    local draggingOk, dragging = invoke(actor, "isDraggingCorpse")
    if not draggingOk or dragging ~= true then return false, "companion is not dragging a body" end
    local climbOk, climbable = invoke(window, "canClimbThrough", actor)
    if not climbOk or climbable ~= true then return false, "window cannot be climbed through" end
    local created, timedAction = pcall(ISThrowCorpseThroughWindow.new,
        ISThrowCorpseThroughWindow, actor, window)
    if not created then return false, tostring(timedAction) end
    return queueTrackedWork(actor, timedAction, dragHandsRecord(), "throw_body_window")
end

-- ISBurnCorpseAction requires the lighter in the primary hand and the petrol
-- container in the secondary hand; its complete() calls burnCorpse(), which
-- starts a real IsoFireManager fire on the corpse square.
local function startBurnBody(actor, intent, provider)
    local body, lighter, petrol = intent.body, intent.lighter, intent.petrol
    if body == nil or lighter == nil or petrol == nil then
        return false, "burn intent needs a body, a lighter and petrol"
    end
    local handled, reason = useProvider(provider, "burnBody", actor, body, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISBurnCorpseAction) ~= "table" or type(ISBurnCorpseAction.new) ~= "function" then
        return false, "native corpse burning is unavailable"
    end
    local record, prepareReason = prepareWorkInventory(actor, { lighter, petrol }, lighter, petrol)
    if not record then return false, prepareReason end
    local created, timedAction = pcall(ISBurnCorpseAction.new, ISBurnCorpseAction, actor,
        body, lighter, petrol)
    if not created then
        restoreWorkInventory(actor, record)
        return false, tostring(timedAction)
    end
    if type(intent.onPyreIgnited) == "function" then
        local complete = timedAction.complete
        timedAction.complete = function(self)
            local known, square = invoke(self.corpse, "getSquare")
            local read, before = invoke(square, "getFire")
            local result = complete(self)
            if result == true and known and square == intent.targetSquare and read and before == nil then
                local _, fire = invoke(square, "getFire")
                if fire then pcall(intent.onPyreIgnited, square, fire) end
            end
            return result
        end
    end
    return queueTrackedWork(actor, timedAction, record, "burn_body")
end

-- Build 42.21's ISBarricadeAction:isValid tests hasEquippedTag(ItemType.HAMMER), but
-- the hammer is ItemTag.HAMMER and ItemType has no such field, so it fails for
-- everyone. Vanilla players now board through a build recipe, and only vanilla's own
-- tests still reach this action. Its complete() is intact, so this keeps the same
-- plank rules with the real tag.
local function plankBarricadeValid(action, hammerTag)
    local item, character = action.item, action.character
    if action.scBaseJobId ~= nil then
        local data = SC.GameplayUtil.modData(character) or {}
        if data.SC_Order ~= "work" or data.SC_WorkBaseJobId ~= action.scBaseJobId
            or data.SC_WorkObjectId ~= action.scObjectId or not SC.role("camp")
            or type(SC.role("camp").barricadeJobCurrent) ~= "function"
            or SC.role("camp").barricadeJobCurrent(action.scBaseJobId,
                SC.GameplayUtil.idOf(character), action.scObjectId) ~= true then return false end
    end
    local indexOk, index = invoke(item, "getObjectIndex")
    if not indexOk or index == -1 then return false end
    local barricadeOk, barricade = invoke(item, "getBarricadeForCharacter", character)
    if barricadeOk and barricade ~= nil then
        local roomOk, room = invoke(barricade, "canAddPlank")
        if not roomOk or room ~= true then return false end
    end
    local hammerOk, hammer = invoke(character, "hasEquippedTag", hammerTag)
    if not hammerOk or hammer ~= true then return false end
    local plankOk, plank = invoke(character, "hasEquipped", "Plank")
    if not plankOk or plank ~= true then return false end
    local inventoryOk, inventory = invoke(character, "getInventory")
    if not inventoryOk or inventory == nil then return false end
    local nailsOk, nails = invoke(inventory, "getItemCount", "Base.Nails", true)
    if not nailsOk or (tonumber(nails) or 0) < 2 then return false end
    -- The base class also has an isStarted method, so only the boolean set by
    -- native start means the door has already been closed. Windows may stay
    -- open under the native plank rules; only a reopened door invalidates work.
    if action.isStarted == true then
        local door = SC.GameplayUtil.instanceOf(item, "IsoDoor")
        if not door and SC.GameplayUtil.instanceOf(item, "IsoThumpable") then
            local doorOk, isDoor = invoke(item, "isDoor")
            door = doorOk and isDoor == true
        end
        if door then
            local openOk, open = invoke(item, "IsOpen")
            if openOk and open == true then return false end
        end
    end
    return true
end

local function startBarricade(actor, intent, provider)
    if intent.object == nil then return false, "barricade intent has no object" end
    local handled, reason = useProvider(provider, "barricade", actor, intent.object, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    if type(ISBarricadeAction) ~= "table" or type(ISBarricadeAction.new) ~= "function"
        or type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function"
        or type(ISTimedActionQueue.add) ~= "function" then
        return false, "native barricade action is unavailable"
    end

    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= nil or type(queue.queue) ~= "table"
        or #queue.queue ~= 0 then
        return false, "actor already has a native timed action"
    end
    local inventoryOk, inventory = invoke(actor, "getInventory")
    if not inventoryOk or inventory == nil then return false, "actor inventory is unavailable" end
    local itemTag = type(_G) == "table" and rawget(_G, "ItemTag") or nil
    local tagOk, hammerTag = pcall(function() return itemTag and itemTag.HAMMER or nil end)
    if not tagOk then hammerTag = nil end
    if hammerTag == nil then return false, "native hammer item tag is unavailable" end
    local function notBroken(item)
        local ok, broken = invoke(item, "isBroken")
        return not ok or broken ~= true
    end
    local hammerOk, hammer = invoke(inventory, "getFirstTagEvalRecurse", hammerTag, notBroken)
    local plankOk, plank = invoke(inventory, "getFirstTypeRecurse", "Plank")
    local nailsOk, nails = invoke(inventory, "getSomeTypeRecurse", "Nails", 2)
    if not hammerOk or hammer == nil then return false, "companion needs a hammer" end
    if not plankOk or plank == nil then return false, "companion needs one plank" end
    if not nailsOk or nativeListSize(nails) < 2 then return false, "companion needs two nails" end
    if SC.role("personalOwnership") and (SC.role("personalOwnership").isProtected(hammer, actor, "build_material")
        or SC.role("personalOwnership").isProtected(plank, actor, "build_material")
        or SC.role("personalOwnership").isProtected(nativeListGet(nails, 0), actor, "build_material")
        or SC.role("personalOwnership").isProtected(nativeListGet(nails, 1), actor, "build_material")) then
        return false, "personal item cannot be consumed as building material"
    end

    local oldPrimaryOk, oldPrimary = invoke(actor, "getPrimaryHandItem")
    local oldSecondaryOk, oldSecondary = invoke(actor, "getSecondaryHandItem")
    local moved = {}
    local function ensureRoot(item)
        local containerOk, container = invoke(item, "getContainer")
        if containerOk and container == inventory then return true end
        if not containerOk or container == nil then return false end
        local removed = invoke(container, "Remove", item)
        if not removed then return false end
        local added = invoke(inventory, "AddItem", item)
        local currentOk, current = invoke(item, "getContainer")
        if not added or not currentOk or current ~= inventory then
            invoke(inventory, "Remove", item)
            invoke(container, "AddItem", item)
            return false
        end
        moved[#moved + 1] = { item = item, container = container }
        refreshShelfVisuals(container)
        return true
    end
    local function rollback()
        if oldPrimaryOk then invoke(actor, "setPrimaryHandItem", oldPrimary) end
        if oldSecondaryOk then invoke(actor, "setSecondaryHandItem", oldSecondary) end
        for index = #moved, 1, -1 do
            local transfer = moved[index]
            invoke(inventory, "Remove", transfer.item)
            invoke(transfer.container, "AddItem", transfer.item)
        end
    end
    if not ensureRoot(hammer) or not ensureRoot(plank) then
        rollback()
        return false, "barricade tools could not be moved into the main inventory"
    end
    for index = 0, 1 do
        if not ensureRoot(nativeListGet(nails, index)) then
            rollback()
            return false, "barricade nails could not be moved into the main inventory"
        end
    end
    if not invoke(actor, "setPrimaryHandItem", hammer)
        or not invoke(actor, "setSecondaryHandItem", plank) then
        rollback()
        return false, "barricade tools could not be equipped"
    end
    local primaryOk, primary = invoke(actor, "getPrimaryHandItem")
    local secondaryOk, secondary = invoke(actor, "getSecondaryHandItem")
    if not primaryOk or primary ~= hammer or not secondaryOk or secondary ~= plank then
        rollback()
        return false, "barricade equipment state was not retained"
    end

    local created, timedAction = pcall(
        ISBarricadeAction.new, ISBarricadeAction, actor, intent.object, false, false)
    if not created or timedAction == nil then
        rollback()
        return false, created and "barricade action was not created" or tostring(timedAction)
    end
    timedAction.scBaseJobId, timedAction.scObjectId = intent.baseJobId, intent.objectId
    timedAction.isValid = function(action) return plankBarricadeValid(action, hammerTag) end
    local validOk, valid = pcall(timedAction.isValid, timedAction)
    if not validOk or valid ~= true then
        rollback()
        return false, validOk and "barricade action rejected its materials or target" or tostring(valid)
    end
    local queued, failure = pcall(ISTimedActionQueue.add, timedAction)
    if not queued then
        rollback()
        return false, tostring(failure)
    end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local retained = type(queue) == "table" and queue.current == timedAction
        and type(queue.queue) == "table" and queue.queue[1] == timedAction
    if not retained then
        removeRejectedVisual(queue, timedAction)
        rollback()
        return false, "native barricade action did not enter the queue"
    end
    activeWork[actor] = {
        kind = "barricade", baseJobId = intent.baseJobId,
        timedAction = timedAction,
        oldPrimaryOk = oldPrimaryOk,
        oldPrimary = oldPrimary,
        oldSecondaryOk = oldSecondaryOk,
        oldSecondary = oldSecondary,
        moved = moved,
    }
    return true, "barricade_timed_action_started"
end

local equip = { records = setmetatable({}, { __mode = "k" }) }

function equip.hands(actor)
    local primaryRead, primary = invoke(actor, "getPrimaryHandItem")
    local secondaryRead, secondary = invoke(actor, "getSecondaryHandItem")
    return primaryRead and secondaryRead, primary, secondary
end

function equip.attachment(actor, item)
    local read, slots = invoke(actor, "getAttachedItems")
    if not read or not slots then return false end
    return invoke(slots, "getLocation", item)
end

function equip.knownHands(actor, primary, secondary)
    local read, held, offhand = equip.hands(actor)
    return read and held == primary and offhand == secondary
end

function equip.safeTarget(record)
    local actor, item = record.actor, record.item
    local read, location = equip.attachment(actor, item)
    local wornRead, worn = invoke(actor, "isEquippedClothing", item)
    local _, broken = invoke(item, "isBroken")
    local _, back = invoke(actor, "getClothingItem_Back")
    local _, replacing = invoke(back, "hasTag", ItemTag and ItemTag.REPLACE_PRIMARY)
    return read and location == record.location and wornRead and worn ~= true
        and broken ~= true and replacing ~= true
        and equip.knownHands(actor, record.primary, record.secondary)
        and select(2, invoke(record.primary, "isForceDropHeavyItem")) ~= true
        and select(2, invoke(record.secondary, "isForceDropHeavyItem")) ~= true
        and (not location or select(2, invoke(actor, "getAttachedItem", location)) == item)
end

function equip.clearPresentation(record)
    if record.presentationCleared or not record.started then return end
    record.presentationCleared = true
    invoke(record.item, "setJobDelta", 0)
    invoke(record.timedAction, "restoreWeaponType")
end

function equip.snapshot(record)
    return { actionToken = record.timedAction, ownerToken = record.ownerToken,
        item = record.item, started = record.started == true, invoked = record.invoked == true,
        achieved = record.achieved == true, uncertain = record.uncertain == true,
        fromAttachment = record.location, durationTicks = record.timedAction and record.timedAction.maxTime }
end

function equip.apply(record)
    local actor, item = record.actor, record.item
    local location = record.location
    record.invoked = true
    local detached = not location or invoke(actor, "removeAttachedItem", item)
        and select(2, invoke(actor, "getAttachedItem", location)) == nil
    local assigned = detached and invoke(actor, "setPrimaryHandItem", item)
    if assigned and select(2, invoke(actor, "getSecondaryHandItem")) ~= record.nextSecondary then
        assigned = invoke(actor, "setSecondaryHandItem", record.nextSecondary)
    end
    if assigned and equip.knownHands(actor, item, record.nextSecondary)
        and firstAid.rootOwns(record, item) then
        local read, attached = equip.attachment(actor, item)
        if read and attached == nil then
            record.staged = {}
            SC.GameplayUtil.touchInventoryIndex(record.inventory)
            return true, "weapon_equipped"
        end
    end

    -- Restore only hands/slots still reachable from this exact change.
    -- A manual change or another mod may already own a different value.
    local read, primary, secondary = equip.hands(actor)
    if read and (primary == item or primary == record.primary or primary == nil)
        and (secondary == item or secondary == record.secondary or secondary == nil) then
        if primary ~= record.primary and (not record.primary or firstAid.rootOwns(record, record.primary)) then
            invoke(actor, "setPrimaryHandItem", record.primary)
        end
        if secondary ~= record.secondary and (not record.secondary or firstAid.rootOwns(record, record.secondary)) then
            invoke(actor, "setSecondaryHandItem", record.secondary)
        end
    end
    if location and select(2, invoke(actor, "getAttachedItem", location)) == nil
        and equip.knownHands(actor, record.primary, record.secondary) and firstAid.rootOwns(record, item) then
        invoke(actor, "setAttachedItem", location, item)
    end
    record.uncertain = not equip.safeTarget(record)
    return false, record.uncertain and "weapon_equip_unverified" or "weapon_equip_refused"
end

function equip.wrap(record, action, options)
    local stockStart = action.start
    action.animEvent = function() end -- Stock detachConnect is owned by the local hotbar.
    -- Exact already-held requests finish before creating this action. A stale
    -- attachment on an otherwise held item still needs its timed handoff.
    action.isAlreadyEquipped = function() return false end
    action.isValid = function(self)
        if record.achieved then return true end
        if record.cancelled or record.reason or self.item ~= record.item or self.character ~= record.actor
            or not firstAid.rootOwns(record, record.item) or not equip.safeTarget(record) then return false end
        local checked, valid, why = pcall(options.valid, self)
        if not checked or valid ~= true then record.reason = checked and why or "weapon_equip_context_changed" end
        return checked and valid == true
    end
    action.start = function(self)
        if record.started or not self:isValid() then return end
        record.started = true
        if not pcall(stockStart, self) then record.reason = "weapon_equip_start_failed" end
    end
    action.complete = function(self)
        if record.attempted then return record.achieved == true end
        record.attempted = true
        if not record.started or not trackedActionIsActive(record.actor, record) or not self:isValid() then
            record.reason = record.reason or "weapon_equip_context_changed"
            return false
        end
        local verified, reason
        local function effect()
            if record.invoked or not trackedActionIsActive(record.actor, record) or not self:isValid() then
                return false, "weapon_equip_context_changed", equip.snapshot(record)
            end
            verified, reason = equip.apply(record)
            local proof = equip.snapshot(record)
            proof.achieved = verified
            return verified, reason, proof
        end
        local called, accepted, why = pcall(options.commit, effect, self)
        record.achieved = called and accepted == true and verified == true
        if record.invoked and (verified == nil or verified and not record.achieved) then record.uncertain = true end
        record.reason = record.achieved and "weapon_equipped" or reason and reason ~= "weapon_equipped" and reason
            or called and why or "weapon_equip_commit_failed"
        return record.achieved
    end
    action.stop = function(self)
        record.cancelled = true
        record.reason = record.reason or "weapon_equip_interrupted"
        equip.clearPresentation(record)
        habitAction.stopQueueAction(record, self)
    end
    action.perform = function(self)
        equip.clearPresentation(record)
        if record.achieved then
            local _, emitter = invoke(record.actor, "getEmitter")
            local _, sound = invoke(record.item, "getEquipSound")
            if sound then invoke(emitter, "playSound", sound) end
            invoke(record.inventory, "setDrawDirty", true)
        end
        if not pcall(ISBaseTimedAction.perform, self) then habitAction.stopQueueAction(record, self) end
    end
end

function equip.release(record)
    equip.clearPresentation(record)
    if record.cleaned then return true end
    if record.uncertain then
        -- A partially applied hand change keeps the exact item safely in the
        -- actor's inventory. Do not move an item that may now be equipped.
        record.staged = {}
    elseif not habitAction.restore(record) then
        if not firstAid.rootOwns(record, record.item) then return false end
        record.staged = {}
        record.reason = "weapon_equip_item_retained"
    end
    record.cleaned = true
    return true
end

function actions.startWeaponEquip(actor, item, options)
    if not actor or not SC.GameplayUtil.instanceOf(item, "HandWeapon")
        or type(options) ~= "table" or type(options.valid) ~= "function"
        or type(options.commit) ~= "function" then return false, "weapon_equip_intent_invalid" end
    if (type(isClient) == "function" and isClient()) or (type(isServer) == "function" and isServer()) then
        return false, "weapon_equip_singleplayer_required"
    end
    local read, localPlayer = invoke(actor, "isLocalPlayer")
    if not read or localPlayer ~= false then return false, "weapon_equip_companion_required" end
    local hands, primary, secondary = equip.hands(actor)
    local twoRead, twoHand = invoke(item, "isTwoHandWeapon")
    local requiresRead, requiresBoth = invoke(item, "isRequiresEquippedBothHands")
    local attached, location = equip.attachment(actor, item)
    local _, inventory = invoke(actor, "getInventory")
    if not hands or not twoRead or not requiresRead or not attached or not inventory then
        return false, "weapon_equip_inventory_unavailable"
    end
    local record = { actor = actor, item = item, inventory = inventory, kind = "weapon_equip",
        staged = {}, ownerToken = options.token, startedAt = nowMs(),
        primary = primary, secondary = secondary, location = location }
    if not habitAction.ownsItem(record, item) or not equip.safeTarget(record) then
        return false, "weapon_equip_target_unavailable"
    end
    local twoHands = twoHand == true or requiresBoth == true
    if primary == item and not location and ((secondary == item) == twoHands) then
        return true, "weapon_already_equipped"
    end
    local prior = equip.records[actor]
    if prior and not prior.cleaned then return false, "weapon_equip_busy" end
    if actions.activityStatus(actor) ~= "none" or select(2, invoke(actor, "isAttackStarted")) == true then
        return false, "weapon_equip_busy"
    end
    local standing, why = leaveSeating(actor)
    if standing ~= true then return false, why end

    if type(ISEquipWeaponAction) ~= "table" or not ISBaseTimedAction then
        return false, "weapon_equip_native_unavailable"
    end
    local _, swing = invoke(item, "getSwingAnim")
    local _, secondaryBoth = invoke(secondary, "isRequiresEquippedBothHands")
    if twoHands then record.nextSecondary = item
    elseif secondary ~= item and secondary ~= primary and secondaryBoth ~= true
        and (swing ~= "Handgun" or not SC.GameplayUtil.instanceOf(secondary, "HandWeapon")) then
        record.nextSecondary = secondary
    end
    -- Construct a stock equip action using its non-hotbar fields.
    -- The native pose and timer remain vanilla. Only this action's hand effect
    -- avoids local inventory UI, clothing conversions and heavy item drops.
    local action = ISBaseTimedAction.new(ISEquipWeaponAction, actor)
    action.item, action.primary, action.twoHands = item, true, twoHands
    action.maxTimeInit = location and 20 or 50
    action.maxTime = select(2, invoke(actor, "isTimedActionInstant")) == true and 1 or action.maxTimeInit
    action.stopOnAim, action.stopOnWalk, action.stopOnRun = false, false, true
    action.ignoreHandsWounds, action.useProgressBar, action.fromHotbar = true, location == nil, false
    record.timedAction = action
    equip.wrap(record, action, options)
    equip.records[actor] = record
    local staged = habitAction.stage(record, item)
    local accepted, reason
    if staged then accepted, reason = habitAction.enqueue(record, action) end
    if accepted then return true, "weapon_equip_started", action end
    record.cancelled, record.reason = true, record.reason or reason or "weapon_equip_stage_failed"
    if trackedActionIsActive(actor, record) or not equip.release(record) or record.started then
        return false, record.reason, action
    end
    equip.records[actor] = nil
    return false, record.reason
end

function actions.weaponEquipStatus(actor, actionToken)
    local record = actor and equip.records[actor]
    if not record then return "none" end
    if actionToken and record.timedAction ~= actionToken then return "different" end
    if trackedActionIsActive(actor, record) then return "active", record.reason, equip.snapshot(record) end
    if not equip.release(record) then return "active", "weapon_equip_inventory_pending", equip.snapshot(record) end
    return record.achieved and "completed" or "failed",
        record.reason or "weapon_equip_interrupted", equip.snapshot(record)
end

function actions.cancelWeaponEquip(actor, actionToken, reason)
    local record = actor and equip.records[actor]
    if not record or actionToken and record.timedAction ~= actionToken then
        return true, "weapon_equip_no_longer_owned"
    end
    record.cancelled, record.reason = true, record.reason or reason or "weapon_equip_cancelled"
    if trackedActionIsActive(actor, record) then
        habitAction.stopQueueAction(record, record.timedAction)
        if trackedActionIsActive(actor, record) then return false, "weapon_equip_cancel_pending" end
    end
    if not equip.release(record) then return false, "weapon_equip_inventory_pending" end
    if reason == "runtime_reset" or reason == "actor_released" then equip.records[actor] = nil end
    return true, record.reason, equip.snapshot(record)
end

function equip.dispatch(actor, intent, provider)
    if not intent.item then return false, "equip intent has no item" end
    local handled, reason = useProvider(provider, "equip", actor, intent.item, intent)
    if handled ~= nil then return handled, reason end
    if not provider.directNative then return false, reason end
    return actions.startWeaponEquip(actor, intent.item, {
        token = intent.supervisorToken,
        valid = intent.validate or function()
            return not intent.supervisorToken or SC.ActionSupervisor.isCurrent(intent.supervisorToken)
        end,
        commit = intent.commit or function(effect) return effect() end,
    })
end

local function stompClamp(value, minimum, maximum)
    value = tonumber(value) or minimum
    return math.max(minimum, math.min(maximum, value))
end

local function itemType(item)
    if item == nil then return "none" end
    local ok, value = invoke(item, "getFullType")
    if not ok or value == nil then ok, value = invoke(item, "getType") end
    return ok and tostring(value) or tostring(item)
end

local function stompFootwear(actor)
    local footwear
    -- CombatManager asks the Shoes body slot directly. This is O(1), works for
    -- modded footwear, and avoids searching every worn item on each cache miss.
    local locations = type(_G) == "table" and rawget(_G, "ItemBodyLocation") or nil
    local shoes
    if locations ~= nil then
        local ok, value = pcall(function() return locations.SHOES end)
        if ok then shoes = value end
    end
    local directOk, direct = invoke(actor, "getWornItem", shoes or "Shoes")
    if directOk and direct ~= nil then footwear = direct end

    -- Compatibility fallback for small providers and older adapters that do not
    -- expose getWornItem but do expose the native worn-items collection.
    local wornOk, worn = invoke(actor, "getWornItems")
    if footwear == nil and wornOk and worn ~= nil then
        local sizeOk, size = invoke(worn, "size")
        size = sizeOk and math.min(64, math.max(0, tonumber(size) or 0)) or 0
        for index = 0, size - 1 do
            local entryOk, entry = invoke(worn, "get", index)
            local candidateOk, candidate, locationOk, location = false, nil, false, nil
            if entryOk then
                candidateOk, candidate = invoke(entry, "getItem")
                locationOk, location = invoke(entry, "getLocation")
            end
            local typeText = candidateOk and string.lower(itemType(candidate)) or ""
            local locationText = locationOk and string.lower(tostring(location)) or ""
            if string.find(locationText, "shoe", 1, true)
                or string.find(locationText, "feet", 1, true)
                or string.find(typeText, "boot", 1, true)
                or string.find(typeText, "shoe", 1, true)
                or string.find(typeText, "trainer", 1, true)
                or string.find(typeText, "sneaker", 1, true)
                or string.find(typeText, "slipper", 1, true)
                or string.find(typeText, "sandal", 1, true)
                or string.find(typeText, "wellie", 1, true) then
                footwear = candidate
                break
            end
        end
    end

    if footwear == nil then
        -- Vanilla applies a 0.5 barefoot multiplier. Normalize against ordinary
        -- shoes (2.1) for the decision model; native collision still owns damage.
        return nil, (directOk or wornOk) and "barefoot" or "unknown",
            (directOk or wornOk) and (0.5 / 2.1) or 1.0, 0.5, 0
    end
    local label = itemType(footwear)
    local lower = string.lower(label)
    local powerOk, stompPower = invoke(footwear, "getStompPower")
    stompPower = powerOk and tonumber(stompPower) or nil
    if stompPower == nil then
        -- Name matching is only a compatibility fallback; current Build 42 and
        -- correctly authored modded shoes expose getStompPower directly.
        if string.find(lower, "slipper", 1, true)
            or string.find(lower, "sandal", 1, true)
            or string.find(lower, "flipflop", 1, true) then stompPower = 0.8
        elseif string.find(lower, "trainer", 1, true)
            or string.find(lower, "sneaker", 1, true) then stompPower = 1.8
        elseif string.find(lower, "boot", 1, true)
            or string.find(lower, "wellie", 1, true) then stompPower = 2.5
        else stompPower = 2.1 end
    end
    local conditionOk, condition = invoke(footwear, "getCondition")
    local maximumOk, maximum = invoke(footwear, "getConditionMax")
    local ratio = conditionOk and maximumOk and tonumber(maximum) and tonumber(maximum) > 0
        and stompClamp(tonumber(condition) / tonumber(maximum), 0, 1) or 1
    local factor = stompClamp(stompPower / 2.1, 0.2, 1.25)
        * (0.82 + ratio * 0.18)
    return footwear, label, factor, stompPower, ratio
end

-- Share native footwear power with finisher selection. The caller caches the
-- lookup; neither helper starts an action or predicts collision damage.
function actions.stompFootwearProfile(actor)
    local item, label, factor, stompPower, condition = stompFootwear(actor)
    local _, footInjured = invoke(actor, "hasFootInjury")
    return { item = item, type = label, factor = factor, stompPower = stompPower,
        condition = condition, footInjured = footInjured == true }
end

function actions.combatCollisionAvailable(actor)
    if method(actor, "getCompanionAttackCollisionSerial") == nil
        or method(actor, "getCompanionAttackCollisionHitCount") == nil
        or method(actor, "getCompanionAttackCollisionTarget") == nil
        or method(actor, "didCompanionAttackCollisionHitTarget") == nil then
        return false
    end
    if SC.Actor and type(SC.Actor.bridgeStatus) == "function" then
        local ok, status = pcall(SC.Actor.bridgeStatus, false)
        if ok and type(status) == "table" and status.combatCollision == false then
            return false
        end
    end
    return true
end

function actions.floorAttackAvailable(actor)
    -- Build 42 selects its own one-hand/knife/two-hand/heavy/spear floor clips
    -- from the equipped HandWeapon. A missing bridge input lease is not license
    -- to synthesize either the animation or its damage.
    if method(actor, "setCompanionFloorAttackInput") == nil
        or not actions.combatCollisionAvailable(actor) then return false end
    if SC.Actor and type(SC.Actor.bridgeStatus) == "function" then
        local ok, status = pcall(SC.Actor.bridgeStatus, false)
        if ok and type(status) == "table" and status.floorAttack == false then
            return false
        end
    end
    return true
end

-- DoAttack/isAttackStarted proves only that the state machine accepted an attack;
-- it runs before the visible animation. The Java actor increments a serial at the
-- actual AttackCollisionCheck event and records the exact target outcome. Native
-- collision is the sole damage owner for melee, shove, weapon finishers and stomp.
function actions.pollCombatEvents(actor)
    local record = actor and pendingCombat[actor] or nil
    if type(record) ~= "table" then return false, "no_pending_combat" end
    local serialOk, serialValue = invoke(actor, "getCompanionAttackCollisionSerial")
    local serial = serialOk and tonumber(serialValue) or nil

    -- CB-09. A terminal receipt is published whether the native collision
    -- completed or threw, so a failure is now reportable instead of surfacing
    -- as a timeout that invites a retry. A throw that arrived after the call
    -- began may have left a partially applied hit; that is reported as such and
    -- never replayed.
    local receiptCountOk, receiptCountValue = invoke(actor, "getCompanionAttackReceiptSerial")
    local receiptSerial = receiptCountOk and tonumber(receiptCountValue) or nil
    local outcomeOk, outcomeValue = invoke(actor, "getCompanionAttackReceiptOutcome")
    local receiptOutcome = tostring((outcomeOk and outcomeValue) or "none")
    local receiptsSince = (receiptSerial ~= nil and record.receiptSerial ~= nil)
        and (receiptSerial - record.receiptSerial) or 0
    if receiptsSince > 0 and receiptOutcome ~= "completed"
        and receiptOutcome ~= "none" then
        pendingCombat[actor] = nil
        invoke(actor, "setCompanionFloorTarget", nil)
        local causeOk, causeValue = invoke(actor, "getCompanionAttackReceiptCause")
        local cause = tostring((causeOk and causeValue) or "")
        return false, tostring(record.action) .. "_collision_" .. receiptOutcome, {
            result = receiptOutcome,
            action = record.action, target = record.target, weapon = record.weapon,
            anticipatorySwing = record.anticipatorySwing == true,
            serial = serial, receiptSerial = receiptSerial, cause = cause,
            maybePartial = receiptOutcome == "failed_maybe_partial",
            floorAttack = record.floorAttack == true, source = "native",
            start = { x = record.actorX, y = record.actorY, z = record.actorZ },
        }
    end

    if serial ~= nil and serial ~= record.collisionSerial then
        pendingCombat[actor] = nil
        local hitOk, hitTarget = invoke(actor, "didCompanionAttackCollisionHitTarget")
        local targetOk, collisionTarget = invoke(actor, "getCompanionAttackCollisionTarget")
        local countOk, hitCount = invoke(actor, "getCompanionAttackCollisionHitCount")
        local _, dead = invoke(record.target, "isDead")
        local hpOk, health = invoke(record.target, "getHealth")
        local exactTarget = targetOk and collisionTarget == record.target
        local nativeLanded = hitOk and hitTarget == true and exactTarget
        local grounded = select(2, invoke(record.target, "isOnFloor")) == true
            or select(2, invoke(record.target, "isProne")) == true
        local targetX, targetY = position(record.target)
        local displacement = targetX and record.targetX
            and math.sqrt((targetX - record.targetX) ^ 2 + (targetY - record.targetY) ^ 2) or 0
        if record.action == "shove" and not nativeLanded then
            -- CB-11. A defensive shove deliberately does no health damage, so
            -- its result cannot be read from the victim's health. It used to be
            -- inferred from the target being newly grounded or having moved
            -- 0.2 tiles -- which another actor's hit, or the target simply
            -- walking, supplies just as well. Attribute it at the native
            -- collision boundary instead: the collision must have run against
            -- the exact target this request named, and must have included at
            -- least one character in its hit list. Displacement stays in the
            -- result as description, never as evidence of ownership.
            nativeLanded = exactTarget and (tonumber(hitCount) or 0) > 0
        end
        if dead == true then invoke(actor, "setCompanionFloorTarget", nil) end
        -- "Completed with no effect" is a real outcome and stays distinct from
        -- a failure. Several completed events between two polls cannot be told
        -- apart from one, so say so rather than silently collapsing them.
        local result = nativeLanded and "landed" or "no_effect"
        return true, tostring(record.action) .. "_collision_" .. result, {
            result = result,
            anticipatorySwing = record.anticipatorySwing == true,
            receiptSerial = receiptSerial,
            overflow = receiptsSince > 1,
            eventsSincePoll = receiptsSince,
            action = record.action,
            target = record.target,
            weapon = record.weapon,
            serial = serial,
            hitCount = countOk and tonumber(hitCount) or nil,
            collisionTargetMatched = exactTarget,
            displacement = displacement,
            healthBefore = record.healthBefore,
            healthAfter = hpOk and tonumber(health) or nil,
            source = "native",
            floorAttack = record.floorAttack == true,
            start = { x = record.actorX, y = record.actorY, z = record.actorZ },
        }
    end
    if nowMs() - record.startedAt >= 4000 then
        pendingCombat[actor] = nil
        invoke(actor, "setCompanionFloorTarget", nil)
        local reason = serial == nil and "combat_collision_serial_unavailable"
            or tostring(record.action) .. "_collision_timeout"
        return false, reason, {
            result = "aborted", action = record.action, target = record.target,
            anticipatorySwing = record.anticipatorySwing == true,
            weapon = record.weapon, serial = serial,
            floorAttack = record.floorAttack == true,
            source = "native",
            start = { x = record.actorX, y = record.actorY, z = record.actorZ },
        }
    end
    return false, tostring(record.action) .. "_collision_pending"
end
function actions.resetCombatEvents(actor)
    if actor ~= nil then
        pendingCombat[actor] = nil
        pendingPurdyShots[actor] = nil
        invoke(actor, "setCompanionFloorTarget", nil)
        invoke(actor, "setCompanionFloorAttackInput", false, false)
    else
        pendingCombat = setmetatable({}, { __mode = "k" })
        pendingPurdyShots = setmetatable({}, { __mode = "k" })
    end
end

-- A target can die while the non-local player graph is leaving SwipeStatePlayer.
-- Ordinarily clearHandToHandAttack runs from the native exit event; this adapter
-- is only used after Combat's dead-target safety lease expires, when retaining
-- that owner would prevent every later follow movement from being applied.
function actions.releaseStaleAttack(actor)
    if actor == nil then return false, "invalid_actor" end
    pendingCombat[actor] = nil
    pendingPurdyShots[actor] = nil
    local bridgeOk, bridgeReleased = invoke(actor, "releaseCompanionStaleAttack")
    local cleared, failure = invoke(actor, "clearHandToHandAttack")
    local releaseAttempted = bridgeOk and bridgeReleased == true or cleared == true
    for _, setter in ipairs({ "setAttackStarted", "setInitiateAttack",
        "setPerformingAttackAnimation", "setPerformingShoveAnimation",
        "setPerformingStompAnimation", "setShoveStompAnim" }) do
        local called = invoke(actor, setter, false)
        releaseAttempted = releaseAttempted or called == true
    end
    invoke(actor, "setCompanionAimTarget", nil)
    invoke(actor, "setAimAtFloor", false)
    invoke(actor, "setCompanionFloorTarget", nil)
    invoke(actor, "setCompanionFloorAttackInput", false, false)
    invoke(actor, "setDoShove", false)
    setTacticalMovement(actor, false, 0, 0)
    invoke(actor, "setIsAiming", false)

    -- A successful method invocation is not proof that Build 42 released every
    -- attack owner. Any remaining flag makes the bridge reject later movement.
    for _, probe in ipairs({ "isAttackStarted", "isPerformingAttackAnimation",
        "isPerformingShoveAnimation", "isPerformingStompAnimation" }) do
        local ok, active = invoke(actor, probe)
        if ok and active == true then
            return false, "native_attack_release_incomplete:" .. tostring(probe)
        end
    end
    local stateOk, stateName = invoke(actor, "getCompanionActionStateName")
    local state = stateOk and string.lower(tostring(stateName or "")) or ""
    if string.find(state, "melee", 1, true) or string.find(state, "attack", 1, true)
        or string.find(state, "shove", 1, true) or string.find(state, "stomp", 1, true) then
        return false, "native_attack_release_incomplete:action_state"
    end
    if not releaseAttempted then
        return false, failure or "native_attack_release_unavailable"
    end
    return true, "stale_native_attack_released"
end

local function verticalClimbProtected(actor)
    local observed, protected = invoke(actor, "isCompanionVerticalClimbProtected")
    return observed and protected == true
end

-- Translation has a different owner from attack/floor/aim state. A combat hold
-- or native swing may cancel a prior approach without clearing its own pose.
function actions.holdCombatPosition(actor)
    if verticalClimbProtected(actor) then return false, "native_climb_in_progress" end
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    local pathStopped = true
    if behaviorOk and behavior ~= nil then pathStopped = invoke(behavior, "cancel") end
    local stopped = invoke(actor, "setMoving", false)
    invoke(actor, "setRunning", false)
    invoke(actor, "setSprinting", false)
    local checked, moving = invoke(actor, "isMoving")
    return pathStopped and stopped and (not checked or moving ~= true)
end

-- Build 42 aims a melee swing or a shove along the body's animated look
-- direction (the animation angle plus the upper-body twist), not along the
-- forward direction the attack sets, and the body turns towards that over
-- several frames. A swing started mid-turn lands wherever the body points: it
-- misses its zombie and strikes whoever stands there. Report how far the body
-- is still turned from the target; nil when the engine does not say.
actions._turningSince = setmetatable({}, { __mode = "k" })
function actions.bodyTurnedFrom(actor, tx, ty)
    local ok, angle = invoke(actor, "getLookAngleRadians")
    angle = ok and tonumber(angle) or nil
    local ax, ay = position(actor)
    if angle == nil or ax == nil or tx == nil then return nil end
    local dx, dy = tx - ax, ty - ay
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.35 then return nil end
    local cosine = (dx * math.cos(angle) + dy * math.sin(angle)) / length
    return math.deg(math.acos(math.max(-1, math.min(1, cosine))))
end

-- A friend anywhere the turning body could swing: the arc from where it
-- looks now round to the target, widened by the blow's own cone.
function actions.friendInSwingArc(actor, target, action, floorAttack)
    local combat = SC.role("meleeRules")
    if not combat or type(combat.friendlyFireBlocked) ~= "function" then return true end
    local ok, angle = invoke(actor, "getLookAngleRadians")
    angle = ok and tonumber(angle) or nil
    if angle == nil then return true end
    local ax, ay = position(actor)
    local friends = {}
    local registry = SC.Registry
    for _, record in ipairs(registry and type(registry.snapshot) == "function"
        and registry.snapshot() or {}) do
        local other = type(record) == "table" and record.actor or nil
        local ox, oy = position(other)
        if other ~= nil and other ~= actor and ox ~= nil and ax ~= nil
            and (ox - ax) ^ 2 + (oy - ay) ^ 2 <= 4
            and not (type(record.runtime) == "table" and record.runtime.inactive == true) then
            friends[#friends + 1] = other
        end
    end
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    local blocked = combat.friendlyFireBlocked(actor, target, {
        kind = "melee", shove = action == "shove", floorAttack = floorAttack == true,
        player = player, allies = friends, sweepFromAngle = angle,
    })
    return blocked == true
end

-- Wait, aimed, while the body turns, but only when a friend stands where the
-- turning body could swing; with nobody there the blow lands on the turn as it
-- always did, and comes round in time more often than not. The wait is
-- bounded: past it the swing goes ahead, so a body that never comes round
-- cannot stop a fellow defending itself.
function actions.bodyStillTurning(actor, target, tx, ty, action, floorAttack)
    local tolerance = SC.Config.get("combatSwingFacingToleranceDegrees")
    local turning = actions._turningSince
    if tolerance <= 0 or tolerance >= 180 then turning[actor] = nil return false end
    local off = actions.bodyTurnedFrom(actor, tx, ty)
    if off == nil or off <= tolerance then turning[actor] = nil return false, off end
    if not actions.friendInSwingArc(actor, target, action, floorAttack) then
        turning[actor] = nil
        return false, off
    end
    local now = nowMs()
    local since = turning[actor]
    if not since or since.target ~= target or now < since.at then
        since = { target = target, at = now }
        turning[actor] = since
    end
    local limit = SC.Config.get("combatSwingFacingMaxWaitMs")
    if now - since.at > limit then turning[actor] = nil return false, off end
    return true, off
end

local attackReadinessProbes = {
    "isAttackStarted", "isPerformingAttackAnimation",
    "isPerformingShoveAnimation", "isPerformingStompAnimation",
}

-- CanAttack and DoAttack do not include the input controller's recovery gates.
-- The generic native update already decrements these values in game time.
function actions.combatReadiness(actor, action)
    if verticalClimbProtected(actor) then return false, "native_climb_in_progress" end
    for index = 1, #attackReadinessProbes do
        local ok, active = invoke(actor, attackReadinessProbes[index])
        if ok and active == true then return false, "native_attack_active" end
    end
    local stateOk, stateName = invoke(actor, "getCompanionActionStateName")
    local state = stateOk and string.lower(tostring(stateName or "")) or ""
    if string.find(state, "melee", 1, true) or string.find(state, "attack", 1, true)
        or string.find(state, "shove", 1, true) or string.find(state, "stomp", 1, true) then
        return false, "native_attack_active"
    end
    local meleeOk, melee = invoke(actor, "getMeleeDelay")
    local recoilOk, recoil = invoke(actor, "getRecoilDelay")
    melee = meleeOk and tonumber(melee) or 0
    recoil = recoilOk and tonumber(recoil) or 0
    local delays = { melee = math.max(0, melee or 0), recoil = math.max(0, recoil or 0) }
    if delays.melee > 0 then return false, "native_melee_recovery", delays end
    if action ~= "shove" and action ~= "stomp" and delays.recoil > 0 then
        return false, "native_recoil_recovery", delays
    end
    return true, "combat_ready", delays
end

local attackStages = {}

function attackStages.target(actor, action, target)
    if target == nil then
        return false, "attack intent has no target"
    end
    if SC.role("externalFollowerOwnership") and SC.role("externalFollowerOwnership").owns(target) then
        return false, "stay_with_me_target_protected"
    end
    if attackTargetDead(target) then
        return false, "attack target is dead"
    end
    if action == "attack_firearm" and SC.role("orders") and type(SC.role("orders").peek) == "function" then
        local commands = SC.role("orders").peek(actor)
        if type(commands) == "table" and commands.holdFire == true then return false, "hold_fire" end
    end
    if SC.role("hostileNpcOwnership") and SC.role("hostileNpcOwnership").owns(target)
        and SC.role("hostileNpcOwnership").relationship(target, actor) ~= "hostile" then
        return false, "bandits_target_not_hostile"
    end
    if SC.role("externalNpcRecognition") and SC.role("externalNpcRecognition").owns(target)
        and SC.role("externalNpcRecognition").relationship(target, actor) ~= "hostile" then
        return false, "alife_target_not_hostile"
    end
    return true
end

function attackStages.holdAndReady(actor, action)
    -- Acquire stationary combat ownership before any range/equip/model check.
    -- A failed or completed swing must never revive a retained approach vector.
    if not actions.holdCombatPosition(actor) then
        return false, "native_combat_stop_failed"
    end
    local recovered, recoveryReason = actions.combatReadiness(actor, action)
    if not recovered then return false, recoveryReason end
    pendingPurdyShots[actor] = nil
    return true
end

function attackStages.reach(actor, action, intent, target)
    local inRange, rangeReason = nativeAttackRange(actor, action, intent)
    if not inRange then return false, rangeReason end
    if action ~= "attack_firearm" and SC.Topology
        and type(SC.Topology.strikeBarrier) == "function" then
        local doctrine = intent.combatDoctrine
        if doctrine == nil and SC.role("orders")
            and type(SC.role("orders").peek) == "function" then
            local order = SC.role("orders").peek(actor)
            doctrine = order and order.combatDoctrine
        end
        local blocked, barrier = SC.Topology.strikeBarrier(actor, target,
            action, intent.weapon or heldWeapon(actor), {
                allowClosedWindow = action == "attack_melee"
                    and doctrine == "weapons_free",
            })
        if blocked then return false, "attack_path_blocked:" .. tostring(barrier) end
    end
    return true
end

function attackStages.provider(actor, action, intent, provider)
    local handled, reason = useProvider(provider, "attack", actor, action, intent)
    if handled ~= nil then
        return handled, reason
    end
    if not provider.directNative then
        return false, reason
    end
end

function attackStages.capability(actor, action, intent, target)
    if intent.weapon ~= nil then
        local read, primary = invoke(actor, "getPrimaryHandItem")
        if not read or primary ~= intent.weapon then return false, "attack_weapon_not_equipped" end
    end
    local floorAttack = action == "stomp" or intent.floorAttack == true
    if (action == "stomp" or action == "shove" or action == "attack_melee")
        and not actions.combatCollisionAvailable(actor) then
        return false, "native combat collision capability is unavailable"
    end
    if floorAttack and not actions.floorAttackAvailable(actor) then
        return false, "native floor-attack capability is unavailable"
    end
    if floorAttack then
        local _, prone = invoke(target, "isProne")
        local _, onFloor = invoke(target, "isOnFloor")
        local _, crawling = invoke(target, "isCrawling")
        local _, dead = invoke(target, "isDead")
        if not (prone == true or onFloor == true or crawling == true) or dead == true then
            return false, "floor attack target is not a live grounded character"
        end
    end
    return true, nil, floorAttack
end

function attackStages.receipts(actor, action)
    -- CB-11. A pending record used to carry only the completed-hit serial, so
    -- it could not say which request a later result belonged to, nor notice
    -- that several results had arrived since. Capture the attempt and receipt
    -- sequences too; both are published by the bridge on every claimed impact,
    -- including ones that then failed. Firearms are included: their damage
    -- implementation is unchanged, but they no longer sit outside the receipt
    -- contract.
    local collisionSerial, attemptSerial, receiptSerial
    if action == "stomp" or action == "shove" or action == "attack_melee"
        or action == "attack_firearm" then
        local serialOk, serialValue = invoke(actor, "getCompanionAttackCollisionSerial")
        collisionSerial = serialOk and tonumber(serialValue) or nil
        local attemptOk, attemptValue = invoke(actor, "getCompanionAttackAttemptSerial")
        attemptSerial = attemptOk and tonumber(attemptValue) or nil
        local receiptOk, receiptValue = invoke(actor, "getCompanionAttackReceiptSerial")
        receiptSerial = receiptOk and tonumber(receiptValue) or nil
        if action == "stomp" and collisionSerial == nil then
            return false, "native attack collision serial is unavailable"
        end
    end

    local activeOk, alreadyActive = invoke(actor, "isAttackStarted")
    if activeOk and alreadyActive == true then
        return false, "native attack is already active"
    end
    return true, nil, collisionSerial, attemptSerial, receiptSerial
end

function attackStages.vehicle(actor, action, intent, target)
    local vehicleOk, vehicle = invoke(actor, "getVehicle")
    if vehicleOk and vehicle ~= nil then
        if action ~= "attack_firearm" then
            return false, "native melee attacks are disabled inside vehicles"
        end
        if intent.vehicleFireChecked ~= true then
            if not SC.Vehicle or type(SC.Vehicle.canPassengerFire) ~= "function" then
                return false, "vehicle fire adapter is unavailable"
            end
            local ready, vehicleReason = SC.Vehicle.canPassengerFire(
                actor, target, intent.combatDoctrine)
            if not ready then return false, vehicleReason end
        end
    end
    return true
end

function attackStages.aim(actor, action, target, floorAttack)
    local tx, ty = position(target)
    if tx == nil then
        return false, "attack target position is unavailable"
    end
    local faceOk, faced = invoke(actor, "faceLocationF", tx, ty)
    if not faceOk or faced ~= true then
        return false, "actor could not face the attack target"
    end
    -- faceLocationF only sets the coarse sprite facing. Ask the native actor to
    -- keep its precise forward direction (which CombatManager's hit arc reads)
    -- pointed at the target every frame through the swing, like a player's mouse
    -- aim; the ordinary per-frame update otherwise resets it and the swing misses.
    invoke(actor, "setCompanionAimTarget", target)
    -- Keep that aim while the body comes round: it is what turns it.
    if (action == "attack_melee" or action == "shove")
        and actions.bodyStillTurning(actor, target, tx, ty, action, floorAttack) then
        return false, "native_body_turning"
    end
    return true
end

function attackStages.prepareSwing(actor, action, intent, floorAttack)
    local restoreActionState, restoreAuthorization
    -- Use the player's explicit floor-attack input contract. CombatManager
    -- recalculates and overwrites aimAtFloor/doShove during DoAttack; setting
    -- those output flags alone can silently select a harmless standing shove.
    local floorInputOk, floorInputSet = invoke(actor,
        "setCompanionFloorAttackInput", floorAttack, action == "stomp")
    if floorAttack and (not floorInputOk or floorInputSet ~= true) then
        return "native floor-attack input could not be selected", restoreActionState, restoreAuthorization
    end
    invoke(actor, "setAimAtFloor", floorAttack)
    if floorAttack and intent.target ~= nil then
        -- Point both stomps and melee floor swings at the downed target. Build
        -- 42's player collision path builds its floor hit list from
        -- targetOnGround; the Java bridge then runs that one native collision.
        invoke(actor, "setCompanionFloorTarget", intent.target)
    end
    local shoveStateOk, previousDoShove = invoke(actor, "isDoShove")
    if not shoveStateOk then
        return "native shove action state is unavailable", restoreActionState, restoreAuthorization
    end
    local grappleStateOk, previousDoGrapple = invoke(actor, "isDoGrapple")
    if not grappleStateOk then
        return "native grapple action state is unavailable", restoreActionState, restoreAuthorization
    end
    restoreActionState = function()
        invoke(actor, "setDoShove", previousDoShove == true)
        invoke(actor, "setDoGrapple", previousDoGrapple == true)
    end
    local shoveStateSet = invoke(actor, "setDoShove",
        action == "shove" or action == "stomp")
    local grappleStateSet = invoke(actor, "setDoGrapple", false)
    if not shoveStateSet or not grappleStateSet then
        return "native hand-to-hand action state could not be selected", restoreActionState, restoreAuthorization
    end
    if action == "attack_firearm" or action == "attack_melee" then
        -- Firearms aim; a melee swing must not. Build 42's local player clears
        -- aiming before a hand-weapon swing, and leaving it set keeps the
        -- player action graph in the aiming/turning stance instead of entering
        -- the swipe state, so the swing animation and its hit never run.
        local aimOk = invoke(actor, "setIsAiming", action == "attack_firearm")
        if not aimOk then
            return "native weapon-ready state could not be requested", restoreActionState, restoreAuthorization
        end
    end

    -- Build 42 does not make DoAttack() perform the normal player preflight.
    -- CanAttack() initializes useHandWeapon and verifies the freshly equipped
    -- hand model, current action state, condition and endurance. An equip can
    -- be visible one frame before that model is attack-ready, so refuse this
    -- pulse and let Combat retry rather than reporting a phantom swing.
    local readyOk, ready = invoke(actor, "CanAttack")
    if not readyOk then
        return "native CanAttack preflight is unavailable", restoreActionState, restoreAuthorization
    end
    if ready ~= true then
        return "native weapon is not attack-ready", restoreActionState, restoreAuthorization
    end

    local meleeAuthOk, previousMeleeAuth = invoke(actor,
        "isAuthorizedHandToHandAction")
    if not meleeAuthOk then
        return "native melee-action authorization state is unavailable", restoreActionState, restoreAuthorization
    end
    local shoveAuthOk, previousShoveAuth = invoke(actor,
        "isAuthorizedHandToHand")
    if not shoveAuthOk then
        return "native shove authorization state is unavailable", restoreActionState, restoreAuthorization
    end
    restoreAuthorization = function()
        invoke(actor, "setAuthorizedHandToHandAction", previousMeleeAuth == true)
        invoke(actor, "setAuthorizedHandToHand", previousShoveAuth == true)
    end
    local authorized = invoke(actor, "setAuthorizedHandToHandAction", true)
    if not authorized then
        return "native melee-action authorization could not be enabled", restoreActionState, restoreAuthorization
    end
    -- Authorize the hand-to-hand (shove) path only for an explicitly selected
    -- shove/stomp. Build 42's CombatManager converts an authorized weapon attack
    -- into a defensive shove, which moves the target but deals no damage, so a
    -- companion "swings but never lands" even at a clean range while facing the
    -- target. A weapon swing must not authorize hand-to-hand.
    local wantsHandToHand = action == "shove" or action == "stomp"
    local shoveAuthorized = invoke(actor, "setAuthorizedHandToHand", wantsHandToHand)
    if not shoveAuthorized then
        return "native shove authorization could not be updated", restoreActionState, restoreAuthorization
    end
    local attackType = type(_G) == "table" and rawget(_G, "AttackType") or nil
    local attackTypeName = action == "attack_firearm" and "SHOT"
        or action == "attack_melee" and "MELEE_SWING"
        or action == "shove" and "SHOVE"
        or action == "stomp" and "STOMP" or nil
    local selected
    if attackType ~= nil and attackTypeName ~= nil then
        local selectedOk, value = pcall(function() return attackType[attackTypeName] end)
        if selectedOk then selected = value end
    end
    if selected == nil then
        return "native AttackType is unavailable for " .. action, restoreActionState, restoreAuthorization
    end
    local typeOk = invoke(actor, "setAttackType", selected)
    if not typeOk then
        return "native attack type could not be selected", restoreActionState, restoreAuthorization
    end
    return nil, restoreActionState, restoreAuthorization
end

function attackStages.swing(actor, action, intent, target, floorAttack, collisionSerial, attemptSerial, receiptSerial)
    -- Structured cleanup for any failure after the aim target is set but before
    -- the swing actually starts: clear the precise aim / floor-aim / downed-target
    -- the Java actor would otherwise keep re-facing every frame (which leaves the
    -- companion locked toward a stale target), and undo any action/authorization
    -- state we acquired. Once DoAttack has started the swing, the animation owns
    -- these and fail() is no longer used.
    local restoreActionState, restoreAuthorization
    local function fail(reason)
        pendingPurdyShots[actor] = nil
        invoke(actor, "setCompanionAimTarget", nil)
        invoke(actor, "setAimAtFloor", false)
        invoke(actor, "setCompanionFloorTarget", nil)
        invoke(actor, "setCompanionFloorAttackInput", false, false)
        if restoreAuthorization then restoreAuthorization() end
        if restoreActionState then restoreActionState() end
        return false, reason
    end

    local prepareReason
    prepareReason, restoreActionState, restoreAuthorization =
        attackStages.prepareSwing(actor, action, intent, floorAttack)
    if prepareReason then return fail(prepareReason) end

    -- Retreat and ordinary path movement own the forward vector until an
    -- attack starts. faceLocationF above changes the coarse sprite direction,
    -- but the precise hit arc can still point along the old run vector for the
    -- first shove frame. Set and verify it before DoAttack enters SwipeState.
    local actorX, actorY = position(actor)
    local targetX, targetY = position(target)
    local dx = actorX and targetX and targetX - actorX or nil
    local dy = actorY and targetY and targetY - actorY or nil
    local length = dx and math.sqrt(dx * dx + dy * dy) or 0
    -- Overlapping actors have no meaningful bearing; keep the game's current
    -- facing in that case so an otherwise valid close shove is not discarded.
    if length >= 0.001 then
        local wantedX, wantedY = dx / length, dy / length
        if not invoke(actor, "setForwardDirection", wantedX, wantedY) then
            return fail("native attack facing could not be set")
        end
        local xOk, actualX = invoke(actor, "getForwardDirectionX")
        local yOk, actualY = invoke(actor, "getForwardDirectionY")
        if not xOk or not yOk or (tonumber(actualX) or 0) * wantedX
            + (tonumber(actualY) or 0) * wantedY < 0.98 then
            return fail("native attack facing was not retained")
        end
    end
    if action == "attack_firearm" and intent.purdyWindowShot ~= nil then
        local _, weapon = invoke(actor, "getPrimaryHandItem")
        local _, nativeWeapon = invoke(actor, "getUseHandWeapon")
        if type(intent.purdyWindowShot) ~= "string" or weapon == nil
            or weapon ~= intent.weapon or weapon ~= nativeWeapon
            or attemptSerial == nil or receiptSerial == nil then
            return fail("purdy_window_shot_identity_unavailable")
        end
        -- The native collision claims the next attempt before calling Lua.
        -- Keep the prior receipt as well so a different completed attack
        -- cannot borrow this authorization.
        pendingPurdyShots[actor] = { groupId = intent.purdyWindowShot, target = target,
            weapon = weapon, attempt = attemptSerial + 1, receipt = receiptSerial,
            expiresAt = nowMs() + 4000 }
    end
    local started, result = invoke(actor, "DoAttack", 0)
    local stateOk, attackStarted = invoke(actor, "isAttackStarted")
    -- Build 42's IsoPlayer.DoAttack deliberately returns false after handing
    -- the request to CombatManager.  The authoritative success signal is the
    -- native attack-started state set by CombatManager.pressedAttack. A swing
    -- that never started still clears the aim residue through fail().
    if not started or not stateOk or attackStarted ~= true then
        return fail("native attack did not start")
    end
    -- Started: revert only the temporary authorization (CombatManager copied the
    -- calculated attack variables back). Keep doShove/aimAtFloor and the aim
    -- target and actor-local floor input -- the animation state owns them until
    -- native swing exit, and
    -- the next requested attack selects its own state before starting.
    restoreAuthorization()
    if (action == "stomp" or action == "shove" or action == "attack_melee")
        and intent.target ~= nil and collisionSerial ~= nil then
        local hpOk, targetHealth = invoke(intent.target, "getHealth")
        local targetX, targetY = position(intent.target)
        local actorX, actorY, actorZ = position(actor)
        local grounded = select(2, invoke(intent.target, "isOnFloor")) == true
            or select(2, invoke(intent.target, "isProne")) == true
        pendingCombat[actor] = {
            action = action,
            anticipatorySwing = intent.anticipatorySwing == true,
            target = intent.target,
            weapon = intent.weapon,
            collisionSerial = collisionSerial,
            attemptSerial = attemptSerial,
            receiptSerial = receiptSerial,
            startedAt = nowMs(),
            healthBefore = hpOk and tonumber(targetHealth) or nil,
            targetX = targetX,
            targetY = targetY,
            actorX = actorX,
            actorY = actorY,
            actorZ = actorZ,
            groundedBefore = grounded,
            floorAttack = floorAttack,
        }
    end
    return true, "attack_started"
end

local function attack(actor, action, intent, provider)
    local target = intent.target
    local allowed, reason = attackStages.target(actor, action, target)
    if not allowed then return false, reason end
    allowed, reason = attackStages.holdAndReady(actor, action)
    if not allowed then return false, reason end
    allowed, reason = attackStages.reach(actor, action, intent, target)
    if not allowed then return false, reason end
    local handled
    handled, reason = attackStages.provider(actor, action, intent, provider)
    if handled ~= nil then return handled, reason end

    local floorAttack
    allowed, reason, floorAttack = attackStages.capability(actor, action, intent, target)
    if not allowed then return false, reason end
    local collisionSerial, attemptSerial, receiptSerial
    allowed, reason, collisionSerial, attemptSerial, receiptSerial = attackStages.receipts(actor, action)
    if not allowed then return false, reason end
    allowed, reason = attackStages.vehicle(actor, action, intent, target)
    if not allowed then return false, reason end
    allowed, reason = attackStages.aim(actor, action, target, floorAttack)
    if not allowed then return false, reason end
    return attackStages.swing(actor, action, intent, target, floorAttack,
        collisionSerial, attemptSerial, receiptSerial)
end

local function reload(actor, intent, provider)
    local weapon = intent.weapon
    if weapon == nil then
        return false, "reload intent has no weapon"
    end
    local handled, reason = useProvider(provider, "reload", actor, weapon, intent)
    if handled ~= nil then
        return handled, reason
    end
    if not provider.directNative then
        return false, reason
    end
    if type(ISReloadWeaponAction) ~= "table"
        or type(ISReloadWeaponAction.BeginAutomaticReload) ~= "function"
        or type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function" then
        return false, "native reload action is unavailable"
    end
    -- Native reloads cancel on running. End our last kiting pulse before its
    -- cartridge transfers start; the queue keeps ownership after this handoff.
    local ready, readyReason = SC.NativeCombatActions.releaseCompletedInput(actor)
    if not ready then return false, readyReason end
    if not actions.holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
    -- A preceding rack can leave its upper-body selectors behind after the
    -- queue releases it. They select RackShotgunAim over LoadShotgun, even
    -- though the new action correctly owns isLoading. No active action is
    -- cleared here; the native reload will own its own selectors from start().
    for _, variable in ipairs({ "isRacking", "isUnloading", "RackAiming" }) do
        invoke(actor, "clearVariable", variable)
    end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local before = queue and queue.queue and #queue.queue or 0
    local ok, failure = pcall(ISReloadWeaponAction.BeginAutomaticReload, actor, weapon)
    if not ok then
        return false, tostring(failure)
    end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local after = queue and queue.queue and #queue.queue or 0
    if after <= before or queue.current == nil then
        return false, "native reload action did not enter the queue"
    end
    return true, "reload_started"
end

-- Clear a jammed firearm by racking it, the same ISRackFirearm timed action the
-- radial menu queues for the player; ISRackFirearm.rackBullet clears the jam.
local function unjam(actor, intent, provider)
    local weapon = intent.weapon
    if weapon == nil then
        return false, "unjam intent has no weapon"
    end
    local handled, reason = useProvider(provider, "unjam", actor, weapon, intent)
    if handled ~= nil then
        return handled, reason
    end
    if not provider.directNative then
        return false, reason
    end
    if type(ISRackFirearm) ~= "table" or type(ISRackFirearm.new) ~= "function"
        or type(ISTimedActionQueue) ~= "table"
        or type(ISTimedActionQueue.add) ~= "function"
        or type(ISTimedActionQueue.getTimedActionQueue) ~= "function" then
        return false, "native rack action is unavailable"
    end
    if type(ISReloadWeaponAction) == "table"
        and type(ISReloadWeaponAction.canRack) == "function" then
        local okRack, canRack = pcall(ISReloadWeaponAction.canRack, weapon)
        if okRack and canRack ~= true then return false, "weapon cannot be racked" end
    end
    local ready, readyReason = SC.NativeCombatActions.releaseCompletedInput(actor)
    if not ready then return false, readyReason end
    if not actions.holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
    local queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local before = queue and queue.queue and #queue.queue or 0
    local action = ISRackFirearm:new(actor, weapon)
    local ok, failure = pcall(ISTimedActionQueue.add, action)
    if not ok then
        return false, tostring(failure)
    end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    local after = queue and queue.queue and #queue.queue or 0
    if after <= before or queue.current == nil then
        return false, "native rack action did not enter the queue"
    end
    return true, "unjam_started"
end

function actions.stopDirect(actor, options)
    options = type(options) == "table" and options or {}
    local behaviorOk, behavior = invoke(actor, "getPathFindBehavior2")
    if behaviorOk and behavior ~= nil then invoke(behavior, "cancel") end
    invoke(actor, "setMoving", false)
    invoke(actor, "setRunning", false)
    invoke(actor, "setSprinting", false)
    if options.preservePosture ~= true then invoke(actor, "setSneaking", false) end
    setTacticalMovement(actor, false, 0, 0)
    setWeaponReady(actor, false)
    local ok, moving = invoke(actor, "isMoving")
    return not ok or moving ~= true
end

-- A path cancel does not leave Build 42's legacy Climb*State. Use the owned
-- actor's narrow native adapter and require the real traversal-state postcondition before
-- navigation is allowed to issue another route.
function actions.cancelStuckClimb(actor)
    if actor == nil then return false, "invalid_actor" end
    local utility = SC.GameplayUtil
    local blocker = type(utility) == "table"
        and type(utility.movementStateBlocker) == "function"
        and utility.movementStateBlocker(actor) or nil
    if blocker ~= "climbing" then return true, "not_climbing" end
    local invoked, retained = invoke(actor, "cancelCompanionStuckClimb")
    if not invoked then return false, retained or "native_climb_cancel_unavailable" end
    if retained ~= true then return false, "native_climb_cancel_rejected" end
    local checked, stillClimbing = invoke(actor, "isCompanionTraversalActive")
    if not checked then checked, stillClimbing = invoke(actor, "isClimbing") end
    if not checked or stillClimbing == true then
        return false, "native_climb_state_remains"
    end
    return true, "stuck_climb_cancelled"
end

function actions.isWorkActive(actor)
    local record = actor and activeWork[actor] or nil
    return record ~= nil and workActionIsActive(actor, record)
end

function actions.workActionStatus(actor, expectedJobId)
    local record = actor and activeWork[actor] or nil
    if not record then return "none" end
    if not record.trapping or expectedJobId ~= nil and record.baseJobId ~= expectedJobId then
        return "different", record.kind
    end
    if workActionIsActive(actor, record) then return "active" end
    local proof = record.trapping
    if proof.completed then return "completed", proof.reason end
    return "failed", proof.reason or (record.kind == "skill_book"
        and "skill_book_interrupted" or "trapping_action_interrupted")
end

function actions.finishWork(actor)
    local record = actor and activeWork[actor] or nil
    if not record then return true, "no_tracked_work" end
    if workActionIsActive(actor, record) then return false, "work_action_still_active" end
    if record.closeSkillBook then record.closeSkillBook() end
    local restored, reason = restoreWorkInventory(actor, record)
    if restored then
        activeWork[actor] = nil
        local result = record.trapping and not record.trapping.completed and "failed" or "completed"
        actions.noteResult(actor, record.kind or "work", result, { kind = "long" })
    end
    return restored, reason
end

function actions.cancelWork(actor, reason)
    local record = actor and activeWork[actor] or nil
    if not record then return true, reason or "no_tracked_work" end
    local proof = record.trapping
    if proof then
        proof.cancelled = true
        if record.closeSkillBook and not proof.completed and not proof.reason then
            proof.reason = reason
        end
    end
    if workActionIsActive(actor, record) then
        -- Cancel only the Living Fellows work action, never the whole queue: a
        -- broad ISTimedActionQueue.clear(actor) would also drop an unrelated
        -- third-party action queued on the companion.
        if type(ISTimedActionQueue) ~= "table"
            or type(ISTimedActionQueue.getTimedActionQueue) ~= "function" then
            return false, "native timed-action cancellation is unavailable"
        end
        if record.closeSkillBook then
            habitAction.stopQueueAction(record, record.timedAction)
        else
            local queue = ISTimedActionQueue.getTimedActionQueue(actor)
            cancelOwnedTimedAction(queue, record.timedAction)
        end
        if workActionIsActive(actor, record) then
            return false, "native work action remained queued after cancellation"
        end
    end
    local restored, restoreReason = restoreWorkInventory(actor, record)
    if not restored then return false, restoreReason end
    if record.closeSkillBook then record.closeSkillBook() end
    activeWork[actor] = nil
    return true, reason or "work_cancelled", record.closeSkillBook and proof.reason or nil
end

function actions.resetWork(actor)
    if actor ~= nil then activeWork[actor] = nil
    else activeWork = setmetatable({}, { __mode = "k" }) end
end

function actions.workKind(actor)
    local record = actor and activeWork[actor] or nil
    return record and record.kind or nil
end

function actions.workJobId(actor)
    local record = actor and activeWork[actor] or nil
    return record and record.baseJobId or nil
end

function actions.isDraggingCorpse(actor)
    local ok, dragging = invoke(actor, "isDraggingCorpse")
    return ok and dragging == true
end

-- Let go of a dragged body at once (danger or cancellation). The stock
-- grapple drops it beside the companion; nothing leaves the world.
function actions.releaseCorpse(actor)
    if not actions.isDraggingCorpse(actor) then return true, "not_dragging" end
    local ok = invoke(actor, "setDoGrappleLetGo")
    if not ok then return false, "corpse_release_unavailable" end
    return true, "corpse_released"
end

-- Re-equip the hand items remembered at the grab once the grapple has ended.
-- Items that left the inventory meanwhile are never recreated.
function actions.settleDrag(actor)
    local session = actor and dragSessions[actor] or nil
    if not session then return true, "no_drag_session" end
    if actions.isDraggingCorpse(actor) then return false, "still_dragging" end
    dragSessions[actor] = nil
    local inventoryOk, inventory = invoke(actor, "getInventory")
    local function held(item)
        if item == nil or not inventoryOk or inventory == nil then return false end
        local containsOk, contains = invoke(inventory, "contains", item)
        return containsOk and contains == true
    end
    if held(session.primary) then invoke(actor, "setPrimaryHandItem", session.primary) end
    if held(session.secondary) then invoke(actor, "setSecondaryHandItem", session.secondary) end
    return true, "drag_settled"
end

function actions.dragSessionActive(actor)
    return actor ~= nil and dragSessions[actor] ~= nil
end

-- Build 42's server path drives ISChopTreeAction by emulating its ChopTree
-- animation event every 1500 ms. The production watchdog uses the same seam
-- only after proving that no native event reached this companion's action;
-- the vanilla handler still owns the tree hit, strain and endurance.
function actions.emulateWorkEvent(actor, kind, event)
    if kind ~= "chop_tree" or event ~= "ChopTree" then
        return false, "unsupported_work_event"
    end
    local record = actor and activeWork[actor] or nil
    if not record or record.kind ~= kind then return false, "work_kind_mismatch" end
    if not workActionIsActive(actor, record) then return false, "work_action_inactive" end
    local timedAction = record.timedAction
    if type(timedAction) ~= "table" or type(timedAction.animEvent) ~= "function" then
        return false, "work_event_unavailable"
    end
    local ok, failure = pcall(timedAction.animEvent, timedAction, event, nil)
    if not ok then return false, tostring(failure) end
    return true, "work_event_emulated"
end

function actions.visualStatus(actor, expectedAction)
    local record = actor and activeVisual[actor] or nil
    if type(record) ~= "table" then return "none" end
    if expectedAction ~= nil and record.actionName ~= expectedAction then
        return "different", record.actionName, record.startedAt
    end
    if trackedActionIsActive(actor, record) then
        if record.actionName == "loot_container" then
            local timeout = SC.Config.get("actionAnimationTimeoutMs")
            if record.timedAction.scLootFacingFailed
                or nowMs() - record.startedAt >= timeout then
                local cancelled = actions.cancelVisual(actor, "loot_visual_timed_out")
                if cancelled then return "stopped", record.actionName, record.startedAt end
            end
        end
        return "active", record.actionName, record.startedAt
    end
    if record.timedAction.scCompleted == true then
        record.completedAt = record.completedAt or nowMs()
        return "completed", record.actionName, record.completedAt
    end
    if record.timedAction.scStopped == true then
        return "stopped", record.actionName, record.startedAt
    end
    return "interrupted", record.actionName, record.startedAt
end

-- A job may cancel only the exact timed action it started. Another job can
-- acquire a fresh loot visual on the same actor after the old job blocks.
function actions.visualToken(actor, expectedAction)
    local record = actor and activeVisual[actor] or nil
    if type(record) ~= "table" or (expectedAction ~= nil
        and record.actionName ~= expectedAction) then return nil end
    return record.timedAction
end

-- Deferred queue admission is not playback. The stock timed-action callback
-- sets scSoundsStarted only after applying the animation, even for quiet poses.
function actions.visualStarted(actor, token, expectedAction)
    local record = actor and activeVisual[actor] or nil
    return record ~= nil and record.timedAction == token and type(token) == "table"
        and token.character == actor and token.actionName == expectedAction
        and token.scSoundsStarted == true and token.scStopped ~= true and token.scCancelled ~= true
end

function actions.visualCompleted(actor, token, expectedAction)
    return type(token) == "table" and token.character == actor
        and token.actionName == expectedAction and token.scCompleted == true
        and token.scStopped ~= true and token.scCancelled ~= true
end

function actions.cancelVisualOwned(actor, token, reason)
    if token == nil then return false, "visual_token_missing" end
    local record = actor and activeVisual[actor] or nil
    if type(record) ~= "table" or record.timedAction ~= token then
        return true, "visual_no_longer_owned"
    end
    return actions.cancelVisual(actor, reason)
end

-- One public ownership view covers every native activity that can legitimately
-- own a player animation.  Callers no longer need to guess whether a visual,
-- needs action, construction action, or an unfamiliar vanilla action is the
-- reason movement must wait.
function actions.activityStatus(actor)
    if actor == nil then return "none" end
    -- EventClimb requests acquire ownership before the next native update
    -- enters the animation. Do not let a follow/attack dispatch erase that gap.
    local traversal = SC.NativeTraversalActions
    if traversal and type(traversal.activityStatus) == "function" then
        local phase, owner, name, startedAt, record = traversal.activityStatus(actor)
        if phase ~= "none" then return phase, owner, name, startedAt, record end
    end
    local visualState, visualName, visualAt = actions.visualStatus(actor)
    if visualState == "active" then
        return "active", "visual", visualName, visualAt
    elseif visualState == "completed" then
        return "result_pending", "visual", visualName, visualAt
    elseif visualState ~= "none" then
        -- A stopped/interrupted visual is a DEAD owned action, not a live owner.
        -- Left in place it kept reporting as an active native activity, so the
        -- urgent-decision path re-queued forever (SCDecision "urgent_queued") and
        -- the supervisor's urgent dispatch stayed blocked -- freezing the companion
        -- in the interrupted kneel/rip pose it never left. Clear it (cancelVisual
        -- also resets the model pose and reading flag) and fall through to report
        -- the true current state instead of a phantom owner.
        actions.cancelVisual(actor, "visual_" .. tostring(visualState))
    end

    local furniture = activeFurnitureActions[actor]
    if furniture then
        local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
        if furniture.failed ~= true and trackedActionIsActive(actor, furniture) then
            return "active", "downtime", "sit", furniture.startedAt, furniture
        end
        -- Once the stock rest action has left the queue, sitting is a passive
        -- posture.  It must not masquerade as an owned "sit" action or it
        -- rejects the Read/Write visual timed action that vanilla explicitly
        -- permits while seated.  Keep the record only to clear occupancy when
        -- a later movement gets the actor up.
        if not sittingOk or sitting ~= true then activeFurnitureActions[actor] = nil end
    end

    local bed = activeBedActions[actor]
    if bed and bed.failed == true then
        -- Keep ownership through the failure handoff. Dropping this record
        -- before downtime releases it leaves its native action classified
        -- as an unowned, indefinitely blocking "unfinished action".
        leaveSeating(actor, bed.failure or "native_bed_entry_failed")
        bed = nil
    end
    if bed then
        local onBedOk, onBed = invoke(actor, "isOnBed")
        local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
        local asleepOk, asleep = invoke(actor, "isAsleep")
        if bed.failed ~= true and trackedActionIsActive(actor, bed) then
            return "active", "downtime", "rest_bed", bed.startedAt, bed
        end
        if not (onBedOk and onBed == true)
            and not (bed.pose == "furniture" and sittingOk and sitting == true)
            and not (asleepOk and asleep == true) then
            leaveSeating(actor, "native_bed_pose_lost")
        end
    end

    if SC.NativeFireActions then
        local phase, owner, name, at, record = SC.NativeFireActions.activity(actor)
        if phase ~= "none" then return phase, owner, name, at, record end
    end
    if SC.NativeFishingNets then
        local phase, owner, name, at, record = SC.NativeFishingNets.activity(actor)
        if phase ~= "none" then return phase, owner, name, at, record end
    end
    if SC.role("exerciseActivity") and SC.role("exerciseActivity").isActive and SC.role("exerciseActivity").isActive(actor) then
        return "active", "workout", "workout"
    end
    local drawing = equip.records[actor]
    if drawing and not drawing.cleaned then
        local status = actions.weaponEquipStatus(actor, drawing.timedAction)
        if status == "active" then return "active", "weapon_equip", "equip_weapon", drawing.startedAt end
    end
    local aid = firstAid.records[actor]
    if aid and not aid.cleaned then
        return trackedActionIsActive(actor, aid) and "active" or "result_pending",
            "first_aid", aid.operation, aid.startedAt
    end
    local tobacco = smoke.records[actor]
    if tobacco and tobacco.active and trackedActionIsActive(actor, tobacco) then
        return "active", "smoke", "smoke", tobacco.startedAt
    end
    local booze = drink.records[actor]
    if booze and booze.active and trackedActionIsActive(actor, booze) then
        return "active", "drink_habit", "drink_habit", booze.startedAt
    end
    local needs = activeNeeds[actor]
    if needs then
        if trackedActionIsActive(actor, needs) then
            return "active", "needs", needs.kind, needs.startedAt
        end
        return "result_pending", "needs", needs.kind, needs.startedAt
    end
    local final = activeFinal[actor]
    if final and final.outcome == "bleach" and final.timedAction
        and trackedActionIsActive(actor, final) then
        return "active", "crisis", "drink_bleach", final.startedAt
    end
    local work = activeWork[actor]
    if work then
        if workActionIsActive(actor, work) then
            work.resultPendingAt = nil
            return "active", "work", work.kind, work.startedAt
        end
        local current = nowMs()
        work.resultPendingAt = tonumber(work.resultPendingAt) or current
        local claimMs = SC.Config.get("workResultClaimMs")
        if current - work.resultPendingAt >= claimMs then
            local restored = restoreWorkInventory(actor, work)
            if restored == true then
                activeWork[actor] = nil
                actions.noteResult(actor, work.kind or "work", "completed", { kind = "long" })
                return "none"
            end
        end
        return "result_pending", "work", work.kind, work.startedAt
    end

    local service = SC.NativeCombatActions and SC.NativeCombatActions.serviceKind(actor)
    if service then return "active", "native", service end

    local utility = SC.GameplayUtil
    if type(utility) == "table" and type(utility.movementStateBlocker) == "function" then
        local blocker, object = utility.movementStateBlocker(actor)
        if blocker == "unfinished_action" or blocker == "action_animation_state" then
            return "active", "native", blocker, nil, object
        end
    end
    return "none"
end

local function pacingRange(kind)
    if kind == "short" then
        return SC.Config.get("actionPacingShortMinMs"),
            SC.Config.get("actionPacingShortMaxMs")
    elseif kind == "long" then
        return SC.Config.get("actionPacingLongMinMs"),
            SC.Config.get("actionPacingLongMaxMs")
    end
    return SC.Config.get("actionPacingMinMs"),
        SC.Config.get("actionPacingMaxMs")
end

function actions.beginPacing(actor, source, options)
    if actor == nil then return false, "invalid_actor" end
    options = type(options) == "table" and options or {}
    if options.skip == true or options.chain == true or options.emergency == true then
        return false, "pacing_skipped"
    end
    local current = nowMs()
    local minimum, maximum = pacingRange(options.kind)
    minimum = math.max(0, tonumber(options.minimumMs) or minimum)
    maximum = math.max(minimum, tonumber(options.maximumMs) or maximum)
    local previous = resultHistory[actor]
    if previous and previous.source == source
        and current - (tonumber(previous.at) or 0)
            <= (SC.Config.get("actionPacingRepeatWindowMs")) then
        maximum = maximum + (SC.Config.get("actionPacingRepeatBoostMs"))
    end
    pacingSequence = pacingSequence + 1
    local seed = stableHash(actorKey(actor) .. ":" .. tostring(source)
        .. ":" .. tostring(pacingSequence))
    local duration = minimum
    if maximum > minimum then duration = minimum + seed % math.floor(maximum - minimum + 1) end
    local lookChance = tonumber(options.lookChancePercent)
        or SC.Config.get("actionPacingLookChancePercent")
    local lookDelay = SC.Config.get("actionPacingLookDelayPercent")
    local record = {
        source = tostring(source or "activity"),
        result = options.result,
        startedAt = current,
        untilAt = current + duration,
        durationMs = duration,
        commandSerial = tonumber(options.commandSerial) or commandSerial(actor),
        lookDueAt = current + math.floor(duration * math.max(0, math.min(100, lookDelay)) / 100),
        shouldLook = seed % 100 < math.max(0, math.min(100, lookChance)),
        lookDirection = seed % 4,
        interruptForFollow = options.interruptForFollow ~= false,
        holdReason = options.holdReason,
        stopped = false,
    }
    pacingStates[actor] = record
    resultHistory[actor] = { source = record.source, result = options.result, at = current }
    return true, "pacing_started", record
end

function actions.noteResult(actor, source, result, options)
    options = type(options) == "table" and options or {}
    options.result = result
    return actions.beginPacing(actor, source, options)
end

function actions.pacingStatus(actor, current)
    local record = actor and pacingStates[actor] or nil
    if not record then return false, nil end
    current = tonumber(current) or nowMs()
    if current >= (tonumber(record.untilAt) or 0) then
        pacingStates[actor] = nil
        return false, nil
    end
    return true, record
end

function actions.cancelPacing(actor, reason)
    if actor == nil then return false, "invalid_actor" end
    local had = pacingStates[actor] ~= nil
    pacingStates[actor] = nil
    return had, reason or "pacing_cancelled"
end

function actions.peekPacing(actor)
    local active, record = actions.pacingStatus(actor)
    return active and record or nil
end

function actions.interruptOwnedActivity(actor, reason)
    local phase, owner = actions.activityStatus(actor)
    if phase == "none" then return true, reason or "no_owned_activity" end
    if owner == "traversal" then return SC.NativeTraversalActions.cancel(actor, reason) end
    if owner == "visual" then return actions.cancelVisual(actor, reason) end
    if owner == "needs" then return actions.cancelNeeds(actor, reason) end
    if owner == "workout" then return SC.role("exerciseActivity").interrupt(actor, reason) end
    if owner == "weapon_equip" then return actions.cancelWeaponEquip(actor, nil, reason) end
    if owner == "camp_fire_action" then return actions.cancelCampFireAction(actor, nil, reason) end
    if owner == "fishing_net" then return actions.cancelFishingNetAction(actor, nil, reason) end
    if owner == "first_aid" then return actions.cancelFirstAid(actor, nil, reason) end
    if owner == "smoke" then return actions.cancelSmoke(actor, reason) end
    if owner == "drink_habit" then return actions.cancelHabitDrink(actor, reason) end
    if owner == "work" then return actions.cancelWork(actor, reason) end
    if owner == "crisis" then return actions.resetFinal(actor) end
    if owner == "downtime" then return leaveSeating(actor, reason) end
    -- Never clear an unknown vanilla or third-party action. We did not acquire
    -- its resources and cannot safely invent its rollback contract.
    return false, "unowned_native_action_active"
end

function actions.clearVisual(actor)
    if actor == nil then
        local cleared = true
        for owner in pairs(activeVisual) do
            if not actions.clearVisual(owner) then cleared = false end
        end
        return cleared
    end
    local record = activeVisual[actor]
    if record and (record.actionName == "loot_container" or record.apiPose)
        and trackedActionIsActive(actor, record) then
        return actions.cancelVisual(actor, record.apiPose and "api_pose_cleared" or "loot_visual_cleared")
    end
    activeVisual[actor] = nil
    return true
end

function actions.cancelVisual(actor, reason)
    local record = actor and activeVisual[actor] or nil
    if not record then return true, reason or "no_tracked_visual" end
    if trackedActionIsActive(actor, record) then
        local queue = type(ISTimedActionQueue) == "table"
            and type(ISTimedActionQueue.getTimedActionQueue) == "function"
            and ISTimedActionQueue.getTimedActionQueue(actor) or nil
        removeRejectedVisual(queue, record.timedAction)
        if record.actionName == "loot_container" or record.apiPose then
            retireNativeVisual(record.timedAction)
        end
        if trackedActionIsActive(actor, record) then
            return false, "native visual action remained queued after cancellation"
        end
    end
    if record.timedAction and type(record.timedAction.scCancelClothing) == "function" then
        record.timedAction:scCancelClothing()
    end
    -- forceStop does not reliably run the derived Lua stop callback on every
    -- Build 42 path. Clear the persistent read/model flags explicitly so the
    -- next idle/follow state cannot inherit the cancelled pose.
    if record.timedAction and record.timedAction.reading == true then
        invoke(actor, "setReading", false)
    end
    endActionSounds(record.timedAction, false)
    endFitnessPose(record.timedAction)
    local keepModel = false
    if record.actionName == "loot_container" or record.apiPose then
        local known, list = invoke(actor, "getCharacterActions")
        keepModel = known and nativeListSize(list) > 0
    end
    if not keepModel then invoke(actor, "resetModelNextFrame") end
    record.timedAction.scCancelled = true
    activeVisual[actor] = nil
    return true, reason or "visual_action_cancelled"
end

function actions.needsStatus(actor)
    local record = actor and activeNeeds[actor] or nil
    if not record then return false, nil end
    return trackedActionIsActive(actor, record), record.kind
end

function actions.finishNeeds(actor)
    local record = actor and activeNeeds[actor] or nil
    if not record then return true, "no_tracked_needs_action" end
    if trackedActionIsActive(actor, record) then return false, "needs_action_still_active" end
    local restored, reason = restoreNeedsItem(actor, record)
    if restored then
        activeNeeds[actor] = nil
        actions.noteResult(actor, record.kind or "needs", "completed", { kind = "short" })
    end
    return restored, reason
end

function actions.cancelNeeds(actor, reason)
    local record = actor and activeNeeds[actor] or nil
    if not record then return true, reason or "no_tracked_needs_action" end
    if trackedActionIsActive(actor, record) then
        -- Clearing the actor's whole queue also removes whatever a vanilla or
        -- third-party action had queued behind this one, and putting our own
        -- borrowed item back does not give them their place back. Cancel
        -- exactly the actions this record owns, as cancelWork already does.
        if type(ISTimedActionQueue) ~= "table"
            or type(ISTimedActionQueue.getTimedActionQueue) ~= "function" then
            return false, "native needs-action cancellation is unavailable"
        end
        local queue = ISTimedActionQueue.getTimedActionQueue(actor)
        local owned = type(record.actions) == "table" and record.actions
            or { record.timedAction }
        for _, timedAction in ipairs(owned) do
            if timedAction ~= nil then cancelOwnedTimedAction(queue, timedAction) end
        end
        if trackedActionIsActive(actor, record) then
            return false, "native needs action remained queued after cancellation"
        end
    end
    local restored, restoreReason = restoreNeedsItem(actor, record)
    if not restored then return false, restoreReason end
    activeNeeds[actor] = nil
    return true, reason or "needs_action_cancelled"
end

-- Install a tracked needs record directly, so a harness can exercise
-- cancellation without driving a whole native drink or eat.
function actions._trackNeedsForTests(actor, record)
    if actor == nil or type(record) ~= "table" then return false end
    activeNeeds[actor] = record
    return true
end

function actions.resetNeeds(actor)
    if actor ~= nil then activeNeeds[actor] = nil
    else activeNeeds = setmetatable({}, { __mode = "k" }) end
end

function actions.resetActivity(actor)
    if actor and SC.role("exerciseActivity") and SC.role("exerciseActivity").interrupt then
        SC.role("exerciseActivity").interrupt(actor, "runtime_reset")
    end
    if SC.NativeFireActions then SC.NativeFireActions.reset(actor, "runtime_reset") end
    if SC.NativeFishingNets then SC.NativeFishingNets.reset(actor, "runtime_reset") end
    if SC.NativeTraversalActions and type(SC.NativeTraversalActions.reset) == "function" then
        SC.NativeTraversalActions.reset(actor)
    end
    if actor ~= nil then
        actions.cancelWeaponEquip(actor, nil, "runtime_reset")
        actions.cancelFirstAid(actor, nil, "runtime_reset")
        pacingStates[actor] = nil
        resultHistory[actor] = nil
    else
        for actor in pairs(equip.records) do actions.cancelWeaponEquip(actor, nil, "runtime_reset") end
        for helper in pairs(firstAid.records) do actions.cancelFirstAid(helper, nil, "runtime_reset") end
        pacingStates = setmetatable({}, { __mode = "k" })
        resultHistory = setmetatable({}, { __mode = "k" })
        pacingSequence = 0
    end
    return true
end

-- The crisis state machine is the sole caller.  It has already required a
-- confirmed outcome, a safety delay and explicit authorization.  The bridge
-- applies damage through the native BodyDamage model so vanilla owns death,
-- corpse creation and possible reanimation.
function actions.findCrisisBleach(actor)
    local utility = SC.GameplayUtil
    local bleach = Fluid and Fluid.Bleach or nil
    if not actor or not utility or not bleach then return nil end
    local items = utility.inventoryItemsDeep(utility.inventory(actor), 240, 12)
    for _, item in ipairs(items) do
        local fluid = select(1, utility.call(item, "getFluidContainer"))
        local contains = fluid and select(1, utility.call(fluid, "contains", bleach))
        local amount = fluid and select(1, utility.call(fluid, "getAmount"))
        if contains == true and tonumber(amount) and tonumber(amount) >= 0.2 then
            return item
        end
    end
    return nil
end

function actions.performCrisisBleach(actor, item)
    if not actor then return false, "crisis_subject_unavailable" end
    local record = activeFinal[actor]
    if record and record.outcome == "bleach" then
        if record.timedAction.scCompleted == true then return true, "bleach_consumed" end
        if record.timedAction.scStopped == true then
            restoreNeedsItem(actor, record)
            activeFinal[actor] = nil
            return false, "bleach_drink_interrupted"
        end
        if trackedActionIsActive(actor, record) then return true, "bleach_drinking" end
        restoreNeedsItem(actor, record)
        activeFinal[actor] = nil
        return false, "bleach_drink_interrupted"
    end
    if item == nil or actions.findCrisisBleach(actor) ~= item then
        return false, "bleach_missing"
    end
    local class = crisisDrinkActionClass()
    if not class or type(class.new) ~= "function" then
        return false, "native_bleach_drink_unavailable"
    end
    local moved, originalContainer = moveItemToRoot(actor, item)
    if not moved then return false, originalContainer end
    local created, action = pcall(class.new, class, actor, item, 1)
    if not created or not action then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, "native_bleach_drink_unavailable"
    end
    local queue = type(ISTimedActionQueue) == "table"
        and type(ISTimedActionQueue.getTimedActionQueue) == "function"
        and ISTimedActionQueue.getTimedActionQueue(actor) or nil
    if type(queue) ~= "table" or queue.current ~= nil
        or type(queue.queue) ~= "table" or #queue.queue > 0 then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, "actor_has_native_action"
    end
    local valid, accepted = pcall(action.isValid, action)
    if not valid or accepted ~= true then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, "native_bleach_drink_unavailable"
    end
    local queued = pcall(ISTimedActionQueue.add, action)
    if not queued then
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, "native_bleach_drink_unavailable"
    end
    queue = ISTimedActionQueue.getTimedActionQueue(actor)
    if type(queue) ~= "table" or queue.current ~= action then
        removeRejectedVisual(queue, action)
        restoreNeedsItem(actor, { item = item, originalContainer = originalContainer })
        return false, "native_bleach_drink_unavailable"
    end
    activeFinal[actor] = { target = actor, outcome = "bleach", item = item,
        originalContainer = originalContainer, timedAction = action, startedAt = nowMs() }
    return true, "bleach_drinking"
end

function actions.performEndOfLife(actor, outcome, target)
    if outcome ~= "mercy" and outcome ~= "self_sacrifice" then
        return false, "unauthorized_final_outcome"
    end
    target = target or actor
    if not SC.Actor or type(SC.Actor.endLife) ~= "function" then
        return false, "native_end_life_unavailable"
    end
    local current = nowMs()
    local record = activeFinal[actor]
    if not record or record.target ~= target or record.outcome ~= outcome then
        local utility = SC.GameplayUtil
        local weapon
        if utility then
            for _, item in ipairs(utility.inventoryItems(utility.inventory(actor), 128)) do
                local category = select(1, utility.call(item, "getCategory"))
                local rangeValue = select(1, utility.call(item, "getMaxRange"))
                local range = tonumber(rangeValue) or 0
                local ammo, ammoOk = utility.call(item, "getCurrentAmmoCount")
                local ready = range <= 2 or not ammoOk or (tonumber(ammo) or 0) > 0
                if tostring(category) == "Weapon" and ready then
                    if weapon == nil or range > (weapon.range or -1) then
                        weapon = { item = item, range = range }
                    end
                end
            end
        end
        if not weapon then return false, "final_action_requires_weapon" end
        local action = weapon.range > 2 and "attack_firearm" or "attack_melee"
        local started, reason = SC.Actor.setMovement(actor, "walk", {
            action = action, target = target, weapon = weapon.item,
            crisisAuthorized = true, finalOutcome = outcome,
        })
        if started ~= true then return false, reason or "final_attack_rejected" end
        activeFinal[actor] = { target = target, outcome = outcome, startedAt = current }
        return true, "native_final_attack_started"
    end
    if current - record.startedAt < 450 then return true, "native_final_attack_active" end
    local accepted, reason = SC.Actor.endLife(target)
    if accepted then activeFinal[actor] = nil end
    return accepted == true, accepted == true and "native_final_injury_applied" or reason
end

function actions.resetFinal(actor)
    if actor ~= nil then
        local record = activeFinal[actor]
        if record and record.outcome == "bleach" and record.timedAction
            and trackedActionIsActive(actor, record)
            and type(ISTimedActionQueue) == "table"
            and type(ISTimedActionQueue.getTimedActionQueue) == "function" then
            cancelOwnedTimedAction(ISTimedActionQueue.getTimedActionQueue(actor),
                record.timedAction)
            if trackedActionIsActive(actor, record) then
                return false, "crisis_drink_action_remained_queued"
            end
        end
        if record and record.outcome == "bleach" then
            restoreNeedsItem(actor, record)
        end
        activeFinal[actor] = nil
    else activeFinal = setmetatable({}, { __mode = "k" }) end
    return true, "final_action_reset"
end

function actions.isAuthorizedFinalFirearmTarget(actor, target)
    local final = activeFinal[actor]
    return final ~= nil and final.target == target and final.outcome ~= "bleach"
end

-- Consume even a rejected authorization. This callback can only grant the
-- single native attempt whose weapon, aim target and serials still match.
function actions.consumePurdyWindowShot(actor, target)
    local shot = pendingPurdyShots[actor]
    if not shot then return nil, false end
    pendingPurdyShots[actor] = nil
    local _, attempt = invoke(actor, "getCompanionAttackAttemptSerial")
    local _, receipt = invoke(actor, "getCompanionAttackReceiptSerial")
    local _, weapon = invoke(actor, "getPrimaryHandItem")
    local _, nativeWeapon = invoke(actor, "getUseHandWeapon")
    if target ~= shot.target or weapon ~= shot.weapon or nativeWeapon ~= shot.weapon or nowMs() >= shot.expiresAt
        or tonumber(attempt) ~= shot.attempt or tonumber(receipt) ~= shot.receipt then
        return nil, true
    end
    return shot, true
end

function actions.releaseActor(actor)
    if actor == nil then return false end
    -- Cancellation gets one chance to restore borrowed inventory/visual state;
    -- the explicit nil assignments guarantee that Kahlua cannot retain the
    -- native actor if the timed-action adapter is already gone.
    pcall(actions.interruptOwnedActivity, actor, "actor_released")
    if SC.NativeFireActions then SC.NativeFireActions.reset(actor, "actor_released") end
    if SC.NativeFishingNets then SC.NativeFishingNets.reset(actor, "actor_released") end
    SC.Call.checked("native-actions", "retire-weapon-equip",
        actions.cancelWeaponEquip, actor, nil, "actor_released")
    equip.records[actor] = nil
    SC.Call.checked("native-actions", "retire-first-aid",
        actions.cancelFirstAid, actor, nil, "actor_released")
    firstAid.records[actor] = nil
    SC.Call.checked("native-actions", "retire-smoke", actions.cancelSmoke, actor, "actor_released")
    smoke.records[actor] = nil
    SC.Call.checked("native-actions", "retire-drink", actions.cancelHabitDrink, actor, "actor_released")
    drink.records[actor] = nil
    activeWork[actor] = nil
    activeNeeds[actor] = nil
    activeFinal[actor] = nil
    activeVisual[actor] = nil
    activeFurnitureActions[actor] = nil
    leavingFurniture[actor] = nil
    activeBedActions[actor] = nil
    BedExit.pending[actor], BedExit.probes[actor] = nil, nil
    activeGroundActions[actor] = nil
    pacingStates[actor] = nil
    resultHistory[actor] = nil
    pendingCombat[actor] = nil
    pendingPurdyShots[actor] = nil
    if SC.NativeTraversalActions
        and type(SC.NativeTraversalActions.reset) == "function" then
        SC.NativeTraversalActions.reset(actor)
    end
    return true
end

SC.NativeCombatActions.configure({
    attack = attack,
    reload = reload,
    unjam = unjam,
})

do
    local dependencies = {
        invoke = invoke, now = nowMs, activity = actions.activityStatus, leaveSeating = leaveSeating,
        rootOwns = firstAid.rootOwns, consumed = firstAid.consumed,
        stage = habitAction.stage, restore = habitAction.restore, enqueue = habitAction.enqueue,
        stopQueue = habitAction.stopQueueAction, tracked = trackedActionIsActive,
    }
    if SC.NativeFireActions then SC.NativeFireActions.configure(actions, dependencies) end
    if SC.NativeFishingNets then SC.NativeFishingNets.configure(actions, dependencies) end
end

SC.NativeWorkActions.configure({
    barricade = startBarricade,
    removeBarricade = startRemoveBarricade,
    dismantle = startDismantle,
    needs = startNeedsAction,
    chopTree = startChopTree,
    bashDoor = startBashDoor,
    forceOpen = actions.forceOpen,
    sawLogs = startSawLogs,
    digGrave = startDigGrave,
    buryBody = startBuryBody,
    fillGrave = startFillGrave,
    grabBody = startGrabBody,
    dropBody = startDropBody,
    throwBodyWindow = startThrowBodyWindow,
    burnBody = startBurnBody,
})

SC.NativeMovementActions.configure({
    targetOf = targetOf,
    vectorFor = vectorFor,
    useProvider = useProvider,
    directPath = directPath,
    directMove = directMove,
})

-- Dispatch keeps the stock admission order. The route table is composed once
-- below, while each route reads the current native family when it runs.
local Dispatch = {
    seatedActivities = {
        read = true, repair = true, craft_supply = true, ext_gesture = true,
        write_diary = true, computer_use = true,
        api_work_hands = true, api_work_search = true, api_work_read = true,
    },
}

function Dispatch.arguments(actor, mode, intent, provider)
    if actor == nil or type(intent) ~= "table" or type(provider) ~= "table" then
        return nil, "actor, intent, and provider are required"
    end
    local normalized = normalizeMode(mode)
    if normalized == nil then
        return nil, "unsupported movement mode: " .. tostring(mode)
    end
    return normalized, tostring(intent.action or "move")
end

function Dispatch.length(action)
    if #action > SC.Config.get("maxIntentLength") then
        return false, "intent action is too long"
    end
    return true
end

function Dispatch.climb(actor, action)
    -- Other requests can reach this entry point independently of the decision
    -- scheduler. Continue existing climb receipts and incoming downed state.
    if not ropeActions[action] and not ladderActions[action]
        and action ~= "downed" and verticalClimbProtected(actor) then
        return false, "native_climb_in_progress"
    end
    return true
end

function Dispatch.pacing(actor, intent, urgent)
    local pacing, pace = actions.pacingStatus(actor)
    if pacing and intent.pacingObservation ~= true then
        if urgent then
            actions.cancelPacing(actor, "survival_priority")
        else
            return false, "action_pacing:" .. tostring(pace.source)
        end
    end
    return true
end

function Dispatch.activity(actor, action, normalized, intent, urgent)
    local activityPhase, activityOwner, activityName, activityAt = actions.activityStatus(actor)
    local serviceWalk = activityPhase == "active" and activityOwner == "native"
        and SC.NativeCombatActions.permitsServiceWalk(actor, normalized, intent)
    if activityPhase == "result_pending" and activityOwner == "visual"
        and activityName ~= action and not urgent then
        local grace = SC.Config.get("visualEffectClaimMs")
        if nowMs() - (tonumber(activityAt) or 0) >= grace then
            actions.clearVisual(actor)
            activityPhase = "none"
        end
    end
    if (activityPhase == "active" or activityPhase == "result_pending") and not serviceWalk then
        if activityName == action then
            return true, "activity_continues:" .. tostring(activityName)
        end
        if urgent then
            local interrupted, interruptReason = actions.interruptOwnedActivity(
                actor, "survival_priority:" .. action)
            if not interrupted then return false, interruptReason end
        else
            -- A competing decision may observe an activity owned by another
            -- subsystem. Reject it without mutating the current owner's native
            -- movement/path state; only that owner (or an authorized urgent
            -- interrupt above) may stop or cancel the actor.
            if activityOwner == "visual" then
                return false, (activityPhase == "active" and "visual_action_active:"
                    or "visual_effect_pending:") .. tostring(activityName)
            end
            if activityOwner == "native" then
                return false, "actor_state_busy:" .. tostring(activityName)
            end
            return false, "activity_" .. tostring(activityPhase) .. ":"
                .. tostring(activityOwner) .. ":" .. tostring(activityName)
        end
    end
    return nil, nil, serviceWalk
end

function Dispatch.visual(actor, action, urgent, intent)
    -- A visual timed action owns the actor's pose until vanilla has removed it
    -- from the native queue.  Without this gate, a follow/movement decision can
    -- advance the IsoPlayer while Loot/Bandage is still kneeling, producing the
    -- visible "kneeling moonwalk". Survival-critical actions may interrupt it;
    -- ordinary movement waits, and completed effects get a short claim window
    -- so the gameplay subsystem can commit its inventory/body transaction.
    local spec = visualActionSpecs[action]
    if spec and spec.apiPose then
        local supervisor, token = SC.ActionSupervisor, intent.supervisorToken
        if type(token) ~= "table" or token.actor ~= actor or not supervisor or not supervisor.isCurrent(token) then
            return false, "api_pose_owner_required"
        end
    elseif not spec then
        local visualState, visualName, visualStartedAt = actions.visualStatus(actor)
        if visualState == "active" then
            if not urgent then
                return false, "visual_action_active:" .. tostring(visualName)
            end
            local cancelled, cancelReason = actions.cancelVisual(actor,
                "visual_interrupted_for_" .. action)
            if not cancelled then return false, cancelReason end
        elseif visualState == "completed" then
            local grace = SC.Config.get("visualEffectClaimMs")
            if not urgent and nowMs() - (tonumber(visualStartedAt) or 0) < grace then
                return false, "visual_effect_pending:" .. tostring(visualName)
            end
            actions.clearVisual(actor)
        elseif visualState ~= "none" then
            actions.clearVisual(actor)
        end
    end
    return true
end

function Dispatch.seating(actor, action)
    -- Reading, light repair and crafting may continue while seated. Every
    -- movement, combat, rescue, construction, window and vehicle action must
    -- first leave furniture or the engine can retain a seated animation/state.
    local seatedActivity = Dispatch.seatedActivities[action]
    if action == "sit_ground" then
        local standing, standingReason = leaveFurniture(actor)
        if not standing then return false, standingReason end
    elseif action == "sit" and groundSeatState(actor) then
        local requested, standReason = requestGroundSeat(actor, false)
        if not requested then return false, standReason end
        return false, "standing_from_ground"
    elseif action ~= "stand_ground" and not seatedActivity then
        local standing, standingReason = leaveSeating(actor)
        if not standing then return false, standingReason end
    end
    return true
end

Dispatch.routes = {
    { id = "sit_ground", actions = { sit_ground = true }, run = function(actor)
        return requestGroundSeat(actor, true)
    end },
    { id = "stand_ground", actions = { stand_ground = true }, run = function(actor)
        return requestGroundSeat(actor, false)
    end },
    { id = "equip", actions = { equip_weapon = true, equip = true }, run = function(actor, _, intent, provider)
        return equip.dispatch(actor, intent, provider)
    end },
    { id = "combat", handles = function(action)
        return SC.NativeCombatActions.handles(action)
    end, run = function(actor, action, intent, provider)
        return SC.NativeCombatActions.dispatch(actor, action, intent, provider)
    end },
    { id = "evasive_move", actions = { backstep = true, lateral_kite = true }, continues = true,
        run = function(_, action, intent)
            intent.awayFrom = intent.awayFrom or intent.target
            intent.lateral = action == "lateral_kite"
        end },
    { id = "window", actions = windowActions, run = function(actor, action, intent, provider)
        return SC.NativeTraversalActions.window(actor, action, intent, provider)
    end },
    { id = "fence", actions = fenceActions, run = function(actor, action, intent, provider)
        return SC.NativeTraversalActions.fence(actor, action, intent, provider)
    end },
    { id = "sheet_rope", actions = ropeActions, run = function(actor, action, intent, provider)
        return SC.NativeTraversalActions.sheetRope(actor, action, intent, provider)
    end },
    { id = "ladder", actions = ladderActions, run = function(actor, action, intent, provider)
        return SC.NativeTraversalActions.ladder(actor, action, intent, provider)
    end },
    { id = "vehicle", actions = { board_vehicle = true, exit_vehicle = true },
        run = function(actor, action, intent)
            if SC.Vehicle == nil then
                return false, "vehicle persistence adapter is unavailable"
            end
            local operation
            if action == "board_vehicle" then
                operation = SC.Vehicle.board
            else
                operation = SC.Vehicle.exit
            end
            if type(operation) ~= "function" then
                return false, "vehicle operation is unavailable"
            end
            return operation(actor, intent.vehicle, intent.seat, intent)
        end },
    { id = "downed", actions = { downed = true }, run = function(actor, _, _, provider)
        return SC.NativeTraversalActions.setDowned(actor, true, provider)
    end },
    { id = "recover_from_downed", actions = { recover_from_downed = true },
        run = function(actor, _, _, provider)
            return SC.NativeTraversalActions.setDowned(actor, false, provider)
        end },
    { id = "sit", actions = { sit = true }, requiresObject = true, run = function(actor, _, intent, provider)
        local handled, reason = useProvider(provider, "sit", actor, intent.object, intent)
        if handled ~= nil then
            return handled, reason
        end
        if not provider.directNative then
            return false, reason
        end
        local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
        if sittingOk and sitting == true then return true, "sitting" end
        local prior = activeFurnitureActions[actor]
        if prior and prior.failed ~= true and trackedActionIsActive(actor, prior) then
            return true, "taking_seat"
        end
        activeFurnitureActions[actor] = nil
        return startFurnitureRest(actor, intent.object, activeFurnitureActions, "sit")
    end },
    { id = "rest_bed", actions = { rest_bed = true }, requiresObject = true,
        run = function(actor, _, intent, provider)
            local handled, reason = useProvider(provider, "restBed", actor, intent.object, intent)
            if handled ~= nil then return handled, reason end
            if not provider.directNative then return false, reason end
            local onBedOk, onBed = invoke(actor, "isOnBed")
            if onBedOk and onBed == true then return true, "resting_on_bed" end
            local prior = activeBedActions[actor]
            if prior and trackedActionIsActive(actor, prior) then
                return true, "getting_on_bed"
            end
            activeBedActions[actor] = nil
            return startBedRest(actor, intent.object)
        end },
    { id = "work", handles = function(action)
        return SC.NativeWorkActions.handles(action)
    end, run = function(actor, action, intent, provider)
        return SC.NativeWorkActions.dispatch(actor, action, intent, provider)
    end },
    { id = "hand_signal", actions = { hand_signal = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.handSignal(actor, intent, provider)
    end },
    { id = "ext_gesture", actions = { ext_gesture = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.extGesture(actor, intent, provider)
    end },
    { id = "ready_weapon", actions = { ready_weapon = true }, run = function(actor, _, intent)
        if not actions.holdCombatPosition(actor) then return false, "native_combat_stop_failed" end
        setTacticalMovement(actor, false, 0, 0)
        return setWeaponReady(actor, true,
            intent.facingTarget or intent.target or intent.targetSquare or intent.targetPosition)
    end },
    { id = "lower_weapon", actions = { lower_weapon = true }, run = function(actor)
        return setWeaponReady(actor, false)
    end },
    { id = "visual", actions = visualActionSpecs, run = function(actor, action, intent, provider)
        return startVerifiedVisual(actor, action, intent, provider)
    end },
    { id = "room_sweep", actions = { room_sweep = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.roomSweep(actor, intent, provider)
    end },
    { id = "face_alert", actions = { face_alert = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.faceTarget(actor, intent, provider, "alert_facing_started")
    end },
    { id = "rear_scan", actions = { rear_scan = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.faceTarget(actor, intent, provider, "rear_scan_started")
    end },
    { id = "rear_guard_watch", actions = { rear_guard_watch = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.faceTarget(actor, intent, provider, "rear_guard_watch_started")
    end },
    { id = "face_formation", actions = { face_formation = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.faceTarget(actor, intent, provider, "formation_facing_restored")
    end },
    { id = "face_conversation", actions = { face_conversation = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.faceTarget(actor, intent, provider, "conversation_facing_started")
    end },
    { id = "conversation_pose", actions = { conversation_pose = true }, run = function(actor, _, intent, provider)
        return SC.NativeVisualActions.conversationPose(actor, intent, provider)
    end },
    { id = "copy_player_posture", actions = { copy_player_posture = true }, run = function(actor, _, intent)
        return SC.NativeVisualActions.syncPlayerPosture(actor, intent)
    end },
}

-- Index static action sets once. The family predicates still divide the
-- ordered rows into three groups. Read them at their original boundaries on
-- every dispatch so a handled route never calls a later predicate.
Dispatch.byAction = {}
Dispatch.families = {}
function Dispatch.buildRouteIndex()
    local phase = 1
    for _, route in ipairs(Dispatch.routes) do
        if route.handles then
            Dispatch.families[phase] = route
            phase = phase + 1
        else
            route.phase = phase
            for action in pairs(route.actions) do
                Dispatch.byAction[action] = route
            end
        end
    end
end
Dispatch.buildRouteIndex()

function Dispatch.route(action, intent)
    local route = Dispatch.byAction[action]
    if route and route.phase == 1 then return route end
    local first = Dispatch.families[1]
    if first.handles(action) then return first end
    if route and route.phase == 2 and (not route.requiresObject or intent.object ~= nil) then
        return route
    end
    local second = Dispatch.families[2]
    if second.handles(action) then return second end
    if route and route.phase == 3 then return route end
end

function Dispatch.move(actor, normalized, action, intent, provider, serviceWalk)
    if not movementActions[action] and targetOf(intent) == nil
        and intent.dx == nil and intent.x == nil and intent.awayFrom == nil then
        return false, "unsupported actor intent: " .. action
    end

    -- A vanilla or third-party timed action may own the pose without being in
    -- activeVisual (the playtest exposed ISUnequipAction here). Never translate
    -- that pose. Navigation retries after the native action/state is clear.
    local utility = SC.GameplayUtil
    if type(utility) == "table" and type(utility.movementStateBlocker) == "function" then
        local blocker = utility.movementStateBlocker(actor)
        if blocker ~= nil and not (serviceWalk
            and (blocker == "unfinished_action" or blocker == "action_animation_state")) then
            return false, "actor_state_busy:" .. tostring(blocker)
        end
    end

    return SC.NativeMovementActions.dispatch(actor, normalized, intent, provider)
end

-- Bind private stages once. Each stage still resolves the current native
-- families and feature providers whenever dispatch calls it.
function Dispatch.install()
    local arguments, length, climb = Dispatch.arguments, Dispatch.length, Dispatch.climb
    local pacing, activity, visual = Dispatch.pacing, Dispatch.activity, Dispatch.visual
    local seating, route, move = Dispatch.seating, Dispatch.route, Dispatch.move
    function actions.dispatch(actor, mode, intent, provider)
        local normalized, action = arguments(actor, mode, intent, provider)
        if normalized == nil then return false, action end
        local allowed, reason = length(action)
        if not allowed then return false, reason end
        allowed, reason = climb(actor, action)
        if not allowed then return false, reason end
        local urgent = isUrgentAction(action, intent)
        allowed, reason = pacing(actor, intent, urgent)
        if not allowed then return false, reason end

        local handled, outcome, serviceWalk = activity(actor, action, normalized, intent, urgent)
        if handled ~= nil then return handled, outcome end
        allowed, reason = visual(actor, action, urgent, intent)
        if not allowed then return false, reason end
        allowed, reason = seating(actor, action)
        if not allowed then return false, reason end

        local route = route(action, intent)
        if route then
            if not route.continues then return route.run(actor, action, intent, provider, normalized) end
            route.run(actor, action, intent, provider, normalized)
        end
        return move(actor, normalized, action, intent, provider, serviceWalk)
    end
end
Dispatch.install()

function actions.normalizeMode(mode)
    return normalizeMode(mode)
end

function actions.leaveFurniture(actor)
    return leaveFurniture(actor)
end

function actions.bedEntryStarted(actor)
    local record = activeBedActions[actor]
    return record ~= nil and (record.entryStarted == true or record.poseStartedAt ~= nil)
end

-- Keep the first observed reason through the asynchronous native get-up.
function actions.rememberBedExit(actor, report)
    if BedExit.reports[actor] == nil then BedExit.reports[actor] = report end
end

function actions.leaveSeating(actor)
    return leaveSeating(actor)
end

local function seatingPoseSettled(actor, record, startedVariable)
    -- The furniture seat is flagged before its clip ends. A stationary
    -- seat can settle if this animation's end event was missed.
    if record == nil then return true end
    local current = nowMs()
    record.poseStartedAt = tonumber(record.poseStartedAt) or current
    local checked, started = invoke(actor, "getVariableBoolean", startedVariable)
    if checked and started == true then return true end
    local xOk, x = invoke(actor, "getX")
    local yOk, y = invoke(actor, "getY")
    if not xOk or not yOk or tonumber(x) == nil or tonumber(y) == nil then
        return false
    end
    x, y = tonumber(x), tonumber(y)
    if record.poseX == nil or math.abs(x - record.poseX) > 0.025
        or math.abs(y - record.poseY) > 0.025 then
        record.poseX, record.poseY, record.poseStillAt = x, y, current
        return false
    end
    return current - record.poseStartedAt >= 1500
        and current - (tonumber(record.poseStillAt) or current) >= 1500
end

function actions._bedRestForTests(actor) return activeBedActions[actor] end
function actions.alignSleepingBedModel(actor)
    local record = activeBedActions[actor]
    if not record or record.pose ~= "bed" or record.modelAligned
        or not record.bedEntry then return end
    if not SCBridge or type(SCBridge.alignSleepingBedModel) ~= "function" then return end
    local current = nowMs()
    record.sleepModelStartedAt = record.sleepModelStartedAt or current

    -- Sample the pelvis once the stock lying clip is no longer blending with
    -- entry or awake clips. Older bridges can still use the settle timer.
    local observed, clips = invoke(actor, "getCompanionActiveAnimationNames")
    if observed and type(clips) == "string" and clips ~= "" then
        -- Bound the wait. A second track that never fades must not leave
        -- the sleeping model unaligned for the whole night.
        if clips ~= "Bob_Asleep" and current - record.sleepModelStartedAt < 15000 then return end
    elseif current - record.sleepModelStartedAt < 4500 then
        return
    end

    local called, aligned = pcall(SCBridge.alignSleepingBedModel, actor, record.object)
    record.modelAligned = called and aligned == true
    if not record.modelAligned then record.alignmentFailure = SCBridge.getLastFailure() end
end
actions._startBarricadeForTests = startBarricade
actions._moveItemToRootForTests = moveItemToRoot
actions._restoreNeedsItemForTests = restoreNeedsItem

local function nativeRootOnMattress(actor, bed)
    if not SC.BedGeometry or not SC.BedGeometry.segments then return false end
    local squareOk, square = invoke(actor, "getCurrentSquare")
    if not squareOk or not square then return false end
    local chunkOk, chunk = invoke(square, "getChunk")
    if not chunkOk or not chunk then return false end
    local x, y, z = position(actor)
    local squareX, squareY, squareZ = position(square)
    if x == nil or squareX == nil or math.floor(x) ~= squareX
        or math.floor(y) ~= squareY or math.floor(z) ~= squareZ then return false end
    for _, segment in ipairs(SC.BedGeometry.segments(bed)) do
        local found, segmentSquare = invoke(segment, "getSquare")
        if found and segmentSquare == square then return true end
    end
    return false
end

local function bedEntryFailure(record, startedAt, fallback)
    local reason = record.failure or fallback
    if reason == "bed_mattress_alignment_failed" and type(record.alignmentFailure) == "string"
        and record.alignmentFailure ~= "" then
        reason = record.alignmentFailure
    end
    return "failed", startedAt, reason
end

function actions.bedStatus(actor)
    if actor == nil then return "none" end
    local record = activeBedActions[actor]
    local onBedOk, onBed = invoke(actor, "isOnBed")
    if onBedOk and onBed == true and (not record or record.pose == "bed") then
        if not record then return "entered" end
        if record.failed == true then
            return bedEntryFailure(record, record.startedAt, "native_bed_entry_failed")
        end
        record.poseStartedAt = record.poseStartedAt or nowMs()
        local bedOk, bed = invoke(actor, "getSitOnFurnitureObject")
        if not bedOk or bed == nil then
            return "failed", record.poseStartedAt, "native_bed_target_unavailable"
        end
        if bed ~= record.object then
            return "failed", record.poseStartedAt, "native_bed_target_mismatch"
        end
        -- The end event resets the stock pose to Awake. Starting sleep while
        -- the entry clip is still active lets that event override Asleep.
        local startedOk, started = invoke(actor, "getVariableBoolean", "OnBedStarted")
        if not startedOk or started ~= true then return "entering", record.poseStartedAt end
        local pillow = record.bedEntry and record.bedEntry.pillow
        if pillow and not record.mattressPositionVerified then
            -- The stock clip may finish on a foot tile of this mattress. Keep
            -- its native root when that tile is loaded and belongs to this bed.
            if nativeRootOnMattress(actor, bed) then
                record.mattressPositionVerified = true
                return "entered", record.poseStartedAt
            end
            local _, x = invoke(actor, "getX")
            x = tonumber(x) or tonumber(tostring(x))
            -- Stock bed entry can settle in either pillow lane of this exact
            -- two-by-two mattress. Keep that valid native choice; forcing the
            -- approach lane caused alignment failure and abandoned sleep.
            local other = record.bedEntry.otherPillow
            if other and type(x) == "number" and math.floor(x) == other.x
                and other.y == pillow.y and other.z == pillow.z then pillow = other end
            local shifted = false
            if SCBridge and type(SCBridge.shiftOnBedPoseTowardPillow) == "function" then
                local called, result = pcall(SCBridge.shiftOnBedPoseTowardPillow,
                    actor, pillow.x, pillow.y, pillow.z)
                shifted = called and result == true
            end
            if not shifted then
                record.alignmentStartedAt = record.alignmentStartedAt or nowMs()
                record.alignmentFailure = SCBridge and SCBridge.getLastFailure and SCBridge.getLastFailure() or "bridge unavailable"
                if nowMs()-record.alignmentStartedAt < 1500 then return "entering",record.poseStartedAt end
                record.failed, record.failure = true, "bed_mattress_alignment_failed"
                return bedEntryFailure(record, record.poseStartedAt)
            end
            record.mattressPositionVerified = true
        end
        return "entered", record.poseStartedAt
    end
    local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
    if record and record.pose == "furniture" and sittingOk and sitting == true then
        if record.failed == true then
            return bedEntryFailure(record, record.startedAt, "native_bed_entry_failed")
        end
        return seatingPoseSettled(actor, record, "SitOnFurnitureStarted")
            and "entered" or "entering", record.poseStartedAt
    end
    if record and record.fallbackGround == true then
        if groundSeatState(actor) then return "entered", record.startedAt end
        local ground = activeGroundActions[actor]
        if ground and ground.leaving ~= true then return "entering", record.startedAt end
        return bedEntryFailure(record, record.startedAt, "native_bed_pose_lost")
    end
    if record and record.failed ~= true and trackedActionIsActive(actor, record) then
        local maximum = SC.Config.get("furniturePathTimeoutMs")
        if nowMs() - (tonumber(record.startedAt) or nowMs()) >= maximum then
            if fallbackSeatingToGround(actor, record,
                "furniture_path_timeout", true) then
                return groundSeatState(actor) and "entered" or "entering", record.startedAt
            end
            return bedEntryFailure(record, record.startedAt, "furniture_path_timeout")
        end
        return "entering", record.startedAt
    end
    if record then
        if SC.Config and SC.Config.get("debugSpawnEnabled") == true then
            local queue = ISTimedActionQueue.getTimedActionQueue(actor)
            print("[LivingFellows][furniture] bed_lost failed="
                .. tostring(record.failed) .. " reason=" .. tostring(record.failure)
                .. " current=" .. tostring(queue and queue.current)
                .. " index=" .. tostring(queue and record.timedAction
                    and queue:indexOf(record.timedAction))
                .. " onBed=" .. tostring(onBed) .. " sitting=" .. tostring(sitting)
                .. " rest=" .. tostring(actor:isResting())
                .. " context=" .. tostring(actor:getCurrentActionContextStateName()))
        end
        local reason = record.poseStartedAt and "native_bed_pose_lost" or "native_bed_entry_failed"
        return bedEntryFailure(record, record.startedAt, reason)
    end
    return "none"
end

function actions.furnitureStatus(actor)
    if actor == nil then return "none" end
    local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
    local record = activeFurnitureActions[actor]
    if sittingOk and sitting == true then
        if record and record.failed == true then return "failed", record.startedAt end
        return seatingPoseSettled(actor, record, "SitOnFurnitureStarted")
            and "entered" or "entering", record and record.poseStartedAt
    end
    if record and record.fallbackGround == true then
        if groundSeatState(actor) then return "entered", record.startedAt end
        local ground = activeGroundActions[actor]
        if ground and ground.leaving ~= true then return "entering", record.startedAt end
        return "failed", record.startedAt
    end
    if record and record.failed ~= true and trackedActionIsActive(actor, record) then
        local maximum = SC.Config.get("furniturePathTimeoutMs")
        if nowMs() - (tonumber(record.startedAt) or nowMs()) >= maximum then
            if fallbackSeatingToGround(actor, record,
                "furniture_path_timeout", true) then
                return groundSeatState(actor) and "entered" or "entering", record.startedAt
            end
            return "failed", record.startedAt
        end
        return "entering", record.startedAt
    end
    if record then return "failed", record.startedAt end
    return "none"
end

function actions.groundStatus(actor)
    if actor == nil then return "none" end
    if groundSeatState(actor) then return "entered" end
    local record = activeGroundActions[actor]
    if record and record.leaving ~= true then
        local maximum = SC.Config.get("bedEntryTimeoutMs")
        if nowMs() - (tonumber(record.startedAt) or nowMs()) < maximum then
            return "entering", record.startedAt
        end
        activeGroundActions[actor] = nil
        return "failed", record.startedAt
    end
    if record and record.leaving == true then return "leaving", record.startedAt end
    return "none"
end

function actions.seatingStatus(actor)
    if actor == nil then return "standing" end
    if BedExit.pending[actor] then return "bed" end
    if leavingFurniture[actor] then return "furniture" end
    local onBedOk, onBed = invoke(actor, "isOnBed")
    if onBedOk and onBed == true then return "bed" end
    local sittingOk, sitting = invoke(actor, "isSittingOnFurniture")
    if sittingOk and sitting == true then return "furniture" end
    if groundSeatState(actor) then return "ground" end
    -- A failed seat entry can clear isSittingOnFurniture before the animation
    -- graph leaves SitOnFurniture. Navigation must still request get-up here;
    -- otherwise its direct path request waits forever in furniture_state.
    local contextOk, context = invoke(actor, "getCurrentActionContextStateName")
    context = contextOk and string.lower(tostring(context or "")) or ""
    if context == "sitonfurniture" or (context == "getup"
        and (activeFurnitureActions[actor] or activeBedActions[actor])) then
        return "furniture"
    end
    if BedExit.overlap(actor) then return "bed" end
    return "standing"
end

return actions
