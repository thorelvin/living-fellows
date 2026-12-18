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
    after(anchor, ("SC_TEST_RETREAT_TARGET_SPY.score(record.actor, %q, score)"):format(name))
end

local function observeThreshold(anchor, name)
    after(anchor, ("SC_TEST_RETREAT_TARGET_SPY.threshold(%q, context.threshold)"):format(name))
end

observeScore("local score = TargetScoring.distance(context, record)", "distance")
observeScore("if attacking then score = score + attacking", "attacking")
observeScore("score = score + TargetScoring.sight(context, record)", "visible")
observeScore("if obstruction then score = score - obstruction", "obstructed")
observeScore("if fence then score = score - fence", "fenced")
observeScore("if applyGrounded then score = score + grounded", "grounded")
observeScore("if applyBreach then score = score + breach", "breach")
observeScore("if applyRescue then score = score + rescue", "rescue")
observeScore("score = score + bearingScore", "bearing")
observeScore("if playerNear then score = score + playerNear", "player_near")
observeScore("if allyNear then score = score + allyNear", "ally_near")
observeScore("if wounded then score = score + wounded", "wounded")
after("if designated then score = score + designated",
    "SC_TEST_RETREAT_TARGET_SPY.score(record.actor, record.playerDesignation, score)")
observeScore("if impact then score = score + impact", "impact")
observeScore("if squad then score = score + squad", "squad_target")
observeScore("if incumbent then score = score + incumbent", "incumbent")
after("if applyClaim then score = score - claim",
    'SC_TEST_RETREAT_TARGET_SPY.score(record.actor, record.cohortClaim.support and "two_claims" or "primary_claim", score)')
after('local limit = math.max(1, math.floor(context.utility.config("combatLiveLosChecksPerPulse")))',
    "SC_TEST_RETREAT_TARGET_SPY.rank(context, limit)")

after("local value = tonumber(raw) or 0",
    "SC_TEST_RETREAT_TARGET_SPY.risk(cause, value)")
after('context.threshold = U().config("combatOverrunRisk")',
    "SC_TEST_RETREAT_TARGET_SPY.beginThreshold(context.threshold, context.support)")
observeThreshold("    Overrun.modeThreshold(context)", "mode")
observeThreshold([[context.threshold = context.threshold + SC.Personality.overrunThresholdDelta(commands.personalityProfile, {
            escapeCount = #(snapshot.escapeSquares or {}),
            support = context.support,
            indoors = actorIsIndoor(actor),
        })]], "personality")
observeThreshold("context.threshold = context.threshold + relationshipDelta", "relationship")
observeThreshold("context.threshold = context.threshold + pushDelta", "push")
observeThreshold("context.threshold = context.threshold + 10", "supported_front")
observeThreshold("context.threshold = context.threshold + 16", "guarded_kite")
after("context.targets, context.committedTarget, context.desired = targets, committedTarget, desired",
    "SC_TEST_RETREAT_TARGET_SPY.pairPlan(targets, hardCap, desired)")
after("context.pairs = pairs", "SC_TEST_RETREAT_TARGET_SPY.pairOffers(viableTargets, committedEvaluated, retreatPair)")
after("local best = pairs[1]", "SC_TEST_RETREAT_TARGET_SPY.rankedPairs(pairs)")
after("state.pairContext = context", "SC_TEST_RETREAT_TARGET_SPY.recycledPair(context)")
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
    local ranked = {}
    for index, record in ipairs(scored) do ranked[index] = record end
    active.ranked, active.limit = ranked, limit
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

function spy.pairPlan(targets, hardCap, desired)
    local active = spy.active
    if not active or active.kind ~= "pair" then return end
    active.hardCap, active.desired = hardCap, desired
    active.targets = {}
    for _, target in ipairs(targets) do
        active.targets[#active.targets + 1] = identity(target.actor)
    end
end

function spy.pairOffers(viable, committedEvaluated, retreat)
    local active = spy.active
    if not active or active.kind ~= "pair" then return end
    active.viable, active.committedEvaluated = viable, committedEvaluated
    active.withdrawal = pairFacts(retreat)
end

function spy.rankedPairs(pairs)
    local active = spy.active
    if not active or active.kind ~= "pair" then return end
    active.pairs = {}
    for _, pair in ipairs(pairs) do
        active.pairs[#active.pairs + 1] = pairFacts(pair)
    end
end

function spy.recycledPair(context)
    local active = spy.active
    if active and active.kind == "pair" then
        for key in pairs(context) do error("pair context retained decision field " .. tostring(key)) end
    end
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
