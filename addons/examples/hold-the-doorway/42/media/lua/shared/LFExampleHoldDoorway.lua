-- SPDX-License-Identifier: MIT
-- A new order: right-click a doorway and a companion keeps watch there. This is
-- the hardest example. It joins three parts: the order (what the player asks),
-- the behavior (what to do next) and the timed action (the movement itself).
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end

local addonId = "example.doorway"
local lf, reason = API.addon {
    id = addonId,
    name = "Hold the Doorway",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[LF Hold the Doorway] " .. tostring(reason))
    return
end

-- The full names of the three parts: your add-on ID, a colon, then the name.
local orderId = addonId .. ":hold_doorway"
local behaviorId = addonId .. ":watch_doorway"
local actionId = addonId .. ":take_post"
-- North, west, south and east.
local offsets = { { 0, -1 }, { -1, 0 }, { 0, 1 }, { 1, 0 } }
-- What each guard did last, so nobody turns or walks again every second. Only
-- for this session.
local sightings = {}
local postRange = 8
local recheckMs = 8000

-- The square is nil when that part of the world isn't loaded.
local function squareAt(x, y, z)
    local cell = getCell()
    return cell and cell:getGridSquare(x, y, z)
end

local function solidFloor(square)
    return square and square:TreatAsSolidFloor() and square:isFree(false)
end

-- A post is the clicked square plus the direction of the door beside it. Saved
-- with the order, so it is numbers only.
local function findPost(point)
    if point == nil then return nil end
    local x, y, z = math.floor(point.x), math.floor(point.y), math.floor(point.z)
    local square = squareAt(x, y, z)
    if not solidFloor(square) then return nil end
    local post
    for _, offset in ipairs(offsets) do
        local dx, dy = offset[1], offset[2]
        local across = squareAt(x + dx, y + dy, z)
        if across and square:getDoorTo(across) then
            if post then return nil end -- A corner with two doors has no single facing direction.
            post = { x = x, y = y, z = z, dx = dx, dy = dy }
        end
    end
    return post
end

-- The world changes. Check that the door and the floor are still there.
local function doorway(post)
    local floor = squareAt(post.x, post.y, post.z)
    local across = squareAt(post.x + post.dx, post.y + post.dy, post.z)
    if solidFloor(floor) and across and floor:getDoorTo(across) then return floor end
end

-- One step back into the room, if it is free and no wall is in between.
local function backSquare(post, floor)
    local square = squareAt(post.x - post.dx, post.y - post.dy, post.z)
    if solidFloor(square) and square:isFree(true) and not floor:isBlockedTo(square)
        and not floor:getDoorTo(square) then return square end
end

local function onTile(at, x, y, z)
    return math.floor(at.x) == x and math.floor(at.y) == y and math.floor(at.z) == z
end

local function nearPost(post, at)
    local dx, dy = at.x - post.x - 0.5, at.y - post.y - 0.5
    return math.floor(at.z) == post.z and dx * dx + dy * dy <= postRange * postRange
end

-- True on the side of the door where the order was given.
local function onPostSide(post, at)
    local dx, dy = at.x - post.x - 0.5, at.y - post.y - 0.5
    return nearPost(post, at) and dx * post.dx + dy * post.dy < 0.5
end

-- A new post starts with a clean memory.
local function currentSight(id, post)
    local sight = sightings[id]
    if not sight or sight.x ~= post.x or sight.y ~= post.y or sight.z ~= post.z
        or sight.dx ~= post.dx or sight.dy ~= post.dy then
        sight = { x = post.x, y = post.y, z = post.z, dx = post.dx, dy = post.dy }
        sightings[id] = sight
    end
    return sight
end

-- A new order, or nobody left to guard: drop the memory.
local function forget(event) sightings[event.companion] = nil end
assert(lf.events.on("order.changed", forget))
assert(lf.events.on("companion.left", forget))
assert(lf.events.on("game.ready", function() sightings = {} end))

-- Part one, the order. "ground" puts it in the menu you get on the ground.
assert(lf.orders.define {
    name = "hold_doorway",
    label = "Hold the doorway",
    menu = "ground",
    groupable = false,
    available = function(id, context)
        local post = findPost(context.at)
        local companion = post and lf.companions.get(id)
        return companion ~= nil and companion.alive and not companion.onTrip and not companion.inVehicle
            and onPostSide(post, companion)
    end,
    -- What the order remembers. It is saved, so return plain data only.
    payload = function(_, context) return findPost(context.at) end,
    -- Check once more when the order is given, then hand over to the behavior.
    apply = function(_, post)
        if post and doorway(post) then return { behavior = behaviorId, data = post } end
    end,
})

-- Part two, the behavior. About once a second it may suggest one thing to do.
-- nil means nothing now, and ordinary life goes on. That is the common answer.
assert(lf.behaviors.define {
    name = "watch_doorway",
    tier = "routine",
    intervalMs = 1000,
    propose = function(id, context)
        local post, at = context.data, context.at
        -- Only for people with this order, close to their post.
        if context.order ~= orderId or post == nil or at == nil or not nearPost(post, at) then return nil end
        local floor = doorway(post)
        -- Never stand still in a fight. Combat belongs to Living Fellows.
        if not floor or (context.threats or 0) > 0 then return nil end
        local sight = currentSight(id, post)
        local retreat = context.recentThreats == true
        -- The order starts on the post's side. A fight can carry the guard through the door.
        local comeBack = not onPostSide(post, at)
        if retreat then
            -- Stock combat has already yielded. Take one open square back
            -- from the guard post, without crossing the watched doorway.
            if sight.backed or not onTile(at, post.x, post.y, post.z)
                or not backSquare(post, floor) then return nil end
        else
            sight.backed = nil
            -- On the post and already facing the door: nothing to do for a while.
            if onTile(at, post.x, post.y, post.z) and (sight.facingUntil or 0) > getTimestampMs() then return nil end
        end
        return { action = actionId, data = { companion = id, post = post, retreat = retreat, comeBack = comeBack } }
    end,
})

local function direction(post)
    if post.dx > 0 then return IsoDirections.E end
    if post.dx < 0 then return IsoDirections.W end
    if post.dy > 0 then return IsoDirections.S end
    return IsoDirections.N
end

-- Stock ISPathFindAction supplies four callback arguments. This Lua adapter
-- forwards only the two coordinates that the native facing method accepts.
local function faceHall(companion, x, y)
    companion:faceLocationF(x, y)
end

-- Part three, the movement. start returns false when there is nothing to do, or
-- when it can't be done. Then the behavior may ask again later.
assert(lf.timedActions.define {
    name = "take_post",
    start = function(actor, kit, data)
        local post = data.post
        local floor = doorway(post)
        -- kit.invoke calls a function of the game safely. It answers whether it worked,
        -- then the result.
        local xOk, x = kit.invoke(actor, "getX")
        local yOk, y = kit.invoke(actor, "getY")
        local zOk, z = kit.invoke(actor, "getZ")
        if not floor or not xOk or not yOk or not zOk then return false end
        local at = { x = x, y = y, z = z }
        -- Time has passed since the suggestion. Check everything again.
        if not nearPost(post, at) or not data.comeBack and not onPostSide(post, at) then return false end
        local standingAtPost = onTile(at, post.x, post.y, post.z)
        local sight = currentSight(data.companion, post)
        local tx, ty = post.x, post.y
        if data.retreat then
            if sight.backed or not standingAtPost or not backSquare(post, floor) then return false end
            tx, ty = post.x - post.dx, post.y - post.dy
        elseif standingAtPost then
            local read, facing = kit.invoke(actor, "getDir")
            -- Already looking the right way. Remember that and do nothing.
            if read and facing == direction(post) then
                sight.facingUntil = getTimestampMs() + recheckMs
                return false
            end
        elseif not floor:isFree(true) then
            return false
        end

        -- Stop here if this function is ever missing, not halfway.
        local face = actor.faceLocationF
        if type(face) ~= "function" then return false end
        require "Vehicles/TimedActions/ISPathFindAction"
        local created, action = kit.invoke(ISPathFindAction, "pathToLocationF", actor, tx + 0.5, ty + 0.5, post.z)
        if not created or not action then return false end
        local configured = kit.invoke(action, "setOnComplete", faceHall, actor,
            post.x + post.dx + 0.5, post.y + post.dy + 0.5)
        if not configured then return false end
        -- Hand the walk to Living Fellows. It watches it and cleans up if something
        -- more important comes along.
        local queued, detail = kit.queueTrackedWork(action)
        if queued then
            if data.retreat then sight.backed = true else sight.facingUntil = getTimestampMs() + recheckMs end
        end
        return queued, detail
    end,
})