-- SPDX-License-Identifier: MIT
-- API 1.4 placed Folk: Folk an add-on put at a fixed home with
-- lf.folk.define where = { at = { x, y, z }, radius = n }. They wait outside
-- the random pool and appear once, the first time the player comes within
-- the faction wake distance of their home and the home is loaded. Nothing is
-- saved before that: the Folk's ID and LF's once-per-world Folk ledger
-- (SCOddballs) are the record.
--
-- Each pass (a "placed" phase of the faction background pulse, before the
-- random pool) measures the player's distance to every waiting home (at most
-- 32, plain arithmetic) and works on the nearest one in range: at most one
-- house look-up a pass. A home that cannot take its Folk yet is tried again
-- after a cooldown, with one support-report line each time the reason
-- changes. Cooldowns are kept for this session only.
--
-- The Folk appears on the home square, or the first clear square of a fixed
-- spiral inside the radius, never on a square the player can see right now
-- (also when the player is inside the house: user, 2026-12-24).
--
-- Placed add-on groups (API 1.4 lf.groups.define where.at, SCAddonGroups):
-- households and, since 0.27.470, bandit camps share the pass: the nearest
-- waiting home of any kind is tried. A group needs a real building (its
-- barricades or camp, stash and ground-floor squares); its people appear on
-- ground-floor squares the player cannot see. A placed camp is outside LF's
-- camp limit (user, 2026-12-25), never outside native actor room.
local SC = LivingFellows
local Placed = {}
SC.PlacedSites = Placed

local SQUARES_PER_PASS = 128
local RETRY_MS = {
    home_unloaded = 2000, spawn_pending = 2000, clearing = 1000, home_searching = 0,
    home_no_clear_square = 30000, native_actor_capacity_reached = 10000,
    actor_provider_unavailable = 5000, home_not_a_house = 30000,
}
local DEFAULT_RETRY_MS = 15000
-- After a first spawn the native layer refused, the next try waits 30 s more
-- each time, at most 5 minutes (no indefinite fast retry).
local SPAWN_RETRY_MS, SPAWN_RETRY_MAX_MS = 30000, 300000

local attempts = {}
local spiralX, spiralY, spiralD
local ownerPresent

local function U() return SC.GameplayUtil end

local function report(id, message, detail)
    local diagnostics = SC.Diagnostics
    if diagnostics and type(diagnostics.report) == "function" then
        diagnostics.report("oddballs", id, message, tostring(detail))
    end
end

local function ownerOf(id)
    return string.match(id, "^(.-):")
end

-- Offsets inside a 30-square circle, nearest first, then north to south and
-- west to east: the same order every time. Filled by distance buckets, so no
-- comparison sort runs (sorting the 2821 offsets took about 70 ms in Kahlua,
-- measured live).
local function spiralOffsets()
    if spiralX then return spiralX, spiralY, spiralD end
    local buckets = {}
    for dy = -30, 30 do
        for dx = -30, 30 do
            local distanceSq = dx * dx + dy * dy
            if distanceSq <= 900 then
                local bucket = buckets[distanceSq]
                if not bucket then
                    bucket = {}
                    buckets[distanceSq] = bucket
                end
                bucket[#bucket + 1] = dx
                bucket[#bucket + 1] = dy
            end
        end
    end
    local xs, ys, ds = {}, {}, {}
    for distanceSq = 0, 900 do
        local bucket = buckets[distanceSq]
        if bucket then
            for index = 1, #bucket, 2 do
                local count = #xs + 1
                xs[count], ys[count], ds[count] = bucket[index], bucket[index + 1], distanceSq
            end
        end
    end
    spiralX, spiralY, spiralD = xs, ys, ds
    return xs, ys, ds
end

-- A home with no building LF can hold (none, or larger than LF's 41 x 41
-- limit) is the square itself: the radius is then measured from it.
local function squareHome(home)
    local point = { x = home.x, y = home.y, z = home.z }
    return {
        id = "placed:" .. home.x .. ":" .. home.y .. ":" .. home.z,
        bounds = { x1 = home.x, y1 = home.y, x2 = home.x, y2 = home.y, z = 0 },
        anchor = point, interior = { { x = home.x, y = home.y, z = home.z } }, openings = {},
        homeSquare = true,
    }
end

-- The next clear square the player cannot see, at most SQUARES_PER_PASS
-- squares a pass; the search resumes where it stopped.
local function spawnSquare(attempt, home, player)
    local utility = U()
    local xs, ys, ds = spiralOffsets()
    local limit = home.radius * home.radius
    local index, checked = attempt.spiralIndex or 1, 0
    while index <= #ds and ds[index] <= limit do
        if checked >= SQUARES_PER_PASS then
            attempt.spiralIndex = index
            return nil, "home_searching"
        end
        local square = utility.gridSquare(home.x + xs[index], home.y + ys[index], home.z)
        checked = checked + 1
        index = index + 1
        if square and utility.isClearActorSpawnSquare(square) and not utility.canSee(player, square) then
            attempt.spiralIndex = nil
            return square
        end
    end
    attempt.spiralIndex = nil
    return nil, "home_no_clear_square"
end

local function roomName(square)
    local room = U().call(square, "getRoom")
    local name = room and U().call(room, "getName")
    return type(name) == "string" and name or nil
end

local function defer(id, attempt, current, reason, detail, what)
    attempt.retryAt = current + (RETRY_MS[reason] or DEFAULT_RETRY_MS)
    if attempt.reason ~= reason then
        attempt.reason = reason
        report(id, (what or "placed Folk") .. " waiting", reason .. (detail and (" " .. tostring(detail)) or ""))
    end
    return false, reason
end

-- count clear ground-floor squares of the house the player cannot see, at
-- most SQUARES_PER_PASS a pass (the search resumes where it stopped).
local function memberSquares(attempt, house, count, player, manual)
    local utility = U()
    local interior = house.interior or {}
    local found = attempt.found or {}
    local index = attempt.interiorIndex or 1
    local search = attempt.roomSearch or { access = {} }
    search.remaining = SQUARES_PER_PASS - (manual and count or 0)
    while index <= #interior and #found < count do
        if search.remaining <= 0 then break end
        local position = interior[index]
        local point = { x = position.x, y = position.y, z = position.z or 0 }
        search.remaining = search.remaining - 1
        local square = utility.gridSquare(point.x, point.y, point.z)
        if square and utility.isClearActorSpawnSquare(square)
            and ((manual and SC.PlaceBuildings.hidden(player, square))
                or (not manual and not utility.canSee(player, square))) then
            local accessible = true
            if manual then accessible = SC.PlaceBuildings.roomAccess(search, square, point) end
            if accessible == nil then break end
            if accessible then found[#found + 1] = point end
        end
        search.walk = nil
        index = index + 1
    end
    if index <= #interior and #found < count then
        attempt.interiorIndex, attempt.found, attempt.roomSearch = index, found, search
        return nil, "home_searching"
    end
    attempt.interiorIndex, attempt.found, attempt.roomSearch = nil, nil, nil
    if #found < count then return nil, "home_no_clear_square" end
    return found
end

local WHAT = { household = "placed household", bandits = "placed camp" }

local function tryGroup(template, player, current)
    local id, home = template.id, template.placed
    local attempt = attempts[id]
    if not attempt then
        attempt = { retryAt = 0 }
        attempts[id] = attempt
    end
    local what = WHAT[template.kind] or "placed household"
    local owner, manual = template.owner, template.manual == true
    if manual and SC.PlaceBuildings then
        local building = SC.PlaceBuildings.resolve(home.place)
        local blocked = building and SC.PlaceBuildings.blocked(building, owner) or not building and "home_not_a_house"
        if blocked then return defer(id, attempt, current, blocked, nil, what) end
    end
    if not SC.Actor or type(SC.Actor.checkBridge) ~= "function" or SC.Actor.checkBridge(false) ~= true then
        return defer(id, attempt, current, "actor_provider_unavailable", nil, what)
    end
    local square = U().gridSquare(home.x, home.y, home.z)
    if not square then return defer(id, attempt, current, "home_unloaded", nil, what) end
    -- Keep the same survey while a search is in progress.
    local house = attempt.house
    if house then
        local why = SC.Factions.placedHouseReady(house, owner, manual)
        if why then return defer(id, attempt, current, why, nil, what) end
    else
        local why
        house, why = SC.Factions.placedHouseholdAt(square, home, owner, manual)
        if not house then return defer(id, attempt, current, why or "home_not_a_house", nil, what) end
        if manual and house.id ~= home.place then return defer(id, attempt, current, "home_not_a_house", nil, what) end
        attempt.house = house
    end
    if home.clear and not attempt.cleared and SC.PlaceClearing then
        if attempt.job then
            if not SC.PlaceClearing.finished(attempt.job) then return defer(id, attempt, current, "clearing", nil, what) end
            attempt.job, attempt.cleared = nil, true
        else
            attempt.job = SC.PlaceClearing.begin({ x = home.x, y = home.y, z = home.z, radius = home.clear }, player)
            if attempt.job then return defer(id, attempt, current, "clearing", nil, what) end
            attempt.cleared = true
        end
    end
    local spawns, missing = memberSquares(attempt, house, #template.setups, player, manual)
    if not spawns then
        -- A manual survey omits occupied squares. They may be free on the next try.
        if manual and missing == "home_no_clear_square" then attempt.house = nil end
        return defer(id, attempt, current, missing, nil, what)
    end
    if manual then
        for _, point in ipairs(spawns) do
            local spot = U().gridSquare(point.x, point.y, point.z)
            if not spot or not U().isClearActorSpawnSquare(spot) or not SC.PlaceBuildings.hidden(player, spot) then
                return defer(id, attempt, current, "home_no_clear_square", nil, what)
            end
        end
    end
    local handle, refused
    if home.protect and SC.PlaceProtection then
        handle, refused = SC.PlaceProtection.startHome(id, template.owner, home.protect, house)
        if not handle then report(id, what .. " home not protected", refused) end
    end
    local group, reason = SC.Factions.createAddonGroup(house, template, spawns)
    if not group then
        if handle then SC.PlaceProtection.releaseHome(handle) end
        return defer(id, attempt, current, reason or "spawn_refused", nil, what)
    end
    attempts[id] = nil
    report(id, what .. " appeared", spawns[1].x .. "," .. spawns[1].y .. "," .. spawns[1].z)
    return true, group.id
end

local function try(definition, player, current)
    local id, home = definition.id, definition.placed
    local attempt = attempts[id]
    if not attempt then
        attempt = { retryAt = 0 }
        attempts[id] = attempt
    end
    local utility, oddballs = U(), SC.Oddballs
    if oddballs.spawnPending() then return defer(id, attempt, current, "spawn_pending") end
    if not SC.Actor or type(SC.Actor.checkBridge) ~= "function" or SC.Actor.checkBridge(false) ~= true then
        return defer(id, attempt, current, "actor_provider_unavailable")
    end
    local square = utility.gridSquare(home.x, home.y, home.z)
    if not square then return defer(id, attempt, current, "home_unloaded") end
    -- The house is read once a session (its scan costs several ms, measured
    -- live); later passes only check that it is still loaded and free.
    local house = attempt.house
    if house then
        local why
        if house.homeSquare then why = SC.Factions.placedSquareBlocked(home)
        else why = SC.Factions.placedHouseReady(house, ownerOf(id)) end
        if why then return defer(id, attempt, current, why) end
    else
        local why
        house, why = SC.Factions.placedHouseAt(square, home, ownerOf(id))
        if not house and why then return defer(id, attempt, current, why) end
        if not house then
            local blocked = SC.Factions.placedSquareBlocked(home)
            if blocked then return defer(id, attempt, current, blocked) end
            house = squareHome(home)
        end
        attempt.house = house
    end
    -- One best-effort clear (Q4e): the Folk waits for it, then LF's usual
    -- spawn checks decide, as for spawn requests.
    if home.clear and not attempt.cleared and SC.PlaceClearing then
        if attempt.job then
            if not SC.PlaceClearing.finished(attempt.job) then return defer(id, attempt, current, "clearing") end
            attempt.job, attempt.cleared = nil, true
        else
            attempt.job = SC.PlaceClearing.begin({ x = home.x, y = home.y, z = home.z, radius = home.clear }, player)
            if attempt.job then return defer(id, attempt, current, "clearing") end
            attempt.cleared = true
        end
    end
    local spawn, missing = spawnSquare(attempt, home, player)
    if not spawn then return defer(id, attempt, current, missing) end
    local sx, sy, sz = utility.position(spawn)
    local site = {
        kind = "resident", room = roomName(spawn), house = house,
        anchor = { x = home.x, y = home.y, z = home.z },
        spawn = { x = math.floor(sx), y = math.floor(sy), z = math.floor(sz or home.z) },
    }
    -- The doors are shut before the Folk's group claims the house; a refused
    -- protection still lets the Folk appear.
    local handle, refused
    if home.protect and not house.homeSquare and SC.PlaceProtection then
        handle, refused = SC.PlaceProtection.startHome(id, ownerOf(id), home.protect, house)
        if not handle then report(id, "placed Folk home not protected", refused) end
    end
    local group, reason = oddballs.activatePlaced(id, site)
    if not group then
        if handle then SC.PlaceProtection.releaseHome(handle) end
        return defer(id, attempt, current, reason or "spawn_refused")
    end
    -- Seeded once the body appears, and then never tried again; if the
    -- native spawn fails the registry hands the Folk back to wait here.
    attempt.spawns = (attempt.spawns or 0) + 1
    attempt.retryAt = current + math.min(SPAWN_RETRY_MS * attempt.spawns, SPAWN_RETRY_MAX_MS)
    attempt.reason, attempt.spiralIndex = nil, nil
    report(id, "placed Folk appeared", site.spawn.x .. "," .. site.spawn.y .. "," .. site.spawn.z)
    return true, group.id
end

local function due(id, home, px, py, wake, current)
    local attempt = attempts[id]
    if attempt and current < attempt.retryAt then return nil end
    local dx, dy = home.x - px, home.y - py
    local distanceSq = dx * dx + dy * dy
    if distanceSq < wake * wake then return distanceSq end
end

function Placed.pulse(player, current)
    local oddballs, utility, households = SC.Oddballs, U(), SC.AddonGroups
    if not oddballs or type(oddballs.placedDefinitions) ~= "function" or not SC.Factions then return end
    if (type(isClient) == "function" and isClient() == true)
        or (type(isServer) == "function" and isServer() == true) then return end
    local list = oddballs.placedDefinitions()
    local homes = households and households.placedTemplates() or {}
    if #list + #homes == 0 or player == nil or utility.isDead(player) then return end
    local px, py = utility.position(player)
    if px == nil then return end
    current = tonumber(current) or utility.nowMs()
    local wake = utility.config("factionWakeDistance")
    local best, bestDistance, bestHousehold
    for _, definition in ipairs(list) do
        local distanceSq = due(definition.id, definition.placed, px, py, wake, current)
        if distanceSq and (best == nil or distanceSq < bestDistance)
            and oddballs.placedReady(definition.id)
            and not (ownerPresent and ownerPresent(ownerOf(definition.id)) == false) then
            best, bestDistance, bestHousehold = definition, distanceSq, false
        end
    end
    for _, template in ipairs(homes) do
        local distanceSq = due(template.id, template.placed, px, py, wake, current)
        if distanceSq and (best == nil or distanceSq < bestDistance) and households.ready(template) then
            best, bestDistance, bestHousehold = template, distanceSq, true
        end
    end
    if bestHousehold then return tryGroup(best, player, current) end
    if best then return try(best, player, current) end
end

-- LF's own households, bandit camps and random Folk skip a building that
-- holds a placed Folk's home until that Folk has appeared (user,
-- 2026-12-24). bounds is the building's footprint.
local function inside(home, bounds)
    return home.x >= bounds.x1 and home.x <= bounds.x2 and home.y >= bounds.y1 and home.y <= bounds.y2
end

function Placed.reserves(bounds, exceptOwner)
    local oddballs, households = SC.Oddballs, SC.AddonGroups
    if type(bounds) ~= "table" then return false end
    local id = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":")
    if SC.PreparedPlaces and SC.PreparedPlaces.reserves(id, exceptOwner) then return true end
    if households and households.manualReserves and households.manualReserves(bounds, exceptOwner) then return true end
    for _, definition in ipairs(oddballs and oddballs.placedDefinitions and oddballs.placedDefinitions() or {}) do
        if (not exceptOwner or ownerOf(definition.id) ~= exceptOwner) and inside(definition.placed, bounds)
            and oddballs.placedWaiting(definition.id) then return true end
    end
    -- A waiting placed group's building too.
    for _, template in ipairs(households and households.placedTemplates() or {}) do
        if (not exceptOwner or template.owner ~= exceptOwner) and inside(template.placed, bounds)
            and households.placedWaiting(template) then return true end
    end
    return false
end

-- Why a placed Folk has not appeared yet, for the support report and tests.
function Placed.waitingReason(id)
    local attempt = attempts[id]
    return attempt and attempt.reason or nil
end

function Placed.resetGroupHome(id)
    local attempt = attempts[id]
    if attempt and attempt.job and SC.PlaceClearing then SC.PlaceClearing.cancel(attempt.job) end
    attempts[id] = nil
end

function Placed.bindOwnerCheck(check) ownerPresent = check end

function Placed.reset()
    attempts = {}
end

-- Built while the game loads: the first build took about 7 ms live, too much
-- for the frame that activates a Folk.
spiralOffsets()

return Placed
