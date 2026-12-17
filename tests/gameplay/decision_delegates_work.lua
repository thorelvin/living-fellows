-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local observe = assert(SC_TEST_DECISION_DELEGATE_CASE)

local function workCase(name, kind, prepare)
    observe("work", name, function(c)
        local square = { x = c.actor.x, y = c.actor.y, z = c.actor.z }
        local board = { planks = 0, canAdd = true }
        function board:getNumPlanks() return self.planks end
        function board:canAddPlank() return self.canAdd end
        local object = {
            x = square.x, y = square.y, z = square.z,
            __class = "IsoThumpable", index = 2, board = board,
        }
        function object:getObjectIndex() return self.index end
        function object:isDismantable() return true end
        function object:getBarricadeForCharacter() return self.board end
        function object:getBarricadeOnSameSquare() return self.board end
        function object:getBarricadeOnOppositeSquare() return nil end
        local target = { kind = kind, objectId = "work-window", x = square.x, y = square.y, z = square.z }
        c.commands.order, c.commands.workTarget = "work", target
        c.actor.square = square
        c.identities[object], c.identities[board] = "window", "barricade"
        c:spy("GameplayUtil.hasMethod", function(subject, method)
            return type(subject[method]) == "function"
        end)
        c:spy("GameplayUtil.listSize", function(list) return #list end)
        c:set("BaseLife.resolveObject", object)
        c:set("BaseLife.barricadeJobCurrent", true)
        c:set("BaseLife.touchJob", true)
        c:set("Commands.issue", true)
        c:set("Commands.persist", true)
        c:set("NativeActions.finishWork", true)
        c:set("NativeActions.isWorkActive", false)
        c:set("Navigation.barricadeWorkSquare", square, nil, "same")

        local function activeWork(elapsed, planks)
            c.state.workAction = { startedAt = c.current + c.clockStep - elapsed, initialPlanks = planks }
        end
        if prepare then prepare(c, target, object, board, activeWork) end
    end)
end

workCase("force_open_finishes", "force_open", function(c)
    c:spy("ForceEntry.step", function(_, _, _, options)
        assert(options.current(), "current force-open order must be recognized")
        options.persist()
        return true, "force_open_succeeded", true
    end)
end)
workCase("force_open_reports_failure", "force_open", function(c)
    c:set("ForceEntry.step", true, "force_open_failed", true)
end)
workCase("force_open_still_owned", "force_open", function(c)
    c:set("ForceEntry.step", true, "force_open_active", false)
end)
workCase("force_open_approach_invalid", "force_open", function(c)
    c:set("ForceEntry.cancel", true)
    c:set("GameplayUtil.loadedSquare")
end)
workCase("force_open_cancel_pending", "force_open", function(c)
    c:set("ForceEntry.cancel", false, "force_open_busy")
    c:set("GameplayUtil.loadedSquare")
end)

workCase("invalid_target", "unknown")
workCase("target_not_loaded", "barricade", function(c) c:set("GameplayUtil.loadedSquare") end)
workCase("target_resolver_missing", "barricade", function(c) c:omit("BaseLife.resolveObject") end)
workCase("target_replaced", "barricade", function(c) c:set("BaseLife.resolveObject", nil, "wrong_window") end)
workCase("target_bad_index", "barricade", function(c, _, object) object.index = -1 end)
workCase("target_no_barricade_support", "barricade", function(c, _, object)
    object.getBarricadeForCharacter = nil
end)

for _, elapsed in ipairs({ 59999, 60000, 60001 }) do
    workCase("approach_timeout_" .. elapsed, "barricade", function(c, target)
        c.state.workCommandSerial = c.commands.commandSerial
        c.state.workProgressKey = "work:" .. target.objectId .. ":barricade:nil"
        c.state.workAssignedAt = c.current - elapsed
        c.actor.square = { x = -2, y = 0, z = 0 }
    end)
end

workCase("lease_authority_missing", "barricade", function(c, target)
    target.baseJobId = "camp-build"
    c:omit("BaseLife.barricadeJobCurrent")
end)
workCase("lease_lost_without_reason", "barricade", function(c, target)
    target.baseJobId = "camp-build"
    c:set("BaseLife.touchJob", false)
end)
workCase("lease_cancel_refused", "barricade", function(c, target)
    target.baseJobId = "camp-build"
    c:set("BaseLife.touchJob", false)
    c:set("NativeActions.cancelWork", false, "work_animation_pending")
end)
workCase("reservation_conflict", "barricade", function(c)
    local prior = { id = "prior_worker", x = -5, y = 0, z = 0 }
    c.identities[prior] = "prior_worker"
    SC.Decision._doWorkForTests(prior, c.player, c.commands, c.snapshot, {})
end)
workCase("reservation_stop_refused", "barricade", function(c)
    SC.Decision._doWorkForTests({ id = "prior_worker", x = -5, y = 0, z = 0 },
        c.player, c.commands, c.snapshot, {})
    c:set("GameplayUtil.stop", false)
end)

workCase("work_square_helper_missing", "barricade", function(c)
    c:omit("Navigation.barricadeWorkSquare")
end)
workCase("saved_side_falls_back", "barricade", function(c)
    c.state.workSideKey, c.state.workApproachSide = "work:work-window", "opposite"
    c:spy("Navigation.barricadeWorkSquare", function(_, _, square, side)
        if side == "opposite" then return nil, "side_now_blocked" end
        return square, nil, "same"
    end)
end)
workCase("work_side_unloaded", "barricade", function(c)
    c:set("Navigation.barricadeWorkSquare")
end)
for _, elapsed in ipairs({ 7999, 8000, 8001 }) do
    workCase("side_busy_" .. elapsed, "barricade", function(c)
        c.state.workSideBusyAt = c.current - elapsed
        c:set("Navigation.barricadeWorkSquare", nil, "work_side_busy")
    end)
end
workCase("side_busy_stop_refused", "barricade", function(c)
    c:set("Navigation.barricadeWorkSquare", nil, "work_side_busy")
    c:set("GameplayUtil.stop", false)
end)
workCase("fetch_default_reason", "barricade", function(c)
    c:set("Logistics.prepareBuild", false, true)
end)
workCase("fetch_progress", "barricade", function(c)
    c:set("Logistics.prepareBuild", false, true, "camp_supply_taken")
end)
workCase("fetch_limit", "barricade", function(c, target)
    c.state.workCommandSerial = c.commands.commandSerial
    c.state.workProgressKey = "work:" .. target.objectId .. ":barricade:nil"
    c.state.workFetches, c.state.workAssignedAt = 6, c.current - 1000
    c:set("Logistics.prepareBuild", false, true, "camp_supply_taken")
end)
workCase("fetch_one_shot_unavailable", "barricade", function(c)
    c:set("Logistics.prepareBuild", false, false, "need_hammer")
end)
workCase("fetch_camp_unavailable", "barricade", function(c, target)
    target.baseJobId = "camp-build"
    c:set("Logistics.prepareBuild", false, false)
end)
workCase("approach_without_navigation", "dismantle", function(c)
    c.actor.x = -6
    c:omit("Navigation.request")
end)
workCase("dismantle_approach_radius", "dismantle", function(c)
    c.actor.x = -6
end)
workCase("barricade_exact_approach_options", "barricade", function(c, target)
    target.baseJobId = "camp-build"
    c.actor.square = { x = -1, y = 0, z = 0 }
end)

for _, kind in ipairs({ "remove_barricade", "dismantle", "barricade" }) do
    workCase(kind .. "_starts", kind)
    workCase(kind .. "_dispatch_refused", kind, function(c)
        c:set("GameplayUtil.move", false, "tools_missing")
    end)
    for _, elapsed in ipairs({ 499, 500, 501 }) do
        workCase(kind .. "_startup_" .. elapsed, kind, function(_, _, _, _, activeWork)
            activeWork(elapsed, 0)
        end)
    end
    workCase(kind .. "_cancel_blocks_transition", kind, function(c, _, _, _, activeWork)
        activeWork(1000, 0)
        c:set("NativeActions.cancelWork", false, "cannot_cancel_yet")
    end)
end

workCase("remove_already_gone", "remove_barricade", function(_, _, object) object.board = nil end)
workCase("remove_stays_active", "remove_barricade", function(c, _, _, _, activeWork)
    activeWork(1000, 2)
    c:set("NativeActions.isWorkActive", true)
end)
workCase("remove_received_result", "remove_barricade", function(_, _, _, _, activeWork)
    activeWork(1000, 2)
end)
workCase("dismantle_stays_active", "dismantle", function(c, _, _, _, activeWork)
    activeWork(1000, 0)
    c:set("NativeActions.isWorkActive", true)
end)
workCase("barricade_already_completed", "barricade", function(_, _, _, board) board.planks = 1 end)
workCase("barricade_finishes_first_plank", "barricade", function(_, _, _, board, activeWork)
    board.planks = 1
    activeWork(1000, 0)
end)
workCase("barricade_camp_continues", "barricade", function(_, target, _, board, activeWork)
    target.baseJobId, board.planks = "camp-build", 1
    activeWork(1000, 0)
end)
workCase("barricade_full_but_action_active", "barricade", function(c, target, _, board, activeWork)
    target.baseJobId, board.planks, board.canAdd = "camp-build", 4, false
    activeWork(90000, 3)
    c:set("NativeActions.isWorkActive", true)
end)
for _, elapsed in ipairs({ 29999, 30000, 30001 }) do
    workCase("barricade_queue_limit_" .. elapsed, "barricade", function(c, _, _, _, activeWork)
        activeWork(elapsed, 0)
        function c.actor:getCharacterActions() return { "active-barricade" } end
    end)
end
