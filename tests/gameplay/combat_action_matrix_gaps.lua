-- SPDX-License-Identifier: MIT
local matrix = assert(SC_COMBAT_ACTION_MATRIX)
local SC, U = LivingFellows, LivingFellows.GameplayUtil
local Combat = SC.Combat
local commands = { order = "stay", recruited = true, combatDoctrine = "weapons_free" }

local function scene(f, name, x, y, onFloor)
    LosUtil.openGround(x, y, 4)
    local actor = f.actor("action-gap-" .. name, x, y, { forwardX = 1, forwardY = 0 })
    local item = f.item("Base.Crowbar", "Weapon", { range = 1.35, minRange = 0.61 })
    function item:getMinAngle() return 0.75 end
    function item:getRangeMod() return 1 end
    actor.inventory:AddItem(item)
    actor:setPrimaryHandItem(item)
    local _, _, weapon = Combat.meleeRange(actor, item)
    weapon.equipped = true
    local zombie = f.zombie(x + 1, y, { onFloor = onFloor })
    local target = { actor = zombie, distanceSq = 1, visible = true, posture = onFloor and "downed" or "upright" }
    local snapshot = { threats = {target}, allies = {}, escapeSquares = {} }
    return actor, target, snapshot, weapon
end

local function observe(callback)
    local original, moves = U.move, {}
    U.move = function(_, mode, intent)
        moves[#moves + 1] = { action = intent.action, mode = mode,
            floor = intent.floorAttack == true, breakout = intent.breakout == true }
        return true, "fixture_native_accepted"
    end
    local accepted, reason = callback()
    U.move = original
    return { accepted = accepted, reason = reason, moves = moves }
end

function matrix.breakoutGaps(f, emit)
    for index, name in ipairs({ "friend_in_shove_arc", "friend_in_weapon_reach" }) do
        local actor, target, snapshot, weapon = scene(f, name, 26 + index * 7, 24, false)
        actor.body.health = 45
        local friend = f.actor("action-gap-" .. name .. "-friend", 26 + index * 7, 25, {})
        local angle = index == 1 and math.rad(72) or 0
        local distance = index == 1 and 1.2 or 1.45
        friend.worldX, friend.worldY = actor:getX() + distance * math.cos(angle),
            actor:getY() + distance * math.sin(angle)
        snapshot.allies[1] = { actor = friend }
        local normal = observe(function()
            return Combat._executeForTests(actor, nil, snapshot, target, weapon,
                { kind = "shove" }, commands, {})
        end)
        local state = {}
        local escape = observe(function()
            return Combat._executeForTests(actor, nil, snapshot, target, weapon,
                { kind = "escape" }, commands, state)
        end)
        emit("gap", "breakout-" .. name, { ordinary = normal, escape = escape,
            breakoutLane = state.breakoutLane ~= nil })
    end
end

local function lastStandCase(f, emit, name, x, posture, proneAlly)
    local actor, target, snapshot, weapon = scene(f, name, x, 33, posture == "downed")
    if posture == "crawler" then
        function target.actor:isCrawling() return true end
        target.posture = "crawler"
    end
    if proneAlly then
        local friend = f.actor("action-gap-" .. name .. "-friend", x, 34, {})
        friend.worldX, friend.worldY = actor:getX() + 0.8, actor:getY()
        function friend:isOnFloor() return true end
        snapshot.allies[1] = { actor = friend }
    end
    local ordinary = observe(function()
        return Combat._executeForTests(actor, nil, snapshot, target, weapon,
            { kind = "melee", floorAttack = posture ~= "upright" }, commands, {})
    end)
    local desperate = observe(function()
        return Combat._executeLastStandForTests(actor, nil, snapshot, target, weapon)
    end)
    emit("gap", "last-stand-" .. name, { ordinary = ordinary, lastStand = desperate,
        targetOnFloor = target.actor:isOnFloor(), targetPosture = target.posture })
end

function matrix.lastStandGaps(f, emit, includeClearCases)
    lastStandCase(f, emit, "crawler_prone_ally", 33, "crawler", true)
    lastStandCase(f, emit, "downed_prone_ally", 40, "downed", true)
    if includeClearCases then
        lastStandCase(f, emit, "crawler_clear", 47, "crawler", false)
        lastStandCase(f, emit, "upright_clear", 12, "upright", false)
    end
end

local function shoveFollowUp(f, emit, kind, y, includeClearCases)
    local variants = { "prone_ally", "two_prone_threats" }
    if includeClearCases then variants[#variants + 1] = "clear" end
    for index, variant in ipairs(variants) do
        local name = kind .. "-" .. variant
        local x = 26 + index * 7
        local actor, target, snapshot, weapon = scene(f, name, x, y, true)
        if kind == "stomp" then
            actor:setPrimaryHandItem(nil)
            weapon = nil
        end
        function target.actor:getX() return actor:getX() + 0.7 end
        target.distanceSq = 0.49
        if variant == "prone_ally" then
            local friend = f.actor("action-gap-" .. name .. "-friend", x, y + 1, {})
            friend.worldX, friend.worldY = actor:getX() + 0.5, actor:getY()
            function friend:isOnFloor() return true end
            snapshot.allies[1] = { actor = friend }
        elseif variant == "two_prone_threats" then
            local second = f.zombie(x, y + 1, { onFloor = true })
            snapshot.threats[2] = { actor = second, distanceSq = 1, posture = "downed" }
            snapshot.immediateCount, snapshot.closeImmediateCount = 2, 2
        end
        local ordinary = observe(function()
            return Combat._executeForTests(actor, nil, snapshot, target, weapon,
                { kind = kind, floorAttack = kind == "melee" }, commands, {})
        end)
        local now = U.nowMs()
        local state = { shoveFollowUp = { target = target.actor, startedAt = now - 1000, expires = now + 1000 } }
        local followUp = observe(function()
            return Combat._tryShoveFollowUpForTests(actor, state, snapshot, now, commands)
        end)
        emit("gap", "shove-follow-up-" .. name, { ordinary = ordinary, followUp = followUp,
            followUpRetained = state.shoveFollowUp ~= nil })
    end
end

function matrix.shoveFollowUpGaps(f, emit, includeClearCases)
    shoveFollowUp(f, emit, "melee", 42, includeClearCases)
    shoveFollowUp(f, emit, "stomp", 49, includeClearCases)
end

function matrix.shoveFollowUpPlayerCase(f)
    local actor, target, snapshot = scene(f, "shove-follow-up-player", 33, 27, true)
    local player = f.actor("action-gap-prone-player", 33, 27, { className = "IsoPlayer", recruited = false })
    player.worldX, player.worldY = actor:getX() + 0.5, actor:getY()
    function player:isOnFloor() return true end
    local orders = SC.Commands.peek(actor)
    orders.order, orders.combatDoctrine = "stay", "weapons_free"
    Combat.update(actor, nil, { snapshot = {} })
    local state, now = Combat.peek(actor), U.nowMs()
    state.shoveFollowUp = { target = target.actor, startedAt = now - 1000, expires = now + 1000 }
    local trace = { steps = {}, offer = function() return { kind = "hold_range", score = 100 } end }
    matrix.trace = trace
    local result = observe(function()
        return Combat.update(actor, player, { snapshot = snapshot })
    end)
    matrix.trace = nil
    return result, state.shoveFollowUp, trace.steps
end

function matrix.gaps(f, emit)
    matrix.breakoutGaps(f, emit)
    matrix.lastStandGaps(f, emit)
    matrix.shoveFollowUpGaps(f, emit)
end
