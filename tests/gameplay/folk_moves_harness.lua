-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local FolkMoves = SC.FolkMoves
local clock = 0
local room = { name = "garage" }
local neighbor = { name = "garage" }
local squares, moves, requests, segments = {}, {}, {}, {}
local navState, outsideStep, crossedRoom
local landmarks, roads = 0, 0
local player = { x = 40, y = 40, z = 0 }

local function key(x, y, z)
    return table.concat({ math.floor(x), math.floor(y), z }, ":")
end

local function square(x, y, inRoom, free)
    local value = { x = x, y = y, z = 0, room = inRoom, free = free ~= false }
    squares[key(x, y, 0)] = value
    return value
end

local function at(x, y, z)
    return squares[key(x, y, z or 0)]
end

local function place(actor, tile)
    actor.x, actor.y, actor.z = tile.x + 0.5, tile.y + 0.5, tile.z
end

local function actorSquare(actor)
    return at(actor.x, actor.y, actor.z)
end

local function record(list, actor, tile, movementMode, action)
    assert(movementMode == "walk", "Folk style must use walking movement")
    list[#list + 1] = { actor = actor, tile = tile, action = action }
end

SC.GameplayUtil = {
    nowMs = function() return clock end,
    position = function(value) return value.x, value.y, value.z end,
    squareOf = actorSquare,
    gridSquare = at,
    call = function(value, method)
        if method == "getRoom" then return value.room, true end
        return nil, false
    end,
    isClearActorSpawnSquare = function(value) return value.free end,
    move = function(actor, movementMode, intent)
        local target = intent.targetPosition
        local tile = target and at(target.x, target.y, target.z)
        assert(tile, "direct Folk movement needs a loaded tile")
        record(moves, actor, tile, movementMode, intent.action)
        return true, "moving"
    end,
    stop = function() return true end,
}

SC.Navigation = {
    peek = function() return navState end,
    request = function(actor, tile, movementMode, intent)
        assert(navState == nil, "issued a fresh navigation request with an active native lease")
        assert(intent.action == "faction_home", "Folk route did not use faction home movement")
        assert(intent.arrivalDistance == (intent.requireSameSquare and 0.5 or 1.5),
            "changed the Folk arrival distance")
        record(requests, actor, tile, movementMode, intent.action)
        requests[#requests].requireSameSquare = intent.requireSameSquare
        navState = { nativeLease = { expires = clock + 5000 }, goalSquare = tile,
            goalAction = intent.action }
        return true, "moving"
    end,
    openSegment = function(actor, x, y, z, options)
        local from, target = actorSquare(actor), at(x, y, z)
        if not target then return false end
        segments[#segments + 1] = target
        local admits = options.squareAdmission
        if outsideStep and (not admits or admits(outsideStep, from)) then
            crossedRoom = true
            return true
        end
        if admits and outsideStep then return false end
        return target.free and (not admits or admits(target, from))
    end,
}

local function placement(tile)
    return { kind = "roamer", spawn = tile, anchor = tile }
end

local landmarkSite, roadsideSite
SC.Oddballs = {
    findRoamerLandmark = function(observer, previous, requireDusk, minimum, tile, allowSeen)
        assert(observer == player and previous == nil and requireDusk == false,
            "landmark style must use the ordinary outdoor landmark finder")
        assert(tile and allowSeen == false, "landmark did not forward its sampled square and visibility rule")
        landmarks = landmarks + 1
        return landmarkSite
    end,
    roadsidePost = function(tile, observer, allowSeen)
        assert(tile and observer == player and allowSeen == false,
            "roadside did not forward its sampled square and visibility rule")
        roads = roads + 1
        return roadsideSite
    end,
}

local function fixture(home)
    local actor = {}
    local group = { standing = "Wary", oddball = { site = { spawn = home } } }
    place(actor, home)
    return actor, group
end

local function step(style, actor, group, snapshot)
    local intent = style.intentFor(actor, player, snapshot, group)
    return style.update(actor, player, {}, intent, group)
end

local modes = { post = "folk_post", roadside = "folk_roadside",
    landmark = "folk_landmark", pace = "folk_pace" }
for _, name in ipairs({ "post", "roadside", "landmark", "pace" }) do
    local style = assert(FolkMoves.style(name))
    local actor, group = fixture(square(10, 10, room))
    local quiet = style.intentFor(actor, player, nil, group)
    assert(quiet.mode == modes[name] and quiet.priority == 30, name .. " quiet priority")
    local danger = { threatCount = 2 }
    local defend = style.intentFor(actor, player, danger, group)
    assert(defend.mode == "zombie_defense" and defend.priority == 18, name .. " zombie defense priority")
    assert(style.update(actor, player, {}, defend, group) == false,
        name .. " did not hand threats back to faction defense")
    group.standing = "Hostile"
    local hostile = style.intentFor(actor, player, danger, group)
    assert(hostile.mode == "hostile" and hostile.priority == 110, name .. " hostile priority")
end

local outside = square(20, 22)
local landmarkHome, roadsideHome = square(22, 22), square(25, 22)
landmarkSite, roadsideSite = placement(landmarkHome), placement(roadsideHome)
assert(FolkMoves.style("landmark").siteFor(outside, player, false) == landmarkSite and landmarks == 1,
    "landmark placement did not use the stock finder result")
assert(FolkMoves.style("roadside").siteFor(outside, player, false) == roadsideSite and roads == 1,
    "roadside placement did not use the stock roadside post result")

for _, name in ipairs({ "post", "roadside" }) do
    local style = FolkMoves.style(name)
    local home = name == "post" and at(10, 10) or roadsideHome
    local actor, group = fixture(home)
    navState = nil
    local before = #requests
    assert(step(style, actor, group))
    assert(#requests == before, name .. " requested movement after arrival")
    place(actor, outside)
    assert(step(style, actor, group, { threatCount = 1 }) == false)
    assert(#requests == before, name .. " moved while defending")
    assert(step(style, actor, group))
    assert(#requests == before + 1 and requests[#requests].tile == home,
        name .. " did not return to its post after the fight")
    assert(step(style, actor, group))
    assert(#requests == before + 1, name .. " added a request while its native lease was active")
    navState = nil
    place(actor, home)
    assert(step(style, actor, group))
    assert(#requests == before + 1, name .. " requested another route at its post")
end

local home = at(10, 10)
square(10, 9, neighbor)
square(11, 10, neighbor)
square(10, 11, room, false)
square(9, 10, room)
square(9, 9, neighbor)
square(11, 9, neighbor)
square(11, 11, neighbor)
square(9, 11, room)
square(8, 10, room)
local pActor, pGroup = fixture(home)
local pace = FolkMoves.style("pace")
local paceRequests = #requests
local before = #moves
clock = 1000
assert(step(pace, pActor, pGroup))
clock = 20999
assert(step(pace, pActor, pGroup))
assert(#moves == before, "Pace began before the initial twenty-second pause")

local seen = {}
local minimumNext = clock + 1
for _ = 1, 7 do
    clock = minimumNext + 1
    local start = #moves
    step(pace, pActor, pGroup)
    assert(#moves == start + 1, "Pace failed to choose a free same-room stop")
    local mark = moves[#moves]
    assert(mark.tile.room == room and mark.tile.free and mark.tile ~= actorSquare(pActor),
        "Pace selected an outside-room, obstructed or current tile")
    seen[mark.tile] = true
    step(pace, pActor, pGroup)
    assert(moves[#moves].tile == mark.tile, "Pace changed the target of a live stop")
    local count = #moves
    assert(step(pace, pActor, pGroup, { threats = { true } }) == false)
    assert(#moves == count, "Pace advanced while zombies needed defense")
    place(pActor, mark.tile)
    assert(step(pace, pActor, pGroup))
    assert(#moves == count, "Pace moved again at the stop")
    minimumNext = clock + 20000
    clock = minimumNext - 1
    step(pace, pActor, pGroup)
    assert(#moves == count, "Pace started its next stop before twenty seconds")
end
assert(#requests == paceRequests, "Pace handed a room stop to the unrestricted route planner")
local stops = 0
for _ in pairs(seen) do stops = stops + 1 end
assert(stops >= 2 and stops <= 4, "Pace did not keep its bounded room stop set")
for _, target in ipairs(segments) do
    assert(target.room == room, "Pace considered a target outside its native room")
end
local paceMoves = #moves
outsideStep = at(10, 9)
clock = minimumNext + 1
step(pace, pActor, pGroup)
outsideStep = nil
assert(not crossedRoom, "Pace accepted a segment that crosses into a different native room")
assert(#moves == paceMoves, "Pace moved when every segment crossed a different room")

place(pActor, at(10, 9))
assert(step(pace, pActor, pGroup, { threatCount = 1 }) == false and #requests == paceRequests,
    "Pace moved while still defending outside the room")
assert(step(pace, pActor, pGroup))
assert(#requests == paceRequests + 1 and requests[#requests].tile == home
    and requests[#requests].requireSameSquare == true,
    "Pace did not route to a tile inside its own room after defending")
place(pActor, home)
step(pace, pActor, pGroup)
assert(#moves == paceMoves and #requests == paceRequests + 1,
    "Pace issued another route while the return lease was live")
navState = nil

local outdoorGroup = { standing = "Wary", oddball = { site = landmarkSite } }
local outdoorActor = {}
place(outdoorActor, landmarkHome)
square(19, 22)
square(22, 19)
square(22, 25)
square(25, 22)
local landmark = FolkMoves.style("landmark")
before = #moves
local plannerBefore = #requests
clock = 1000
step(landmark, outdoorActor, outdoorGroup)
clock = 100000
step(landmark, outdoorActor, outdoorGroup)
assert(#moves == before + 1, "Landmark did not choose a local outdoor stop")
local destination = moves[#moves].tile
assert(destination.room == nil
    and (destination.x - landmarkHome.x) ^ 2 + (destination.y - landmarkHome.y) ^ 2 <= 9,
    "Landmark chose a stop outside its local outdoor circuit")
step(landmark, outdoorActor, outdoorGroup, { threatCount = 1 })
step(landmark, outdoorActor, outdoorGroup)
assert(moves[#moves].tile == destination and #requests == plannerBefore,
    "Landmark replaced its live stop or asked the route planner")
place(outdoorActor, destination)
local outdoorMoves = #moves
step(landmark, outdoorActor, outdoorGroup)
assert(#moves == outdoorMoves, "Landmark kept moving after reaching its stop")
place(outdoorActor, square(34, 22))
assert(step(landmark, outdoorActor, outdoorGroup, { threatCount = 2 }) == false
    and #requests == plannerBefore, "Landmark moved while still defending")
assert(step(landmark, outdoorActor, outdoorGroup))
assert(#requests == plannerBefore + 1 and requests[#requests].tile == landmarkHome
    and requests[#requests].requireSameSquare == true,
    "Landmark did not return to a tile in its own circuit after defending")
assert(step(landmark, outdoorActor, outdoorGroup) and #requests == plannerBefore + 1,
    "Landmark added a new route while the return lease was live")

-- Placed Folk (Add-on API, 0.27.467): the post is the home square, not the
-- spawn square, and pace (anyArea) walks the room at the home, or outdoors
-- the small landmark round around it.
navState = nil
local placedHome, placedSpawn = square(60, 60), square(63, 60)
local postActor = {}
place(postActor, placedSpawn)
local postGroup = { standing = "Wary", oddball = { site = { spawn = placedSpawn } } }
local placedPost = FolkMoves.style("post", { post = function() return placedHome end, anyArea = true })
local postBefore = #requests
assert(step(placedPost, postActor, postGroup))
assert(#requests == postBefore + 1 and requests[#requests].tile == placedHome,
    "a placed post walks to the home square, not the spawn square")
navState = nil
place(postActor, placedHome)
assert(step(placedPost, postActor, postGroup) and #requests == postBefore + 1, "and holds it")

local yard = square(80, 80)
square(83, 80)
square(80, 83)
square(77, 80)
square(80, 77)
local yardActor = {}
place(yardActor, yard)
local yardGroup = { standing = "Wary", oddball = { site = { spawn = square(90, 90) } } }
local roomOnly = FolkMoves.style("pace", { post = function() return yard end })
local yardMoves = #moves
clock = 1000
step(roomOnly, yardActor, yardGroup)
clock = 100000
local held, why = step(roomOnly, yardActor, yardGroup)
assert(held == true and why == "folk_post_unloaded" and #moves == yardMoves,
    "without anyArea pace never walks outdoors")
local placedPace = FolkMoves.style("pace", { post = function() return yard end, anyArea = true })
local yardPlanner = #requests
clock = 1000
step(placedPace, yardActor, yardGroup)
clock = 100000
step(placedPace, yardActor, yardGroup)
assert(#moves == yardMoves + 1, "a placed pace walks a small round outdoors")
local yardStop = moves[#moves].tile
assert(yardStop.room == nil and (yardStop.x - 80) ^ 2 + (yardStop.y - 80) ^ 2 <= 9 and #requests == yardPlanner,
    "the outdoor round stays within 3 squares of the home, without the route planner")

local placedRoomPace = FolkMoves.style("pace", { post = function() return home end, anyArea = true })
local roomActor = {}
place(roomActor, home)
local roomGroup = { standing = "Wary", oddball = { site = { spawn = square(90, 91) } } }
local roomMoves = #moves
clock = 1000
step(placedRoomPace, roomActor, roomGroup)
clock = 100000
step(placedRoomPace, roomActor, roomGroup)
assert(#moves == roomMoves + 1 and moves[#moves].tile.room == room,
    "indoors a placed pace walks the room at the home")

SC_TEST_REPORT = "FOLK_MOVES_PASS styles=4 priority=4 placement=2 bounded_stops=" .. stops
