-- SPDX-License-Identifier: MIT
-- Replay the real facade and family dispatchers. The recording provider stops
-- supported operations at the engine boundary and labels argument identity.
local SC = LivingFellows
local Actions = SC.NativeActions
local C = SC_TEST_CAPTURED_LOCALS
local A = C.SCNativeActions
assert(A.movementActions.backstep == true and A.movementActions.lateral_kite == true,
    "both evasive movement actions must be ready before the first dispatch")
local rows = {}
local trace, names

local function label(value)
    if type(value) == "table" then return names[value] or "other-table" end
    if value == nil then return "-" end
    return tostring(value)
end

local function record(name, ...)
    local args = {}
    for index = 1, select("#", ...) do args[index] = label(select(index, ...)) end
    trace[#trace + 1] = name .. "(" .. table.concat(args, ",") .. ")"
end

local primary = { __class = "HandWeapon" }
function primary:isRanged() return false end
function primary:getCategory() return "Weapon" end
function primary:getMaxRange() return 1.5 end
function primary:getMinRange() return 0.2 end
local target = { x = 20.5, y = 30, z = 0 }
function target:isDead() return false end
local square = { x = 21, y = 30, z = 0 }
local object, vehicle = {}, {}
local door = { __class = "IsoDoor" }
local log, saw, grave, corpse, lighter, petrol = {}, {}, {}, {}, {}, {}
local bottom, top = { x = 20, y = 30, z = 0 }, { x = 20, y = 30, z = 2 }
local ladder = { key = "fixture-shaft", bottom = bottom, top = top, upObject = object, downObject = object }
IsoDirections = { N = "north" }
SCBridge = { ladderLandingStatus = function(landing, radius)
    if trace then record("engine.ladderLandingStatus", landing, radius) end
    return "clear"
end }
SC.Topology.ladderLink = function(landing, actor)
    if trace then record("topology.ladderLink", landing, actor) end
    assert(landing == bottom or landing == top)
    return ladder
end
ISForceOpen = {}
local behavior = {}
function behavior:cancel()
    if trace then record("engine.path.cancel", self) end
end
local emptyActions = {}
function emptyActions:size()
    if trace then record("engine.actions.size", self) end
    return 0
end
function emptyActions:add(action)
    if trace then record("engine.actions.add", self, action) end
end
function object:isTaintedWater()
    if trace then record("engine.source.isTaintedWater", self) end
    return false
end
local rootInventory = {}
local item = {}
function item:getContainer()
    if trace then record("engine.item.getContainer", self) end
    return rootInventory
end

local function stockNeeds(name)
    local class = ISBaseTimedAction:derive(name)
    function class:new(actor, item, ...)
        if trace then record("engine." .. name .. ".new", actor, item, ...) end
        return ISBaseTimedAction.new(self, actor)
    end
    function class:start()
        if trace then record("engine." .. name .. ".start", self.character) end
    end
    return class
end
ISEatFoodAction = stockNeeds("ISEatFoodAction")
ISDrinkFromBottle = stockNeeds("ISDrinkFromBottle")
ISTakeWaterAction = stockNeeds("ISTakeWaterAction")
function emptyActions:contains(object)
    if trace then record("engine.actions.contains", self, object) end
    return false
end

local actorMethods = {}
local function engine(name, implementation)
    actorMethods[name] = function(actor, ...)
        if trace then record("engine." .. name, ...) end
        if implementation then return implementation(actor, ...) end
    end
end

engine("isCompanionVerticalClimbProtected", function(actor) return actor.vertical == true end)
engine("isCompanionTraversalActive", function(actor) return actor.traversing == true end)
engine("isOnBed", function(actor) return actor.inBed == true end)
engine("isSittingOnFurniture", function(actor) return actor.inChair == true end)
engine("isSitOnGround", function(actor) return actor.onGround == true end)
engine("isDead", function() return false end)
engine("getCurrentActionContextStateName", function(actor) return actor.context or "idle" end)
engine("getCurrentSquare", function() return nil end)
engine("getSitOnFurnitureObject", function() return object end)
engine("getPrimaryHandItem", function() return primary end)
engine("getSecondaryHandItem", function() return nil end)
engine("getPathFindBehavior2", function() return behavior end)
engine("getCharacterActions", function() return emptyActions end)
engine("getX", function() return 20 end)
engine("getY", function() return 30 end)
engine("getZ", function() return 0 end)
engine("isAiming", function(actor) return actor.aiming == true end)
engine("setIsAiming", function(actor, value) actor.aiming = value end)
engine("isMoving", function(actor) return actor.stuckMoving == true or actor.moving == true end)
engine("getInventory", function() return rootInventory end)
engine("getVehicle")
engine("getAttachedAnimals")
engine("isSneaking", function(actor) return actor.sneaking == true end)
engine("setSneaking", function(actor, value) actor.sneaking = value end)
engine("isTurning", function() return true end)
engine("faceLocationF", function() return true end)
engine("setCompanionTacticalMovement", function() return true end)
engine("setSitOnFurnitureObject")
engine("setMoving", function(actor, value) actor.moving = value end)
engine("setForwardDirection")
engine("MoveForward")
engine("isCompanionMovementClear", function() return true end)
engine("setRunning")
engine("setSprinting")
engine("setVariable")
engine("reportEvent")
engine("setIgnoreMovement")
engine("setBlockMovement")
engine("setCompanionAimTarget")
engine("setAimAtFloor")
engine("setCompanionFloorTarget")
engine("setCompanionFloorAttackInput")
engine("resetModelNextFrame")

local provider = {}
local directProvider = { directNative = true }
for _, name in ipairs({
    "animate", "attack", "barricade", "bashDoor", "burnBody", "buryBody",
    "chopTree", "digGrave", "dismantle", "dropBody", "equip", "ext", "fillGrave",
    "forceOpen", "grabBody", "look", "ladder", "move", "path", "reload",
    "removeBarricade", "restBed", "sawLogs", "setDowned", "sit", "throwBodyWindow",
    "unjam", "window", "fence", "sheetRope", "emote",
}) do
    local operation = name
    provider[operation] = function(self, ...)
        if trace then record("provider." .. operation, self, ...) end
        return true, "provider:" .. operation
    end
end

local vehicleService = {}
function vehicleService.board(...)
    if trace then record("vehicle.board", ...) end
    return true, "boarded", vehicle
end
function vehicleService.exit(...)
    if trace then record("vehicle.exit", ...) end
    return true, "exited", vehicle
end
local vehicleMissingOperations = {}
local vehicleFallback = { exit = vehicleService.exit }
SC.Vehicle = vehicleService

-- Supply native movement observations without a world. The real dispatcher
-- reads this in the activity admission and again in the movement tail.
SC.GameplayUtil.movementStateBlocker = function(actor)
    if trace then record("engine.movementStateBlocker", actor, actor.blocker) end
    return actor.blocker
end

local function representBody(actor)
    actor.aiming, actor.sneaking, actor.moving = false, false, false
end

local function add(id, action, options)
    options = options or {}
    local intent = { action = action }
    for key, value in pairs(options.intent or {}) do intent[key] = value end
    local actor = setmetatable({ characterActions = emptyActions }, { __index = actorMethods })
    for key, value in pairs(options.actor or {}) do actor[key] = value end
    rows[#rows + 1] = {
        id = id, actor = actor, intent = intent, mode = options.mode or "walk",
        provider = options.provider or provider, expected = options.expected,
        expectedCall = options.expectedCall, prepare = options.prepare,
        check = options.check, invalidActor = options.invalidActor,
        invalidIntent = options.invalidIntent, invalidProvider = options.invalidProvider,
    }
end

local function sortedKeys(set)
    local keys = {}
    for name in pairs(set) do keys[#keys + 1] = name end
    table.sort(keys)
    return keys
end

local function movement(name)
    add("route/" .. name, name, { intent = { dx = 1, dy = 0 },
        expected = "provider:move", expectedCall = "family.movement" })
end
local function catalog(specs)
    for _, name in ipairs(sortedKeys(specs)) do movement(name) end
end

-- Evasive routes are replayed below with their retreat target.
for _, name in ipairs(sortedKeys(A.movementActions)) do
    if name ~= "backstep" and name ~= "lateral_kite" then movement(name) end
end
for _, name in ipairs({ "backstep", "lateral_kite" }) do
    local action = name
    add("route/" .. action, action, { intent = { target = target }, expected = "provider:move",
        expectedCall = "family.movement",
        prepare = function(row) row.intent.awayFrom, row.intent.lateral = nil, nil end,
        check = function(row)
            assert(row.intent.awayFrom == target and row.intent.lateral == (action == "lateral_kite"))
            assert(A.movementActions[action] == true)
        end,
    })
end
add("case/default-movement-action", nil, { intent = { dx = 1, dy = 0 },
    expected = "provider:move", expectedCall = "family.movement" })
add("case/jog-path", "path", { mode = "jog", intent = { enginePath = true, targetSquare = square },
    expected = "provider:path", expectedCall = "family.movement(@actor,run,@intent,@provider)" })
add("case/sneak", "move", { mode = "sneak", intent = { dx = 0, dy = 1 },
    expected = "provider:move", expectedCall = "family.movement(@actor,sneak,@intent,@provider)" })
add("case/direct-native-movement", "move", { provider = directProvider,
    intent = { dx = 1, dy = 0, continuousFollow = true }, expected = "moving",
    expectedCall = "engine.MoveForward" })
add("case/unknown-action-with-vector", "custom_action", { intent = { dx = 1, dy = 0 },
    expected = "provider:move", expectedCall = "family.movement" })

for _, name in ipairs({ "equip_weapon", "equip" }) do
    add("route/" .. name, name, { intent = { item = primary },
        expected = "provider:equip", expectedCall = "provider.equip" })
end
for _, name in ipairs({ "reload", "unjam", "attack_firearm", "attack_melee", "shove", "stomp" }) do
    add("route/" .. name, name, { intent = { weapon = primary, target = target },
        expected = "provider:" .. (name == "reload" and "reload" or name == "unjam" and "unjam" or "attack"),
        expectedCall = "family.combat(@actor," .. name .. ",@intent,@provider)" })
end
local function traversal(set, family)
    for _, name in ipairs(sortedKeys(set)) do
        add("route/" .. name, name, { intent = { object = object, direction = "north", ladderLink = ladder },
            expected = "provider:" .. family,
            expectedCall = "family." .. family .. "(@actor," .. name .. ",@intent,@provider)" })
    end
end
traversal(A.windowActions, "window")
traversal(A.fenceActions, "fence")
traversal(A.ropeActions, "sheetRope")
traversal(A.ladderActions, "ladder")

for _, spec in ipairs({ { "board_vehicle", "boarded", "board" }, { "exit_vehicle", "exited", "exit" } }) do
    add("route/" .. spec[1], spec[1], { intent = { vehicle = vehicle, seat = 2 }, expected = spec[2],
        expectedCall = "vehicle." .. spec[3] .. "(@actor,@vehicle,2,@intent)" })
end
add("case/no-vehicle-adapter", "board_vehicle", { expected = "vehicle persistence adapter is unavailable",
    prepare = function() SC.Vehicle = nil end })
add("case/no-vehicle-operation", "exit_vehicle", { expected = "vehicle operation is unavailable",
    prepare = function() SC.Vehicle = vehicleMissingOperations end })
add("case/board-fallback-to-exit", "board_vehicle", {
    intent = { vehicle = vehicle, seat = 0 }, expected = "vehicle operation is unavailable",
    prepare = function() SC.Vehicle = vehicleFallback end })
add("route/downed", "downed", { expected = "provider:setDowned",
    expectedCall = "family.setDowned(@actor,true,@provider)" })
add("route/recover_from_downed", "recover_from_downed", { expected = "provider:setDowned",
    expectedCall = "family.setDowned(@actor,false,@provider)" })

add("route/sit_ground", "sit_ground", { expected = "ground_sit_requested",
    expectedCall = "engine.reportEvent(EventSitOnGround)" })
add("route/stand_ground", "stand_ground", { actor = { onGround = true },
    expected = "ground_stand_requested", expectedCall = "engine.setVariable(forceGetUp,true)" })
for _, spec in ipairs({ { "sit", "sit" }, { "rest_bed", "restBed" } }) do
    add("route/" .. spec[1], spec[1], { intent = { object = object },
        expected = "provider:" .. spec[2], expectedCall = "provider." .. spec[2] })
    add("case/" .. spec[1] .. "-without-object", spec[1], {
        expected = "unsupported actor intent: " .. spec[1] })
    add("case/" .. spec[1] .. "-without-object-with-vector", spec[1], { intent = { dx = 1, dy = 0 },
        expected = "provider:move", expectedCall = "family.movement" })
end

for _, spec in ipairs({
    { "barricade", "barricade", { object = object } },
    { "remove_barricade", "removeBarricade", { object = object } },
    { "dismantle", "dismantle", { object = object } },
    { "chop_tree", "chopTree", { tree = object } },
    { "bash_door", "bashDoor", { door = door } },
    { "force_open", "forceOpen", { object = object, tool = primary, validate = function() return true end } },
    { "saw_logs", "sawLogs", { log = log, saw = saw } },
    { "dig_grave", "digGrave", { square = square } },
    { "bury_body", "buryBody", { grave = grave, bodySquare = square } },
    { "fill_grave", "fillGrave", { grave = grave } },
    { "grab_body", "grabBody", { body = corpse } },
    { "drop_body", "dropBody", { targetSquare = square } },
    { "throw_body_window", "throwBodyWindow", { window = object } },
    { "burn_body", "burnBody", { body = corpse, lighter = lighter, petrol = petrol } },
}) do
    add("route/" .. spec[1], spec[1], { intent = spec[3], expected = "provider:" .. spec[2],
        expectedCall = "family.work(@actor," .. spec[1] .. ",@intent,@provider)" })
end

local function resetNeeds(row)
    A.activeNeeds[row.actor] = nil
    local queue = ISTimedActionQueue.getTimedActionQueue(row.actor)
    queue.current = nil
    queue.queue[1] = nil
end
for _, spec in ipairs({
    { "eat_food", "eat", { item = item } },
    { "drink_item", "drink", { item = item } },
    { "drink_source", "drink", { object = object } },
    { "refill_drinking_water", "refill", { item = item, object = object } },
}) do
    add("route/" .. spec[1], spec[1], { intent = spec[3], provider = directProvider, prepare = resetNeeds,
        expected = spec[2] .. "_timed_action_started",
        expectedCall = "family.work(@actor," .. spec[1] .. ",@intent,@direct)" })
end
for _, name in ipairs(sortedKeys(A.visualActionSpecs)) do
    -- The frozen matrix covers the stock action set.
    if not A.visualActionSpecs[name].apiPose then
        add("route/" .. name, name, { expected = "provider:animate",
            expectedCall = "provider.animate(@provider,@actor," .. name .. ",@intent)" })
    end
end
add("route/hand_signal", "hand_signal", { intent = { emote = "salute" }, expected = "provider:emote",
    expectedCall = "provider.emote(@provider,@actor,salutecasual,@intent)" })
add("route/ext_gesture", "ext_gesture", { intent = { ext = "Cough" }, expected = "provider:ext",
    expectedCall = "provider.ext(@provider,@actor,Cough,@intent)" })
add("route/ready_weapon", "ready_weapon", { intent = { target = target }, expected = "weapon_ready",
    expectedCall = "engine.setIsAiming(true)" })
add("route/lower_weapon", "lower_weapon", { expected = "weapon_lowered",
    expectedCall = "engine.setIsAiming(false)" })
add("route/room_sweep", "room_sweep", { expected = "provider:look", expectedCall = "family.roomSweep" })

for _, spec in ipairs({
    { "face_alert", "alert_facing_started" }, { "rear_scan", "rear_scan_started" },
    { "rear_guard_watch", "rear_guard_watch_started" }, { "face_formation", "formation_facing_restored" },
    { "face_conversation", "conversation_facing_started" },
}) do
    add("route/" .. spec[1], spec[1], { intent = { targetPosition = target }, provider = directProvider,
        expected = spec[2], expectedCall = "family.faceTarget(@actor,@intent,@direct," .. spec[2] .. ")" })
end
add("route/conversation_pose", "conversation_pose", { intent = { emote = "yes" },
    expected = "conversation_pose_started", expectedCall = "family.conversationPose" })
add("route/copy_player_posture", "copy_player_posture", { intent = { sneaking = true },
    expected = "copy_posture_crouched", expectedCall = "family.syncPlayerPosture" })

local invalidArgs = "actor, intent, and provider are required"
add("gate/no-actor", "move", { invalidActor = true, expected = invalidArgs })
add("gate/no-intent", "move", { invalidIntent = true, expected = invalidArgs })
add("gate/bad-provider", "move", { invalidProvider = true, expected = invalidArgs })
add("gate/unknown-mode", "move", { mode = "fly", expected = "unsupported movement mode: fly" })
add("gate/length", string.rep("x", SC.Config.get("maxIntentLength") + 1), {
    expected = "intent action is too long" })
add("gate/protected-climb", "move", { actor = { vertical = true }, expected = "native_climb_in_progress" })
add("gate/protected-climb-downed-exemption", "downed", { actor = { vertical = true },
    expected = "provider:setDowned", expectedCall = "family.setDowned" })
add("gate/protected-climb-rope-delegate", "climb_sheet_rope", { actor = { vertical = true },
    expectedCall = "family.sheetRope" })
add("gate/protected-climb-ladder-delegate", "climb_ladder", { actor = { vertical = true },
    expectedCall = "family.ladder" })
add("gate/unsupported", "unknown", { expected = "unsupported actor intent: unknown" })
add("gate/movement-state", "move", { actor = { blocker = "furniture_state" },
    expected = "actor_state_busy:furniture_state" })
local function pacing(row)
    Actions.beginPacing(row.actor, "fixture", { minimumMs = 2000, maximumMs = 2000, commandSerial = 7 })
end
add("gate/pacing-blocks", "move", { prepare = pacing, expected = "action_pacing:fixture",
    check = function(row) assert(Actions.pacingStatus(row.actor)) end })
add("gate/pacing-urgent-cancellation", "move", { prepare = pacing, expected = "provider:move",
    intent = { urgent = true, dx = 1, dy = 0 },
    check = function(row) assert(not Actions.pacingStatus(row.actor)) end })
add("gate/pacing-observation", "move", { prepare = pacing, expected = "provider:move",
    intent = { pacingObservation = true, dx = 1, dy = 0 },
    check = function(row) assert(Actions.pacingStatus(row.actor)) end })

local oldClock = SC_TEST_CLOCK - SC.Config.get("visualEffectClaimMs")
local function visual(row, phase, at)
    local timed = { scCompleted = phase == "completed", scStopped = phase == "stopped" }
    A.activeVisual[row.actor] = { actionName = "repair", timedAction = timed,
        startedAt = at or SC_TEST_CLOCK, completedAt = at }
    local queue = ISTimedActionQueue.getTimedActionQueue(row.actor)
    queue.current = phase == "active" and timed or nil
end
local function visualActive(row) visual(row, "active") end
local function visualPending(row) visual(row, "completed", SC_TEST_CLOCK) end
local function visualExpired(row) visual(row, "completed", oldClock) end
add("gate/activity-visual-active", "move", { prepare = visualActive, expected = "visual_action_active:repair" })
add("gate/activity-visual-pending", "move", { prepare = visualPending, expected = "visual_effect_pending:repair" })
add("gate/activity-visual-grace-expired", "move", { prepare = visualExpired,
    intent = { dx = 1, dy = 0 }, expected = "provider:move",
    check = function(row) assert(A.activeVisual[row.actor] == nil) end })
add("gate/activity-continues", "repair", { prepare = visualActive, expected = "activity_continues:repair" })
add("gate/activity-native-vanilla", "move", { actor = { blocker = "unfinished_action" },
    expected = "actor_state_busy:unfinished_action" })
add("gate/activity-native-urgent-refused", "move", { actor = { blocker = "unfinished_action" },
    intent = { urgent = true }, expected = "unowned_native_action_active" })
add("gate/activity-visual-urgent-interrupt", "move", { prepare = visualActive,
    intent = { urgent = true, dx = 1, dy = 0 }, expected = "provider:move",
    check = function(row) assert(A.activeVisual[row.actor] == nil) end })

local function seededOwner(records, row, values, active)
    local stock = { character = row.actor }
    local queue = ISTimedActionQueue.getTimedActionQueue(row.actor)
    queue.current = active and stock or nil
    records[row.actor] = values
    values.timedAction, values.startedAt = stock, SC_TEST_CLOCK
end
local function owner(name, operation, records, values, active)
    add("gate/activity-" .. name, "move", {
        expected = "activity_" .. (active and "active" or "result_pending") .. ":" .. name .. ":" .. operation,
        prepare = function(row) seededOwner(records, row, values, active) end })
end
owner("downtime", "sit", A.activeFurnitureActions, {}, true)
owner("weapon_equip", "equip_weapon", C.SCNativeCombatActions.equip.records, {}, true)
owner("first_aid", "bandage", C.SCNativeMedicalActions.firstAid.records, { operation = "bandage" }, false)
owner("smoke", "smoke", C.SCNativeHabitActions.smoke.records, { active = true }, true)
owner("drink_habit", "drink_habit", C.SCNativeHabitActions.drink.records, { active = true }, true)
owner("needs", "eat", A.activeNeeds, { kind = "eat" }, true)
owner("crisis", "drink_bleach", A.activeFinal, { outcome = "bleach" }, true)
owner("work", "barricade", A.activeWork, { kind = "barricade" }, true)
owner("camp_fire_action", "cook_over_fire", C.SCNativeFireActions.records,
    { spec = { action = "cook_over_fire" } }, true)
owner("fishing_net", "fishing_net_setting", C.SCNativeFishingNets.records, { operation = "place" }, true)
add("gate/activity-workout", "move", {
    prepare = function(row) C.SCNativeWorkout.sessions[row.actor] = {} end,
    expected = "activity_active:workout:workout" })
add("gate/activity-traversal", "move", { actor = { traversing = true },
    prepare = function(row)
        C.SCNativeTraversalActions.pending[row.actor] = {
            action = "climb_fence", phase = "active", startedAt = SC_TEST_CLOCK,
            finishDeadline = SC_TEST_CLOCK + 10000,
        }
    end,
    expected = "activity_active:traversal:climb_fence" })

local function service(row)
    local native = { Type = "ISReloadWeaponAction", character = row.actor, gun = primary,
        stopOnWalk = false, stopOnRun = true }
    ISTimedActionQueue.getTimedActionQueue(row.actor).current = native
    row.intent.firearmService = native
    row.intent.awayFrom, row.intent.lateral = nil, nil
end
add("gate/native-service-walk-exception", "backstep", { prepare = service,
    actor = { blocker = "unfinished_action" }, intent = { weapon = primary, target = target },
    expected = "provider:move", expectedCall = "family.movement" })
add("gate/native-service-run-refused", "backstep", { prepare = service, mode = "run",
    actor = { blocker = "unfinished_action" }, intent = { weapon = primary, target = target },
    expected = "actor_state_busy:reload" })

-- The defense-in-depth visual read occurs after the activity observation.
-- Supply a changed observation across that boundary to reach each second-read
-- branch without replacing the gate or changing the facade's implementation.
local originalActivity = Actions.activityStatus
local originalCancelVisual = Actions.cancelVisual
local function changedVisual(row, phase, at, refuse)
    Actions.activityStatus = function(actor)
        local previous, owner, name, started = originalActivity(actor)
        assert(previous == "none")
        visual(row, phase, at)
        return previous, owner, name, started
    end
    A.activeVisual[row.actor] = nil
    ISTimedActionQueue.getTimedActionQueue(row.actor).current = nil
    if refuse then
        Actions.cancelVisual = function(actor, reason)
            if trace then record("fixture.cancelVisualRefused", actor, reason) end
            return false, "fixture-visual-cancel-refused"
        end
    end
end
local function race(phase, at, refuse)
    return function(row) changedVisual(row, phase, at, refuse) end
end
add("gate/second-visual-active", "move", { prepare = race("active"),
    expected = "visual_action_active:repair" })
add("gate/second-visual-cancellation-refused", "move", { prepare = race("active", nil, true),
    intent = { urgent = true }, expected = "fixture-visual-cancel-refused" })
add("gate/second-visual-urgent-interrupt", "move", { prepare = race("active"),
    intent = { urgent = true, dx = 1, dy = 0 }, expected = "provider:move" })
add("gate/second-visual-grace", "move", { prepare = race("completed", SC_TEST_CLOCK),
    expected = "visual_effect_pending:repair" })
add("gate/second-visual-expired", "move", { prepare = race("completed", oldClock),
    intent = { dx = 1, dy = 0 }, expected = "provider:move" })
add("gate/second-visual-stopped", "move", { prepare = race("stopped"),
    intent = { dx = 1, dy = 0 }, expected = "provider:move" })

add("gate/furniture-before-ground-sit", "sit_ground", { actor = { inChair = true },
    expected = "standing_from_furniture" })
add("gate/ground-before-furniture-sit", "sit", {
    actor = { onGround = true }, intent = { object = object }, expected = "standing_from_ground" })
add("gate/ground-before-furniture-sit-stand-refused", "sit", {
    actor = { onGround = true, setVariable = false }, intent = { object = object },
    expected = "method unavailable: setVariable" })
add("gate/ground-before-movement", "move", { actor = { onGround = true }, expected = "standing_from_ground" })
add("gate/furniture-before-movement", "move", { actor = { inChair = true },
    expected = "standing_from_furniture" })
add("gate/bed-before-movement", "move", { actor = { inBed = true },
    expected = "standing_from_bed" })
for _, name in ipairs({ "read", "repair", "craft_supply", "ext_gesture", "write_diary", "computer_use" }) do
    add("gate/seated-exemption-" .. name, name, { actor = { inChair = true }, intent = { ext = "Cough" },
        expected = name == "ext_gesture" and "provider:ext" or "provider:animate" })
end
add("gate/ready-weapon-cannot-stop", "ready_weapon", { actor = { stuckMoving = true },
    expected = "native_combat_stop_failed" })

local function reset(row)
    SC.Vehicle = vehicleService
    Actions.activityStatus = originalActivity
    Actions.cancelVisual = originalCancelVisual
    representBody(row.actor)
    A.activeGroundActions[row.actor] = nil
    A.leavingFurniture[row.actor] = nil
    A.BedExit.pending[row.actor] = nil
    if row.prepare then row.prepare(row) end
end
local function enter(row)
    local actor = not row.invalidActor and row.actor or nil
    local intent = not row.invalidIntent and row.intent or nil
    local backend = not row.invalidProvider and row.provider or "invalid"
    return Actions.dispatch(actor, row.mode, intent, backend)
end

local iterations = SC_NATIVE_BENCHMARK_ITERATIONS
local accepted = 0
for _ = 1, iterations or 0 do
    for _, row in ipairs(rows) do
        reset(row)
        if enter(row) then accepted = accepted + 1 end
    end
end

-- Observe real handler entry before forwarding it to the same native family.
local function observe(module, member, tag)
    local original = assert(module[member], member)
    module[member] = function(...)
        record(tag, ...)
        return original(...)
    end
end
observe(SC.NativeCombatActions, "handles", "predicate.combat")
observe(SC.NativeCombatActions, "dispatch", "family.combat")
observe(SC.NativeWorkActions, "handles", "predicate.work")
observe(SC.NativeWorkActions, "dispatch", "family.work")
observe(SC.NativeMovementActions, "dispatch", "family.movement")
for _, name in ipairs({ "window", "fence", "sheetRope", "ladder", "setDowned" }) do
    observe(SC.NativeTraversalActions, name, "family." .. name)
end
for _, name in ipairs({ "handSignal", "extGesture", "roomSweep", "faceTarget", "conversationPose", "syncPlayerPosture" }) do
    observe(SC.NativeVisualActions, name, "family." .. name)
end

local lines, recordedAccepted = {}, 0
for _, row in ipairs(rows) do
    reset(row)
    names = { [row.actor] = "@actor", [row.intent] = "@intent",
        [provider] = "@provider", [directProvider] = "@direct", [target] = "@target",
        [square] = "@square", [object] = "@object", [vehicle] = "@vehicle",
        [primary] = "@weapon", [behavior] = "@path", [emptyActions] = "@actions",
        [rootInventory] = "@inventory", [item] = "@item", [door] = "@door", [log] = "@log",
        [saw] = "@saw", [grave] = "@grave", [corpse] = "@corpse", [lighter] = "@lighter",
        [petrol] = "@petrol", [ladder] = "@ladder", [bottom] = "@bottom", [top] = "@top" }
    trace = {}
    local values = SC.Call.pack(enter(row))
    if values[1] then recordedAccepted = recordedAccepted + 1 end
    local outputs = {}
    for index = 1, values.n do outputs[index] = label(values[index]) end
    local steps = table.concat(trace, ">")
    trace = nil
    if row.expected then assert(values[2] == row.expected, row.id .. " gave " .. tostring(values[2])) end
    if row.expectedCall then
        assert(string.find(steps, row.expectedCall, 1, true), row.id .. " did not reach " .. row.expectedCall)
    end
    if row.check then row.check(row) end
    lines[#lines + 1] = row.id .. " -> " .. table.concat(outputs, ",") .. " |" .. (steps ~= "" and " " .. steps or "")
end
if iterations then assert(accepted == recordedAccepted * iterations, "changed dispatch loop result") end
SC_TEST_GOLDEN = table.concat(lines, "\n")
SC_TEST_REPORT = "NATIVE_DISPATCH_MATRIX rows=" .. #lines
    .. " n=" .. (iterations or 0) .. " accepted=" .. recordedAccepted
