-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 door protection (Q6b0) on the real map. A
-- test add-on registers on the 1.4 preview as the game loads. The harness
-- picks a real building 15 to 40 m from the player (one with a double door if
-- any is near), opens one unseen outside door, protects the building and
-- checks every door and window it holds: locked, strengthened, the open door
-- closed. Door-using zombies then thump the front door for a minute, from
-- outside and from inside, while an unprotected inside door is the control
-- that shows those zombies do open doors. Release must give every object its
-- own health and lock back. A room protection must keep its door locked
-- after the player comes within 12 m and open it at 3.5 m. Last, the building
-- is protected again and the game saved; -DoorProtectionResume -SeedSave
-- <the stage clone> checks that the protection, the locks and the strength
-- came back, and that walking in still puts every value back.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_DoorProtectionProbeProof"
local THUMP_MS = 60000

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(CONFIG_FILE)
        or type(getFileReader) == "function" and getFileReader(CONFIG_FILE, true) or nil
    if not reader then return nil end
    local found
    while true do
        local line = reader:readLine()
        if line == nil then break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    reader:close()
    return found
end

-- Registration has to happen while the game loads, before add-ons seal. The
-- resume registers the same add-on so its saved protection is its own again.
local addon, registerFailure
if configured("door_protection_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.protect", name = "Live protect probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
    else
        registerFailure = "preview_unavailable"
    end
end

local function disableArrivals(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    for option, key in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
        BanditCampsEnabled = "banditFactionEnabled" }) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(key, false)
    end
end

local function squareAt(x, y, z) return getCell():getGridSquare(x, y, z) end
local function teleport(player, x, y, z) return pcall(function() player:teleportTo(x + 0.5, y + 0.5, z) end) end

local function metersToBounds(x, y, bounds)
    local dx = math.max(bounds.x1 - x, 0, x - (bounds.x2 + 1))
    local dy = math.max(bounds.y1 - y, 0, y - (bounds.y2 + 1))
    return math.sqrt(dx * dx + dy * dy)
end

-- Windows have no key lock; asking one throws and the log gets a trace.
local function keyLocked(object)
    if not LivingFellows.GameplayUtil.hasMethod(object, "isLockedByKey") then return nil end
    return object:isLockedByKey() == true
end

-- One object's own values, by where it stands.
local function sample(DP, object)
    return { locator = DP.locator(object), health = object:getHealth(), locked = object:isLocked() == true,
        keyLocked = keyLocked(object), open = object:IsOpen() == true }
end

local function describe(row, object)
    return string.format("%d,%d %s health %s->%s locked %s->%s", row.locator.x, row.locator.y, row.locator.kind,
        tostring(row.health), tostring(object and object:getHealth()), tostring(row.locked),
        tostring(object and object:isLocked()))
end

-- The building's protectable objects, every part of a double door included.
local function protectable(DP, house)
    local rows, seen, family = {}, {}, nil
    for _, opening in ipairs(house.openings or {}) do
        local object = DP.objectAt(opening)
        if object and not seen[object] and DP.eligible(object) and not DP.ownerOf(object) then
            local parts, kind = DP.parts(object)
            if kind == "double" then family = family or object end
            for _, part in ipairs(parts) do
                if not seen[part] and DP.eligible(part) then
                    seen[part] = true
                    rows[#rows + 1] = sample(DP, part)
                end
            end
        end
    end
    return rows, family
end

local insideDoor

-- The seed save's player carries far over capacity and loses health to the
-- load over a long probe. The surplus is taken out of this cloned save (as
-- the bench probe does), not dropped where companions would pick it up.
local function makeRoom(player)
    local inventory = player:getInventory()
    local items, removed = inventory:getItems(), 0
    for index = items:size() - 1, 0, -1 do
        if inventory:getCapacityWeight() <= inventory:getEffectiveCapacity(player) then break end
        local item = items:get(index)
        if not player:isEquipped(item) and not player:getWornItems():contains(item)
            and player:getPrimaryHandItem() ~= item and player:getSecondaryHandItem() ~= item then
            inventory:Remove(item)
            removed = removed + 1
        end
    end
    return removed, string.format("%.1f/%.1f", inventory:getCapacityWeight(), inventory:getEffectiveCapacity(player))
end

-- How many times the 1 s computer-services slice has run.
local function servicesRuns(SC)
    for _, task in ipairs(SC.Scheduler.getStats().tasks) do
        if task.name == "computer-services" then return task.runs or 0 end
    end
    error("no computer-services task")
end

-- A building 15 to 40 m away that Living Fellows can protect, with at least
-- one door. Of the first twelve, the best has a double door, an unseen
-- closed object the probe can open, and an inside door for the control.
local function findBuilding(SC, player)
    local DP = SC.DoorProtection
    local px, py = math.floor(player:getX()), math.floor(player:getY())
    local tried, best, bestScore, looked = {}, nil, -1, 0
    for radius = 15, 40 do
        for step = 0, 31 do
            local angle = step * math.pi / 16
            local square = squareAt(math.floor(px + radius * math.cos(angle)), math.floor(py + radius * math.sin(angle)), 0)
            local building = square and square:getBuilding()
            if building and not tried[building] and looked < 12 then
                tried[building] = true
                local house = SC.Factions.oddballHouseAt(square, player, true)
                if house and metersToBounds(px, py, house.bounds) > 14 then
                    local rows, family = protectable(DP, house)
                    local doors = 0
                    for _, row in ipairs(rows) do if row.locator.kind == "door" then doors = doors + 1 end end
                    if doors > 0 then
                        looked = looked + 1
                        local candidate = { house = house, rows = rows, family = family,
                            point = { x = square:getX(), y = square:getY(), z = 0 } }
                        local unseen = false
                        for _, row in ipairs(rows) do
                            local object = DP.objectAt(row.locator)
                            if object and not row.open and not row.locked and select(2, DP.parts(object)) == nil
                                and not DP.squareSeen(object:getSquare(), { player }) then unseen = true end
                        end
                        local score = (family and 4 or 0) + (unseen and 2 or 0) + (insideDoor(SC, house) and 1 or 0)
                        if score > bestScore then best, bestScore = candidate, score end
                    end
                end
            end
        end
    end
    return best
end

local function findObject(DP, locator)
    local object = DP.objectAt(locator)
    if object then return object end
    -- A shifted object list: the same kind and side on the same square.
    local square = squareAt(locator.x, locator.y, locator.z)
    local list = square and square:getObjects()
    for index = 0, (list and list:size() or 0) - 1 do
        local candidate = list:get(index)
        local found = DP.locator(candidate)
        if found and found.kind == locator.kind and found.north == locator.north then return candidate end
    end
end

local function spawnZombie(square)
    local okay, list = pcall(addZombiesInOutfit, square:getX(), square:getY(), square:getZ(), 1, nil, 0)
    local zombie = okay and list and list:size() > 0 and list:get(0) or nil
    if zombie then
        -- The sandbox's "use doors" setting, applied to this zombie.
        pcall(function() zombie:DoZombieStats() end)
        pcall(function() zombie:setTarget(nil) end)
    end
    return zombie
end

local function removeZombies(list)
    for _, zombie in ipairs(list or {}) do
        pcall(function() zombie:removeFromWorld(); zombie:removeFromSquare() end)
    end
end

-- The two squares a door stands between: its own and the one across it.
local function sides(door)
    local square = door:getSquare()
    local x, y, z = square:getX(), square:getY(), square:getZ()
    local across = door:getNorth() and squareAt(x, y - 1, z) or squareAt(x - 1, y, z)
    return square, across
end

local function outsideOf(door)
    local here, across = sides(door)
    if here and here:getBuilding() == nil then return here, across end
    return across, here
end

-- An unprotected, closed, unlocked inside door of the building, for the
-- control: a door-using zombie standing inside opens it.
function insideDoor(SC, house)
    local DP = SC.DoorProtection
    local b = house.bounds
    for x = b.x1, b.x2 + 1 do
        for y = b.y1, b.y2 + 1 do
            local square = squareAt(x, y, 0)
            local list = square and square:getSpecialObjects()
            for index = 0, (list and list:size() or 0) - 1 do
                local object = list:get(index)
                if instanceof(object, "IsoDoor") and DP.eligible(object) and not DP.ownerOf(object)
                    and not object:IsOpen() and not object:isLocked() then
                    local parts, family = DP.parts(object)
                    local here, across = sides(object)
                    if not family and #parts == 1 and here and across and here:getBuilding() and across:getBuilding()
                        and here:getRoom() ~= across:getRoom() then
                        return object, here, across
                    end
                end
            end
        end
    end
end

local function setCognition(value)
    local options = type(getSandboxOptions) == "function" and getSandboxOptions() or nil
    local option = options and options:getOptionByName("ZombieLore.Cognition")
    if not option then return nil end
    local before = option:getValue()
    option:setValue(value)
    return before
end

local function restore(H, s)
    removeZombies(s.zombies)
    removeZombies(s.controlZombies)
    s.zombies, s.controlZombies = nil, nil
    if s.cognition ~= nil then setCognition(s.cognition); s.cognition = nil end
    if s.ghost ~= nil then pcall(function() H.player:setGhostMode(s.ghost) end); s.ghost = nil end
end

-- Every recorded object back to its own values, by where it stands.
local function restoredExactly(DP, rows, skip)
    local wrong = {}
    for _, row in ipairs(rows) do
        if not (skip and skip[row]) then
            local object = findObject(DP, row.locator)
            local okay = object and object:getHealth() == row.health and DP.markerOf(object) == nil
                and (row.open or (object:isLocked() == true) == row.locked)
                and (row.keyLocked == nil or row.open or keyLocked(object) == row.keyLocked)
            if not okay then wrong[#wrong + 1] = describe(row, object) end
        end
    end
    return wrong
end

local function protectedNow(DP, rows, owner, skip)
    local wrong = {}
    for _, row in ipairs(rows) do
        if not (skip and skip[row]) then
            local object = findObject(DP, row.locator)
            local marker = object and DP.markerOf(object)
            local okay = marker and marker.owner == owner and object:getHealth() >= row.health + 2000
                and (object:IsOpen() or object:isLocked())
            if not okay then wrong[#wrong + 1] = describe(row, object) end
        end
    end
    return wrong
end

function Probe.step(H, current, check, result, setPhase)
    local SC = LivingFellows
    local DP = SC.DoorProtection
    H.doorProtect = H.doorProtect or {}
    local s = H.doorProtect
    local player = H.player
    local function fail(name, detail)
        restore(H, s)
        result("FAIL", "door_protect_" .. name, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end

    if H.phase == "door_protect_load" then
        if not s.loadAt then
            disableArrivals(SC)
            local removed, load = makeRoom(player)
            print("SC_REAL_SANDBOX|NOTE|door_protect_load_lightened|removed=" .. removed .. " load=" .. load)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        if type(addZombiesInOutfit) ~= "function" then return fail("site", "addZombiesInOutfit unavailable") end
        s.ghost = player:isGhostMode()
        player:setGhostMode(true)
        s.start = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) }
        s.site = findBuilding(SC, player)
        if not s.site then return fail("site", "no protectable building 15 to 40 m away") end
        local b = s.site.house.bounds
        print("SC_REAL_SANDBOX|NOTE|door_protect_site|bounds=" .. b.x1 .. "," .. b.y1 .. "-" .. b.x2 .. "," .. b.y2
            .. " objects=" .. #s.site.rows .. " double=" .. tostring(s.site.family ~= nil))
        -- One unseen closed outside door (or else window) opened, so the
        -- protection has one to close. A window opens with no one at it, so
        -- no alarm sounds.
        for _, kind in ipairs({ "door", "window" }) do
            for _, row in ipairs(s.site.rows) do
                local object = findObject(DP, row.locator)
                if not s.opened and row.locator.kind == kind and not row.open and not row.locked
                    and select(2, DP.parts(object)) == nil
                    and not DP.squareSeen(object:getSquare(), { player }) then
                    if kind == "door" then object:ToggleDoorSilent() else object:ToggleWindow(nil) end
                    if object:IsOpen() then row.open, s.opened = true, row end
                end
            end
        end
        setPhase("door_protect_start", current)
        return
    end

    if H.phase == "door_protect_start" then
        if not waited(1000) then return end
        local site = s.site
        s.handle, s.why = addon.places.protect(site.point)
        if not s.handle then return fail("start", "protect refused: " .. tostring(s.why)) end
        s.owner = "addon:" .. s.handle
        local status = addon.places.protectStatus(s.handle)
        local wrong = protectedNow(DP, site.rows, s.owner)
        check("door_protect_holds_every_object", #wrong == 0 and status.state == "protected"
                and status.doors + status.windows >= #site.rows,
            "objects=" .. #site.rows .. " doors=" .. status.doors .. " windows=" .. status.windows
                .. " wrong=" .. table.concat(wrong, "; "))
        if s.opened then
            local object = findObject(DP, s.opened.locator)
            check("door_protect_closes_unseen", object and not object:IsOpen() and object:isLocked(),
                describe(s.opened, object))
        else
            print("SC_REAL_SANDBOX|NOTE|door_protect_closes_unseen|no unseen closed outside door or window to open")
        end
        if site.family then
            local parts = DP.parts(site.family)
            local locked = 0
            for _, part in ipairs(parts) do
                if part:isLocked() and DP.markerOf(part) and DP.markerOf(part).owner == s.owner then locked = locked + 1 end
            end
            check("door_protect_double_door", #parts == 4 and locked == 4, "parts=" .. #parts .. " locked=" .. locked)
        else
            print("SC_REAL_SANDBOX|NOTE|door_protect_double_door|no double door in the chosen building")
        end
        -- The front door: the first protected door, closed, with an outside square.
        for _, row in ipairs(site.rows) do
            local object = findObject(DP, row.locator)
            if not s.front and row.locator.kind == "door" and object and not object:IsOpen()
                and select(2, DP.parts(object)) == nil then
                local outside, inside = outsideOf(object)
                if outside and inside and outside:isFree(false) and inside:isFree(false) then
                    s.front, s.frontRow, s.outside, s.inside = object, row, outside, inside
                end
            end
        end
        if not s.front then return fail("front", "no closed single outside door with free squares on both sides") end
        s.cognition = setCognition(1)
        if s.cognition == nil then return fail("cognition", "ZombieLore.Cognition is not a sandbox option") end
        s.zombies = {}
        for _ = 1, 3 do s.zombies[#s.zombies + 1] = spawnZombie(s.outside) end
        s.zombies[#s.zombies + 1] = spawnZombie(s.inside)
        if #s.zombies < 4 then return fail("zombies", "spawned " .. #s.zombies .. " of 4") end
        s.minHealth, s.thumps, s.opened2 = s.front:getHealth(), 0, false
        s.thumpAt, s.thumpFrom = 0, current
        setPhase("door_protect_thump", current)
        return
    end

    if H.phase == "door_protect_thump" then
        local door = s.front
        -- The engine's own thump, as the zombies' AI calls it; they also
        -- head for the inside, so they thump on their own too.
        if current - s.thumpAt >= 500 then
            s.thumpAt = current
            local inside = s.inside
            for _, zombie in ipairs(s.zombies) do
                pcall(function()
                    zombie:pathToLocation(inside:getX(), inside:getY(), inside:getZ())
                    door:Thump(zombie)
                end)
                s.thumps = s.thumps + 1
            end
        end
        s.minHealth = math.min(s.minHealth, door:getHealth())
        if door:IsOpen() then s.opened2 = true end
        if not waited(THUMP_MS) then return end
        local marker = DP.markerOf(door)
        check("door_protect_thumps_hold", not s.opened2 and not door:IsOpen() and door:isLocked()
                and door:getHealth() > 0 and marker ~= nil and s.minHealth < s.frontRow.health + 4000,
            "thumps=" .. s.thumps .. " lowest=" .. s.minHealth .. " now=" .. door:getHealth() .. " original="
                .. s.frontRow.health .. " opened=" .. tostring(s.opened2) .. " locked=" .. tostring(door:isLocked()))
        removeZombies(s.zombies)
        s.zombies = nil
        -- Worn below its own health plus 2000, the door is topped up by the pulse.
        door:setHealth(s.frontRow.health + 1000)
        s.servicesAt = servicesRuns(SC)
        setPhase("door_protect_top_up", current)
        return
    end

    if H.phase == "door_protect_top_up" then
        local topped = s.front:getHealth() == s.frontRow.health + 4000
        if not topped and not waited(8000) then return end
        -- Counted from the moment of wear: only the 1 s slice may top it up.
        local runs = servicesRuns(SC) - s.servicesAt
        local detail = "worn to " .. (s.frontRow.health + 1000) .. ", now " .. s.front:getHealth()
            .. " after " .. (current - H.phaseStartedAt) .. " ms and " .. runs .. " computer-services runs"
        if not topped then
            -- Which half failed: the scheduled pulse, or the pulse itself.
            SC.PlaceProtection.pulse()
            detail = detail .. "; a direct pulse leaves " .. s.front:getHealth()
        end
        check("door_protect_top_up", topped and runs >= 1, detail)
        s.servicesAt = nil
        -- The control: an unprotected inside door opens for a door-using zombie.
        local control, here = insideDoor(SC, s.site.house)
        if control then
            local zombie = spawnZombie(here)
            s.controlZombies = { zombie }
            -- For a zombie the game opens the door and only then throws on the
            -- missing player (IsoDoor.ToggleDoorActual, 42.23), so the call fails
            -- after the door is open.
            local okay = pcall(function() control:Thump(zombie) end)
            check("door_protect_control_opens", control:IsOpen(), control:IsOpen()
                and ("an unprotected inside door opened for one door-using zombie; thump returned " .. tostring(okay))
                or "an unprotected inside door stayed shut: the zombies may not be using doors, so the hold above proves less")
            if control:IsOpen() then control:ToggleDoorSilent() end
            removeZombies(s.controlZombies)
            s.controlZombies = nil
        else
            print("SC_REAL_SANDBOX|NOTE|door_protect_control_opens|no unprotected inside door in the building")
        end
        setCognition(s.cognition)
        s.cognition = nil
        setPhase("door_protect_release", current)
        return
    end

    if H.phase == "door_protect_release" then
        if not waited(1500) then return end
        local released = addon.places.release(s.handle)
        check("door_protect_release_call", released == true
                and addon.places.protectStatus(s.handle).reason == "released",
            "release=" .. tostring(released) .. " reason=" .. tostring(addon.places.protectStatus(s.handle).reason))
        -- The front door may carry thump damage below its own health; that stays.
        local frontHealth = s.front:getHealth()
        local skip = { [s.frontRow] = frontHealth < s.frontRow.health or nil }
        local wrong = restoredExactly(DP, s.site.rows, skip)
        check("door_protect_release_restores", #wrong == 0 and frontHealth <= s.frontRow.health
                and DP.markerOf(s.front) == nil and s.front:isLocked() == s.frontRow.locked,
            "wrong=" .. table.concat(wrong, "; ") .. " front=" .. frontHealth .. "/" .. s.frontRow.health)
        -- The same door, no longer protected and unlocked as it was, opens for
        -- the same kind of zombie standing outside.
        if not s.frontRow.locked then
            s.cognition = setCognition(1)
            local zombie = spawnZombie(s.outside)
            s.controlZombies = { zombie }
            local okay = pcall(function() s.front:Thump(zombie) end)
            check("door_protect_control_same_door_opens", s.front:IsOpen(), s.front:IsOpen()
                and ("the released front door opened for one door-using zombie; thump returned " .. tostring(okay))
                or "the released front door stayed shut for a door-using zombie")
            if s.front:IsOpen() then s.front:ToggleDoorSilent() end
            removeZombies(s.controlZombies)
            s.controlZombies = nil
            setCognition(s.cognition)
            s.cognition = nil
        else
            print("SC_REAL_SANDBOX|NOTE|door_protect_control_same_door_opens|the front door was locked to begin with")
        end
        -- Fresh originals for what follows: the front door's damage is its own now.
        s.site.rows = protectable(DP, s.site.house)
        setPhase("door_protect_room", current)
        return
    end

    if H.phase == "door_protect_room" then
        if not s.room then
            for _, post in ipairs(s.site.house.interior or {}) do
                if not s.room then
                    local handle = addon.places.protect({ x = post.x, y = post.y, z = post.z or 0 }, { scope = "room" })
                    if handle then s.room = handle end
                end
            end
            if not s.room then
                print("SC_REAL_SANDBOX|NOTE|door_protect_room|no room with a door of its own; room checks skipped")
                setPhase("door_protect_save", current)
                return
            end
            -- The room's doors carry the room flag in their markers.
            s.roomDoors = {}
            local b = s.site.house.bounds
            for x = b.x1, b.x2 + 1 do
                for y = b.y1, b.y2 + 1 do
                    local square = squareAt(x, y, 0)
                    if square then
                        DP.markedOn(square, function(object, marker)
                            if marker.owner == "addon:" .. s.room and marker.room then s.roomDoors[#s.roomDoors + 1] = object end
                        end)
                    end
                end
            end
            check("door_protect_room_locked", #s.roomDoors > 0 and s.roomDoors[1]:isLocked(), "doors=" .. #s.roomDoors)
            -- 10 m from the building and well away from every room door.
            local b2, spot = s.site.house.bounds, nil
            local cx, cy = (b2.x1 + b2.x2) / 2, (b2.y1 + b2.y2) / 2
            for distance = 9, 11 do
                for step = 0, 15 do
                    local angle = step * math.pi / 8
                    local x = math.floor(cx + (distance + (b2.x2 - b2.x1) / 2) * math.cos(angle))
                    local y = math.floor(cy + (distance + (b2.y2 - b2.y1) / 2) * math.sin(angle))
                    local square = not spot and squareAt(x, y, 0)
                    local far = square and square:isFree(false) and square:getBuilding() == nil
                        and metersToBounds(x, y, b2) <= 11.5 and metersToBounds(x, y, b2) > 6
                    for _, door in ipairs(s.roomDoors) do
                        local dx, dy = x - door:getSquare():getX(), y - door:getSquare():getY()
                        if far and math.sqrt(dx * dx + dy * dy) <= 5 then far = false end
                    end
                    if far then spot = square end
                end
            end
            if not spot then return fail("room_spot", "no free outdoor square 6 to 11.5 m from the building") end
            teleport(player, spot:getX(), spot:getY(), 0)
            s.roomStage, s.roomAt = "near", current
            return
        end
        if s.roomStage == "near" then
            if current - s.roomAt < 4000 then return end
            local status = addon.places.protectStatus(s.room)
            local held, isRoomDoor = 0, {}
            for _, door in ipairs(s.roomDoors) do
                isRoomDoor[door] = true
                if door:isLocked() and DP.markerOf(door) ~= nil then held = held + 1 end
            end
            check("door_protect_room_waits", status.state == "ended" and status.reason == "player_arrived"
                    and held == #s.roomDoors,
                "state=" .. tostring(status.state) .. "/" .. tostring(status.reason) .. " locked and marked="
                    .. held .. "/" .. #s.roomDoors)
            -- Everything else is back as it was; an outside door that is also
            -- one of the room's doors waits for the player like the rest.
            local others = {}
            for _, row in ipairs(s.site.rows) do
                if not isRoomDoor[findObject(DP, row.locator)] then others[#others + 1] = row end
            end
            local wrong = restoredExactly(DP, others)
            check("door_protect_room_outside_restored", #wrong == 0,
                "objects=" .. #others .. " wrong=" .. table.concat(wrong, "; "))
            local door = s.roomDoors[1]
            local here, across = sides(door)
            local stand = here and here:isFree(false) and here or across
            teleport(player, stand:getX(), stand:getY(), stand:getZ())
            s.roomStage, s.roomAt = "door", current
            return
        end
        if s.roomStage == "door" then
            if current - s.roomAt < 4000 then return end
            check("door_protect_room_opens", not s.roomDoors[1]:isLocked() and DP.markerOf(s.roomDoors[1]) == nil,
                "locked=" .. tostring(s.roomDoors[1]:isLocked()))
            teleport(player, s.start.x, s.start.y, s.start.z)
            s.roomStage, s.roomAt = "back", current
            return
        end
        if current - s.roomAt < 3000 then return end
        setPhase("door_protect_save", current)
        return
    end

    if H.phase == "door_protect_save" then
        if not waited(1500) then return end
        s.site.rows = protectable(DP, s.site.house)
        s.saved = addon.places.protect(s.site.point)
        if not s.saved then return fail("save_protect", "protect refused: " .. tostring(addon and select(2,
            addon.places.protect(s.site.point)))) end
        local wrong = protectedNow(DP, s.site.rows, "addon:" .. s.saved)
        check("door_protect_save_holds", #wrong == 0, "wrong=" .. table.concat(wrong, "; "))
        -- Cost: every pulse here visits all of this protection's objects (no
        -- more than a pulse may visit), so the time per object projects the
        -- worst pulse. The 1 s slice runs between frames; 1 ms is the ceiling.
        local status = addon.places.protectStatus(s.saved)
        local objects = (status.doors or 0) + (status.windows or 0)
        local clock = SC.Performance.preciseNowMs
        local started = clock()
        for _ = 1, 50 do SC.PlaceProtection.pulse() end
        local perPulse = (clock() - started) / 50
        local visits = SC.PlaceProtection.VISITS_PER_PULSE
        local projected = objects > 0 and perPulse / math.min(objects, visits) * visits or math.huge
        check("door_protect_pulse_cost", projected <= 1.0, string.format(
            "objects=%d per_pulse_ms=%.4f per_object_ms=%.5f projected_%d_ms=%.3f",
            objects, perPulse, objects > 0 and perPulse / objects or -1, visits, projected))
        local saved, document = SC.Runtime.save()
        local section = saved and document and document.doorProtection
        check("door_protect_saved", section and section.records and section.records[s.saved] ~= nil,
            "saved=" .. tostring(saved))
        local proof = ModData.getOrCreate(PROOF)
        proof.handle, proof.rows = s.saved, {}
        for index, row in ipairs(s.site.rows) do
            proof.rows[index] = { x = row.locator.x, y = row.locator.y, z = row.locator.z,
                objectIndex = row.locator.objectIndex, kind = row.locator.kind, north = row.locator.north,
                health = row.health, locked = row.locked, keyLocked = row.keyLocked, open = row.open }
        end
        local b = s.site.house.bounds
        proof.bounds = { x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2 }
        restore(H, s)
        result("PASS", "door_protect_stage_saved", "handle=" .. s.saved .. " objects=" .. #proof.rows)
        setPhase("finish", current)
        return
    end

    if H.phase == "door_protect_resume" then
        local proof = ModData.get(PROOF)
        if not s.ready then
            if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
            if not proof or not waited(4000) then
                if waited(60000) then return fail("resume_proof", "no proof from the stage run") end
                return
            end
            s.ghost = player:isGhostMode()
            player:setGhostMode(true)
            s.rows = {}
            for index, row in ipairs(proof.rows) do
                s.rows[index] = { locator = { x = row.x, y = row.y, z = row.z, objectIndex = row.objectIndex,
                    kind = row.kind, north = row.north }, health = row.health, locked = row.locked,
                    keyLocked = row.keyLocked, open = row.open }
            end
            local status = addon.places.protectStatus(proof.handle)
            local wrong = protectedNow(DP, s.rows, "addon:" .. proof.handle)
            check("door_protect_resume_holds", status and status.state == "protected" and #wrong == 0,
                "state=" .. tostring(status and status.state) .. " wrong=" .. table.concat(wrong, "; "))
            -- Walk in: 8 m from the building.
            local b, spot = proof.bounds, nil
            for x = b.x1 - 9, b.x2 + 9 do
                for y = b.y1 - 9, b.y2 + 9 do
                    local square = not spot and squareAt(x, y, 0)
                    if square and square:isFree(false) and square:getBuilding() == nil
                        and metersToBounds(x, y, b) <= 9 and metersToBounds(x, y, b) >= 6 then spot = square end
                end
            end
            if not spot then return fail("resume_spot", "no free square 6 to 9 m from the building") end
            teleport(player, spot:getX(), spot:getY(), 0)
            s.ready, s.walkedAt = true, current
            return
        end
        if current - s.walkedAt < 4000 then return end
        local status = addon.places.protectStatus(proof.handle)
        local wrong = restoredExactly(DP, s.rows)
        check("door_protect_resume_restores", status.reason == "player_arrived" and #wrong == 0,
            "reason=" .. tostring(status.reason) .. " wrong=" .. table.concat(wrong, "; "))
        restore(H, s)
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCDoorProtectionProbe = Probe
return Probe
