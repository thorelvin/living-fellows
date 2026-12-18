-- SPDX-License-Identifier: MIT
local matrix, spy = assert(SC_COMBAT_RETREAT_MATRIX), assert(SC_TEST_RETREAT_TARGET_SPY)
local SC, Combat = LivingFellows, LivingFellows.Combat
local U = SC.GameplayUtil

local function zombie(f, id, x, y, settings)
    local actor = f.zombie(x, y, settings or {})
    actor.id, actor.health = id, 2
    function actor:getHealth() return self.health end
    function actor:getX() return self.worldX or self.square.x + 0.5 end
    return actor
end

local function target(actor, distanceSq, flags)
    local row = { actor = actor, distanceSq = distanceSq, visible = true, bearing = "front" }
    for key, value in pairs(flags or {}) do row[key] = value end
    return row
end

local function snapshot(threats, values)
    local result = { threats = threats, allies = {}, escapeSquares = {} }
    for key, value in pairs(values or {}) do result[key] = value end
    return result
end

local function ids(rows)
    local result = {}
    for _, row in ipairs(rows) do result[#result + 1] = row.actor.id end
    return result
end

local function holdItem(f, actor, ranged)
    local item
    if ranged then
        item = f.item("Base.Pistol", "Weapon", { range = 12, ranged = true, ammo = 8, maxAmmo = 15 })
    else
        item = f.item("Base.Crowbar", "Weapon", { range = 1.65, minRange = 0.55 })
    end
    actor.inventory:AddItem(item)
    actor:setPrimaryHandItem(item)
    return item
end

local function emptyLease(context)
    for _ in pairs(context) do return false end
    return true
end

local function score(actor, player, scene, incumbent, limits)
    local config, canSee = U.config, U.canSee
    if limits then
        U.config = function(key)
            if limits[key] ~= nil then return limits[key] end
            return config(key)
        end
    end
    local actualSightCalls = 0
    U.canSee = function(...)
        actualSightCalls = actualSightCalls + 1
        return canSee(...)
    end
    local state = Combat.peek(actor)
    local before = state and state.targetScoringContext
    local active = { kind = "score", terms = {}, sight = {} }
    spy.active = active
    local validated = Combat.scoreTargets(actor, player, scene, incumbent)
    U.config, U.canSee, spy.active = config, canSee, nil
    local context = Combat.peek(actor).targetScoringContext
    assert(type(context) == "table" and emptyLease(context), "scoring context was not emptied")
    assert(not before or context == before, "scoring context was replaced")
    local ranked = {}
    for _, row in ipairs(assert(active.ranked, "ranking observation missing")) do
        local terms = assert(active.terms[row.actor], "terms missing for " .. row.actor.id)
        assert(math.abs(terms.total - row.score) < 0.000001, "unobserved score term for " .. row.actor.id)
        ranked[#ranked + 1] = { target = row.actor.id, terms = terms.terms, score = row.score,
            distance = row.distance, visible = row.visible, obstructed = row.obstructed,
            rescue = row.rescue, approaching = row.closingSpeed, impactAt = row.timeToImpactMs,
            attacking = row.attacking, breaching = row.breaching, fallen = row.fallen,
            claimed = row.claimedByAlly, overridden = row.designationOverridden }
    end
    return { ranked = ranked, validated = ids(validated), choice = validated[1] and validated[1].actor.id,
        sightLimit = active.limit, sightCount = #active.sight, sight = active.sight, nativeSight = actualSightCalls }
end

local function mixedScoring(f, emit)
    local x, y = 32, -24
    LosUtil.openGround(x, y, 8)
    local actor = f.actor("score-mixed", x, y, { forwardX = 1, forwardY = 0 })
    local player = f.actor("score-player", x + 2, y + 1, { className = "IsoPlayer", recruited = false })
    local ally = f.actor("score-pinned", x + 3, y + 1)
    local climb = zombie(f, "climbing", x + 3, y)
    climb.currentState = "ClimbThroughWindowState"
    local stale = zombie(f, "standing", x + 3, y - 2)
    local attack = zombie(f, "attacking", x, y - 1, { attacking = true })
    local grounded = zombie(f, "grounded", x - 1, y, { onFloor = true })
    local otherFloor = zombie(f, "upstairs", x + 1, y, { z = 1 })
    local hidden = zombie(f, "hidden", x + 7, y)
    local sight = actor.CanSee
    function actor:CanSee(candidate)
        if candidate == grounded then return false end
        return sight(self, candidate)
    end
    local scene = snapshot({
        target(climb, 9, { breaching = true, visible = false, obstructed = true, fenced = true }),
        target(stale, 13, { breaching = true, visible = false, obstructed = true }),
        target(attack, 1, { attacking = true, visible = false, obstructed = true }),
        target(grounded, 1, { visible = false }), target(otherFloor, 1),
        target(hidden, 49, { visible = false, obstructed = true }),
    }, { allies = {{ actor = ally }}, reachableImmediateCount = 0,
        squadPlan = { target = stale } })
    local commands = SC.Commands.peek(actor)
    commands.targetDesignation = { actor = climb, mode = "focus", untilAt = f.clock + 1000 }
    local old = SC.ZombieAttack
    SC.ZombieAttack = { isGrabbed = function(member) return member == ally end }
    local result = score(actor, player, scene, grounded)
    assert(result.choice == "climbing" and result.sight[1].target == "grounded"
        and result.nativeSight == result.sightCount + 1, "mixed scoring did not cross the intended sight gates")
    emit("score", "mixed_terms_and_floor_sight", result)
    commands.targetDesignation.mode = "avoid"
    local rescue = score(actor, player, scene)
    assert(rescue.choice == "climbing", "rescue should keep the avoided contact eligible")
    emit("score", "avoid_overridden_for_rescue", rescue)
    SC.ZombieAttack = old
    f.clock = f.clock + 1000
    local expired = score(actor, player, scene)
    expired.designationCleared = commands.targetDesignation == nil
    emit("score", "expired_designation", expired)
    commands.targetDesignation = { actor = hidden, mode = "focus", untilAt = f.clock + 1000 }
    hidden.dead = true
    local gone = score(actor, player, scene)
    gone.designationCleared = commands.targetDesignation == nil
    emit("score", "gone_designation", gone)
end

local function woundAndMotion(f, emit)
    local x, y = 34, -33
    LosUtil.openGround(x, y, 5)
    local actor = f.actor("score-wounds", x, y, { forwardX = 1, forwardY = 0 })
    holdItem(f, actor, false)
    local edge = zombie(f, "edge", x + 2, y)
    local near = zombie(f, "near", x + 1, y + 1)
    local closing = zombie(f, "closing", x + 4, y)
    local scene = snapshot({
        target(edge, 4), target(near, 2), target(closing, 16),
    }, { time = f.clock, reachableImmediateCount = 1 })
    Combat.scoreTargets(actor, nil, scene)
    -- Seed health while the near and edge contacts are unwounded. The next
    -- actual sample sees new health and a target that walked two tiles closer.
    edge.health, near.health = 0.5, 0.5
    closing.worldX = actor:getX() + 2
    f.clock = f.clock + 610
    scene.time = f.clock
    emit("score", "wounded_edge_and_closing", score(actor, nil, scene))
    scene.reachableImmediateCount = 0
    scene.threats[3].closingSpeed, scene.threats[3].timeToImpactMs = -0.2, 9999
    emit("score", "wounds_with_no_contact", score(actor, nil, scene))
    scene.threats[3].closingSpeed, scene.threats[3].timeToImpactMs = 2.5, 400
    emit("score", "snapshot_impact_without_a_local_sample", score(actor, nil, scene))
    scene.squadPlan = { mode = "disengage" }
    emit("score", "wounds_while_disengaging", score(actor, nil, scene))
    scene.squadPlan, scene.encircled = nil, true
    emit("score", "wounds_while_encircled", score(actor, nil, scene))
end

local function avoidance(f, emit)
    local x, y = 30, -40
    LosUtil.openGround(x, y, 8)
    local actor = f.actor("score-avoid", x, y, { forwardX = 1, forwardY = 0 })
    local threat = zombie(f, "avoided", x + 5, y)
    local close = zombie(f, "close", x + 1, y)
    local scene = snapshot({ target(threat, 25), target(close, 1) })
    local commands = SC.Commands.peek(actor)
    commands.targetDesignation = { actor = threat, mode = "avoid", untilAt = f.clock + 3000 }
    emit("score", "avoid_at_range", score(actor, nil, scene))
    scene.threats[1].attacking = true
    assert(not SC.ZombieFacts.get(threat).attacking, "snapshot-only attack must be idle in live facts")
    emit("score", "avoid_snapshot_attacking", score(actor, nil, scene))
    scene.threats[1].attacking, threat.attacking = false, true
    SC.ZombieFacts.forget(threat)
    assert(SC.ZombieFacts.get(threat).attacking, "native-only attack fixture must be live")
    emit("score", "avoid_native_attacking", score(actor, nil, scene))
    commands.targetDesignation.actor = close
    emit("score", "avoid_adjacent", score(actor, nil, scene))
end

local function limitsAndClaims(f, emit)
    local x, y = 38, -40
    LosUtil.openGround(x, y, 8)
    local actor = f.actor("score-bounds", x, y, { forwardX = 1, forwardY = 0 })
    local incumbent = zombie(f, "incumbent", x + 5, y + 2)
    local nearer = zombie(f, "nearer", x + 2, y)
    local overflow = zombie(f, "over_limit", x + 1, y)
    local lower = zombie(f, "low", x + 6, y)
    local scene = snapshot({ target(nearer, 1.75 ^ 2), target(incumbent, 3.75 ^ 2),
        target(lower, 36), target(overflow, 1, { attacking = true }) })
    local bounds = { perceptionThreatLimit = 3, combatLiveLosChecksPerPulse = 2 }
    emit("score", "incumbent_checked_before_distance_tie", score(actor, nil, scene, incumbent, bounds))
    local sight = actor.CanSee
    function actor:CanSee(candidate)
        if candidate == incumbent then return false end
        return sight(self, candidate)
    end
    bounds.combatLiveLosChecksPerPulse = 1
    local noWinner = score(actor, nil, scene, incumbent, bounds)
    assert(noWinner.sightCount == 1 and noWinner.choice == nil, "blocked incumbent must spend the sole check")
    emit("score", "blocked_incumbent_spends_budget", noWinner)
    Combat.peek(actor).cohortKey = "score-claim"
    local first, second = f.actor("primary", x, y - 1), f.actor("support", x, y + 1)
    local claim = Combat._claimTargetForTests
    claim(nearer, first, f.clock, "score-claim", "primary", "attack", 2)
    claim(incumbent, first, f.clock, "score-foreign", "primary", "attack", 2)
    emit("score", "foreign_claim_ignored", score(actor, nil, scene))
    claim(nearer, first, f.clock, "score-claim", "primary", "attack", 2)
    emit("score", "primary_claim_penalty", score(actor, nil, scene))
    claim(nearer, second, f.clock, "score-claim", "support", "tracking", 2)
    emit("score", "dual_claim_penalty", score(actor, nil, scene))
    claim(nearer, actor, f.clock, "score-claim", "support", "tracking", 2)
    emit("score", "own_support_no_penalty", score(actor, nil, scene))
end

local function nearbyGrounded(f, emit)
    local x, y = 48, -39
    LosUtil.openGround(x, y, 6)
    local actor = f.actor("score-nearby-grounded", x, y, { forwardX = 1, forwardY = 0 })
    local far = zombie(f, "first_scan_contact", x + 5, y)
    local prone = zombie(f, "designated_grounded", x + 1, y, { onFloor = true })
    zombie(f, "standing_left", x, y - 1)
    zombie(f, "standing_right", x, y + 1)
    local scene = snapshot({ target(far, 25), target(prone, 1) })
    local commands = SC.Commands.peek(actor)
    commands.targetDesignation = { actor = prone, mode = "focus", untilAt = f.clock + 1000 }
    local direct = score(actor, nil, scene, nil,
        { perceptionThreatLimit = 2, combatLiveLosChecksPerPulse = 1 })
    assert(direct.choice == prone.id, "direct scoring should select the focused prone contact")
    emit("score", "grounded_from_snapshot", direct)

    local config, canSee = U.config, U.canSee
    U.config = function(key)
        if key == "perceptionThreatLimit" or key == "combatLiveLosChecksPerPulse" then return 1 end
        return config(key)
    end
    local initial = Combat.scoreTargets(actor, nil, scene)
    local before, addedChecks = ids(initial), {}
    U.canSee = function(observer, candidate)
        addedChecks[#addedChecks + 1] = candidate.id
        return canSee(observer, candidate)
    end
    local active = { kind = "score", terms = {}, sight = {} }
    spy.active = active
    SC_TEST_CAPTURED_LOCALS.SCCombat.addNearbyGrounded(actor, nil, scene, initial)
    spy.active, U.canSee, U.config = nil, canSee, config
    local added = assert(active.terms[prone], "nearby grounded fallback did not add the prone contact")
    emit("score", "grounded_after_bounded_scan", { before = before, after = ids(initial),
        nearbySight = addedChecks, nearbySightCount = #addedChecks, terms = added.terms, score = added.total })
end

local function observePair(f, emit, name, actor, scene, state, preferred, offers, settings)
    local config = U.config
    U.config = function(key)
        if key == "combatTargetActionCandidates" then return 2 end
        if key == "combatTargetActionHardCap" then return 3 end
        return config(key)
    end
    local active = { kind = "pair", offers = offers, evaluations = {} }
    local before = state.targetCommitUntil
    local commands = { combatDoctrine = settings.doctrine, order = "stay", recruited = true }
    spy.active = active
    local result = Combat._selectViablePairForTests(actor, nil, scene, scene.threats, commands,
        state, f.clock, settings.preference, preferred, {})
    spy.active, U.config = nil, config
    assert(active.targets ~= nil and active.pairs ~= nil, "pair observation missing")
    emit("pair", name, {
        hardCap = active.hardCap, desired = active.desired, targets = active.targets,
        evaluated = active.evaluations, viable = active.viable, committedEvaluated = active.committedEvaluated,
        ranked = active.pairs, withdrawal = active.withdrawal, choice = spy.pairFacts(result),
        commit = active.commit, previousCommit = before and before - f.clock,
        nextCommit = state.targetCommitUntil and state.targetCommitUntil - f.clock,
    })
end

local function pairSelection(f, emit)
    local x, y = 32, -47
    LosUtil.openGround(x, y, 10)
    local actor = f.actor("pair-sword", x, y, { forwardX = 1, forwardY = 0 })
    holdItem(f, actor, false)
    local rows = {
        target(zombie(f, "alpha", x + 2, y), 4, { score = 100 }),
        target(zombie(f, "bravo", x + 3, y), 9, { score = 80 }),
        target(zombie(f, "cap_excluded", x + 4, y), 16, { score = 60 }),
        target(zombie(f, "committed", x + 5, y), 25, { score = 40 }),
    }
    local scene = snapshot(rows)
    local offers = {
        alpha = {{ "melee", 50 }, { "shove", 50 }, { "retreat", 30 }, { "escape", 28 }},
        bravo = {{ "approach", 55 }, { "retreat", 900 }},
        cap_excluded = {{ "melee", 900 }},
        committed = {{ "melee", 45 }},
    }
    local settings = { doctrine = "weapons_free", preference = "melee" }
    local incumbent = rows[4].actor
    observePair(f, emit, "committed_replaces_last_at_cap", actor, scene,
        { target = incumbent, targetCommitUntil = f.clock + 600 }, rows[1], offers, settings)
    observePair(f, emit, "expired_commit_switches", actor, scene,
        { target = incumbent, targetCommitUntil = f.clock - 1 }, rows[1], offers, settings)
    rows[1].playerDesignation = "focus"
    observePair(f, emit, "designated_target_breaks_commit", actor, scene,
        { target = incumbent, targetCommitUntil = f.clock + 600 }, rows[1], offers, settings)
    rows[1].playerDesignation = nil
    offers.alpha = {{ "retreat", 30 }, { "escape", 48 }}
    offers.committed = {{ "retreat", 1000 }}
    observePair(f, emit, "only_preferred_withdrawal_competes", actor, scene,
        { target = incumbent, targetCommitUntil = f.clock + 600 }, rows[1], offers, settings)
    observePair(f, emit, "no_viable_pairs", actor, scene, {}, nil, {}, settings)
    rows[1].actor.worldX, rows[1].distanceSq = actor:getX() + 1.4, 1.4 ^ 2
    observePair(f, emit, "production_melee_offers", actor, scene, {}, rows[1], nil, settings)
end

local function firearmPair(f, emit)
    local x, y = 42, -48
    LosUtil.openGround(x, y, 10)
    local actor = f.actor("pair-gunner", x, y, { forwardX = 1, forwardY = 0 })
    holdItem(f, actor, true)
    local fresh = zombie(f, "fresh", x + 5, y)
    local wounded = zombie(f, "wounded", x + 6, y)
    Combat._woundedTargetScoreForTests(wounded, 36, f.clock, 12)
    wounded.health = 0.45
    f.clock = f.clock + 650
    local a, b = target(fresh, 25, { score = 70 }), target(wounded, 36, { score = 69 })
    local scene = snapshot({ a, b }, { reachableImmediateCount = 0 })
    local offers = { fresh = {{ "shoot", 50 }}, wounded = {{ "shoot", 50 }, { "hold_range", 50 }} }
    local settings = { doctrine = "ranged_support", preference = "firearm" }
    observePair(f, emit, "wounded_gun_candidate_breaks_focus", actor, scene,
        { target = fresh, targetCommitUntil = f.clock - 1 }, a, offers, settings)
    wounded.health = 2
    f.clock = f.clock + 650
    offers.wounded[1][2] = 56
    observePair(f, emit, "unwounded_gun_candidate_keeps_focus", actor, scene,
        { target = fresh, targetCommitUntil = f.clock - 1 }, a, offers, settings)
    observePair(f, emit, "production_firearm_offers", actor, scene, {}, a, nil, settings)
end

local function scoringLease(f)
    local actor = f.actor("score-lease", 30, -18, { forwardX = 1, forwardY = 0 })
    local enemy = zombie(f, "score-lease-target", 31, -18)
    local scene = snapshot({ target(enemy, 1) })
    local blank = snapshot({})
    Combat.scoreTargets(actor, nil, blank)
    local state = Combat.peek(actor)
    local original = assert(state.targetScoringContext)
    local canSee = U.canSee
    U.canSee = function(observer, candidate)
        assert(state.targetScoringContext == nil, "running scorer left a leased context on state")
        assert(#Combat.scoreTargets(actor, nil, blank) == 0, "nested score received outer candidates")
        assert(state.targetScoringContext ~= original, "nested score reused the outer lease")
        return canSee(observer, candidate)
    end
    local rows = Combat.scoreTargets(actor, nil, scene)
    U.canSee = canSee
    assert(#rows == 1 and rows[1].actor == enemy and state.targetScoringContext == original
        and emptyLease(original), "outer score did not restore its empty lease")

    U.canSee = function() error("fixture_scoring_throws") end
    local called, reason = pcall(Combat.scoreTargets, actor, nil, scene)
    U.canSee = canSee
    assert(not called and tostring(reason):find("fixture_scoring_throws") and state.targetScoringContext == nil,
        "a thrown score must not recycle partial candidates")
    local recovered = Combat.scoreTargets(actor, nil, scene)
    local reused = state.targetScoringContext
    assert(#recovered == 1 and recovered[1].actor == enemy and reused ~= original
        and emptyLease(reused), "next score must recover with an empty candidate lease")
end

function matrix.targets(f, emit)
    scoringLease(f)
    mixedScoring(f, emit)
    woundAndMotion(f, emit)
    avoidance(f, emit)
    limitsAndClaims(f, emit)
    nearbyGrounded(f, emit)
    pairSelection(f, emit)
    firearmPair(f, emit)
    matrix.overrunAndGates(f, emit)
end
