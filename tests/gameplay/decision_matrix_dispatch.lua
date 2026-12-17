-- SPDX-License-Identifier: MIT
-- Observe dispatch using the real Decision adapter and GameplayUtil's fallback
-- circuit breaker. The controllers stand in for world and native actions.
function SC_TEST_DECISION_DISPATCH(emit, realUtility, expectedKinds)
    local SC = LivingFellows
    local Decision, Call = SC.Decision, SC.Call
    local delegate = SC_TEST_CAPTURED_LOCALS.SCDecision.delegate
    realUtility = realUtility or SC.GameplayUtil
    local realSafe = realUtility.safeSubsystem
    local savedDiagnostic = realUtility.diagnostic
    local savedClock = SC_TEST_CLOCK

    local controllers = {
        alert = {"Actor", "setMovement"},
        base_alert = {"BaseAlert", "act"},
        base_work = {"BaseWork", "update"},
        combat = {"Combat", "update"},
        conversation = {"Positioning", "updateConversation"},
        departure_preparation = {"Expedition", "updateDeparturePreparation"},
        downtime = {"Downtime", "update"},
        encounter = {"Encounter", "update"},
        expedition_delivery = {"Expedition", "updateIntegration", uncheckedMethod = true},
        expedition_forage = {"Expedition", "updateForage", uncheckedMethod = true},
        expedition_force_entry = {"Expedition", "updateForceEntry", uncheckedMethod = true},
        expedition_fuel = {"Expedition", "updateFuel", uncheckedMethod = true},
        expedition_trap_line = {"Expedition", "updateTrapLine", uncheckedMethod = true},
        faction = {"FactionBehavior", "update"},
        field_work = {"FieldWork", "update", uncheckedMethod = true},
        fishing = {"Fishing", "update"},
        fishing_preparation = {"Expedition", "updateFishingPreparation"},
        follow = {"Positioning", "formationTarget"},
        force_tool_return = {"ForceEntry", "returnPending", uncheckedMethod = true},
        grief_response = {"Autonomy", "update"},
        infection_crisis = {"InfectionCrisis", "updateActor"},
        joy_response = {"Autonomy", "update"},
        logistics = {"Logistics", "update"},
        medical = {"Medical", "update"},
        mental_episode = {"Autonomy", "update"},
        needs = {"Needs", "update"},
        purposeful_idle = {"Autonomy", "update"},
        retreat = {"Navigation", "request"},
        ritual = {"Autonomy", "update"},
        scavenge = {"Encounter", "update"},
        social_participant = {"Autonomy", "update"},
        tactical = {"Navigation", "request"},
        water_refill = {"Needs", "refill"},
        wood = {"Expedition", "updateWood"},
        wood_preparation = {"Expedition", "updateWood"},
    }
    local modules = {
        Diagnostics = true, GameplayUtil = true, Performance = true,
        Oddballs = true, Production = true, Vehicle = true, Actor = true, Navigation = true,
        FactionBehavior = true, Combat = true, Medical = true, Autonomy = true,
        BaseAlert = true, Quirks = true, Dialogue = true, NativeActions = true, Senses = true,
    }
    local kinds = {}
    for kind, entry in pairs(controllers) do
        kinds[#kinds + 1] = kind
        modules[entry[1]] = true
    end
    table.sort(kinds)
    assert(#kinds == 35, "dispatch covers all 35 current decision kinds")
    if expectedKinds then
        assert(#kinds == #expectedKinds, "dispatch and matrix kind counts differ")
        for _, kind in ipairs(expectedKinds) do
            assert(controllers[kind], "dispatch has no controller fixture for " .. kind)
        end
    end

    local saved = {}
    for name in pairs(modules) do saved[name] = SC[name] end
    realUtility.diagnostic = function() end
    local function clearModules()
        for name in pairs(modules) do SC[name] = nil end
    end

    local function fixture(kind, variant, caseName)
        clearModules()
        SC_TEST_CLOCK = 1000
        local actor = {x = 0, y = 0, z = 0}
        local player = {x = 2, y = 0, z = 0}
        local destination = {x = 14, y = 0, z = 0}
        local escaping = {x = -5, y = 0, z = 0}
        local snapshot = {immediateCount = 0, escapeSquares = {{square = escaping}}}
        local assessment = {health = 95}
        local commands = {order = "follow", moveMode = "walk", followDistance = 3,
            commandSerial = 39, recruited = true, expeditionMoving = true, expeditionMember = true}
        if kind == "tactical" then
            commands.order, commands.tacticalTarget = "move_to", destination
        end
        local detail = {x = 5, y = 7, z = 1, time = 321, desiredKind = "read_book", stayHabit = true}
        local candidate = {kind = kind, detail = detail}
        local state = {stayHabitKind = "read_book"}
        local runtimeSnapshot, humanThreat = {}, {}
        local runtime = {snapshot = runtimeSnapshot}
        local refs = {
            [actor] = "@actor", [player] = "@player", [runtime] = "@runtime", [snapshot] = "@snapshot",
            [assessment] = "@assessment", [commands] = "@commands", [detail] = "@detail",
            [runtimeSnapshot] = "@runtime.snapshot", [destination] = "@destination",
            [humanThreat] = "@human-threat", [escaping] = "@escape-square",
        }
        local calls, faults, dragged = {}, {}, false
        local function describe(value)
            if type(value) ~= "table" then return value end
            if refs[value] then return refs[value] end
            local result = {}
            for key, child in pairs(value) do result[key] = describe(child) end
            return result
        end
        local function record(name, ...)
            calls[#calls + 1] = {name = name, args = describe(Call.pack(...))}
        end
        local function reply(name, ...)
            record(name, ...)
            if variant == "throws" then error("dispatch_injected_fault", 0) end
            if variant == "refused" then return false, "dispatch_refused", "controller-extra" end
            return true, "dispatch_accepted", "controller-extra"
        end

        local utility = setmetatable({}, {__index = realUtility})
        utility.isValidActor = function(value) return value ~= nil end
        utility.loadedSquare = function(value) return value end
        utility.squareOf = function(value) return value end
        utility.safeSubsystem = function(label, worker, callback, ...)
            record("guard", label, worker)
            local result = Call.pack(realSafe(label, worker, callback, ...))
            if result[1] == false then
                -- Kahlua's native faults include implementation/version detail.
                -- Classify the fault while preserving the actual dispatch tuple.
                local failure = tostring(result[2])
                local category
                if failure == "disabled" then category = "disabled"
                elseif failure:find("dispatch_injected_fault", 1, true) then category = "controller_error"
                elseif variant == "module_missing" or variant == "method_missing" then
                    category = "unavailable_controller_error"
                else error("Unexpected dispatch failure in " .. kind .. "/" .. variant .. ": " .. failure) end
                faults[#faults + 1] = category
                record("guard-result", false, category)
            else
                record("guard-result", Call.unpack(result))
            end
            return Call.unpack(result)
        end
        SC.GameplayUtil = utility

        SC.Production = {releaseDrag = function(worker, reason)
            dragged = true
            record("Production.releaseDrag", worker, reason)
            return true
        end}
        SC.Actor = {setMovement = function(...)
            record("Actor.fallbackMovement", ...)
            return true, "fallback_movement"
        end}
        local entry = controllers[kind]
        if entry then
            local module, method = entry[1], entry[2]
            local owner = {}
            if module == "Actor" then refs[owner] = "@actor-service" end
            if module == "Positioning" and kind == "follow" then
                owner.shouldHold = function(worker, target, formation)
                    record("Positioning.shouldHold", worker, target, formation)
                    return false
                end
                owner.followMode = function(...)
                    record("Positioning.followMode", ...)
                    return "walk", "upright"
                end
                SC.Navigation = {request = function(...)
                    record("Navigation.request", ...)
                    return true, "following_route"
                end}
            end
            if variant ~= "method_missing" and variant ~= "module_missing" then
                owner[method] = function(...)
                    if kind == "follow" then
                        local accepted, reason = reply(module .. "." .. method, ...)
                        return accepted and destination or nil, accepted and {mode = "compact"} or reason
                    end
                    return reply(module .. "." .. method, ...)
                end
            end
            if variant == "module_missing" then
                SC[module] = nil
            else
                SC[module] = owner
            end
        end

        local function run()
            return Call.pack(delegate(candidate, actor, player, runtime, commands, snapshot, state, assessment))
        end
        local fields = {actor = actor, player = player, snapshot = snapshot, commands = commands,
            candidate = candidate, detail = detail, runtime = runtime, state = state, destination = destination,
            humanThreat = humanThreat, describe = describe, record = record, faults = faults}
        local function write(result)
            emit("run", kind, caseName or variant, describe(result), calls, dragged, faults, state.stayHabitKind,
                state.lastHandledAlertTime)
        end
        return run, write, fields
    end

    local count = 0
    for _, kind in ipairs(kinds) do
        local entry = controllers[kind]
        for _, variant in ipairs({"present", "method_missing", "module_missing", "throws", "refused"}) do
            local run, write, info = fixture(kind, variant)
            local result = run()
            if variant == "method_missing" or variant == "module_missing" then
                local methodFailed = entry.uncheckedMethod and variant == "method_missing"
                assert(#info.faults == (methodFailed and 1 or 0),
                    kind .. "/" .. variant .. " changed its circuit-breaker behavior")
                if entry.uncheckedMethod then
                    local reason = variant == "module_missing" and kind .. "_unavailable" or nil
                    assert(result.n == 2 and result[1] == false and result[2] == reason,
                        kind .. "/" .. variant .. " returned the wrong refusal tuple")
                end
            end
            write(result)
            count = count + 1
        end
    end

    local function extra(kind, variant, arrange)
        local run, write, info = fixture(kind, variant)
        arrange(info)
        write(run())
        count = count + 1
    end

    extra("combat", "human-target", function(info)
        info.detail.humanThreat = info.humanThreat
        SC.FactionBehavior = {updateHumanCombat = function(...)
            info.record("FactionBehavior.updateHumanCombat", ...)
            return true, "human_combat_control"
        end}
    end)
    extra("combat", "human-hold-fire-fallback", function(info)
        info.detail.humanThreat = info.humanThreat
        info.commands.holdFire, info.commands.order = true, "move_to"
        info.commands.tacticalTarget = info.destination
        SC.FactionBehavior = {updateHumanCombat = function(...)
            info.record("FactionBehavior.updateHumanCombat", ...)
            return false, "hold_fire"
        end}
        SC.Navigation = {request = function(...)
            info.record("Navigation.request", ...)
            return true, "hold_fire_tactical_route"
        end}
    end)
    extra("faction", "scene-owns-drag", function(info)
        SC.Oddballs = {ownsCorpseDrag = function(...)
            info.record("Oddballs.ownsCorpseDrag", ...)
            return true
        end}
    end)
    extra("faction", "scene-releases-drag", function(info)
        SC.Oddballs = {ownsCorpseDrag = function(...)
            info.record("Oddballs.ownsCorpseDrag", ...)
            return false
        end}
    end)
    extra("needs", "ordinary-no-expedition", function(info)
        info.commands.expeditionMoving, info.commands.expeditionMember = nil, nil
        SC.Autonomy = {pauseForNeeds = function(...)
            info.record("Autonomy.pauseForNeeds", ...)
            return true
        end}
    end)
    extra("needs", "wait-for-episode-release", function(info)
        SC.Autonomy = {pauseForNeeds = function(...)
            info.record("Autonomy.pauseForNeeds", ...)
            return false, "episode_owns_actor"
        end}
    end)
    extra("water_refill", "remote-refill-mode", function(info) info.detail.mode = "remote" end)
    extra("base_work", "handoff-to-logistics", function(info)
        SC.Logistics = {
            yieldToWork = function(...)
                info.record("Logistics.yieldToWork", ...)
                return false, "settlement_pending"
            end,
            update = function(...)
                info.record("Logistics.update", ...)
                return true, "settling_exact_item"
            end,
        }
    end)
    extra("base_work", "wait-for-logistics", function(info)
        SC.Logistics = {yieldToWork = function(...)
            info.record("Logistics.yieldToWork", ...)
            return false, "settlement_pending"
        end}
    end)
    extra("follow", "board-after-withdrawal", function(info)
        info.detail.mode = "board_vehicle"
        SC.Combat = {disengage = function(...)
            info.record("Combat.disengage", ...)
            return true
        end}
    end)
    extra("follow", "boarding-withdrawal-refused", function(info)
        info.detail.mode = "board_vehicle"
        SC.Combat = {disengage = function(...)
            info.record("Combat.disengage", ...)
            return false, "combat_owns_actor"
        end}
    end)
    extra("follow", "seek-care-and-trace", function(info)
        info.detail.mode = "seek_care"
        SC.Medical = {requestHelp = function(...)
            info.record("Medical.requestHelp", ...)
            return false, "recipient_busy"
        end}
        SC.Performance = {slowFollowTraceFor = function(worker)
            info.record("Performance.slowFollowTraceFor", worker)
            return {mark = function(_, step) info.record("follow-trace", step) end}
        end}
    end)
    extra("retreat", "avoid-player", function(info)
        info.detail.mode = "player_avoid"
        local utility = SC.GameplayUtil
        utility.gridSquare = function(x, y, z) return {x = x, y = y, z = z} end
        utility.isSquareFree = function() return true end
        SC.Navigation.requestAny = function(...)
            info.record("Navigation.requestAny", ...)
            return true, "avoiding_player"
        end
    end)
    extra("unknown_decision", "no-controller", function() end)

    for _, kind in ipairs({"expedition_forage", "logistics"}) do
        local missingModule = kind == "logistics"
        local variant = missingModule and "module_missing" or "method_missing"
        local caseName = missingModule and "guarded_breaker" or "unchecked_breaker"
        local run, write, info = fixture(kind, variant, caseName)
        local results = {}
        for attempt = 1, 4 do results[attempt] = run() end
        if kind == "logistics" then
            assert(#info.faults == 0 and results[4][2] == "logistics_unavailable",
                "guarded missing controller stays outside the subsystem breaker")
        else
            assert(#info.faults == 4 and info.faults[3] == "unavailable_controller_error"
                and info.faults[4] == "disabled", "three missing-method faults disable the subsystem")
        end
        write(results)
        count = count + 1
    end

    do
        local run, write, info = fixture("expedition_forage", "module_missing", "module_recovery")
        local results = {}
        for attempt = 1, 4 do
            local result = run()
            assert(result[1] == false and result[2] == "expedition_forage_unavailable",
                "an absent forage module must give a normal refusal")
            results[attempt] = result
        end
        SC.Expedition = {updateForage = function(...)
            info.record("Expedition.updateForage", ...)
            return true, "controller_restored"
        end}
        results[5] = run()
        assert(#info.faults == 0 and results[5][1] == true and results[5][2] == "controller_restored",
            "a restored forage module must run immediately after repeated absence")
        write(results)
        count = count + 1
    end

    -- The danger signal is admitted through the real warning function, so the
    -- old source-text check can be replaced by the complete native payload.
    for index, scenario in ipairs({
        {key = "outside-configured-radius", distance = 7, immediate = 0},
        {key = "at-configured-radius", distance = 6, immediate = 0},
        {key = "immediate-threat", distance = 7, immediate = 1},
        {key = "busy-companion", distance = 7, immediate = 0, speechOnly = true},
    }) do
        clearModules()
        local actor, player, threat = {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0},
            {x = scenario.distance, y = 0, z = 0}
        local calls, gesture, pacing = {}, nil, nil
        local utility = setmetatable({}, {__index = realUtility})
        local previousRadius = SC.Config._setForTests("dangerSignalImmediateRadius", 6)
        local previousHold = SC.Config._setForTests("dangerSignalHoldMs", 750)
        utility.canSee = function(observer, target) return observer == player and target == actor end
        utility.say = function(worker, line)
            assert(worker == actor)
            calls[#calls + 1] = {name = "spoken", line = line}
        end
        SC.GameplayUtil = utility
        SC.Actor = {setMovement = function(worker, mode, intent)
            assert(worker == actor and intent.target == threat and intent.facingTarget == threat)
            gesture = {name = "gesture", mode = mode, payload = intent}
            calls[#calls + 1] = gesture
            return true
        end}
        SC.NativeActions = {beginPacing = function(worker, kind, options)
            assert(worker == actor)
            pacing = {name = "pace", kind = kind, options = options}
            calls[#calls + 1] = pacing
        end}
        local snapshot = {threatCount = 1, immediateCount = scenario.immediate,
            threats = {{actor = threat}}, player = {actor = player, danger = 0}}
        local state = {}
        local result = Call.pack(Decision._warnAboutThreatForTests(
            actor, snapshot, {order = "follow"}, state, 100000 * index, scenario.speechOnly))
        if scenario.key == "outside-configured-radius" then
            assert(result[1] == true and gesture and pacing and gesture.payload.action == "hand_signal"
                and gesture.payload.faceTargetBeforeEmote == true and gesture.payload.silent == true
                and pacing.options.interruptForFollow == false and pacing.options.minimumMs == 750
                and pacing.options.maximumMs == 750, "quiet threat signal preserves pose and pacing")
        elseif scenario.key == "at-configured-radius" then
            assert(result[1] == false and not gesture and not pacing
                and #calls == 1 and calls[1].name == "spoken", "configured radius gates the hand signal")
        else
            assert(#calls == 0, "busy or immediately threatened companion cannot start a hand signal")
        end
        emit("warning", scenario.key, result, calls)
        SC.Config._setForTests("dangerSignalImmediateRadius", previousRadius)
        SC.Config._setForTests("dangerSignalHoldMs", previousHold)
        count = count + 1
    end

    for name in pairs(modules) do SC[name] = saved[name] end
    realUtility.diagnostic, SC_TEST_CLOCK = savedDiagnostic, savedClock
    return count
end