-- SPDX-License-Identifier: MIT

-- Observe faction behavior at the native movement and speech boundaries.
local SC = LivingFellows
local Behavior = SC.FactionBehavior
local U = SC.GameplayUtil
local clock, checks = 1000, 0
local barks = {}
local actor = { x = 100, y = 100, z = 0 }
local player = { x = 109, y = 100, z = 0 }
local group = {
    id = "voice-fixture",
    archetype = "bandit_camp",
    lifecycle = "settled",
    house = { anchor = { x = 100, y = 100, z = 0 } },
    bandit = { engagement = "unaware" },
}

local function check(condition, message)
    checks = checks + 1
    assert(condition, "bandit voice check " .. checks .. ": " .. message)
end

function getTimestampMs() return clock end
U.gridSquare = function(x, y, z) return { x = x, y = y, z = z } end
U.isSquareFree = function(square) return square ~= nil end
SC.Factions = {
    affiliation = function(subject)
        if subject == actor then return { group = group } end
    end,
    isHostileBetween = function(subject, target)
        return subject == actor and target == player
    end,
}
local routeAvailable = true
SC.Navigation = {
    request = function(_, _, _, intent)
        if not routeAvailable then return false, "route_blocked" end
        return true, intent.action
    end,
}
SC.Dialogue = {
    say = function(speaker, topic)
        assert(speaker == actor, "bandit speaks through the acting resident")
        barks[#barks + 1] = topic
        return true
    end,
}

local sound = { x = 104, y = 100, z = 0, source = player }
local function investigate()
    sound.time = clock
    local intent = assert(Behavior.intentFor(actor, player, { threatCount = 0, sounds = { sound } }))
    check(intent.mode == "bandit_investigate", "hostile noise is assigned investigation")
    local moved, reason = Behavior.update(actor, player, {}, intent)
    check(moved and reason == "bandit_investigate_sound", "the investigation still requests movement")
end

investigate()
check(#barks == 0, "a player outside earshot hears no investigation line")
player.x, player.z = 105, 1
investigate()
check(#barks == 0, "a player on another floor hears no investigation line")
player.z = 0
routeAvailable = false
local walked, blocked = Behavior.update(actor, player, {}, { mode = "bandit_investigate", sound = sound })
check(not walked and blocked == "route_blocked" and #barks == 0, "a failed movement request stays silent")
routeAvailable = true
investigate()
check(#barks == 1 and barks[1] == "faction.bandit.investigate", "nearby investigation speaks")
investigate()
check(#barks == 1, "repeating the investigation in the cooldown is silent")

local patrol = { mode = "bandit_patrol" }
local cooldown = assert(SC.Config.get("factionBarkCooldownMs"))
group.bandit.patrolSerial, group.bandit.patrolPhase = 1, "out"
local moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol" and #barks == 1, "both topics share the group cooldown")
clock = clock + cooldown + 1
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol" and barks[2] == "faction.bandit.patrol", "outbound patrol speaks once")
clock = clock + cooldown + 1
Behavior.update(actor, player, {}, patrol)
check(#barks == 2, "the same patrol serial stays silent after the cooldown")
group.bandit.patrolSerial = 2
Behavior.update(actor, player, {}, patrol)
check(#barks == 3 and barks[3] == "faction.bandit.patrol", "the next patrol can speak")

local requests, navOutcome, navAction, navTarget = {}, nil, nil, nil
SC.Navigation.request = function(_, target, _, intent)
    local key = U.squareKey(target)
    requests[#requests + 1] = key
    navAction, navTarget = intent.action, key
    if navOutcome == "pending" then return true, "path_searching" end
    if navOutcome == "recovery" then return true, "recovering_stop" end
    if navOutcome == "blocked" then return false, "path_blocked:blocked_static" end
    return true, intent.action
end
SC.Navigation.status = function()
    if navOutcome == "pending" then
        return { phase = "failed", action = navAction, target = "99:99:0" }
    end
    if navOutcome == "recovery" then
        return { phase = "recovering", action = navAction, target = navTarget,
            pathReason = "unreachable", pathFailureClass = "blocked_static" }
    end
end

group.bandit.patrolSerial, group.bandit.patrolPhase = 3, "out"
navOutcome = "pending"
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "path_searching", "a pending route ignores another target's old terminal status")
local first = requests[1]
navOutcome = "recovery"
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol_waypoint_skipped" and requests[2] == first,
    "a matching recovery status with a proved unreachable route retires only that point")
navOutcome = "blocked"
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol_waypoint_skipped" and requests[3] ~= first,
    "the next update tries another point, and can skip its explicit terminal rejection")
navOutcome = nil
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol" and #requests == 4,
    "each update requests at most one route and a healthy remaining waypoint still works")

actor.x = 130
group.bandit.patrolMemberKey, group.bandit.patrolPhase = "member-2", "return"
navOutcome = "blocked"
moved, reason = Behavior.update(actor, player, {}, patrol)
check(moved and reason == "bandit_patrol_return_blocked" and not group.bandit.patrolMemberKey,
    "a blocked return releases the patrol assignment")
local requestsAtHold = #requests
local guard = { mode = "guard" }
for _ = 1, 2 do
    moved, reason = Behavior.update(actor, player, {}, guard)
    check(moved and reason == "bandit_guarding_here" and #requests == requestsAtHold,
        "holding guard cannot restart a blocked return")
end
clock = clock + 3 * 60 * 60 * 1000
navOutcome = nil
moved, reason = Behavior.update(actor, player, {}, guard)
check(moved and reason == "faction_return_home" and #requests == requestsAtHold + 1,
    "ordinary guard routing resumes after the patrol cooldown")

SC_TEST_REPORT = "BANDIT_VOICE_AND_ROUTE_PASS checks=" .. checks
