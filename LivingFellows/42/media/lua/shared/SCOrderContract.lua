-- SPDX-License-Identifier: MIT
-- Stock order metadata. Native payload rules and command transactions are
-- enforced by their existing apply adapters. Placement names describe the
-- current surfaces and have no bearing on registration or apply order.
local SC = LivingFellows
local Contract = {}
local orderSpecs = {
    bandage = { rank = 1, group = "none", conversation = false,
        payload = "Ignored. Player, medical preflight and exact bandage checked at apply.", placements = { "person.care", "loadout.bandage" } },
    send_away = { rank = 2, group = "none", conversation = false,
        payload = "Ignored. Only an unrecruited household refugee can use this route.", placements = { "talk.social" } },
    follow = { rank = 3, group = "atomic", conversation = false,
        payload = "Ignored. A current HomeTrip can handle the request first.", placements = { "body.follow", "person.follow", "orders.main", "squad.group", "signal" } },
    assign_follow_car = { rank = 4, group = "none", conversation = false,
        payload = "Table vehicle. Native selected car, no implicit fallback. Actor within 35 and player within 30.", placements = { "vehicle.convoy" } },
    cancel_follow_car = { rank = 5, group = "none", conversation = false,
        payload = "Ignored. Requires an existing convoy car identity.", placements = { "vehicle.convoy" } },
    cautious_follow = { rank = 6, group = "none", conversation = false,
        payload = "Ignored. Follow, sneak and scavenging.", placements = { "signal" } },
    stay = { rank = 7, group = "atomic", conversation = false,
        payload = "Ignored. Camp duty may own the transition when in camp.", placements = { "body.stay", "person.stay", "orders.main", "squad.group", "signal" } },
    guard = { rank = 8, group = "atomic", conversation = false,
        payload = "Optional table square or target. Use the loaded anchor and exact post if found.", placements = { "person.target", "orders.main", "squad.group" } },
    base_duty = { rank = 9, group = "none", conversation = false,
        payload = "Ignored. Active camp and resident eligibility checked at apply.", placements = {} },
    set_base_role = { rank = 10, group = "none", conversation = false,
        payload = "Role ID or table role. Role must be a stock SCCampJobs role.", placements = { "orders.base_role", "base.role" } },
    cook_meal = { rank = 11, group = "none", conversation = false,
        payload = "Ignored. Native Chef meal eligibility checked at apply.", placements = { "person.tasks" } },
    regroup = { rank = 12, group = "atomic", conversation = false,
        payload = "Ignored. A current HomeTrip can handle the request first.", placements = { "person.regroup", "orders.regroup", "squad.group", "signal" } },
    retreat = { rank = 13, group = "atomic", conversation = false,
        payload = "Ignored.", placements = { "body.retreat", "person.retreat", "orders.retreat", "squad.group", "signal" } },
    set_follow_distance = { rank = 14, group = "atomic", conversation = false,
        payload = "Number-coercible scalar or table distance. Allowed: 1, 2, 3, 5, 8.", placements = { "orders.movement" } },
    set_scavenge = { rank = 15, group = "atomic", conversation = false,
        payload = "Boolean or table enabled. False is valid.", placements = { "orders.work" } },
    set_allow_overload = { rank = 16, group = "atomic", conversation = false,
        payload = "Boolean or table enabled. False is valid.", placements = { "loadout.carry" } },
    set_ride_with_player = { rank = 17, group = "atomic", conversation = false,
        payload = "Boolean or table enabled. False is valid.", placements = { "loadout.vehicle" } },
    set_work_mode = { rank = 18, group = "atomic", conversation = false,
        payload = "String or table mode. Allowed: auto, idle, craft. Build is internal.", placements = {} },
    set_move_mode = { rank = 19, group = "atomic", conversation = false,
        payload = "String or table mode. Allowed: copy, walk, sneak, jog.", placements = { "orders.movement" } },
    set_combat_doctrine = { rank = 20, group = "atomic", conversation = false,
        payload = "String or table doctrine/mode. Allowed: stealth, close_defense, ranged_support, weapons_free.", placements = { "orders.combat" } },
    set_weapon_priority = { rank = 21, group = "atomic", conversation = false,
        payload = "String or table priority. Allowed: best, melee, firearm, quiet.", placements = { "loadout.weapon" } },
    set_hold_fire = { rank = 22, group = "atomic", conversation = false,
        payload = "Boolean or table enabled. False is valid.", placements = { "orders.combat" } },
    hold_fire = { rank = 23, group = "atomic", conversation = false,
        payload = "Ignored.", placements = { "signal" } },
    fire_at_will = { rank = 24, group = "atomic", conversation = false,
        payload = "Ignored.", placements = { "signal" } },
    designate_target = { rank = 25, group = "none", conversation = false,
        payload = "Native zombie or table target/actor. Live same-floor target within configured peek range. Refused under Hold Fire.", placements = { "person.target" } },
    avoid_target = { rank = 26, group = "none", conversation = false,
        payload = "Native zombie or table target/actor. Live same-floor target within configured peek range.", placements = { "person.target" } },
    assign_objective = { rank = 27, group = "none", conversation = false,
        payload = "String or table kind. A stock SCObjectives assignment kind.", placements = { "person.tasks" } },
    move_to = { rank = 28, group = "none", conversation = false,
        payload = "Native target or coordinates, optionally under square/target/object. Loaded free square.", placements = { "ground.move", "person.target" } },
    open_door = { rank = 29, group = "none", conversation = false,
        payload = "Native object or table object/door. Direct at 1.75 tiles, then exact approach.", placements = { "ground.priority", "person.target" } },
    close_door = { rank = 30, group = "none", conversation = false,
        payload = "Native object or table object/door. Direct at 1.75 tiles, then exact approach.", placements = { "ground.priority", "person.target" } },
    finish_interaction = { rank = 31, group = "none", conversation = false,
        payload = "Ignored. Requires the existing stored interaction.", placements = {} },
    check_room = { rank = 32, group = "none", conversation = false,
        payload = "Native target or coordinates, optionally under square/target/object. Loaded room on actor floor.", placements = { "ground.priority", "person.target" } },
    finish_room_check = { rank = 33, group = "none", conversation = false,
        payload = "Ignored. Keeps existing completion fallback.", placements = {} },
    barricade = { rank = 34, group = "none", conversation = false,
        payload = "Native object or table object/barricadeSide/baseJobId. Loaded and eligible. Side same/opposite or native side.", placements = { "ground.priority", "person.target" } },
    remove_barricade = { rank = 35, group = "none", conversation = false,
        payload = "Native object or table object/barricadeSide. Loaded and already barricaded.", placements = { "ground.priority", "person.target" } },
    force_open = { rank = 36, group = "none", conversation = false,
        payload = "Native object or table object. Loaded and eligible. Expedition path requires its exact proof.", placements = { "ground.force", "person.target" } },
    dismantle = { rank = 37, group = "none", conversation = false,
        payload = "Native object or table object. Loaded and dismantlable IsoThumpable.", placements = { "ground.priority", "person.target" } },
    finish_work = { rank = 38, group = "none", conversation = false,
        payload = "Optional table reason. Verified targeted work and camp receipt checked at apply.", placements = {} },
    board_vehicle = { rank = 39, group = "vehicle", conversation = false,
        payload = "Native car or table vehicle/seat. Player car fallback. Seat validated by stock vehicle adapter.", placements = {} },
    hotwire_vehicle = { rank = 40, group = "none", conversation = false,
        payload = "Table vehicle. No raw or default car. Native skills and stationary driver access checked.", placements = { "vehicle.hotwire" } },
    exit_vehicle = { rank = 41, group = "vehicle", conversation = false,
        payload = "Native car or table vehicle/seat. Actor car fallback and stationary guard.", placements = { "person.exit_vehicle", "loadout.vehicle" } },
    open_inventory = { rank = 42, group = "none", conversation = false,
        payload = "Ignored. Existing inventory UI availability.", placements = { "person.inventory", "loadout.inventory" } },
    open_health = { rank = 43, group = "none", conversation = false,
        payload = "Ignored. Existing health UI availability.", placements = { "person.health", "loadout.health" } },
    emote = { rank = 44, group = "none", conversation = false,
        payload = "String or table emote. Allowed keys in SCRelationship.", placements = {} },
    recruit = { rank = 45, group = "none", conversation = true,
        payload = "Ignored. Existing recruitment eligibility and lifecycle.", placements = { "talk.social" } },
    dismiss = { rank = 46, group = "none", conversation = true,
        payload = "Ignored. Existing cleanup and accepted native leave walk or faction return.", placements = { "person.personal", "squad.membership" } },
    set_group = { rank = 47, group = "none", conversation = false,
        payload = "Nonempty string or table group. Empty or nil clears. No command-side length or enum cap.", placements = { "squad.assignment" } },
}
local ids, count = {}, 0
for id, entry in pairs(orderSpecs) do
    assert(ids[entry.rank] == nil, "duplicate stock order rank " .. tostring(entry.rank))
    ids[entry.rank], count = id, count + 1
end
for rank = 1, count do assert(ids[rank] ~= nil, "missing stock order rank " .. rank) end

function Contract.checkHandlers(handlers)
    for _, id in ipairs(ids) do
        assert(type(handlers[id]) == "function", "missing stock order apply: " .. id)
    end
    for id in pairs(handlers) do
        assert(orderSpecs[id] ~= nil, "unlisted stock order apply: " .. tostring(id))
    end
end

function Contract.count() return count end
function Contract.idAt(rank) return ids[rank] end

function Contract.rank(id)
    local entry = orderSpecs[id]
    return entry and entry.rank or nil
end

function Contract.group(id)
    local entry = orderSpecs[id]
    return entry and entry.group or "none"
end

function Contract.inConversation(id)
    local entry = orderSpecs[id]
    return entry ~= nil and entry.conversation
end

function Contract.describe(id)
    local entry = orderSpecs[id]
    if not entry then return nil end
    local placements = {}
    for index, slot in ipairs(entry.placements) do placements[index] = slot end
    return { id = id, rank = entry.rank, group = entry.group, conversation = entry.conversation,
        payload = entry.payload, placements = placements }
end

SC.OrderContract = Contract
return Contract
