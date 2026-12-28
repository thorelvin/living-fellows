-- SPDX-License-Identifier: MIT
local W, SC = LFPlaceTest, LivingFellows
local addon = W.addon("places.find")
local holder = W.addon("places.holder")
local old = W.addon("places.old", "1.3")
assert(old.places == nil)
local oldEvent, oldReason = old.events.on("place.found", function() end)
assert(not oldEvent and oldReason == "event_not_public")
do
    local host, warms, atReady, optional = SC.ApiHost, 0, nil, false
    local source, reachReady = SC.Factions.streetDataApi, host.save.reachReady
    SC.Factions.streetDataApi = function(warming) warms, optional = warms + 1, warming end
    host.save.reachReady = function()
        if atReady == nil then atReady = warms end
        return reachReady()
    end
    W.start()
    host.save.reachReady = reachReady
    assert(warms == 1, "two active places owners must warm the shared street source exactly once")
    assert(optional == true, "street warming must allow an immediate retry after a missing map")
    assert(atReady == 1, "the street source must be warm before the first ready callback")

    -- The remaining 1.3 owner cannot use places. Neither can a disabled owner.
    local disabled = {}
    for _, record in ipairs(host.ordered()) do
        if record.id ~= "places.old" then
            disabled[#disabled + 1] = record
            record.disabled.places = "addon_disabled"
        end
    end
    host.startRuntime()
    assert(warms == 1, "legacy and disabled owners must not warm the street source")
    for _, record in ipairs(disabled) do record.disabled.places = nil end

    SC.Factions.streetDataApi = function()
        warms = warms + 1
        error("map data unavailable")
    end
    local started = pcall(host.startRuntime)
    SC.Factions.streetDataApi = source
    assert(started and warms == 2, "an unavailable street source must not prevent startup")
end

local main = W.house(100, 100, { "kitchen", "Bedroom" })
local alt = W.house(105, 125, { "kitchen", "bedroom" })
local visited = W.house(100, 110, { "kitchen", "bedroom" }, { visited = true })
local held = W.house(115, 100, { "kitchen", "bedroom" })
local prepared = W.house(125, 100, { "kitchen", "bedroom" })
local camp = W.house(135, 100, { "kitchen", "bedroom" }, { rejected = "home_in_camp" })
local safe = W.house(145, 100, { "kitchen", "bedroom" }, { rejected = "home_safehouse" })
local occupied = W.house(155, 100, { "kitchen", "bedroom" }, { rejected = "home_claimed" })
local protected = W.house(165, 100, { "kitchen", "bedroom" }, { rejected = "home_protected" })
local stash = W.house(175, 100, { "kitchen", "bedroom" }, { stash = true })
local upstairs = W.house(185, 100, { "kitchen", "bedroom" }, { z = 1 })
local splitLevels = W.house(186, 120, { "kitchen", "bedroom" }, { z = 1, min = -1, max = 1 })
local oversized = W.house(195, 100, { "kitchen", "bedroom" }, { width = 41 })
local store = W.house(245, 100, { "kitchen", "bedroom", "grocery" })
local missing = W.house(255, 100, { "livingroom", "bedroom" })
local far = W.house(535, 100, { "kitchen", "bedroom" })
W.folk = { { id = "places.holder:folk", placed = { x = held.x, y = held.y } } }
assert(holder.places.prepare { name = "claim", place = prepared.id, things = { { blood = 1, room = "kitchen" } } })

local function isolated(def, allowVisited)
    return addon.places.find { kind = "house", rooms = { "kitchen", "BEDROOM" },
        near = { x = def.x - 1, y = def.y }, minDistance = 1, maxDistance = 1, allowVisited = allowVisited }
end
for _, def in ipairs({ visited, held, prepared, camp, safe, occupied, protected, stash, upstairs, splitLevels, oversized, store, missing }) do
    local result, reason = isolated(def)
    assert(not result and reason == "place_not_found", "search admitted excluded building " .. def.id)
end
assert(isolated(visited, true).id == visited.id)
local result = assert(isolated(main))
assert(result.id == main.id and result.kind == "house" and result.text == "the house on Oak St")
assert(result.rooms[1] == "bedroom" and result.rooms[2] == "kitchen")
result.rooms[1] = "changed"
assert(isolated(main).rooms[1] == "bedroom", "find leaked the cache")
assert(addon.places.find { kind = "store", near = { x = store.x, y = store.y }, maxDistance = 1 }.id == store.id)
assert(addon.places.find { kind = "house", rooms = { "kitchen" }, minDistance = 474, maxDistance = 475 }.id == far.id)
local none, why = addon.places.find { rooms = { "not_a_map_room" } }
assert(not none and why == "place_not_found")

local choices = {}
for _, firstRoll in ipairs({ 0, 1 }) do
    local rolls = 0
    W.random = function(n)
        rolls = rolls + 1
        if rolls == 1 then return firstRoll end
        return n - 1
    end
    local picked = assert(addon.places.find { kind = "house", rooms = { "kitchen", "bedroom" }, maxDistance = 100 })
    assert(picked.id == main.id or picked.id == alt.id)
    choices[picked.id] = true
end
assert(choices[main.id] and choices[alt.id], "choice is not randomized")

for _, case in ipairs({ { false, "request" }, { { kind = "outdoors" }, "kind" },
    { { rooms = { 12 } }, "rooms[1]" }, { { rooms = { [2] = "kitchen" } }, "rooms" },
    { { near = { x = 1 } }, "near.y" }, { { maxDistance = 501 }, "maxDistance" },
    { { minDistance = 20, maxDistance = 10 }, "minDistance" }, { { allowVisited = 1 }, "allowVisited" } }) do
    local value, refusal, field = addon.places.find(case[1])
    assert(value == nil and refusal == "place_invalid" and field == case[2], tostring(field) .. " for " .. case[2])
end
local player = W.player
W.player = nil
local value, unavailable = addon.places.find {}
assert(value == nil and unavailable == "api_unavailable")
W.player = player

SC.PlaceBuildings.reset()
W.buildings = {}
for index = 1, 70 do W.house(250 + index * 6, 100, { "kitchen", "bedroom" }) end
W.house(850, 500, { "kitchen", "bedroom" }) -- Inside the native query box and outside the circle.
W.house(500, 200, { "kitchen", "bedroom" }, { visited = true })
W.house(505, 200, { "kitchen", "bedroom" }, { stash = true })
local described, original = 0, SC.ExpeditionPlaces.describeBuilding
SC.ExpeditionPlaces.describeBuilding = function(...)
    described = described + 1
    return original(...)
end
W.random = function() return 0 end
-- A missing room forces the Kahlua search to visit every candidate. Only the
-- 70 eligible houses need descriptions on the first call, and none on retry.
local exhaustive = { near = { x = 450, y = 100 }, maxDistance = 500, rooms = { "missing_room" } }
none, why = addon.places.find(exhaustive)
assert(not none and why == "place_not_found")
assert(described == 70, "cold search did not filter before reading rooms")
none, why = addon.places.find(exhaustive)
assert(not none and why == "place_not_found")
assert(described == 70, "second search did not reuse descriptions")
W.buildings = {}
local acrossCell = W.house(257, 100, { "kitchen", "bedroom" })
W.startCellOnly = true
assert(addon.places.find { kind = "house", near = { x = 251, y = 100 }, maxDistance = 20 }.id == acrossCell.id,
    "a search that crosses a cell boundary missed the next cell")

local function emptyCorner()
    W.buildings = {}
    local home = W.house(720, 160, { "kitchen", "bedroom" }, { width = 8, height = 8 })
    local rooms = home:getRooms()
    local arm = rooms:get(1):getRects():get(0)
    arm.getW, arm.getH = function() return 7 end, function() return 1 end
    -- The native query intersects room rectangles. The empty southeast corner
    -- belongs to the footprint used for LF wall distances but has no room.
    local meta = getWorld():getMetaGrid()
    local query = meta.getBuildingsIntersecting
    meta.getBuildingsIntersecting = function(_, x, y, width, height, list)
        for index = 0, rooms:size() - 1 do
            local rect = rooms:get(index):getRects():get(0)
            if x < rect:getX() + rect:getW() and rect:getX() < x + width
                and y < rect:getY() + rect:getH() and rect:getY() < y + height then
                list:add(home)
                return
            end
        end
    end
    local found = addon.places.find { near = { x = home.x2, y = home.y2 }, maxDistance = 0 }
    meta.getBuildingsIntersecting = query
    assert(found and found.id == home.id, "the empty corner of an L-shaped house must be found at zero distance")
end

local function broadSearch()
    W.buildings = {}
    SC.PlaceBuildings.reset()
    -- Keep 144 houses inside a single meta cell in a known order. A zero
    -- draw swaps the last untried house into slot one. Slot two is tried last.
    local last
    for index = 1, 144 do
        local x = 1060 + (index - 1) % 16 * 8
        local y = 1060 + math.floor((index - 1) / 16) * 8
        local home = W.house(x, y, { "kitchen", "bedroom", index == 2 and "pantry" or "hall" })
        if index == 2 then last = home end
    end
    local request = { near = { x = 1120, y = 1090 }, maxDistance = 500, rooms = { "bedroom" } }
    described = 0
    local hit = addon.places.find(request)
    assert(hit and described == 1, "a broad search must stop describing houses after its first match")
    assert(hit.id == W.buildings[1].id, "first eligible draw must win")

    SC.PlaceBuildings.reset()
    described, request.rooms = 0, { "pantry" }
    hit = addon.places.find(request)
    assert(hit and hit.id == last.id and described == 144, "the only match on the last draw must not be missed")
    local function toggle(field, reason, message)
        last[field] = reason
        local result, refusal = addon.places.find(request)
        assert(not result and refusal == "place_not_found", message)
        last[field] = nil
        result = addon.places.find(request)
        assert(result and result.id == last.id, "a released house must become available again")
    end
    toggle("visited", true, "a cached match must respect a new visit")
    toggle("stash", true, "a cached match must respect a new stash")
    toggle("rejected", "home_claimed", "a cached match must respect a new claim")
    assert(described == 144, "changing eligibility must reuse the cached descriptions")
end

local function nativeRoomLookup()
    W.buildings = {}
    SC.PlaceBuildings.reset()
    -- Only this fixture exposes BuildingDef.getRoom. The broader checks above
    -- exercise the fallback when Kahlua cannot call that method.
    local home = W.house(1460, 300, { "kitchen", "Bedroom" })
    local rooms = home:getRooms()
    home.getRoom = function(_, name)
        for index = 0, rooms:size() - 1 do
            local room = rooms:get(index)
            if string.lower(room:getName()) == string.lower(name) then return room end
        end
    end
    local request = { near = { x = home.x, y = home.y }, maxDistance = 5, rooms = { "pantry" } }
    described = 0
    local found, reason = addon.places.find(request)
    assert(not found and reason == "place_not_found" and described == 0,
        "a missing native room must skip the full building description")
    request.rooms = { "BeDrOoM", "pantry" }
    found, reason = addon.places.find(request)
    assert(not found and reason == "place_not_found", "a native first-room hit must still check the second room")
    request.rooms = { "BeDrOoM", "kitchen" }
    found = addon.places.find(request)
    assert(found and found.id == home.id and described == 1, "native room lookup must accept mixed case")
    home.rejected = "home_claimed"
    found, reason = addon.places.find(request)
    assert(not found and reason == "place_not_found" and described == 1,
        "a native room match must respect a later claim without another description")
end

emptyCorner()
broadSearch()
nativeRoomLookup()
SC.ExpeditionPlaces.describeBuilding = original
SC_TEST_REPORT = "API_PLACES_FIND_PASS"
