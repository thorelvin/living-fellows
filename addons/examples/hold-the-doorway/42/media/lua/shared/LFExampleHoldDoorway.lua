-- SPDX-License-Identifier: MIT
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

local orderId = addonId .. ":hold_doorway"
local behaviorId = addonId .. ":watch_doorway"
local actionId = addonId .. ":take_post"
local offsets = { { 0, -1 }, { -1, 0 }, { 0, 1 }, { 1, 0 } }
local sightings = {}
local postRange = 8
local recheckMs = 8000

local function squareAt(x, y, z)
    local cell = getCell()
    return cell and cell:getGridSquare(x, y, z)
end

local function solidFloor(square)
    return square and square:TreatAsSolidFloor() and square:isFree(false)
end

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

local function doorway(post)
    local floor = squareAt(post.x, post.y, post.z)
    local across = squareAt(post.x + post.dx, post.y + post.dy, post.z)
    if solidFloor(floor) and across and floor:getDoorTo(across) then return floor end
end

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

local function onPostSide(post, at)
    local dx, dy = at.x - post.x - 0.5, at.y - post.y - 0.5
    return nearPost(post, at) and dx * post.dx + dy * post.dy < 0.5
end

local function currentSight(id, post)
    local sight = sightings[id]
    if not sight or sight.x ~= post.x or sight.y ~= post.y or sight.z ~= post.z
        or sight.dx ~= post.dx or sight.dy ~= post.dy then
        sight = { x = post.x, y = post.y, z = post.z, dx = post.dx, dy = post.dy }
        sightings[id] = sight
    end
    return sight
end

local function forget(event) sightings[event.companion] = nil end
assert(lf.events.on("order.changed", forget))
assert(lf.events.on("companion.left", forget))
assert(lf.events.on("game.ready", function() sightings = {} end))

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
    payload = function(_, context) return findPost(context.at) end,
    apply = function(_, post)
        if post and doorway(post) then return { behavior = behaviorId, data = post } end
    end,
})

assert(lf.behaviors.define {
    name = "watch_doorway",
    tier = "routine",
    intervalMs = 1000,
    propose = function(id, context)
        local post, at = context.data, context.at
        if context.order ~= orderId or post == nil or at == nil or not nearPost(post, at) then return nil end
        local floor = doorway(post)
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

assert(lf.timedActions.define {
    name = "take_post",
    start = function(actor, kit, data)
        local post = data.post
        local floor = doorway(post)
        local xOk, x = kit.invoke(actor, "getX")
        local yOk, y = kit.invoke(actor, "getY")
        local zOk, z = kit.invoke(actor, "getZ")
        if not floor or not xOk or not yOk or not zOk then return false end
        local at = { x = x, y = y, z = z }
        if not nearPost(post, at) or not data.comeBack and not onPostSide(post, at) then return false end
        local standingAtPost = onTile(at, post.x, post.y, post.z)
        local sight = currentSight(data.companion, post)
        local tx, ty = post.x, post.y
        if data.retreat then
            if sight.backed or not standingAtPost or not backSquare(post, floor) then return false end
            tx, ty = post.x - post.dx, post.y - post.dy
        elseif standingAtPost then
            local read, facing = kit.invoke(actor, "getDir")
            if read and facing == direction(post) then
                sight.facingUntil = getTimestampMs() + recheckMs
                return false
            end
        elseif not floor:isFree(true) then
            return false
        end

        local face = actor.faceLocationF
        if type(face) ~= "function" then return false end
        require "Vehicles/TimedActions/ISPathFindAction"
        local created, action = kit.invoke(ISPathFindAction, "pathToLocationF", actor, tx + 0.5, ty + 0.5, post.z)
        if not created or not action then return false end
        local configured = kit.invoke(action, "setOnComplete", faceHall, actor,
            post.x + post.dx + 0.5, post.y + post.dy + 0.5)
        if not configured then return false end
        local queued, detail = kit.queueTrackedWork(action)
        if queued then
            if data.retreat then sight.backed = true else sight.facingUntil = getTimestampMs() + recheckMs end
        end
        return queued, detail
    end,
})