-- SPDX-License-Identifier: MIT
-- These probes run only in the Kahlua test load. Each anchor must occur
-- exactly once. Keep the observation labels when the production steps move.
local matrix = assert(SC_COMBAT_RETREAT_MATRIX)
local spy, probes = {}, {}
SC_TEST_RETREAT_TARGET_SPY = spy
SC_TEST_LOCAL_PROBES["SCCombat.lua"] = probes

local function after(anchor, code)
    probes[#probes + 1] = { anchor, anchor .. "; " .. code }
end

local function observeScore(anchor, name)
    after(anchor, ("SC_TEST_RETREAT_TARGET_SPY.score(threat.actor, %q, score)"):format(name))
end

local function observeThreshold(anchor, name)
    after(anchor, ("SC_TEST_RETREAT_TARGET_SPY.threshold(%q, threshold)"):format(name))
end

observeScore("local score = 45 / (0.75 + distance)", "distance")
observeScore("if threat.attacking then score = score + 32", "attacking")
observeScore("if threat.visible then score = score + 10 else score = score - 8 end", "visible")
observeScore("if threat.obstructed then score = score - 12", "obstructed")
observeScore("if threat.fenced then score = score - 7", "fenced")
observeScore('score = score + (utility.config("combatGroundedPriority"))', "grounded")
observeScore('if threat.breaching then score = score + (utility.config("combatBreachPriority"))', "breach")
observeScore('if threat.rescue then score = score + (utility.config("combatRescuePriority"))', "rescue")
observeScore("score = score + bearingScore", "bearing")
observeScore("and utility.distanceSq(player, threat.actor) <= 5.75 then score = score + 24", "player_near")
observeScore("and utility.distanceSq(ally.actor, threat.actor) <= 4 then score = score + 15", "ally_near")

observeScore("score = score + record.woundedScore", "wounded")
observeScore([[record.designationScore = math.max(0,
                        utility.config("combatDesignationScoreBonus"))
                    score = score + record.designationScore]], "focus")
observeScore([[record.designationScore = emergency and 0 or -math.max(0,
                        utility.config("combatDesignationAvoidPenalty"))
                    score = score + record.designationScore]], "avoid")
observeScore("score = score + record.impactScore", "impact")
observeScore([[and (tonumber(snapshot.reachableImmediateCount) or 0) == 0 then
                score = score + 24]], "squad_target")
observeScore("if threat.actor == previousTarget then score = score + 8", "incumbent")
observeScore('score = score - (utility.config("combatTargetClaimPenalty"))', "two_claims")
observeScore('score = score - (utility.config("combatTargetPrimaryClaimPenalty"))', "primary_claim")
after('local limit = math.max(1, math.floor(utility.config("combatLiveLosChecksPerPulse")))',
    "SC_TEST_RETREAT_TARGET_SPY.rank(scored, limit)")

after("contributors[#contributors + 1] = { cause = cause, value = math.max(0, value) }",
    "SC_TEST_RETREAT_TARGET_SPY.risk(cause, value)")
after('local threshold = U().config("combatOverrunRisk")',
    "SC_TEST_RETREAT_TARGET_SPY.beginThreshold(threshold, support)")
observeThreshold([[elseif commands.combatMode == "passive" then threshold = threshold - 6 end]], "mode")
observeThreshold([[threshold = threshold + SC.Personality.overrunThresholdDelta(commands.personalityProfile, {
            escapeCount = #(snapshot.escapeSquares or {}),
            support = support,
            indoors = actorIsIndoor(actor),
        })]], "personality")
observeThreshold("threshold = threshold + relationshipDelta", "relationship")
observeThreshold("threshold = threshold + pushDelta", "push")
observeThreshold("threshold = threshold + 10", "supported_front")
observeThreshold("threshold = threshold + 16", "guarded_kite")
after("local best = pairs[1]",
    "SC_TEST_RETREAT_TARGET_SPY.pairs(targets, hardCap, desired, viableTargets, committedEvaluated, pairs, retreatPair)")
after("        if not committed then margin = margin * 0.5 end",
    "SC_TEST_RETREAT_TARGET_SPY.commit(previous, committed, emergency, margin)")

local function identity(actor)
    return actor and actor.id or false
end

local function append(traces, label, value)
    traces[#traces + 1] = { term = label, value = value }
end

function spy.score(actor, label, total)
    local active = spy.active
    if not active or active.kind ~= "score" then return end
    local observations = active.terms[actor]
    if not observations then
        observations = { total = 0, terms = {} }
        active.terms[actor] = observations
    end
    append(observations.terms, label, total - observations.total)
    observations.total = total
end

function spy.rank(scored, limit)
    local active = spy.active
    if not active or active.kind ~= "score" then return end
    active.ranked, active.limit = scored, limit
end

function spy.risk(label, value)
    local active = spy.active
    if active and active.kind == "overrun" then append(active.risk, label, value) end
end

function spy.threshold(label, total)
    local active = spy.active
    if not active or active.kind ~= "overrun" then return end
    append(active.threshold, label, total - active.thresholdTotal)
    active.thresholdTotal = total
end

function spy.beginThreshold(total, support)
    spy.risk("support", -support * 5)
    spy.threshold("base", total)
end

local function pairFacts(pair)
    if not pair then return false end
    return { target = identity(pair.target.actor), action = pair.action.kind,
        actionScore = pair.action.score, score = pair.score, rangedFinish = pair.rangedFinish }
end
spy.pairFacts = pairFacts

function spy.pairs(targets, hardCap, desired, viable, committedEvaluated, pairs, retreat)
    local active = spy.active
    if not active or active.kind ~= "pair" then return end
    active.hardCap, active.desired = hardCap, desired
    active.viable, active.committedEvaluated = viable, committedEvaluated
    active.targets, active.pairs = {}, {}
    for _, target in ipairs(targets) do
        active.targets[#active.targets + 1] = identity(target.actor)
    end
    for _, pair in ipairs(pairs) do
        active.pairs[#active.pairs + 1] = pairFacts(pair)
    end
    active.withdrawal = pairFacts(retreat)
end

function spy.commit(previous, committed, emergency, margin)
    local active = spy.active
    if not active or active.kind ~= "pair" then return end
    active.commit = { previous = pairFacts(previous), active = committed,
        emergency = emergency and true or false, margin = margin }
end

SC_TEST_LOCAL_CAPTURES["SCCombat.lua"] =
    SC_TEST_LOCAL_CAPTURES["SCCombat.lua"] .. " addNearbyGrounded"
local previous = SC_TEST_LOCAL_WRAPPERS["SCCombat.lua"]
SC_TEST_LOCAL_WRAPPERS["SCCombat.lua"] =
    (previous and previous ~= "" and previous .. " " or "") .. "canSeeCombatTarget actionUtilities"

function matrix.wrap.canSeeCombatTarget(original)
    return function(actor, target, square, distanceSq)
        local visible = original(actor, target, square, distanceSq)
        local active = spy.active
        if active and active.kind == "score" then
            local seen = active.sight
            seen[#seen + 1] = { target = identity(target), visible = visible == true }
        end
        return visible
    end
end

function matrix.wrap.actionUtilities(original)
    return function(actor, player, snapshot, target, weapon, inventory, commands, readiness, memo)
        local active = spy.active
        if not active or active.kind ~= "pair" then
            return original(actor, player, snapshot, target, weapon, inventory, commands, readiness, memo)
        end
        active.evaluations[#active.evaluations + 1] = identity(target.actor)
        if not active.offers then
            return original(actor, player, snapshot, target, weapon, inventory, commands, readiness, memo)
        end
        local result = {}
        for _, offer in ipairs(active.offers[target.actor.id] or {}) do
            result[#result + 1] = { kind = offer[1], score = offer[2], localKite = offer.localKite }
        end
        return result
    end
end
