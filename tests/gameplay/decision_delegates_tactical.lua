-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local observe = assert(SC_TEST_DECISION_DELEGATE_CASE)

local function point(x, y, z)
    return { x = x, y = y, z = z or 0 }
end

local function tactical(name, order, arrange)
    observe("tactical", name, function(c)
        c.commands.order = order
        SC.StairCombat, SC.GuardPost = nil, nil
        c:set("Commands.issue", true)
        if arrange then arrange(c) end
    end)
end

tactical("movement_target_missing", "move_to")
tactical("room_target_missing", "check_room")
tactical("interaction_target_missing", "interact")
tactical("unhandled_order", "follow")
tactical("work_delegates", "work")
tactical("stay_at_anchor", "stay")
tactical("stay_stop_refused", "stay", function(c)
    c:set("GameplayUtil.stop", false)
end)

local function shelter(name, arrange)
    tactical("shelter_" .. name, "stay", function(c)
        c.commands.handoverShelter = true
        c:set("HandoverRescue.navigationResult")
        arrange(c)
    end)
end

shelter("unknown_point", function(c) c.commands.anchor = { x = 2, y = 1 } end)
shelter("unloaded", function(c)
    c.commands.anchor = point(3, 4, 1)
    c:set("GameplayUtil.loadedSquare")
end)
shelter("reachable", function(c)
    c.commands.anchor = point(3, 4)
    c:set("Navigation.request", true, "fixture_shelter_walk")
end)
shelter("route_refused", function(c)
    c.commands.anchor = point(3, 4)
    c:set("Navigation.request", false, "fixture_shelter_blocked")
end)
shelter("navigation_missing", function(c)
    c.commands.anchor = point(3, 4)
    SC.Navigation = nil
end)

tactical("stair_combat_handles_stay", "stay", function(c)
    c:set("StairCombat.hold", true, "fixture_stair_combat")
end)
tactical("stair_combat_refuses_guard", "guard", function(c)
    c:set("StairCombat.hold", false, "fixture_stair_combat_pending")
end)
tactical("stair_combat_yields_to_stay", "stay", function(c)
    c:set("StairCombat.hold")
end)

local function guardPost(name, withdrawn, released)
    tactical("guard_post_" .. name, "guard", function(c)
        c.state.guardPatrolTarget = point(1, 1)
        c:set("GuardPost.forActor", { withdrawn = withdrawn, square = point(2, 1) })
        c:set("GuardPost.release", released)
        c:set("GuardPost.move", true, "fixture_guard_post")
    end)
end

guardPost("moves", false, false)
guardPost("withdraws", true, true)
guardPost("keeps_post_on_refused_release", true, false)

for _, order in ipairs({ "stay", "guard" }) do
    tactical(order .. "_returns_to_post", order, function(c)
        c.commands.anchor = point(8, 1)
        c.state.guardPatrolTarget = point(4, 0)
        c:set("Positioning.resolveMoveMode", "sneak")
        c:set("Navigation.request", true, "fixture_return_post")
    end)
end
tactical("return_to_post_without_navigation", "stay", function(c)
    c.commands.anchor = point(8, 1)
    c:omit("Navigation.request")
end)

local function patrol(name, arrange)
    tactical("patrol_" .. name, "guard", function(c)
        c.commands.anchor = point(0, 0)
        c:spy("GameplayUtil.gridSquare", point)
        c:set("Navigation.standingSquareClear", true)
        c:set("Navigation.request", true, "fixture_patrol_route")
        arrange(c)
    end)
end

for _, offset in ipairs({ -1, 0, 1 }) do
    patrol("deadline_" .. tostring(offset), function(c)
        c.state.guardPatrolDue = c.current + offset
        c.state.guardPatrolIndex = 0
    end)
end
patrol("rejects_all_offsets_in_order", function(c)
    c.state.guardPatrolIndex = 5
    SC.Config._setForTests("guardPatrolIntervalMs", 32009)
    c:set("Navigation.standingSquareClear", false)
end)
patrol("uses_next_clear_offset", function(c)
    c.state.guardPatrolIndex = 7
    c:spy("Navigation.standingSquareClear", function(_, candidate)
        return candidate.x == 0 and candidate.y == 4
    end)
end)
patrol("missing_square_does_not_stop_search", function(c)
    c.state.guardPatrolIndex = 0
    c:spy("GameplayUtil.gridSquare", function(x, y, z)
        if x ~= 4 then return point(x, y, z) end
    end)
end)
patrol("blocked_saved_target", function(c)
    c.state.guardPatrolTarget = point(3, 0)
    c:spy("Navigation.standingSquareClear", function(_, candidate) return candidate.x ~= 3 end)
end)
patrol("unloaded_saved_target", function(c)
    c.state.guardPatrolTarget = point(3, 0)
    c:spy("GameplayUtil.loadedSquare", function(square)
        if square.x ~= 3 then return square end
    end)
end)
patrol("resumes_saved_target_before_deadline", function(c)
    c.state.guardPatrolTarget = point(3, 0)
    c.state.guardPatrolDue = c.current + 100
end)
patrol("saved_target_without_navigation", function(c)
    c.state.guardPatrolTarget = point(3, 0)
    c:omit("Navigation.request")
end)
patrol("target_arrived", function(c)
    c.state.guardPatrolTarget = point(0.8, 0)
    SC.Config._setForTests("guardPatrolIntervalMs", 32009)
end)
patrol("target_arrived_stop_refused", function(c)
    c.state.guardPatrolTarget = point(0.8, 0)
    c:set("GameplayUtil.stop", false)
end)
patrol("no_offset_stop_refused", function(c)
    c:set("Navigation.standingSquareClear", false)
    c:set("GameplayUtil.stop", false)
end)

local function orderedMove(name, arrange)
    tactical("move_" .. name, "move_to", function(c)
        c.commands.tacticalTarget = point(7, 1)
        c:set("Expedition.routeWaypointFor")
        c:set("Navigation.request", true, "fixture_moving")
        arrange(c)
    end)
end

orderedMove("target_unloaded", function(c) c:set("GameplayUtil.loadedSquare") end)
orderedMove("navigation_unavailable", function(c) c:omit("Navigation.request") end)
-- Add-on moves read which move order arrived; a walking move records nothing.
local walking
orderedMove("walking", function(c)
    c.commands.moveMode = "run"
    c.commands.commandSerial = 40
    walking = c
end)
assert(SC.Decision.arrivedMoveSerial(walking.actor) == nil, "a move still walking records no arrival")
orderedMove("site_entry_without_navigation", function(c)
    c.commands.expeditionEntryTargets = { point(7, 0), point(7, 1) }
    c:omit("Navigation.requestAny")
end)
for _, mode in ipairs({ "interior", "exterior", "no_portal" }) do
    orderedMove("site_entry_" .. mode, function(c)
        c.commands.expeditionEntryTargets = { point(7, 0), point(7, 1) }
        c.commands.expeditionEntryPortal = mode ~= "no_portal"
        if mode == "interior" then c.commands.expeditionEntryFrom = point(6, 1) end
        c:set("Navigation.requestAny", mode ~= "interior", "fixture_entry_result")
        c:set("Expedition.noteEntryBlocked")
    end)
end
orderedMove("stalled_return_receipt_rejected", function(c)
    c.commands.expeditionMember = true
    c.commands.expeditionTravelCombat = true
    c.commands.doorBashAsLastResort = true
    c:set("Expedition.stalledReturnReceiptFor", { id = "return-receipt", shelterPause = 2 })
    c:set("Expedition.rejectStalledReturnReceipt")
    c:set("Navigation.request", false, "fixture_return_blocked")
end)
orderedMove("home_approach", function(c)
    c.commands.expeditionMember = true
    c.commands.expeditionHomeApproach = true
end)
orderedMove("rally_arrives_without_transition", function(c)
    c.commands.expeditionCampRally = true
    c:set("Navigation.request", true, "arrived")
end)
orderedMove("route_waypoint_arrives", function(c)
    c:set("Navigation.request", true, "arrived")
    c:set("Expedition.routeWaypointFor", { index = 1, tile = point(7, 1) })
    c:set("Expedition.noteRouteWaypointArrived")
end)
orderedMove("arrives_on_current_square", function(c)
    c.actor.square = point(7, 1)
end)

local transitions = {
    -- The real Stay order bumps the live serial in place.
    accepted = function(c)
        c:spy("Commands.issue", function()
            c.commands.commandSerial = c.commands.commandSerial + 1
            return true
        end)
    end,
    unavailable = function(c) c:omit("Commands.issue") end,
    error = function(c) c:fail("Commands.issue") end,
    rejected = function(c) c:set("Commands.issue", false, "fixture_command_blocked") end,
}
local arrival
for _, mode in ipairs({ "accepted", "unavailable", "error", "rejected" }) do
    orderedMove("arrived_transition_" .. mode, function(c)
        c:set("Navigation.request", true, "arrived")
        transitions[mode](c)
        if mode == "accepted" then
            c.commands.commandSerial = 41
            arrival = c
        end
    end)
end
local arrivedSerial, heldSerial = SC.Decision.arrivedMoveSerial(arrival.actor)
assert(arrivedSerial == 41 and heldSerial == 42, "an arrived move order records its serial and the Stay's")

local function roomCheck(name, arrange)
    tactical("room_" .. name, "check_room", function(c)
        c.commands.tacticalTarget = point(5, 1)
        c:set("Navigation.request", true, "arrived")
        arrange(c)
    end)
end

roomCheck("target_unloaded", function(c) c:set("GameplayUtil.loadedSquare") end)
roomCheck("floor_changed", function(c) c.commands.tacticalTarget.z = 1 end)
roomCheck("navigation_unavailable", function(c) c:omit("Navigation.request") end)
roomCheck("approaches", function(c) c:set("Navigation.request", true, "fixture_room_route") end)
roomCheck("refused_approach", function(c) c:set("Navigation.request", false, "fixture_room_blocked") end)
roomCheck("begins_sweep", function() end)
roomCheck("sweep_rejected", function(c) c:set("GameplayUtil.move", false, "fixture_sweep_blocked") end)

local function swept(c, elapsed, contacts)
    c.state.roomCheckAt = c.current - elapsed
    local room = { id = "checked-room" }
    local square = point(5, 1)
    function square:getRoom() return room end
    c.commands.tacticalTarget = square
    c.actor.square = square
    c.snapshot.time = c.current
    c.snapshot.origin = { square = square }
    c.snapshot.scanComplete = true
    c.snapshot.scanDiscoveryComplete = true
    c.snapshot.scanVisualComplete = true
    for index = 1, contacts or 0 do
        c.snapshot.threats[index] = { square = square, visible = true }
    end
end

for _, elapsed in ipairs({ 1499, 1500, 1501 }) do
    roomCheck("sweep_age_" .. elapsed, function(c) swept(c, elapsed) end)
end
for _, mode in ipairs({ "unavailable", "error", "rejected" }) do
    roomCheck("reported_transition_" .. mode, function(c)
        swept(c, 1500)
        c.state.roomCheckReported = true
        transitions[mode](c)
    end)
end
roomCheck("first_report_transition_rejected", function(c)
    swept(c, 1500, 1)
    transitions.rejected(c)
end)
roomCheck("reports_multiple_contacts", function(c) swept(c, 1500, 2) end)
roomCheck("reports_incomplete_coverage", function(c)
    swept(c, 1500)
    c.snapshot.scanComplete = false
end)

local function interaction(name, arrange)
    tactical("interaction_" .. name, "interact", function(c)
        local object = point(1, 0)
        object.square = point(1, 0)
        c.commands.pendingInteraction = { object = object, action = "open_door", startedAt = c.current }
        c:set("Navigation.interact", true, "fixture_interacting")
        arrange(c, object)
    end)
end

interaction("navigation_missing", function() SC.Navigation = nil end)
interaction("interaction_adapter_missing", function(c) c:omit("Navigation.interact") end)
interaction("target_removed", function(c) c.commands.pendingInteraction.object = nil end)
interaction("legacy_missing_start_time", function(c) c.commands.pendingInteraction.startedAt = nil end)
interaction("approaches", function(c, object)
    object.x, object.square.x = 4, 4
    c.commands.moveMode = "sneak"
    c:set("Navigation.request", true, "fixture_door_route")
end)
interaction("approach_adapter_missing", function(c, object)
    object.x, object.square.x = 4, 4
    c:omit("Navigation.request")
end)

for _, elapsed in ipairs({ 59999, 60000, 60001 }) do
    interaction("age_" .. elapsed, function(c)
        c.commands.pendingInteraction.startedAt = c.current - elapsed
    end)
end
for _, mode in ipairs({ "unavailable", "error", "rejected" }) do
    interaction("timed_out_transition_" .. mode, function(c)
        c.commands.pendingInteraction.startedAt = c.current - 60000
        transitions[mode](c)
    end)
end
for _, status in ipairs({ "done", "already_set", "invalid_target", "locked_door", "obstructed_door",
    "door_open_failed", "door_close_failed", "action_rejected", "unsupported_door_action" }) do
    interaction("result_" .. status, function(c)
        c:set("Navigation.interact", status == "done" or status == "already_set", status)
    end)
end
interaction("observes_door_open", function(_, object)
    function object:IsOpen() return true end
end)
interaction("observes_door_closed_with_legacy_method", function(c, object)
    c.commands.pendingInteraction.action = "close_door"
    function object:isOpen() return false end
end)
interaction("nonterminal_failure_remains_assigned", function(c)
    c:set("Navigation.interact", false, "fixture_timed_action_pending")
end)
