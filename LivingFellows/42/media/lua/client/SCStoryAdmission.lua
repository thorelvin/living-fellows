-- SPDX-License-Identifier: MIT
-- Only a fresh Solo choice can start a transfer. The recovery point travels
-- with the player. Loading during a transfer always takes the way back.
local SC = LivingFellows
local Admission = {}
SC.StoryAdmission = Admission

local TRIP = "LivingFellowsStoryStart"
local TIMEOUT = 15000
local active, render, readyPending
local function U() return SC.GameplayUtil end
local function player() return getSpecificPlayer(0) end
local function here(p)
    return { x = p:getX(), y = p:getY(), z = p:getZ() }
end

local function onSquare(p, at)
    local s = p:getCurrentSquare()
    return s and s:getX() == math.floor(at.x) and s:getY() == math.floor(at.y) and s:getZ() == at.z
        and math.floor(p:getX()) == s:getX() and math.floor(p:getY()) == s:getY()
        and math.floor(p:getZ()) == s:getZ() and s:getChunk() ~= nil
end

local function valid(point)
    local finite = SC.StableValue.isFinite
    return type(point) == "table" and getmetatable(point) == nil and finite(point.x) and finite(point.y)
        and point.x >= 0 and point.x < 30001 and point.y >= 0 and point.y < 30001
        and SC.PlaceBuildings.whole(point.z, -32, 31)
end

-- teleportTo can bind the integer overload. Align only after the requested
-- tile is loaded, keeping current, previous and next positions together.
local function align(p, at)
    if not onSquare(p, at) then return false end
    p:setPosition(at.x, at.y, at.z)
    p:setLastX(at.x)
    p:setLastY(at.y)
    p:setNextX(at.x)
    p:setNextY(at.y)
    return p:getX() == at.x and p:getY() == at.y and p:getZ() == at.z
end

local function landing(square, p)
    local call = U().call
    if not square or not square:getChunk() or not square:TreatAsSolidFloor()
        or square:isSolid() or square:isSolidTrans() or square:haveFire()
        or SC.Topology.squareHasStairs(square) or call(square, "getVehicleContainer") then return false end
    local count = SC.NativeList.checkedSize(square:getObjects())
    if not count or count > 32 or U().squareOccupyingObject(square) then return false end
    local hazards = SC.Topology.squareHazards(square)
    if hazards.brokenGlass or hazards.explosiveTrap then return false end
    local list = square:getMovingObjects()
    return list and (list:size() == 0 or list:size() == 1 and list:get(0) == p)
end

-- Whole loaded footprint plus one tile of wall and approach space. Native
-- isFullyStreamedIn covers only chunks that contain room squares.
local function edges(place)
    if not place.def:isFullyStreamedIn() then return false end
    local b = place.bounds
    local x, right = b.x1 - 1, b.x2 + 1
    while true do
        local y, bottom = b.y1 - 1, b.y2 + 1
        while true do
            local square = U().gridSquare(x, y, 0)
            if not square or not square:getChunk() then return false end
            if y == bottom then break end
            y = math.min(y + 8, bottom)
        end
        if x == right then break end
        x = math.min(x + 8, right)
    end
    return true
end

local function menuOpen()
    return MainScreen and MainScreen.instance and MainScreen.instance:isVisible()
end

local function report(message, detail)
    if SC.Diagnostics then SC.Diagnostics.report("story-start", nil, message, tostring(detail)) end
end

local function solo()
    return not isClient() and not isServer() and getNumActivePlayers() == 1 and not getCore():isChallenge()
end

local function usable(p)
    return p and p == player() and solo() and not U().isDead(p) and not p:getVehicle() and not p:isAsleep()
end

local function resume(job)
    if job.paused and not menuOpen() and getGameSpeed() == 0 then setGameSpeed(1) end
    job.paused = false
end

local function detach(job)
    active = nil
    pcall(Events.OnRenderTick.Remove, render)
    if job.locked then pcall(function() job.player:setBlockMovement(false) end) end
    pcall(resume, job)
    pcall(SC.ScenarioUI.hideSite)
end

local function forget(job)
    local data = job.player:getModData()
    if data[TRIP] == job.trip then data[TRIP] = nil end
end

local function finish(job, reason)
    if job.trip then forget(job) end
    detach(job)
    if reason then job.reject(job.id, reason) end
end

-- Bind the square immediately for a short, already loaded move.
-- No simulation tick intervenes between the last inspection and the answer.
local function settle(p, at, square)
    p:setPosition(at.x, at.y, at.z)
    p:setLastZ(at.z)
    p:setCurrentSquareFromPosition()
    if not align(p, at) then return false end
    p:setMovingSquareNow()
    return p:getSquare() == square and p:getCurrentSquare() == square and p:getMovingSquare() == square
end

local function middle(square)
    return { x = square:getX() + 0.5, y = square:getY() + 0.5, z = square:getZ() }
end

-- A blocked ordinary post can use only a clear neighbor reached through an
-- open edge in the same room. Never cross a wall, descend or clear a post.
local function ordinary(p, at)
    local square = U().gridSquare(math.floor(at.x), math.floor(at.y), at.z)
    if not square or not square:getChunk() then return end
    if landing(square, p) then return at, square end
    for _, d in ipairs({ {0, -1}, {1, 0}, {0, 1}, {-1, 0} }) do
        local nextSquare = U().gridSquare(square:getX() + d[1], square:getY() + d[2], at.z)
        if landing(nextSquare, p) and nextSquare:getRoom() == square:getRoom()
            and square:isBlockedTo(nextSquare) == false and SC.SpawnSafety.checkArrival(nextSquare) then
            return middle(nextSquare), nextSquare
        end
    end
end

local function stage(job, phase)
    job.phase, job.since, job.stable = phase, U().nowMs(), nil
end

local function returnTrip(job, reason)
    if not job.trip then return finish(job, reason) end
    job.reason = reason
    stage(job, "returning")
    local at, p = job.trip.origin, job.player
    SC.ScenarioUI.returning()
    resume(job)
    if not onSquare(p, at) then p:teleportTo(at.x, at.y, at.z) end
end

local function returning(job)
    local at, p = job.trip.origin, job.player
    if not onSquare(p, at) then return end
    if not job.stable then job.stable = true return end
    local post, square = ordinary(p, at)
    if not post then return end
    if square == p:getCurrentSquare() then
        if not align(p, post) then return end
    elseif not settle(p, post, square) then
        return
    end
    finish(job, job.reason)
end

-- site.wing is LF's own hand-listed check (SCBroadcastStudio) for a building
-- the ordinary survey is too small for. An add-on's site never has one.
local function survey(job)
    local scan, reason = (job.entry.site.wing or SC.StorySites).start(job.entry.site, #job.entry.people + 1, job.player)
    if not scan then return returnTrip(job, reason) end
    stage(job, "survey")
    job.scan, job.paused = scan, true
    setGameSpeed(0)
end

local function approach(job)
    local p, road = job.player, job.trip.target
    if not onSquare(p, road) then return end
    if not job.stable then job.stable = true return end
    local square = p:getCurrentSquare()
    if not p:isOutside() or square:getBuilding() or not landing(square, p) then
        return returnTrip(job, "site_unsafe")
    end
    local wing = job.entry.site.wing
    if wing then
        -- The building's dead arrive a few seconds after its walls.
        if not wing.loaded() then job.loadedAt = nil return end
        if not job.loadedAt then
            wing.prepare()
            job.loadedAt = U().nowMs()
        end
        if U().nowMs() - job.loadedAt < wing.settleMs then return end
        return survey(job)
    end
    if not edges(job.place) then return end
    if not SC.SpawnSafety.checkArrival(square) then return returnTrip(job, "site_unsafe") end
    survey(job)
end

local function inspect(job)
    local ready, result = (job.entry.site.wing or SC.StorySites).step(job.scan)
    if ready == nil then return end
    if not ready then return returnTrip(job, result) end
    local at, p = result.player, job.player
    local square = U().gridSquare(at.x, at.y, at.z)
    if not landing(square, p) or square:getRoom() ~= job.scan.room or not SC.SpawnSafety.checkArrival(square) then
        return returnTrip(job, "home_no_clear_square")
    end
    job.trip.target = at
    if not settle(p, middle(square), square) then return returnTrip(job, "site_unsafe") end
    local ok, why = job.commit(result)
    if not ok then return returnTrip(job, why) end
    finish(job)
end

local function start(job)
    local p, site = job.player, job.entry.site
    local grid, at, road = getWorld():getMetaGrid(), site.at, site.approach
    local origin = here(p)
    if p:isBlockMovement() or p:getModData()[TRIP] or not valid(origin) or not onSquare(p, origin) then
        return finish(job, "site_interrupted")
    end
    if site.wing then
        job.trip = { version = 1, id = job.id, origin = origin, target = { x = road.x, y = road.y, z = road.z } }
        p:getModData()[TRIP] = job.trip
        p:setBlockMovement(true)
        if not p:isBlockMovement() then return finish(job, "site_interrupted") end
        job.locked = true
        stage(job, "approach")
        return p:teleportTo(road.x, road.y, road.z)
    end
    local place = SC.PlaceBuildings.resolve(site.building, true, true)
    local room = grid:getRoomAt(at.x, at.y, at.z)
    if not place or grid:getBuildingAt(at.x, at.y, at.z) ~= place.def or not room
        or not place.def:containsXYZ(at.x, at.y, at.z)
        or SC.PlaceBuildings.roomName(room:getName()) ~= SC.PlaceBuildings.roomName(site.room) then
        return finish(job, "home_not_a_house")
    end
    local loaded = edges(place)
    if not loaded and (not grid:isValidSquare(road.x, road.y) or grid:getBuildingAt(road.x, road.y, 0)) then
        return finish(job, "home_inaccessible")
    end
    job.place = place
    job.trip = { version = 1, id = job.id, origin = origin, target = loaded and origin or
        { x = road.x, y = road.y, z = road.z } }
    p:getModData()[TRIP] = job.trip
    p:setBlockMovement(true)
    if not p:isBlockMovement() then return finish(job, "site_interrupted") end
    job.locked = true
    if loaded then return survey(job) end
    stage(job, "approach")
    p:teleportTo(road.x, road.y, 0)
end

-- A failed return keeps the original point for a later load. Do not treat
-- an unknown location as an ordinary spawn or offer a second trip there.
local function interrupted(job, why)
    report("story transfer interrupted", why)
    if job.trip then
        detach(job)
        job.reject(job.id, "site_interrupted", true)
    else
        finish(job, "site_interrupted")
    end
end

local function restore(job)
    local p, trip = job.player, job.trip
    if not p:getCurrentSquare() then return end
    if not onSquare(p, trip.target) and not onSquare(p, trip.origin) then
        return interrupted(job, "unmatched return position")
    end
    -- Another system may already hold the player's movement. Never
    -- release a lock we did not acquire, even on timeout or teardown.
    if not p:isBlockMovement() then
        p:setBlockMovement(true)
        if not p:isBlockMovement() then return interrupted(job, "movement lock unavailable") end
        job.locked = true
    end
    returnTrip(job, "site_interrupted")
end

local handlers = { start = start, approach = approach, survey = inspect, returning = returning, restore = restore }

local function advance(job)
    if not usable(job.player) then return interrupted(job, "player unavailable") end
    if job.trip and (job.player:getModData()[TRIP] ~= job.trip or job.trip.id ~= job.id
        or job.trip.version ~= 1 or not valid(job.trip.origin) or not valid(job.trip.target)
        or job.phase ~= "restore" and not job.player:isBlockMovement()) then
        return interrupted(job, "unmatched return marker or lost movement lock")
    end
    if menuOpen() or not job.paused and getGameSpeed() == 0 then
        -- Leave an external pause, including the stock Survival Guide,
        -- visible and operable. Only our own survey pause needs the cover.
        if job.cover then
            SC.ScenarioUI.hideSite()
            job.cover = false
        end
        job.suspended = job.suspended or U().nowMs()
        return
    end
    if job.suspended then
        job.since, job.suspended = job.since + U().nowMs() - job.suspended, nil
    end
    local overdue = U().nowMs() - job.since > TIMEOUT
    -- Public game.ready subscribers run from a bounded queue, often a
    -- couple of frames after the runtime itself has started.
    if not overdue and (job.phase == "start" or job.phase == "restore")
        and readyPending and readyPending() then return end
    if not job.cover then
        local name = job.entry and SC.AddonText.resolve(job.entry.site.label, 48)
        SC.ScenarioUI.showSite(name)
        job.cover = true
        if job.phase == "restore" or job.phase == "returning" then SC.ScenarioUI.returning() end
    end
    if overdue then
        if job.phase == "returning" or job.phase == "restore" then return interrupted(job, "return unavailable") end
        return returnTrip(job, "home_unloaded")
    end
    if job.paused and getGameSpeed() ~= 0 then return returnTrip(job, "site_interrupted") end
    handlers[job.phase](job)
end

render = function()
    local job = active
    if not job then return end
    local ok, reason = pcall(advance, job)
    if not ok and active == job then
        report("story location check failed", reason)
        if job.phase ~= "returning" and job.phase ~= "restore" and job.trip then
            local restored = pcall(returnTrip, job, "site_unsafe")
            if restored then return end
        end
        interrupted(job, reason)
    end
end

local function queue(job)
    active = job
    local ok, reason = pcall(function()
        stage(job, job.phase)
        Events.OnRenderTick.Add(render)
    end)
    if ok then return true end
    detach(job)
    report("story location unavailable", reason)
    return false, "site_interrupted"
end

function Admission.begin(entry, commit, reject)
    local p = player()
    if active or not usable(p) or p:getModData()[TRIP] then return false, "site_interrupted" end
    return queue({ id = entry.id, entry = entry, player = p, phase = "start", commit = commit, reject = reject })
end

-- Only a pending question and this player's own matching marker may
-- recover. No old definition or author callback is needed to get home.
function Admission.recover(reject)
    local p = player()
    if active or not p then return end
    local trip = p:getModData()[TRIP]
    if trip == nil then return end
    if type(trip) ~= "table" or getmetatable(trip) ~= nil or trip.version ~= 1
        or not SC.StableValue.isAddonKind(trip.id) or not valid(trip.origin) or not valid(trip.target)
        or not usable(p)
        or not SC.PlaceBuildings.onMap(trip.origin) then
        report("story return marker unreadable", "invalid data")
        return reject(nil, "site_interrupted", true)
    end
    if not queue({ id = trip.id, trip = trip, player = p, phase = "restore", reject = reject }) then
        reject(trip.id, "site_interrupted", true)
    end
end

function Admission.bindReady(pending) readyPending = pending end

function Admission.busy() return active ~= nil end

function Admission.reset()
    -- The save marker survives a return to the menu or a process exit.
    if active then detach(active) end
end
