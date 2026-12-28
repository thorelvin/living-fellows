-- SPDX-License-Identifier: MIT
local W, SC = LFPlaceTest, LivingFellows
local addon = W.addon("places.find")
local holder = W.addon("places.holder")
local function family(name, day)
    return {
        name = name, kind = "household", where = { at = { x = 3100, y = 3100, z = 0 }, radius = 1 },
        members = {
            { identity = { gender = "female" } }, { identity = { gender = "male" } },
            { identity = { gender = "male" } }, { identity = { gender = "female" } },
        },
        firstDay = day, lastDay = day + 5,
    }
end
do
    local result, reason = addon.groups.checkSite(family("draft", 3))
    assert(not result and reason == "api_unavailable", "a site check needs a ready world")
    local invalid = family("bad", 3)
    invalid.members = {}
    local bad, why, path = addon.groups.checkSite(invalid)
    assert(not bad and why == "group_definition_invalid" and path == "members", "validate before world access")
    assert(addon.groups.define(family("prices", 3)))
    assert(holder.groups.define(family("prices", 6)))
    for _, name in ipairs({ "ordinary", "raiders", "impossible" }) do
        local daily = family(name, 1)
        daily.where = nil
        daily.lastDay = name == "impossible" and 3 or 15
        if name == "raiders" then daily.kind = "bandits" end
        assert(addon.groups.define(daily))
    end
end
do
    local host, warms, atReady, optional = SC.ApiHost, 0, nil, false
    local source, reachReady = SC.Factions.streetDataApi, host.save.reachReady
    SC.Factions.streetDataApi = function(warming) warms, optional = warms + 1, warming end
    host.save.reachReady = function()
        if atReady == nil then atReady = warms end
        return reachReady()
    end
    W.start()
    local previewHomes = SC.AddonGroups.placedTemplates(true)
    assert(#previewHomes == 2 and previewHomes ~= SC.AddonGroups.placedTemplates(), "a draft must not fill the group cache")
    host.save.reachReady = reachReady
    assert(warms == 1, "two active places owners must warm the shared street source exactly once")
    assert(optional == true, "street warming must allow an immediate retry after a missing map")
    assert(atReady == 1, "the street source must be warm before the first ready callback")

    local disabled = {}
    for _, record in ipairs(host.ordered()) do
        disabled[#disabled + 1] = record
        record.disabled.places = "addon_disabled"
    end
    host.startRuntime()
    assert(warms == 1, "disabled owners must not warm the street source")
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
-- Check the public call against controlled house surveys. The placed Folk
-- harness uses SCFactions' actual survey, including missing interior squares.
local function draftAndWaiting()
    local group, placed = addon.groups, SC.PlacedSites
    local beforeCell, beforeTime, beforeWrite = getCell, getGameTime, ModData.add
    local day, cell = 2, {}
    getGameTime = function() return { getWorldAgeHours = function() return day * 24 end } end
    getCell = function() return cell end
    local function forbidden() error("a site preview tried a world action or drew a random number") end
    W.random, ModData.add = forbidden, forbidden
    SC.Actor = { checkBridge = forbidden }
    SC.PlaceProtection, SC.PlaceClearing = { startHome = forbidden }, { begin = forbidden }
    SC.Factions.createAddonGroup = forbidden
    SC.Factions.placedHouseReady = function() end
    W.buildings, W.folk = {}, {}
    W.player.x, W.player.y = 3090, 3100
    W.player.getPlayerNum = function() return 0 end
    local draft = family("draft", 12)
    draft.clear, draft.protect = 2, "building"
    local first = W.square(3100, 3100, 0)
    local second = W.square(3104, 3100, 0)
    local third = W.square(3105, 3100, 0)
    local fourth = W.square(3106, 3100, 0)
    local interior = { first, second, third, fourth }
    local manual = W.house(3200, 3100, { "hall", "bedroom" })
    local selected = {}
    for i = 1, 4 do selected[i] = W.square(3200, 3099 + i, 0) end
    local wrongHouse = false
    SC.Factions.placedHouseholdAt = function(square, home, owner, useId)
        assert(owner == "places.find")
        if useId then
            assert(square == selected[1] and home.place == manual.id, "an explicit building overrides the fixed point")
            return { id = wrongHouse and "another" or manual.id, interior = selected }
        end
        assert(square == first and home.radius == 1)
        return { id = "fixed", interior = interior }
    end
    local function result(status, code, available, place)
        local answer = assert(group.checkSite(draft, place))
        assert(answer.status == status and answer.requiredSquares == 4 and answer.availableSquares == available,
            "expected " .. status .. " with " .. tostring(available) .. " usable squares, got " .. tostring(answer.status))
        assert(#answer.issues == (code and 1 or 0), "a decision has one issue at most")
        if code then
            local issue = answer.issues[1]
            assert(issue.code == code and issue.fieldPath == (place and "place" or "where.at"), "wrong site issue " .. tostring(issue.code))
            issue.code = "edited"
        end
        answer.status, answer.requiredSquares = "edited", 0
    end
    local function refused(value, id, expected, at)
        local answer, reason, field = group.checkSite(value, id)
        assert(not answer and reason == expected and field == at, "site refusal " .. tostring(reason) .. "/" .. tostring(field))
    end
    local automatic = family("automatic", 0)
    automatic.where = nil
    refused(automatic, nil, "group_definition_invalid", "where.at")
    automatic.spawn = "manual"
    refused(automatic, nil, "group_definition_invalid", "where.at")
    refused(draft, false, "place_invalid", "place")
    refused(draft, "1000:1000:1004:1004", "place_not_found", "place")
    cell = nil
    refused(draft, nil, "api_unavailable", nil)
    cell = {}
    result("valid", nil, 4)
    draft.kind = "bandits"
    result("valid", nil, 4)
    draft.kind = "household"
    third.blocked, fourth.occupied = true, true
    result("invalid", "home_no_clear_square", 2)
    result("invalid", "home_no_clear_square", 2)
    third.unloaded = true
    result("unknown", "home_unloaded", nil)
    third.unloaded, third.blocked, fourth.occupied = false, false, false
    interior[4] = first
    result("invalid", "home_no_clear_square", 3)
    interior[4] = fourth
    fourth.visible = true
    result("unknown", "home_waiting_unseen", 3)
    first.blocked = true
    result("invalid", "home_no_clear_square", 2)
    first.blocked, fourth.visible = false, false
    interior[5] = W.square(3107, 3100, 0)
    result("valid", nil, nil)
    interior[5] = nil
    first.unloaded = true
    result("unknown", "home_unloaded", nil)
    result("valid", nil, 4, manual.id)
    assert(group.checkSite(automatic, manual.id).status == "valid", "a manual draft needs no fixed point with an id")
    assert(draft.where.at.x == 3100 and draft.where.radius == 1 and not draft.where.at.place and not draft.spawn,
        "the selected home must not rewrite the draft")
    assert(automatic.where == nil and not SC.AddonGroups.template("places.find:draft"))
    selected[1].isCanSee = function(_, index) return index == 0 end
    result("unknown", "home_waiting_unseen", 3, manual.id)
    -- The same visible square is no longer a physically possible fourth
    -- position once it is sealed on all four sides.
    for _, off in ipairs({ {1,0}, {-1,0}, {0,1}, {0,-1} }) do
        local other = W.square(3200 + off[1], 3100 + off[2], 0)
        selected[1].edges[other], other.edges[selected[1]] = "wall", "wall"
    end
    result("invalid", "home_no_clear_square", 3, manual.id)
    wrongHouse = true
    result("invalid", "home_not_a_house", nil, manual.id)
    wrongHouse = false
    manual.rejected = "home_claimed"
    result("invalid", "home_claimed", nil, manual.id)
    W.unloaded = true
    result("unknown", "home_unloaded", nil, manual.id)
    W.unloaded, manual.rejected, first.unloaded = false, nil, false
    assert(not SC.PlacedSites.waitingReason("places.find:draft") and not SC.AddonGroups.export())
    local describedNow = 0
    SC.ExpeditionPlaces.describeBuilding = function(...)
        describedNow = describedNow + 1
        return original(...)
    end
    assert(SC.PlaceBuildings.resolve(manual.id) and describedNow == 1, "a dry run filled the building cache")
    SC.ExpeditionPlaces.describeBuilding = original
    W.random, ModData.add = nil, beforeWrite
    local function status(reason, required, available, eligible)
        local reads = W.squareChecks
        local value = assert(group.get("prices"))
        assert(value.state == "waiting" and value.waitingReason == reason and value.requiredSquares == required
            and value.availableSquares == available and value.firstDay == eligible, "waiting diagnostic " .. tostring(reason))
        local other = assert(holder.groups.get("prices"))
        assert(other.waitingReason == "first_day_not_reached" and other.firstDay == 6 and not other.availableSquares,
            "another owner with the same local name cannot see this attempt")
        assert(reads == W.squareChecks, "reading group status scanned the world")
        value.waitingReason, value.availableSquares = "edited", 100
    end
    local config = SC.GameplayUtil.config
    SC.GameplayUtil.config = function(key)
        if key == "factionFirstEligibleDay" then return 8 end
        if key == "banditFactionFirstEligibleDay" then return 9 end
        return config(key)
    end
    status("first_day_not_reached", nil, nil, 3)
    assert(group.get("ordinary").firstDay == 8 and group.get("raiders").firstDay == 9,
        "the first eligible day includes the daily pool's own start")
    assert(not group.get("impossible").firstDay, "do not promise a day beyond the end of the appearance window")
    SC.GameplayUtil.config = config
    day = 3
    status()
    SC.Actor.checkBridge = function() return true end
    local function attempt(delay)
        W.time = W.time + delay
        return placed.pulse(W.player, W.time)
    end
    W.seeAll = true
    attempt(1)
    status("home_waiting_unseen", 4, 0)
    status("home_waiting_unseen", 4, 0)
    W.seeAll, third.occupied, fourth.blocked = false, true, true
    attempt(30001)
    status("home_no_clear_square", 4, 2)
    W.player.x = 3091
    status()
    W.time = W.time + 30001
    W.player.x = 3090
    status()
    first.unloaded = true
    attempt(30001)
    status("home_unloaded", 4)
    first.unloaded = false
    local small = interior
    interior = {}
    for k = 1, 129 do interior[k] = W.square(3100 + (k % 15), 3100 + math.floor(k / 15), 0) end
    W.seeAll = true
    result("unknown", "home_searching", nil)
    attempt(2001)
    status("home_searching", 4)
    attempt(1)
    -- Positions seen on different pulses cannot establish a current total.
    status("home_waiting_unseen", 4)
    attempt(30001)
    status("home_searching", 4)
    W.player.x, interior = 3091, small
    status()
    attempt(1)
    status("home_no_clear_square", 4, 0)
    W.player.x = 3090
    attempt(30001)
    status("home_no_clear_square", 4, 0)
    assert(SC.AddonGroups.restore(nil))
    status()
    interior, W.seeAll = small, false
    attempt(1)
    status("home_no_clear_square", 4, 2)
    W.reload()
    status()
    local saved
    SC.Factions.createAddonGroup = function(house, template, points)
        assert(#points == 4 and points[1].x == 3100 and points[4].x == 3106, "placement must use the same four positions")
        saved = { id = "real_group", house = house, members = { {}, {}, {}, {} }, addon = { id = template.id } }
        assert(SC.AddonGroups.noteCreated(template, saved))
        return saved
    end
    SC.Factions.group = function() return saved end
    third.occupied, fourth.blocked = false, false
    assert(attempt(1))
    local active = group.get("prices")
    assert(active.state == "active" and not active.waitingReason and not active.availableSquares
        and not active.requiredSquares and not active.firstDay, "activation must clear site diagnostics")
    day = 12
    local retired = holder.groups.get("prices")
    assert(retired.state == "retired" and not retired.waitingReason and not retired.firstDay)
    getCell, getGameTime = beforeCell, beforeTime
end

draftAndWaiting()
SC_TEST_REPORT = "API_PLACES_FIND_PASS"
