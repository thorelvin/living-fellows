-- SPDX-License-Identifier: MIT
-- Add-on API route style for placed Folk (0.27.468): the real SCFolkMoves
-- "route" style against a fake map, navigation, clock and game time. The
-- round's order, stop waits, emotes, lines (16 m, same floor, once every 10
-- game minutes per stop), hours (both ways and past midnight), the nearest
-- point after a gap, skipped legs (slow, unloaded, refused) with one report
-- each, and the home held when no point can be used.
local SC = LivingFellows
local FolkMoves = SC.FolkMoves
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

local clock, hour, worldHours = 1000, 12, 100
local squares, requests, cancels, stops, emotes, reports, lines = {}, {}, 0, 0, {}, {}, {}
local navState, navRefuse, emoteRefuse, navArrived, sayRefuse = nil, false, 0, false, 0

local function key(x, y, z) return x .. ":" .. y .. ":" .. (z or 0) end
local function square(x, y, z)
    local value = { x = x, y = y, z = z or 0 }
    squares[key(x, y, z)] = value
    return value
end
for x = 40, 70 do
    for y = 40, 70 do square(x, y, 0) end
end
square(52, 52, 1)

function getGameTime()
    return {}
end

SC.GameplayUtil = {
    nowMs = function() return clock end,
    position = function(value) return value.x, value.y, value.z end,
    gridSquare = function(x, y, z) return squares[key(x, y, z or 0)] end,
    squareOf = function(value) return squares[key(math.floor(value.x), math.floor(value.y), value.z)] end,
    isDead = function(value) return value.dead == true end,
    call = function(_, method)
        if method == "getTimeOfDay" then return hour + 0.5, true end
        if method == "getWorldAgeHours" then return worldHours, true end
        return nil, false
    end,
    stop = function() stops = stops + 1; return true end,
}
SC.Navigation = {
    peek = function() return navState end,
    request = function(actor, target, movementMode, intent)
        assert(movementMode == "walk", "a route walks")
        if navRefuse then return false, "no_path" end
        requests[#requests + 1] = { target = target, action = intent.action, arrival = intent.arrivalDistance,
            engine = intent.engineRoute, exact = intent.requireSameSquare }
        if navArrived then return true, "arrived" end
        return true, "path_searching"
    end,
    cancel = function() cancels = cancels + 1 end,
}
SC.Relationship = { playEmote = function(actor, name)
    if emoteRefuse > 0 then
        emoteRefuse = emoteRefuse - 1
        return false, "emote_rejected"
    end
    emotes[#emotes + 1] = name
    return true
end }
SC.Diagnostics = { report = function(category, id, message, detail)
    reports[#reports + 1] = { category = category, id = id, message = message, detail = detail }
end }

local home = { x = 50, y = 50, z = 0 }
local route = { points = {
    { x = 50, y = 50, z = 0, wait = 0 },
    { x = 56, y = 50, z = 0, wait = 5, emote = "wavehi" },
    { x = 56, y = 56, z = 0, wait = 0, say = "Mind the wire." },
} }
local function newStyle(points, hours)
    return assert(FolkMoves.style("route", {
        post = function() return home end, anyArea = true, folk = "t.route:walker",
        route = { points = points or route.points, hours = hours },
        say = function(actor, index, entry)
            if sayRefuse > 0 then
                sayRefuse = sayRefuse - 1
                return false, "text_key_not_found"
            end
            lines[#lines + 1] = { actor = actor, index = index, line = entry }
            return true
        end,
    }))
end

local player = { x = 60.5, y = 60.5, z = 0 }
local function place(actor, x, y, z) actor.x, actor.y, actor.z = x + 0.5, y + 0.5, z or 0 end
local function step(style, actor, group, snapshot)
    local intent = style.intentFor(actor, player, snapshot, group)
    return style.update(actor, player, {}, intent, group)
end
local function last() return requests[#requests] end
local function tick(ms) clock = clock + ms end

-- Intent: the usual priorities.
local style = newStyle()
local actor, group = {}, { standing = "Wary", oddball = { id = "t.route:walker" } }
place(actor, 55, 51)
local quiet = style.intentFor(actor, player, nil, group)
check(quiet.mode == "folk_route" and quiet.priority == 30, "a quiet route Folk walks its round at 30")
local defend = style.intentFor(actor, player, { threatCount = 1 }, group)
check(defend.mode == "zombie_defense" and defend.priority == 18, "zombies come first")
check(style.update(actor, player, {}, defend, group) == false, "and the round hands them to faction defence")

-- Start: the nearest point first.
check(step(style, actor, group) == true and last().target == squares["56:50:0"]
    and last().action == "faction_route" and last().arrival == 1.0 and last().engine == true,
    "the round starts at the nearest point (2), on the game's pathfinder")

-- Stop 2: emote once, wait 5 s, no new walking meanwhile.
place(actor, 56, 50)
local walked = #requests
local held, why = step(style, actor, group)
check(held == true and why == "folk_route_arrived" and cancels == 1 and stops >= 1, "arriving stops the walk")
check(#emotes == 1 and emotes[1] == "wavehi", "the stop's emote plays")
tick(1000)
held, why = step(style, actor, group)
check(held == true and why == "folk_route_waiting" and #requests == walked and #emotes == 1,
    "the Folk waits at the stop without walking or a second emote")
tick(3000)
check(select(2, step(style, actor, group)) == "folk_route_waiting", "still waiting after 4 s")
tick(1500)
step(style, actor, group)
check(last().target == squares["56:56:0"], "after 5 s the next point (3)")

-- Stop 3: a line within 16 m on the same floor.
place(actor, 56, 56)
step(style, actor, group)
check(#lines == 1 and lines[1].index == 3 and lines[1].line == "Mind the wire." and lines[1].actor == actor,
    "the stop's line is said with the player 6 m away")
tick(100)
step(style, actor, group)
check(last().target == squares["50:50:0"], "after the last point the round goes back to 1")
place(actor, 50, 50)
step(style, actor, group)
check(#lines == 1, "a stop without a line says nothing")
tick(100)
step(style, actor, group)
check(last().target == squares["56:50:0"], "then 2 again")

-- The second round at stop 3, 9 game minutes later: no line; at 10, the line.
local function lap(minutes)
    place(actor, 56, 50)
    step(style, actor, group)
    tick(5000)
    step(style, actor, group)
    worldHours = worldHours + minutes / 60
    place(actor, 56, 56)
    step(style, actor, group)
    tick(100)
    step(style, actor, group)
    place(actor, 50, 50)
    step(style, actor, group)
    tick(100)
    step(style, actor, group)
end
lap(9)
check(#lines == 1, "9 game minutes later the stop's line is not said again")
lap(2)
check(#lines == 2, "11 game minutes after it was said, it is said again")
player.x, player.y = 56.5, 73.5
lap(20)
check(#lines == 2, "the player 17 m away does not hear it")
player.x, player.y, player.z = 56.5, 58.5, 1
lap(20)
check(#lines == 2, "nor 2 m away one floor up")
player.z = 0
player.dead = true
lap(20)
check(#lines == 2, "nor a dead player")
player.dead = nil
lap(20)
check(#lines == 3, "the player back within 16 m hears it")

-- A gap of more than 5 s (a fight, a talk): the nearest point next, not the
-- point the Folk was walking to.
place(actor, 56, 50)
step(style, actor, group)
tick(5000)
step(style, actor, group)
check(last().target == squares["56:56:0"], "walking to 3")
tick(6000)
place(actor, 51, 51)
step(style, actor, group)
check(last().target == squares["50:50:0"], "after a 6 s gap the nearest point (1) comes first")

-- A new body of the same Folk (woken again) keeps the stop's line clock.
local woken = {}
place(woken, 56, 56)
worldHours = worldHours + 1
step(style, woken, group)
check(#lines == 4 and lines[4].actor == woken, "a woken body says the line")
local again = {}
place(again, 56, 56)
step(style, again, group)
check(#lines == 4, "and a second new body within 10 minutes does not repeat it")

-- Hours: from 8 to 18. At 20 the Folk holds the home square.
local dayStyle = newStyle(nil, { from = 8, to = 18 })
local dayActor = {}
place(dayActor, 56, 56)
hour = 20
step(dayStyle, dayActor, group)
check(last().target == squares["50:50:0"] and last().action == "faction_home" and last().engine == true,
    "off hours the Folk walks home, on the game's pathfinder")
place(dayActor, 50, 50)
walked = #requests
step(dayStyle, dayActor, group)
check(#requests == walked, "and holds it")
hour = 17
place(dayActor, 55, 55)
step(dayStyle, dayActor, group)
check(last().target == squares["56:56:0"] and last().action == "faction_route", "at 17 the round runs, nearest point first")
hour = 18
step(dayStyle, dayActor, group)
check(last().action == "faction_home", "at 18 it stops")
hour = 7
step(dayStyle, dayActor, group)
check(last().action == "faction_home", "at 7 too")
hour = 8
step(dayStyle, dayActor, group)
check(last().action == "faction_route", "at 8 it starts")

-- Past midnight: from 20 to 6.
local nightStyle = newStyle(nil, { from = 20, to = 6 })
local nightActor = {}
place(nightActor, 55, 55)
for _, case in ipairs({ { 23, "faction_route" }, { 0, "faction_route" }, { 5, "faction_route" },
    { 6, "faction_home" }, { 12, "faction_home" }, { 19, "faction_home" }, { 20, "faction_route" } }) do
    hour = case[1]
    step(nightStyle, nightActor, group)
    check(last().action == case[2], "a night round at " .. case[1] .. " gives " .. case[2])
end
hour = 12

-- An emote the body refuses is tried for 3 s, then dropped.
local shy = newStyle()
local shyActor = {}
place(shyActor, 56, 50)
emoteRefuse = 100
local before = #emotes
step(shy, shyActor, group)
tick(2900)
check(select(2, step(shy, shyActor, group)) == "folk_route_waiting", "a refused emote is tried again")
tick(2200)
step(shy, shyActor, group)
check(#emotes == before and last().target == squares["56:56:0"], "after 3 s (and the 5 s wait) the round goes on")
emoteRefuse = 0

-- Refused once, the emote plays on the next try within 3 s.
local retry = newStyle()
local retryActor = {}
place(retryActor, 56, 50)
emoteRefuse = 1
before = #emotes
step(retry, retryActor, group)
check(#emotes == before, "the first try is refused")
tick(500)
step(retry, retryActor, group)
check(#emotes == before + 1 and emotes[#emotes] == "wavehi", "half a second later the emote plays")
emoteRefuse = 0

-- A played emote holds a stop with no wait for 2.5 s.
local brief = newStyle({ { x = 56, y = 50, z = 0, wait = 0, emote = "wavehi" }, { x = 60, y = 50, z = 0 } })
local briefActor = {}
place(briefActor, 56, 50)
check(select(2, step(brief, briefActor, group)) == "folk_route_arrived", "a stop with no wait and an emote")
tick(2000)
check(select(2, step(brief, briefActor, group)) == "folk_route_waiting", "is held 2 s after the emote")
tick(600)
step(brief, briefActor, group)
check(last().target == squares["60:50:0"], "and left after 2.5 s")

-- A line the add-on could not give (a missing translation) starts no clock:
-- the next visit says it.
local mute = newStyle({ { x = 56, y = 56, z = 0, say = "Mind the wire." }, { x = 60, y = 56, z = 0 } })
local muteActor = {}
local said = #lines
sayRefuse = 1
place(muteActor, 56, 56)
step(mute, muteActor, group)
check(#lines == said and sayRefuse == 0, "the line is asked for and refused")
tick(100)
step(mute, muteActor, group)
place(muteActor, 60, 56)
step(mute, muteActor, group)
tick(100)
step(mute, muteActor, group)
place(muteActor, 56, 56)
step(mute, muteActor, group)
check(#lines == said + 1, "on the next visit, a minute later, the line is said")

-- Slow leg: 30 s + 1.5 s a meter (3 m: 34.5 s), then the next point, one
-- report per point. Updates come every second, as in the game.
local slow = newStyle()
local slowActor = {}
place(slowActor, 50, 53)
step(slow, slowActor, group)
check(last().target == squares["50:50:0"], "walking to 1, 3 m away")
local slowReports = #reports
for _ = 1, 34 do
    tick(1000)
    step(slow, slowActor, group)
end
check(#reports == slowReports and last().target == squares["50:50:0"], "for 34 s it keeps walking to 1")
tick(1000)
step(slow, slowActor, group)
check(#reports == slowReports + 1 and reports[#reports].message == "placed Folk route point skipped"
    and reports[#reports].id == "t.route:walker" and reports[#reports].detail == "1 leg_timed_out",
    "past 34.5 s the leg is skipped with one support-report line")
step(slow, slowActor, group)
check(last().target == squares["56:50:0"], "and point 2 is walked to next")

-- Unloaded point: skipped at once; the same point skipped again is not
-- reported twice.
local gapPoints = { { x = 50, y = 50, z = 0 }, { x = 90, y = 50, z = 0 }, { x = 56, y = 56, z = 0 } }
local gapStyle = newStyle(gapPoints)
local gapActor = {}
place(gapActor, 50, 50)
step(gapStyle, gapActor, group)
local gapReports = #reports
tick(100)
step(gapStyle, gapActor, group)
check(#reports == gapReports + 1 and reports[#reports].detail == "2 point_unloaded", "an unloaded point is skipped")
step(gapStyle, gapActor, group)
check(last().target == squares["56:56:0"], "and the next one walked to")
place(gapActor, 56, 56)
step(gapStyle, gapActor, group)
tick(100)
step(gapStyle, gapActor, group)
place(gapActor, 50, 50)
step(gapStyle, gapActor, group)
tick(100)
step(gapStyle, gapActor, group)
step(gapStyle, gapActor, group)
check(#reports == gapReports + 1 and last().target == squares["56:56:0"],
    "the second skip of point 2 adds no report")

-- Two refused requests keep the point; the third skips it.
local balk = newStyle()
local balkActor = {}
place(balkActor, 52, 51)
local balkReports = #reports
navRefuse = true
step(balk, balkActor, group)
tick(100)
step(balk, balkActor, group)
check(#reports == balkReports, "two refused requests skip nothing")
tick(100)
step(balk, balkActor, group)
check(#reports == balkReports + 1 and reports[#reports].detail == "1 no_path", "the third skips point 1")
navRefuse = false

-- Refused paths: three refusals in a row skip the point; every point
-- refused: hold home for 30 s, then try again.
local stuck = newStyle()
local stuckActor = {}
place(stuckActor, 53, 53)
navRefuse = true
walked = #requests
for _ = 1, 9 do
    tick(100)
    step(stuck, stuckActor, group)
end
navRefuse = false
step(stuck, stuckActor, group)
check(last().action == "faction_home" and last().target == squares["50:50:0"],
    "with every point refused the Folk walks home")
tick(20000)
step(stuck, stuckActor, group)
check(last().action == "faction_home", "and keeps to it for 30 s")
tick(11000)
step(stuck, stuckActor, group)
check(last().action == "faction_route", "then walks the round again")

-- A live native path is left alone.
local leased = newStyle()
local leasedActor = {}
place(leasedActor, 53, 50)
navState = { nativeLease = { expires = clock + 5000 } }
walked = #requests
check(select(2, step(leased, leasedActor, group)) == "folk_route_in_progress" and #requests == walked,
    "a live native path is not replaced")
navState = nil

-- Navigation's own "arrived" is not the stop: after a fight it may have
-- reached a recovery waypoint, not the point. 1.4 m out the Folk walks on.
local close = newStyle()
local closeActor = {}
place(closeActor, 54, 50)
step(close, closeActor, group)
check(last().target == squares["56:50:0"], "walking to 2")
closeActor.x, closeActor.y = 56.5 - 1.4, 50.5
local cancelsBefore, asksBefore = cancels, #requests
navArrived = true
local closeHeld, closeWhy = step(close, closeActor, group)
navArrived = false
check(closeHeld == true and closeWhy == "arrived" and cancels == cancelsBefore and #requests == asksBefore + 1,
    "navigation's arrived 1.4 m out does not start the stop")
closeActor.x = 56.5 - 1.2
check(select(2, step(close, closeActor, group)) == "folk_route_arrived" and cancels == cancelsBefore + 1,
    "1.2 m out the stop starts")

-- Points on another floor: the nearest on the Folk's own floor first.
local floors = newStyle({ { x = 52, y = 52, z = 1 }, { x = 60, y = 60, z = 0 } })
local floorActor = {}
place(floorActor, 52, 52, 0)
step(floors, floorActor, group)
check(last().target == squares["60:60:0"], "a point on the Folk's floor beats one right above")

-- A body's height within 0.05 of the floor is on it (navigation's own
-- tolerance); halfway up the stairs it is not.
local upper = newStyle({ { x = 52, y = 52, z = 1 }, { x = 60, y = 60, z = 0 } })
local upperActor = {}
place(upperActor, 52, 52, 0.96)
check(select(2, step(upper, upperActor, group)) == "folk_route_arrived", "0.04 below the upper floor arrives there")
local stairs = newStyle({ { x = 52, y = 52, z = 1 }, { x = 60, y = 60, z = 0 } })
local stairActor = {}
place(stairActor, 52, 52, 1.03)
check(select(2, step(stairs, stairActor, group)) == "folk_route_arrived", "0.03 above it arrives too")
local climbing = newStyle({ { x = 52, y = 52, z = 1 }, { x = 60, y = 60, z = 0 } })
local climbActor = {}
place(climbActor, 52, 52, 0.6)
check(select(2, step(climbing, climbActor, group)) ~= "folk_route_arrived", "partway up the stairs does not")

-- A completed walk changes the post even if the previous round was
-- interrupted for less than the route's normal five-second resume gap.
do
    local moved = newStyle(nil, { from = 8, to = 18 })
    local visitor = {}
    hour = 12
    place(visitor, 54, 50)
    step(moved, visitor, group)
    check(last().target == squares["56:50:0"], "initial daily leg heads to stop two")
    group.oddball.movePost = { x = 60, y = 57, z = 0 }
    place(visitor, 60, 57)
    step(moved, visitor, group)
    check(last().target == squares["56:56:0"], "a short assignment restarts at the nearest authored stop")
    hour = 22
    place(visitor, 55, 50)
    step(moved, visitor, group)
    check(last().target == squares["60:57:0"] and last().action == "faction_home" and home.x == 50,
        "off duty returns to the completed post without moving the old home")
    local calls = #requests
    place(visitor, 59, 57)
    step(moved, visitor, group)
    check(#requests == calls + 1 and last().target == squares["60:57:0"] and last().exact and last().engine,
        "next to the new post still means one more step on the route pathfinder")
    group.oddball.movePost = nil
end

SC_TEST_REPORT = "FOLK_ROUTE_PASS checks=" .. passed
