-- SPDX-License-Identifier: MIT
-- Record cleanup slots, refusals and missing modules before changing the routing.
SC_TEST_DECISION_LEAVE = function(emit, kinds)
    local SC = LivingFellows
    local leave = assert(SC_TEST_CAPTURED_LOCALS.SCDecision.leaveDecisionAt)
    local slots = {"early", "afterWork", "afterNeeds"}
    local owners = {"FieldWork", "Expedition", "ForceEntry", "Fishing",
        "TrapLineWork", "Downtime", "Needs", "NativeActions"}
    local saved = {}
    for _, name in ipairs(owners) do saved[name] = SC[name] end

    local actor, trace = {}, {}
    local function install(mode, active, native)
        for _, name in ipairs(owners) do SC[name] = nil end
        if mode == "missing" then return end
        local function capture(name)
            return function(value, reason)
                assert(value == actor)
                trace[#trace + 1] = name .. ":" .. tostring(reason)
                if mode == "refused" then return false, "test_cleanup_refused" end
                return true
            end
        end
        SC.FieldWork = { interrupt = capture("field") }
        SC.Expedition = {
            cancelForceEntry = capture("force-entry"),
            cancelForage = capture("forage"),
            cancelTrapLineDelivery = capture("delivery"),
        }
        SC.ForceEntry = { cancel = capture("return-tool") }
        SC.Fishing = { cancel = capture("fish") }
        SC.TrapLineWork = { cancel = capture("trap") }
        SC.Downtime = {
            peek = function(value)
                assert(value == actor)
                trace[#trace + 1] = "peek-downtime"
                if active == "curtain" then return { curtainTask = {} } end
                return { active = active ~= "inactive" }
            end,
            cancel = capture("downtime"),
        }
        SC.Needs = { cancelRefill = capture("refill") }
        SC.NativeActions = { needsStatus = function(value)
            assert(value == actor)
            trace[#trace + 1] = "peek-refill"
            return native == true
        end }
    end

    local function observe(previous, selection, recheck, mode, active, native)
        install(mode, active, native)
        local state, results = { intent = "before" }, {}
        local selected = {kind = selection == "same" and previous or selection}
        for _, slot in ipairs(slots) do
            trace = {}
            local called, accepted, reason = pcall(leave, slot, previous, selected, recheck, actor, state)
            local result = {slot = slot, called = called, trace = trace, intent = state.intent}
            if called then result.accepted, result.reason = accepted, reason end
            results[#results + 1] = result
            if not called or accepted ~= true then break end
        end
        emit("leave", previous, selection, recheck, mode, active, native, results)
    end

    for _, previous in ipairs(kinds) do
        for _, selection in ipairs({"same", "combat", "follow"}) do
            for _, recheck in ipairs({false, true}) do
                for _, mode in ipairs({"accepted", "refused", "missing"}) do
                    observe(previous, selection, recheck, mode, "active", false)
                end
            end
        end
    end
    observe("downtime", "follow", false, "accepted", "inactive", false)
    observe("downtime", "follow", false, "refused", "curtain", false)
    observe("water_refill", "follow", false, "refused", "active", true)
    for _, name in ipairs(owners) do SC[name] = saved[name] end
end
