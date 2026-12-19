-- SPDX-License-Identifier: MIT
local matrix = assert(SC_COMBAT_RETREAT_MATRIX)
local SC = LivingFellows
local Combat, U, Nav = SC.Combat, SC.GameplayUtil, SC.Navigation
local now = 50000

local function squareKey(square)
    return square and U.squareKey(square) or false
end

local function actorId(actor)
    return actor and actor.id or false
end

local function planFacts(plan)
    if not plan then return false end
    local assignments, reserved = {}, {}
    for owner, destination in pairs(plan.assignments) do
        assignments[owner.id] = squareKey(destination)
    end
    for destination, owner in pairs(plan.reserved) do
        reserved[destination] = owner.id
    end
    return {
        cohort = plan.cohort, floor = plan.floor, createdAt = plan.createdAt,
        expires = plan.expires, direction = { x = plan.directionX, y = plan.directionY },
        source = actorId(plan.source), danger = plan.danger,
        assignments = assignments, reserved = reserved,
    }
end

local function stateFacts(state)
    local lane = state.breakoutLane
    return {
        retreating = state.retreating, retreatUntil = state.retreatUntil,
        blockedKey = state.retreatBlockedKey, blockedUntil = state.retreatBlockedUntil,
        safeGroundAbandoned = state.safeGroundAbandoned, route = state.retreatGoalKey,
        breakoutLane = lane and {
            zombie = lane.zombie.id, square = squareKey(lane.square),
            beyond = squareKey(lane.beyond), expires = lane.expires,
        } or false,
    }
end

local function contact(f, name, actor, distance, options)
    options = options or {}
    local x, y = actor:getX(), actor:getY()
    local zombie = f.zombie(math.floor(x + distance), math.floor(y), { onFloor = options.floor })
    zombie.id = name
    function zombie:getX() return x + distance end
    if options.crawling then
        function zombie:isCrawling() return true end
    end
    return {
        actor = zombie, square = zombie.square, distanceSq = distance ^ 2,
        visible = options.visible ~= false, bearing = "front", attacking = options.attacking == true,
        posture = options.floor and "downed" or "upright", closingSpeed = options.closing,
    }
end

local function moveFacts(mode, intent)
    return {
        mode = mode, action = intent.action, square = squareKey(intent.targetSquare),
        target = actorId(intent.target), awayFrom = actorId(intent.awayFrom),
        dx = intent.dx, dy = intent.dy, enginePath = intent.enginePath == true,
        urgent = intent.urgent == true, escapeSpeedOverride = intent.escapeSpeedOverride == true,
        survivalCritical = intent.survivalCritical == true, breakout = intent.breakout == true,
        lateral = intent.lateral == true, collisionRecovery = intent.collisionRecovery == true,
        retreatCounter = intent.retreatCounter == true, lastStand = intent.lastStand == true,
        floorAttack = intent.floorAttack == true, groundedAttack = intent.groundedAttack == true,
        lineOfSightChecked = intent.lineOfSightChecked == true,
        friendlyFireChecked = intent.friendlyFireChecked == true,
        anticipatorySwing = intent.anticipatorySwing == true, anticipatoryLead = intent.anticipatoryLead,
        closingSpeed = intent.closingSpeed, doctrine = intent.combatDoctrine,
        weapon = intent.weapon and intent.weapon:getFullType(),
    }
end

local function routeFacts(mode, square, intent)
    return {
        mode = mode, action = intent.action, square = squareKey(square),
        player = actorId(intent.player), awayFrom = actorId(intent.awayFrom),
        ladderRetreat = intent.ladderRetreat == true,
        ladderLink = intent.ladderLink and intent.ladderLink.id,
        movingTarget = intent.movingTarget == true, regroupTether = intent.regroupTether == true,
        urgent = intent.urgent == true, escapeSpeedOverride = intent.escapeSpeedOverride == true,
        survivalCritical = intent.survivalCritical == true, sameSquare = intent.requireSameSquare == true,
        arrivalDistance = intent.arrivalDistance, rememberedPlan = intent.retreatPlan and intent.retreatPlan.id,
        sharedPlan = intent.sharedRetreat and intent.sharedRetreat.cohort,
    }
end

local function withOverrides(overrides, callback)
    for _, row in ipairs(overrides) do
        row.original = row[1][row[2]]
        row[1][row[2]] = row[3]
    end
    local ok, first, second, third = pcall(callback)
    for _, row in ipairs(overrides) do row[1][row[2]] = row.original end
    if not ok then error(first) end
    return first, second, third
end

local function candidate(square, score, danger)
    return { square = square, score = score, danger = danger or 0 }
end

local function retreatScene(f, name, options)
    local x, y = 32, 24
    LosUtil.openGround(x, y, 6)
    local nameId = "retreat-" .. name
    local actor = f.actor(nameId, x, y, { forwardX = 1, forwardY = 0 })
    if options.injured then actor.body.health = 45 end
    local target = contact(f, nameId .. "-target", actor, options.ahead and -1 or 1)
    local rememberedX = x - (options.distant and 16 or options.rememberedOutsideDirect and 6 or 2)
    local squares = {
        first = f.cell:getGridSquare(x - 3, y, 0),
        shared = f.cell:getGridSquare(x - 2, y - 1, 0),
        remembered = f.cell:getGridSquare(rememberedX, y + 1, 0),
        ground = f.cell:getGridSquare(x + 1, y + 3, 0),
        ladder = f.cell:getGridSquare(x + 2, y + 3, 1),
    }
    local snapshot = { threats = { target }, allies = {}, escapeSquares = {} }
    if options.noThreat then snapshot.threats, target = {}, nil end
    if options.noAssignedThreat then target = nil end
    if options.escape then
        snapshot.escapeSquares[1] = candidate(squares.first, 2)
        if options.shared then snapshot.escapeSquares[2] = candidate(squares.shared, 11) end
    end
    if options.alternatives then
        -- Repeat the preferred square in the list. It must never take
        -- a distinct fallback slot once already tried.
        local more = {
            second = f.cell:getGridSquare(x - 3, y - 1, 0),
            third = f.cell:getGridSquare(x - 3, y + 1, 0),
            fourth = f.cell:getGridSquare(x - 4, y + 1, 0),
        }
        squares.second, squares.third, squares.fourth = more.second, more.third, more.fourth
        snapshot.escapeSquares[2] = candidate(squares.first, 1)
        for index, key in ipairs({ "second", "third", "fourth" }) do
            snapshot.escapeSquares[index + 2] = candidate(more[key], 1)
        end
        if options.allTriedSlots then
            squares.fifth = f.cell:getGridSquare(x - 5, y, 0)
            snapshot.escapeSquares[#snapshot.escapeSquares + 1] = candidate(squares.fourth, 1)
            snapshot.escapeSquares[#snapshot.escapeSquares + 1] = candidate(squares.fifth, 1)
        elseif options.extendedAlternatives then
            for index, key in ipairs({ "fifth", "sixth", "seventh", "eighth" }) do
                local square = f.cell:getGridSquare(x - 4 - index, y, 0)
                squares[key] = square
                snapshot.escapeSquares[#snapshot.escapeSquares + 1] = candidate(square, 1)
            end
        end
    end
    local state = { cohortKey = nameId, retreating = false, retreatUntil = now - 200 }
    if options.ground then
        local seat = options.ground == "current" and actor.square or squares.ground
        state.guardPost = {
            auto = true, serial = 8, post = { kind = "ground" }, position = {
                x = seat:getX(), y = seat:getY(), z = seat:getZ(),
            },
        }
    end
    if options.door then
        state.guardPost = { post = { kind = "door", x = x, y = y, dx = 1, dy = 0 } }
    end
    if options.blocked then
        state.retreatBlockedKey = squareKey(squares[options.blocked])
        state.retreatBlockedUntil = now + 200
    end
    if options.lane then
        local victim = snapshot.threats[1].actor
        squares.beyond = f.cell:getGridSquare(x + 2, y, 0)
        state.breakoutLane = {
            zombie = victim, square = victim.square, beyond = squares.beyond,
            expires = now + (options.lane == "expired" and -100 or 100),
        }
    end
    local player
    if options.tether then
        local anchorX = options.tether == "edge" and x - 14 or x + 16
        player = f.actor(nameId .. "-anchor", anchorX, y, { className = "IsoPlayer", recruited = false })
        squares.anchor = player.square
    end
    return {
        actor = actor, target = target, player = player, snapshot = snapshot,
        squares = squares, state = state,
        commands = { recruited = true, order = player and "follow" or "stay" },
    }
end

local function routeSource(destination, intent)
    if intent.ladderRetreat then return "ladder" end
    if intent.requireSameSquare then return "safe_ground" end
    if intent.regroupTether then return "tether" end
    if intent.retreatPlan then return "remembered_route" end
    return destination .. "_route"
end

local function moveSource(intent)
    if intent.breakout then return intent.action == "shove" and "breakout_shove" or "breakout_run" end
    if intent.enginePath then return "engine_escape" end
    if intent.action == "corner_escape" then return "corner_escape" end
    return "direct_retreat"
end

function matrix.runRetreat(f, name, options)
    local scene = retreatScene(f, name, options)
    if options.otherReservation then
        local owner = f.actor("retreat-" .. name .. "-owner", 32, 25, {})
        local destination = assert(scene.squares[options.otherReservation])
        local reserved = Combat._sharedRetreatSquareForTests(owner, scene.state,
            { escapeSquares = { candidate(destination, 10) } }, scene.target, now)
        assert(reserved == destination, name .. " did not reserve the other actor's square")
    end
    local calls, labels, answered = {}, {}, nil
    for label, square in pairs(scene.squares) do labels[squareKey(square)] = label end
    local function record(method, source, observed, accepted)
        observed.method, observed.source, observed.accepted = method, source, accepted
        calls[#calls + 1] = observed
        if accepted then answered = source end
    end
    local function request(_, destination, mode, intent)
        local source = routeSource(labels[squareKey(destination)] or "other", intent)
        local accepted = options.routes and options.routes[source] == true or false
        record("request", source, routeFacts(mode, destination, intent), accepted)
        return accepted, "native_" .. source
    end
    local overrides = {
        { U, "nowMs", function() return now end },
        { Nav, "ladderRetreatTarget", function()
            calls[#calls + 1] = { method = "ladder_target", available = options.ladder == true }
            if options.ladder then return scene.squares.ladder, { id = "fixture_ladder" } end
        end },
        { Nav, "retreatTarget", function()
            calls[#calls + 1] = { method = "remembered_target", available = options.remembered == true }
            if options.remembered then
                return scene.squares.remembered, { id = "fixture_remembered", danger = options.rememberedDanger }
            end
        end },
        { Nav, "openSegment", function(_, x, y, z)
            local destination = f.cell:getGridSquare(x, y, z)
            calls[#calls + 1] = { method = "open_segment", square = squareKey(destination), open = options.direct == true }
            return options.direct == true
        end },
        { Nav, "request", not options.noRequest and request or nil },
        { U, "move", function(_, mode, intent)
            local source = moveSource(intent)
            local accepted = options.moves and options.moves[source] == true or false
            record("move", source, moveFacts(mode, intent), accepted)
            return accepted, "native_" .. source
        end },
    }
    local triedSquares
    if options.allTriedSlots then
        local retreat = assert(SC_TEST_CAPTURED_LOCALS.SCCombat.Retreat)
        local recycle = retreat.recycleExecution
        overrides[#overrides + 1] = { retreat, "recycleExecution", function(state, context)
            assert(context.triedCount == 6, "expected six distinct route attempts")
            triedSquares = {}
            for index, label in ipairs({ "remembered", "first", "second", "third", "fourth", "fifth" }) do
                local key = context[index]
                assert(key == squareKey(scene.squares[label]), "unexpected retreat slot " .. index
                    .. " for " .. label .. ". Duplicate routes must not spend a slot.")
                triedSquares[index] = key
            end
            recycle(state, context)
            assert(context[6] == nil, "retreat slot 6 was not cleared")
        end }
    end
    local before = stateFacts(scene.state)
    local accepted, reason = withOverrides(overrides, function()
        return Combat._executeRetreatForTests(scene.actor, scene.player, scene.snapshot,
            scene.target, options.critical == true, scene.state, scene.commands)
    end)
    local recycled = scene.state.retreatExecutionContext
    assert(type(recycled) == "table", "retreat execution must return the context after " .. name)
    for key in pairs(recycled) do error("retreat execution retained " .. key .. " after " .. name) end
    local plan = SC_TEST_CAPTURED_LOCALS.SCCombat.retreatPlans[scene.state.cohortKey .. ":0"]
    local facts = {
        accepted = accepted, reason = reason, answered = answered or false,
        calls = calls, before = before, after = stateFacts(scene.state), shared = planFacts(plan),
        triedSquares = triedSquares,
    }
    assert(facts.answered == options.answer,
        name .. " answered " .. tostring(facts.answered) .. " instead of " .. tostring(options.answer))
    return facts
end

local function retreatCases(f, emit)
    local cases = {
        { "safe-ground-before-ladder", ground = true, ladder = true, remembered = true,
            routes = { safe_ground = true, ladder = true }, answer = "safe_ground" },
        { "safe-ground-refused-uses-ladder", ground = true, ladder = true,
            routes = { ladder = true }, answer = "ladder" },
        { "safe-ground-at-seat-abandons", ground = "current", ladder = true,
            routes = { ladder = true }, answer = "ladder" },
        { "ladder-before-remembered", ladder = true, remembered = true,
            routes = { ladder = true, remembered_route = true }, answer = "ladder" },
        { "ladder-unavailable-uses-shared", escape = true, shared = true, direct = true,
            moves = { direct_retreat = true }, answer = "direct_retreat" },
        { "ladder-refused-uses-remembered", ladder = true, remembered = true,
            routes = { remembered_route = true }, answer = "remembered_route" },
        { "shared-overrides-first-escape", escape = true, shared = true,
            routes = { first_route = true, shared_route = true }, answer = "shared_route" },
        { "shared-unavailable-uses-remembered", remembered = true,
            routes = { remembered_route = true }, answer = "remembered_route" },
        { "remembered-before-shared-direct", escape = true, shared = true, remembered = true,
            rememberedOutsideDirect = true, direct = true, moves = { direct_retreat = true },
            routes = { remembered_route = true, shared_route = true }, answer = "remembered_route" },
        { "remembered-direct-before-remembered-route", remembered = true, direct = true,
            moves = { direct_retreat = true }, routes = { remembered_route = true }, answer = "direct_retreat" },
        { "remembered-too-far-uses-shared", escape = true, shared = true, remembered = true, distant = true,
            routes = { remembered_route = true, shared_route = true }, answer = "shared_route" },
        { "unsafe-remembered-yields-to-clear-shared", escape = true, shared = true, remembered = true,
            rememberedDanger = 5, routes = { remembered_route = true, shared_route = true }, answer = "shared_route" },
        { "direct-line-closed-uses-route", escape = true, routes = { first_route = true },
            answer = "first_route" },
        { "direct-native-refusal-uses-route", escape = true, direct = true,
            routes = { first_route = true }, answer = "first_route" },
        { "direct-threat-ahead-skips-open-segment", escape = true, ahead = true, direct = true,
            moves = { direct_retreat = true }, routes = { first_route = true }, answer = "first_route" },
        { "preferred-route-refusal-tries-other-candidates", escape = true, shared = true,
            routes = { first_route = true }, answer = "first_route" },
        { "fallback-budget-and-duplicate-route", escape = true, alternatives = true,
            routes = { fourth_route = true }, moves = { engine_escape = true }, answer = "fourth_route" },
        { "six-tried-squares-refused", remembered = true, escape = true, alternatives = true,
            allTriedSlots = true, moves = { corner_escape = true }, answer = "corner_escape" },
        { "route-refusal-uses-engine-path", escape = true, shared = true,
            moves = { engine_escape = true }, answer = "engine_escape" },
        { "engine-path-before-tether", escape = true, tether = "edge",
            routes = { tether = true }, moves = { engine_escape = true }, answer = "engine_escape" },
        { "engine-path-refusal-uses-tether", escape = true, tether = "edge",
            routes = { tether = true }, answer = "tether" },
        { "tether-hard-leash-uses-anchor", tether = true, escape = true,
            routes = { first_route = true, tether = true }, answer = "tether" },
        { "blocked-route-does-not-try-engine-path", escape = true, shared = true, blocked = "shared",
            moves = { engine_escape = true, corner_escape = true }, answer = "corner_escape" },
        { "door-post-skips-ladder-and-holds-outside-route", door = true, ladder = true,
            escape = true, remembered = true, routes = { ladder = true, remembered_route = true, first_route = true },
            moves = { engine_escape = true, corner_escape = true }, answer = "corner_escape" },
        { "no-tether-critical-breakout-shove", critical = true, injured = true,
            moves = { breakout_shove = true, corner_escape = true }, answer = "breakout_shove" },
        { "breakout-run-follows-shove", critical = true, injured = true, lane = "ready",
            moves = { breakout_run = true, breakout_shove = true }, answer = "breakout_run" },
        { "expired-breakout-rechecks-shove", critical = true, injured = true, lane = "expired",
            moves = { breakout_run = true, breakout_shove = true }, answer = "breakout_shove" },
        { "breakout-refusal-uses-corner", critical = true, injured = true,
            moves = { corner_escape = true }, answer = "corner_escape" },
        { "breakout-run-refusal-retains-lane", critical = true, injured = true, lane = "ready",
            moves = { corner_escape = true }, answer = "corner_escape" },
        { "stable-health-skips-breakout", critical = true, lane = "ready",
            moves = { breakout_run = true, corner_escape = true }, answer = "corner_escape" },
        { "corner-uses-snapshot-threat", noAssignedThreat = true,
            moves = { corner_escape = true }, answer = "corner_escape" },
        { "corner-refused", answer = false },
        { "corner-direction-unavailable", noThreat = true, answer = false },
    }
    for _, row in ipairs(cases) do emit("retreat", row[1], matrix.runRetreat(f, row[1], row)) end
end

local function sharedCases(f, emit)
    local scene = retreatScene(f, "shared-selection", { escape = true, shared = true })
    local second = f.actor("retreat-shared-second", 32, 23, { forwardX = 1, forwardY = 0 })
    local choose = Combat._sharedRetreatSquareForTests
    local function step(name, actor, at)
        local destination, plan, why = choose(actor, scene.state, scene.snapshot, scene.target, at,
            scene.player, scene.commands)
        emit("shared", name, { destination = squareKey(destination), reason = why, plan = planFacts(plan) })
        return destination, plan
    end
    local destination, plan = step("reserve-aligned-square", scene.actor, now)
    assert(destination == scene.squares.shared and plan.reserved[squareKey(destination)] == scene.actor)
    local other, again = step("second-actor-gets-different-square", second, now + 1)
    assert(other == scene.squares.first and again == plan)
    local held = step("reuse-assignment", scene.actor, now + 2)
    assert(held == destination)
    destination.solid = true
    local unavailable = step("invalid-assignment-frees-reservation", scene.actor, now + 3)
    destination.solid = nil
    assert(unavailable == nil and plan.reserved[squareKey(destination)] == nil)
    local expired, renewed = step("expired-plan-can-reuse-square", scene.actor, plan.expires)
    assert(expired == destination and renewed ~= plan)
end

local function defenseScene(f, name, options)
    local x, y = 44, 34
    LosUtil.openGround(x, y, 7)
    local actor = f.actor("defense-" .. name, x, y, { forwardX = 1, forwardY = 0 })
    local distance = options.distance or 1
    local target = contact(f, "defense-" .. name .. "-target", actor, distance, options)
    if options.gone then target.actor.dead = true end
    local snapshot = {
        threats = { target }, allies = {},
        escapeSquares = options.exit and { candidate(f.cell:getGridSquare(x - 3, y, 0), 0) } or {},
        closeImmediateCount = options.immediate or 1, closeThreatCount = options.immediate or 1,
        encircled = options.encircled == true,
    }
    if options.other then snapshot.threats[2] = contact(f, "defense-" .. name .. "-alternate", actor, options.other) end
    if options.proneAlly then
        local ally = f.actor("defense-" .. name .. "-ally", x, y + 1, {})
        ally.worldX, ally.worldY = actor:getX() + 0.7, actor:getY()
        function ally:isOnFloor() return true end
        snapshot.allies[1] = { actor = ally }
    end
    local weapon
    if options.weapon then
        local ranged = options.weapon == "pistol"
        local item = f.item(ranged and "Base.Pistol" or "Base.Crowbar", "Weapon", {
            range = ranged and 8 or 1.5, minRange = ranged and 0 or 0.61,
            ranged = ranged, ammo = ranged and 5 or 0, maxAmmo = ranged and 15 or 0,
        })
        function item:getMinAngle() return 0.75 end
        function item:getRangeMod() return 1 end
        actor.inventory:AddItem(item)
        actor:setPrimaryHandItem(item)
        local _, _, selected = Combat.meleeRange(actor, item)
        selected.equipped = true
        weapon = selected
    end
    return actor, target, snapshot, weapon
end

local function observeDefense(options, callback)
    local moves = {}
    local accepted, reason, hit = withOverrides({
        { U, "move", function(_, mode, intent)
            local facts = moveFacts(mode, intent)
            facts.accepted = options.refuse ~= true
            moves[#moves + 1] = facts
            return facts.accepted, "fixture_native"
        end },
        { U, "nowMs", function() return now end },
    }, callback)
    return { accepted = accepted, reason = reason, hit = actorId(hit and hit.actor), moves = moves }
end

function matrix.retreatCounter(f, name, options)
    local actor, target, snapshot, weapon = defenseScene(f, "counter-" .. name, options)
    local state = { lastRetreatCounterAt = options.recent and now - 100 or nil }
    local prior = state.lastRetreatCounterAt
    local orders = { combatDoctrine = options.doctrine or "weapons_free", holdFire = options.holdFire == true }
    local assessment = {
        immediate = options.immediate or 1, risk = options.risk or 30,
        readiness = { health = options.health or 100, endurance = 1, enduranceReserve = 0.25 },
    }
    local facts = observeDefense(options, function()
        return Combat._executeRetreatCounterForTests(actor, nil, snapshot, target, weapon, orders,
            assessment, state, now)
    end)
    local claim = SC_TEST_CAPTURED_LOCALS.SCCombat.actorClaims[actor]
    facts.claim = claim and { target = actorId(claim.target), role = claim.role } or false
    facts.previousCounterAt, facts.lastCounterAt = prior, state.lastRetreatCounterAt
    return facts
end

local function counterCases(f, emit)
    local cases = {
        { "unarmed-shove", outcome = "retreat_shove" },
        { "shove-native-refused", refuse = true, outcome = false },
        { "counter-cooldown", recent = true, outcome = false },
        { "counter-encircled", encircled = true, outcome = false },
        { "counter-risk", risk = 77, outcome = false },
        { "counter-contact-gone", gone = true, outcome = false },
        { "fast-melee", weapon = "crowbar", exit = true, outcome = "retreat_melee" },
        { "fast-melee-before-risk-gate", risk = 77, weapon = "crowbar", exit = true, distance = 1.46,
            outcome = "retreat_melee" },
        { "outer-band-melee-obeys-risk-gate", risk = 77, weapon = "crowbar", exit = true, distance = 1.46,
            health = 80, outcome = false },
        { "grounded-contact-sends-standing-melee", weapon = "crowbar", exit = true, floor = true,
            outcome = false },
        { "grounded-contact-sends-unarmed-shove", floor = true, outcome = false },
        { "outer-band-melee", weapon = "crowbar", exit = true, distance = 1.46, health = 80,
            outcome = "retreat_melee" },
        { "anticipatory-melee", weapon = "crowbar", exit = true, distance = 1.72, closing = 1,
            outcome = "retreat_anticipatory_melee" },
        { "cover-fire", weapon = "pistol", distance = 5, outcome = "retreat_cover_fire" },
        { "cover-fire-hold-fire", weapon = "pistol", distance = 5, holdFire = true, outcome = false },
        { "cover-fire-stealth", weapon = "pistol", distance = 5, doctrine = "stealth", outcome = false },
    }
    for _, options in ipairs(cases) do
        local name = options[1]
        local facts = matrix.retreatCounter(f, name, options)
        assert((facts.reason or false) == options.outcome, name .. " answered " .. tostring(facts.reason))
        emit("counter", name, facts)
    end
end

local function lastStandCases(f, emit)
    local cases = {
        { "upright-melee", weapon = "crowbar", outcome = "last_stand_melee" },
        { "floor-melee", weapon = "crowbar", floor = true, outcome = "last_stand_melee" },
        { "prone-ally-blocks-floor-melee", weapon = "crowbar", floor = true, proneAlly = true, outcome = false },
        { "unarmed-shove", outcome = "last_stand_shove" },
        { "unarmed-floor-no-shove", floor = true, outcome = false },
        { "native-refusal", weapon = "crowbar", refuse = true, outcome = false },
        { "preferred-target-outside-reach", weapon = "crowbar", distance = 5, other = 1,
            outcome = "last_stand_melee" },
        { "upright-preferred-to-near-floor", weapon = "crowbar", floor = true, distance = 0.8, other = 1.2,
            outcome = "last_stand_melee" },
    }
    for _, options in ipairs(cases) do
        local name = options[1]
        local actor, target, snapshot, weapon = defenseScene(f, "last-stand-" .. name, options)
        local facts = observeDefense(options, function()
            return Combat._executeLastStandForTests(actor, nil, snapshot, target, weapon)
        end)
        assert((facts.reason or false) == options.outcome, name .. " answered " .. tostring(facts.reason))
        emit("last_stand", name, facts)
    end
end

function matrix.execution(f, emit)
    retreatCases(f, emit)
    sharedCases(f, emit)
    counterCases(f, emit)
    lastStandCases(f, emit)
end
