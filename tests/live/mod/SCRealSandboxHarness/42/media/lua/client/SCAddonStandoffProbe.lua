-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 standoffs (0.27.471) on real strangers.
-- Stage (-AddonStandoffProbe): a test add-on registers on the 1.4 preview
-- as the game loads, spawns a companion and its own strangers. Two rob the
-- player for two bandages: the companion holds fire through the challenge
-- and the demand, the player pays from the menu, the robbers pick the
-- bandages up and walk off. One more demands LF's own toll and the player
-- gets out of sight: fled, and the robber walks off. A last robber
-- (after = "stay") reaches the demand and the game is saved mid-demand.
-- Resume (-AddonStandoffResume -SeedSave <the stage clone>): the standoff is
-- still pending after the reload, the player refuses from the menu, and the
-- companion turns on the robber and joins the fight.
-- Crowd (-AddonStandoffCrowd, 0.27.472): the seed save's companions and a new
-- one ring one robber after a refused demand; blows must land and no swing
-- may stay held for a friend in the blow.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_AddonStandoffProbeProof"
local OWNER = "live.standoff"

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
-- resume registers again: an add-on missing at load ends its standoff.
local addon, registerFailure
if configured("addon_standoff_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = OWNER, name = "Live standoff probe", version = "1", api = "1.4" })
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

local function place(player, square)
    return pcall(function()
        local x, y, z = square:getX() + 0.5, square:getY() + 0.5, square:getZ()
        player:setX(x); player:setY(y); player:setZ(z)
        player:setNextX(x); player:setNextY(y)
        player:setLastX(x); player:setLastY(y); player:setLastZ(z)
        player:setCurrentSquareFromPosition()
        player:setSquare(player:getCurrentSquare())
        player:setMovingSquare(player:getCurrentSquare())
    end)
end

local function where(value)
    if not value then return "nil" end
    return tostring(math.floor(value:getX())) .. ":" .. tostring(math.floor(value:getY()))
end

-- The test saves carry far more than a person can lift (an unlimited weight
-- mod), so empty the player down to worn clothes before the scene: nothing
-- held, nothing loose, every bag emptied. Returns the weight before and after.
local function emptyPockets(player)
    local inventory = player:getInventory()
    local before = inventory:getCapacityWeight()
    player:setPrimaryHandItem(nil)
    player:setSecondaryHandItem(nil)
    local function empty(container, depth)
        local items = container:getItems()
        for index = items:size() - 1, 0, -1 do
            local item = items:get(index)
            local bag = item and item.getItemContainer and item:getItemContainer() or nil
            if bag and depth < 4 then empty(bag, depth + 1) end
            if item and not (container == inventory and player:isEquippedClothing(item)) then
                container:Remove(item)
            end
        end
    end
    empty(inventory, 0)
    return before, inventory:getCapacityWeight()
end

-- Squares in clear straight lines from a square, one a direction: every
-- step free, no wall, window or door between, the same side of the walls.
local function clearSpotsFrom(U, from, nearest, farthest)
    if not from then return {} end
    local x, y, z = from:getX(), from:getY(), from:getZ()
    local outside = from:isOutside()
    local spots = {}
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
        local previous, best = from, nil
        for distance = 1, farthest do
            local square = squareAt(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square)
                or square:isOutside() ~= outside then break end
            if distance >= nearest then best = square end
            previous = square
        end
        if best then spots[#spots + 1] = best end
    end
    return spots
end

local function clearSpots(U, player, nearest, farthest)
    return clearSpotsFrom(U, player:getCurrentSquare(), nearest, farthest)
end

-- Open ground within 60 m: an outdoor square with four clear 10 m lines,
-- one of them 16 m (the seed save's player stands indoors).
local function openGround(U, player, nearest)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for radius = nearest or 0, 60, 4 do
        for dx = -radius, radius, 4 do
            for _, dy in ipairs(radius == 0 and { 0 } or { -radius, radius }) do
                for _, offset in ipairs({ { dx, dy }, { dy, dx } }) do
                    local square = squareAt(x + offset[1], y + offset[2], z)
                    if square and square:isOutside() and U.isSquareFree(square)
                        and #clearSpotsFrom(U, square, 7, 10) >= 4 and #clearSpotsFrom(U, square, 13, 16) >= 1 then
                        return square
                    end
                end
            end
        end
    end
end

-- An indoor square 20 to 50 m away that none of the watchers can see.
local function hidingSquare(U, player, watchers)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for radius = 20, 50, 3 do
        for dx = -radius, radius, 3 do
            for _, dy in ipairs({ -radius, radius }) do
                for _, offset in ipairs({ { dx, dy }, { dy, dx } }) do
                    local square = squareAt(x + offset[1], y + offset[2], z)
                    if square and square:getRoom() ~= nil and U.isSquareFree(square) then
                        local hidden = true
                        for _, actor in ipairs(watchers) do
                            if U.canSee(actor, square) then hidden = false end
                        end
                        if hidden then return square end
                    end
                end
            end
        end
    end
end

local function count(SC, actor, itemType)
    local inventory = actor and SC.GameplayUtil.inventory(actor)
    if not inventory then return 0 end
    local okay, value = SC.Call.method(inventory, "getCountTypeRecurse", itemType)
    return okay and tonumber(value) or 0
end

local function hostile(SC, a, b) return a ~= nil and b ~= nil and SC.Factions.isHostileBetween(a, b) == true end

local function rowFor(SC, player, handle)
    for _, row in ipairs(SC.AddonStandoff.menuRows(player)) do
        if row.id == handle then return row end
    end
end

local function describe(value)
    if type(value) ~= "table" then return tostring(value) end
    local parts = {}
    for key, entry in pairs(value) do
        if type(entry) == "table" then
            local inner = {}
            for _, item in ipairs(entry) do
                inner[#inner + 1] = type(item) == "table" and (tostring(item.type) .. "x" .. tostring(item.count)) or tostring(item)
            end
            entry = "{" .. table.concat(inner, ",") .. "}"
        end
        parts[#parts + 1] = tostring(key) .. "=" .. tostring(entry)
    end
    table.sort(parts)
    return table.concat(parts, " ")
end

local function eventFor(list, handle)
    for _, data in ipairs(list) do
        if data.handle == handle then return data end
    end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.standoff = H.standoff or {}
    local s = H.standoff
    local player = H.player
    local function finish()
        if s.god ~= nil then player:setGodMod(s.god) end
    end
    -- Unhurt through the fights: robbers hit the player, and zombies may come.
    local function shield()
        if s.god == nil then s.god = player:isGodMod() end
        player:setGodMod(true)
    end
    local function fail(what, detail)
        finish()
        result("FAIL", "standoff_" .. what, tostring(detail))
        setPhase("finish", current)
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function actorOf(id)
        local record = id and SC.Registry.byId(id)
        return record and record.actor or nil, record
    end
    local function listen()
        s.finished, s.left = {}, {}
        addon.events.on("standoff.finished", function(data)
            s.finished[#s.finished + 1] = data
            s.heardAt = s.heardAt or getTimestampMs()
        end)
        addon.events.on("person.left", function(data) s.left[#s.left + 1] = data end)
    end
    local function spawn(key, square, recruited, kit)
        local id, why = addon.people.spawn({ how = "appear", recruited = recruited, key = string.lower(key),
            at = { x = square:getX(), y = square:getY(), z = square:getZ() }, kit = kit,
            identity = { gender = "male", forename = "Stand" .. key, surname = "Off" },
            stayGameHours = not recruited and 24 or nil })
        return id, why
    end
    -- Every pending spawn settled: their ids, or nil and why.
    local function spawned(requests)
        local ids = {}
        for key, request in pairs(requests) do
            local state, value = addon.people.spawnStatus(request)
            if state == "pending" then return nil end
            if state ~= "spawned" then return false, key .. " " .. tostring(state) .. " " .. tostring(value) end
            ids[key] = value
        end
        return ids
    end
    -- The companion holds fire, and the robbers spare the player, until it is a fight.
    local function watchFire(robbers)
        local companion = actorOf(s.companion)
        for _, id in ipairs(robbers) do
            local robber = actorOf(id)
            if hostile(SC, companion, robber) or hostile(SC, robber, companion) then s.fired = "companion<->" .. id end
            if hostile(SC, robber, player) then s.fired = id .. "->player" end
        end
    end
    -- Starts a standoff once the robbers are up, then waits for the demand.
    local function untilDemand(robbers, demand, label, limitMs)
        if not s.handle then
            if not waited(2500) then return end
            s.fired, s.phases = nil, {}
            s.handle, s.why = addon.people.standoff(robbers, demand, function(data) s.called = data end)
            if not s.handle then return false, fail(label .. "_start", "standoff refused: " .. tostring(s.why)) end
            return
        end
        watchFire(robbers)
        local leader = actorOf(robbers[1])
        local phase = leader and SC.AddonStandoff.phaseOf(leader)
        if phase and s.phases[#s.phases] ~= phase then s.phases[#s.phases + 1] = phase end
        if phase == "demanding" then return true end
        if addon.people.standoffStatus(s.handle) ~= "pending" or waited(limitMs) then
            local state, reason = addon.people.standoffStatus(s.handle)
            return false, fail(label .. "_demand", "no demand: status " .. tostring(state) .. "/" .. tostring(reason)
                .. " phases " .. table.concat(s.phases, ">") .. " leader " .. where(leader) .. " player " .. where(player)
                .. " seen " .. tostring(leader and U.canSee(leader, player)))
        end
    end
    -- One line every 3 s: what each side decided, sight, health and events.
    local function note(label)
        if s.noteAt and current - s.noteAt < 3000 then return end
        s.noteAt = current
        local robber, robberRecord = actorOf(s.c1)
        local companion, companionRecord = actorOf(s.companion)
        local function decided(record)
            local runtime = record and record.runtime or {}
            return tostring(runtime.lastDecision) .. "/" .. tostring(runtime.lastReason)
        end
        print("SC_REAL_SANDBOX|NOTE|standoff_" .. label .. "|phase=" .. tostring(robber and SC.AddonStandoff.phaseOf(robber))
            .. " status=" .. tostring(s.handle and addon.people.standoffStatus(s.handle))
            .. " robber=" .. where(robber) .. " " .. decided(robberRecord) .. " hp=" .. tostring(robber and U.nativeHealth(robber))
            .. " companion=" .. where(companion) .. " " .. decided(companionRecord)
            .. " sees=" .. tostring(companion and robber and U.canSee(companion, robber)) .. "/"
            .. tostring(robber and U.canSee(robber, player))
            .. " events=" .. tostring(s.finished and #s.finished) .. " listened=" .. tostring(SC.Lifecycle.has("standoff.finished")))
        -- Who would stand in the companion's swing, as its lane check asks it.
        if companion and robber and SC.Combat and SC.Combat.friendlyFireBlocked then
            local allies = { player }
            for _, row in ipairs(SC.Registry.snapshot() or {}) do
                if row.recruited == true and row.actor ~= companion and U.isValidActor(row.actor) then
                    allies[#allies + 1] = row.actor
                end
            end
            local runtime = companionRecord and companionRecord.runtime or {}
            local snapshot = runtime.snapshot
            local blocked, friend = SC.Combat.friendlyFireBlocked(companion, robber,
                { player = player, allies = allies, snapshot = snapshot, kind = "melee" })
            local protected = snapshot and (snapshot.protectedActors or snapshot.allies) or {}
            local listed = {}
            for _, row in ipairs(protected) do
                listed[#listed + 1] = tostring(U.idOf(row.actor) or row.actor) .. "@" .. where(row.actor)
                    .. ":" .. tostring(row.relationship)
            end
            local primary = companion:getPrimaryHandItem()
            print("SC_REAL_SANDBOX|NOTE|standoff_lane|blocked=" .. tostring(blocked) .. " by="
                .. tostring(friend and (U.idOf(friend) or (friend == player and "player") or friend))
                .. "@" .. where(friend) .. " weapon=" .. tostring(primary and primary:getFullType())
                .. " protected=" .. table.concat(listed, ","))
        end
    end
    local function nextScene(phase)
        s.handle, s.called, s.at, s.requests = nil, nil, nil, nil
        setPhase(phase, current)
    end

    -- Stage ----------------------------------------------------------------------

    if H.phase == "standoff_load" then
        if not s.loadAt then
            disableArrivals(SC)
            shield()
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        -- The seed save's own companions must leave room for these five.
        SC.Config._setForTests("maxCompanions", math.max(SC.Config.get("maxCompanions"), 16))
        if not s.open then
            -- The seed save's own companions stay where they are, 28 m or more
            -- from the scene: a crowd round one robber blocks every swing.
            s.parked = {}
            for _, row in ipairs(SC.Registry.snapshot() or {}) do
                if row.recruited == true and U.isValidActor(row.actor) then
                    local accepted, why = SC.Commands.issue(row.id, "stay", {}, player)
                    if not accepted then return fail("park", tostring(row.id) .. " refused stay: " .. tostring(why)) end
                    s.parked[#s.parked + 1] = row.actor
                end
            end
            s.open = openGround(U, player, 28)
            if not s.open or not place(player, s.open) then
                return fail("site", "no open ground 28 to 60 m from " .. where(player))
            end
            s.loadAt = current
            return
        end
        listen()
        local nearest = math.huge
        for _, actor in ipairs(s.parked or {}) do nearest = math.min(nearest, U.distance(actor, player)) end
        check("standoff_seed_parked", nearest >= 20,
            #(s.parked or {}) .. " seed companions on stay, nearest " .. tostring(math.floor(nearest)) .. " m from the scene")
        local before, after = emptyPockets(player)
        check("standoff_pockets_emptied", after <= player:getMaxWeight(),
            "carried weight " .. tostring(before) .. " -> " .. tostring(after) .. " of " .. tostring(player:getMaxWeight()))
        local inventory = player:getInventory()
        for _ = 1, 2 do inventory:AddItem("Base.Bandage") end
        for _ = 1, 3 do inventory:AddItem("Base.TinnedBeans") end
        local near = clearSpots(U, player, 2, 2)
        local far = clearSpots(U, player, 7, 10)
        if #near < 1 or #far < 2 then
            return fail("site", "no room around the player at " .. where(player) .. ": near " .. #near .. " far " .. #far)
        end
        -- An add-on has at most two spawns pending: one at a time.
        s.requests, s.queue = {}, {
            { key = "companion", name = "Pal", square = near[1], recruited = true, kit = { "Base.BaseballBat" } },
            { key = "a1", name = "A1", square = far[1], recruited = false, kit = { "Base.Crowbar" } },
            { key = "a2", name = "A2", square = far[2], recruited = false, kit = { "Base.HuntingKnife" } },
        }
        setPhase("standoff_spawn", current)
        return
    end

    if H.phase == "standoff_spawn" then
        local ids, why = spawned(s.requests)
        if ids == false then return fail("spawn", why) end
        if ids and #s.queue > 0 then
            local next = table.remove(s.queue, 1)
            local request, refused = spawn(next.name, next.square, next.recruited, next.kit)
            if not request then return fail("spawn", next.key .. " refused: " .. tostring(refused)) end
            s.requests[next.key] = request
            return
        end
        if not ids then
            if waited(45000) then return fail("spawn", "spawns still pending after 45 s") end
            return
        end
        s.companion, s.a1, s.a2 = ids.companion, ids.a1, ids.a2
        nextScene("standoff_pay")
        return
    end

    if H.phase == "standoff_pay" then
        if not s.paidAt then
            local robbers = { s.a1, s.a2 }
            local ready = untilDemand(robbers, { take = { { type = "Base.Bandage", count = 2 } }, seconds = 30 }, "pay", 45000)
            if not ready then return end
            local row = rowFor(SC, player, s.handle)
            check("standoff_pay_held_fire", s.fired == nil and row ~= nil and row.standoff == true,
                "fired=" .. tostring(s.fired) .. " phases " .. table.concat(s.phases, ">") .. " row="
                    .. describe(row))
            if not row then return fail("pay_row", "no menu row for " .. tostring(s.handle)) end
            local paid, why = SC.AddonStandoff.respond(s.handle, player, "pay", row.serial)
            if not paid then return fail("pay", "paying refused: " .. tostring(why)) end
            s.paidAt = current
            return
        end
        if current - s.paidAt < 2500 then return end
        local state = addon.people.standoffStatus(s.handle)
        local event = eventFor(s.finished, s.handle)
        local items = event and event.items or {}
        check("standoff_paid", state == "paid" and s.called and s.called.outcome == "paid"
                and event and event.outcome == "paid" and #items == 1 and items[1].type == "Base.Bandage"
                and items[1].count == 2 and count(SC, player, "Base.Bandage") == 0
                and #event.people == 2,
            "state=" .. tostring(state) .. " event " .. describe(event) .. " bandages left "
                .. tostring(count(SC, player, "Base.Bandage")))
        -- Back away so they collect.
        local away = clearSpots(U, player, 13, 16)
        if #away < 1 or not place(player, away[1]) then return fail("pay_back_off", "nowhere to back away to") end
        setPhase("standoff_pickup", current)
        return
    end

    if H.phase == "standoff_pickup" then
        local a1, r1 = actorOf(s.a1)
        local a2, r2 = actorOf(s.a2)
        local carried = count(SC, a1, "Base.Bandage") + count(SC, a2, "Base.Bandage")
        local leaving = (not r1 or r1.personLeaving == true) and (not r2 or r2.personLeaving == true)
        if (carried < 2 or not leaving) and not waited(60000) then return end
        check("standoff_pay_pickup", carried == 2 and leaving,
            "carried=" .. carried .. " leaving " .. tostring(r1 and r1.personLeaving) .. "/"
                .. tostring(r2 and r2.personLeaving) .. " after " .. tostring(current - H.phaseStartedAt) .. " ms")
        place(player, s.open)
        nextScene("standoff_flee")
        return
    end

    if H.phase == "standoff_flee" then
        if not s.requests then
            if not waited(1500) then return end
            local far = clearSpots(U, player, 7, 10)
            if #far < 1 then return fail("site", "no room for the fleeing scene at " .. where(player)) end
            local request, why = spawn("B1", far[1], false, { "Base.Crowbar" })
            if not request then return fail("spawn", "b1 refused: " .. tostring(why)) end
            s.requests = { b1 = request }
            return
        end
        if not s.b1 then
            local ids, why = spawned(s.requests)
            if ids == false then return fail("spawn", why) end
            if not ids then return waited(30000) and fail("spawn", "b1 still pending") or nil end
            s.b1 = ids.b1
            H.phaseStartedAt = current
            return
        end
        if not s.hidAt then
            local ready = untilDemand({ s.b1 }, { take = "toll", seconds = 60 }, "flee", 45000)
            if not ready then return end
            local robber = actorOf(s.b1)
            local hide = hidingSquare(U, player, { robber })
            if not hide or not place(player, hide) then return fail("flee_hide", "no hiding square near " .. where(player)) end
            s.hidAt, s.hide = current, hide
            return
        end
        local state, reason = addon.people.standoffStatus(s.handle)
        if state == "pending" and current - s.hidAt < 20000 then return end
        local robber, record = actorOf(s.b1)
        local event = eventFor(s.finished, s.handle)
        check("standoff_fled", state == "fled" and event and event.outcome == "fled"
                and (not record or record.personLeaving == true),
            "state=" .. tostring(state) .. "/" .. tostring(reason) .. " after " .. tostring(current - s.hidAt)
                .. " ms; hid at " .. where(s.hide) .. " seen " .. tostring(robber and U.canSee(robber, player))
                .. " leaving " .. tostring(record and record.personLeaving))
        place(player, s.open)
        nextScene("standoff_stage_save")
        return
    end

    if H.phase == "standoff_stage_save" then
        if not s.requests then
            if not waited(1500) then return end
            local far = clearSpots(U, player, 7, 10)
            if #far < 1 then return fail("site", "no room for the saved scene at " .. where(player)) end
            local request, why = spawn("C1", far[1], false, { "Base.Crowbar" })
            if not request then return fail("spawn", "c1 refused: " .. tostring(why)) end
            s.requests = { c1 = request }
            return
        end
        if not s.c1 then
            local ids, why = spawned(s.requests)
            if ids == false then return fail("spawn", why) end
            if not ids then return waited(30000) and fail("spawn", "c1 still pending") or nil end
            s.c1 = ids.c1
            H.phaseStartedAt = current
            return
        end
        local ready = untilDemand({ s.c1 }, { take = "toll", seconds = 60, after = "stay" }, "save", 45000)
        if not ready then return end
        check("standoff_save_held_fire", s.fired == nil, "fired=" .. tostring(s.fired))
        local proof = ModData.getOrCreate(PROOF)
        proof.handle, proof.robber, proof.companion = s.handle, s.c1, s.companion
        local saved = SC.Runtime.save()
        finish()
        result(saved and "PASS" or "FAIL", "standoff_stage_saved", "saved=" .. tostring(saved) .. " handle " .. s.handle)
        setPhase("finish", current)
        return
    end

    -- Crowd (0.27.472, -AddonStandoffCrowd) ---------------------------------------
    -- The seed save's own companions follow the player out to open ground, a
    -- new companion and one robber appear, the player refuses the demand and
    -- stands close to the robber. Every companion closes on that one robber.
    -- Live in 0.27.471 a crowd like this held every swing for a friend in it.

    if H.phase == "standoff_crowd_load" then
        if not s.loadAt then
            disableArrivals(SC)
            shield()
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        SC.Config._setForTests("maxCompanions", math.max(SC.Config.get("maxCompanions"), 16))
        s.seed = {}
        for _, row in ipairs(SC.Registry.snapshot() or {}) do
            if row.recruited == true and U.isValidActor(row.actor) then
                local accepted, why = SC.Commands.issue(row.id, "follow", {}, player)
                if not accepted then return fail("crowd_follow", tostring(row.id) .. " refused follow: " .. tostring(why)) end
                s.seed[#s.seed + 1] = row.id
            end
        end
        if #s.seed < 2 then return fail("crowd_seed", "the seed save has " .. #s.seed .. " companions") end
        s.open = openGround(U, player, 8)
        if not s.open or not place(player, s.open) then
            return fail("site", "no open ground 8 to 60 m from " .. where(player))
        end
        listen()
        local before, after = emptyPockets(player)
        check("standoff_pockets_emptied", after <= player:getMaxWeight(),
            "carried weight " .. tostring(before) .. " -> " .. tostring(after) .. " of " .. tostring(player:getMaxWeight()))
        local inventory = player:getInventory()
        for _ = 1, 2 do inventory:AddItem("Base.Bandage") end
        setPhase("standoff_crowd_gather", current)
        return
    end

    if H.phase == "standoff_crowd_gather" then
        local near = 0
        for _, id in ipairs(s.seed) do
            local actor = actorOf(id)
            if actor and U.distance(actor, player) <= 8 then near = near + 1 end
        end
        if near < math.min(3, #s.seed) and not waited(90000) then return end
        check("standoff_crowd_gathered", near >= 2,
            near .. " of " .. #s.seed .. " seed companions within 8 m of the player at " .. where(player))
        if near < 2 then return fail("crowd_gather", "too few companions came") end
        local close = clearSpots(U, player, 2, 2)
        local far = clearSpots(U, player, 7, 10)
        if #close < 1 or #far < 1 then
            return fail("site", "no room around the player at " .. where(player) .. ": near " .. #close .. " far " .. #far)
        end
        s.requests, s.queue = {}, {
            { key = "companion", name = "Pal", square = close[1], recruited = true, kit = { "Base.BaseballBat" } },
            { key = "c1", name = "C1", square = far[1], recruited = false, kit = { "Base.Crowbar" } },
        }
        setPhase("standoff_crowd_spawn", current)
        return
    end

    if H.phase == "standoff_crowd_spawn" then
        local ids, why = spawned(s.requests)
        if ids == false then return fail("spawn", why) end
        if ids and #s.queue > 0 then
            local next = table.remove(s.queue, 1)
            local request, refused = spawn(next.name, next.square, next.recruited, next.kit)
            if not request then return fail("spawn", next.key .. " refused: " .. tostring(refused)) end
            s.requests[next.key] = request
            return
        end
        if not ids then
            if waited(45000) then return fail("spawn", "spawns still pending after 45 s") end
            return
        end
        s.companion, s.c1 = ids.companion, ids.c1
        nextScene("standoff_crowd_demand")
        return
    end

    if H.phase == "standoff_crowd_demand" then
        local ready = untilDemand({ s.c1 }, { take = { { type = "Base.Bandage", count = 2 } }, seconds = 20 },
            "crowd", 45000)
        if not ready then return end
        local row = rowFor(SC, player, s.handle)
        if not row then return fail("crowd_row", "no menu row for " .. tostring(s.handle)) end
        local refused, why = SC.AddonStandoff.respond(s.handle, player, "refuse", row.serial)
        if not refused then return fail("refuse", "refusing failed: " .. tostring(why)) end
        local robber = actorOf(s.c1)
        local spot = robber and clearSpotsFrom(U, robber:getCurrentSquare(), 1, 2)[1]
        s.fightSpot = spot and place(player, spot) and spot or nil
        s.health = robber and U.nativeHealth(robber) or 100
        s.lastHealth, s.hits, s.hitters, s.hitCount = s.health, {}, 0, 0
        s.streaks, s.maxStreak, s.maxStreakBy, s.reasons, s.ring = {}, 0, nil, {}, 0
        s.crowd = { s.companion }
        for _, id in ipairs(s.seed) do s.crowd[#s.crowd + 1] = id end
        setPhase("standoff_crowd_fight", current)
        return
    end

    if H.phase == "standoff_crowd_fight" then
        local robber = actorOf(s.c1)
        local elapsed = current - H.phaseStartedAt
        local health = robber and U.nativeHealth(robber) or 0
        -- A blow that lands lowers the robber's health and names its striker.
        if robber and health < s.lastHealth - 0.25 then
            local attacker = select(1, U.call(robber, "getAttackedBy"))
            local id = attacker and U.idOf(attacker)
            local record = id and SC.Registry.byId(id)
            if record and record.recruited == true then
                if not s.hits[id] then s.hitters = s.hitters + 1 end
                s.hits[id] = (s.hits[id] or 0) + 1
                s.hitCount = s.hitCount + 1
                s.firstHitAt = s.firstHitAt or elapsed
            end
        end
        s.lastHealth = health
        -- How each companion near the robber spends its time; how long any one
        -- holds its swing for a friend in it without a break.
        local ring = 0
        for _, id in ipairs(s.crowd) do
            local actor, record = actorOf(id)
            if actor and robber and not U.isDead(actor) then
                local close = U.distance(actor, robber) <= 3
                if close then ring = ring + 1 end
                local reason = record and record.runtime and record.runtime.lastDecision or nil
                if close and reason then
                    local key = tostring(reason)
                    s.reasons[key] = (s.reasons[key] or 0) + 1
                end
                if close and reason == "friendly_in_attack_lane" then
                    s.streaks[id] = s.streaks[id] or current
                    local held = current - s.streaks[id]
                    if held > s.maxStreak then s.maxStreak, s.maxStreakBy = held, id end
                else
                    s.streaks[id] = nil
                end
            end
        end
        s.ring = math.max(s.ring, ring)
        if not s.noteAt or current - s.noteAt >= 3000 then
            s.noteAt = current
            local rows = {}
            local allies = { player }
            for _, row in ipairs(SC.Registry.snapshot() or {}) do
                if row.recruited == true and U.isValidActor(row.actor) then allies[#allies + 1] = row.actor end
            end
            for _, id in ipairs(s.crowd) do
                local actor, record = actorOf(id)
                local runtime = record and record.runtime or {}
                local blocked, by = false, nil
                if actor and robber then
                    blocked, by = SC.Combat.friendlyFireBlocked(actor, robber,
                        { player = player, allies = allies, snapshot = runtime.snapshot, kind = "melee" })
                end
                local primary = actor and actor:getPrimaryHandItem()
                rows[#rows + 1] = string.sub(tostring(id), -6) .. "@" .. where(actor)
                    .. " d=" .. tostring(actor and robber and math.floor(U.distance(actor, robber) * 100) / 100)
                    .. " " .. tostring(runtime.lastDecision)
                    .. " hostile=" .. tostring(hostile(SC, actor, robber))
                    .. " blocked=" .. tostring(blocked) .. ":" .. tostring(by and string.sub(tostring(U.idOf(by) or (by == player and "player") or by), -6))
                    .. " w=" .. tostring(primary and primary:getType())
            end
            local _, robberRecord = actorOf(s.c1)
            print("SC_REAL_SANDBOX|NOTE|standoff_crowd|t=" .. elapsed .. " status="
                .. tostring(s.handle and addon.people.standoffStatus(s.handle)) .. " robber=" .. where(robber)
                .. " " .. tostring(robberRecord and robberRecord.runtime and robberRecord.runtime.lastDecision)
                .. " ->player=" .. tostring(hostile(SC, robber, player)) .. " hp=" .. tostring(health)
                .. " hits=" .. s.hitCount .. " ring=" .. ring .. " | " .. table.concat(rows, " | "))
        end
        local over = not robber or U.isDead(robber) or health < 35
        if not over and elapsed < 45000 then return end
        local tally, hitters = {}, {}
        for key, value in pairs(s.reasons) do tally[#tally + 1] = key .. "=" .. value end
        table.sort(tally)
        for id, value in pairs(s.hits) do hitters[#hitters + 1] = string.sub(tostring(id), -6) .. "x" .. value end
        table.sort(hitters)
        check("standoff_crowd_ring", s.ring >= 3,
            "at most " .. s.ring .. " of " .. #s.crowd .. " companions within 3 m of the robber; fight spot "
                .. where(s.fightSpot))
        check("standoff_crowd_blows_land", s.hitCount >= 2,
            s.hitCount .. " companion blows by " .. s.hitters .. " (" .. table.concat(hitters, ",") .. "), first after "
                .. tostring(s.firstHitAt) .. " ms; robber health " .. tostring(s.health) .. " -> " .. tostring(health)
                .. " in " .. elapsed .. " ms")
        check("standoff_crowd_no_held_swing", s.maxStreak <= 8000,
            "longest unbroken hold for a friend in the blow " .. s.maxStreak .. " ms by "
                .. tostring(s.maxStreakBy) .. "; reasons near the robber " .. table.concat(tally, " "))
        finish()
        setPhase("finish", current)
        return
    end

    -- Resume --------------------------------------------------------------------------

    if H.phase == "standoff_resume" then
        local proof = ModData.get(PROOF)
        if not s.ready then
            if not proof or not waited(4000) then
                if waited(60000) then return fail("resume_proof", "no proof from the stage run") end
                return
            end
            if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
            disableArrivals(SC)
            shield()
            listen()
            s.ready, s.handle, s.c1, s.companion = true, proof.handle, proof.robber, proof.companion
            H.phaseStartedAt = current
            return
        end
        if not s.restored then
            local robber = actorOf(s.c1)
            local companion = actorOf(s.companion)
            if (not robber or not companion) and not waited(60000) then return end
            s.restored = true
            local state, reason = addon.people.standoffStatus(s.handle)
            check("standoff_resumed", state == "pending" and robber ~= nil and companion ~= nil
                    and not hostile(SC, companion, robber),
                "status " .. tostring(state) .. "/" .. tostring(reason) .. " robber " .. where(robber) .. " companion "
                    .. where(companion) .. " phase " .. tostring(robber and SC.AddonStandoff.phaseOf(robber)))
            H.phaseStartedAt = current
            return
        end
        note("resume")
        if not s.refusedAt then
            watchFire({ s.c1 })
            local row = rowFor(SC, player, s.handle)
            if not row then
                if waited(30000) then
                    local robber = actorOf(s.c1)
                    return fail("resume_row", "no demand row after the reload: phase "
                        .. tostring(robber and SC.AddonStandoff.phaseOf(robber)) .. " status "
                        .. tostring(addon.people.standoffStatus(s.handle)) .. " robber " .. where(robber)
                        .. " player " .. where(player))
                end
                return
            end
            local refused, why = SC.AddonStandoff.respond(s.handle, player, "refuse", row.serial)
            if not refused then return fail("refuse", "refusing failed: " .. tostring(why)) end
            s.refusedAt, s.refusedMs = current, getTimestampMs()
            return
        end
        -- Wait for the event (up to 20 s) and say how long it took: run 1
        -- looked once, 2.5 s after refusing, and heard nothing.
        local event = eventFor(s.finished, s.handle)
        if current - s.refusedAt < 2500 or (not event and current - s.refusedAt < 20000) then return end
        local robber, record = actorOf(s.c1)
        local companion = actorOf(s.companion)
        local state = addon.people.standoffStatus(s.handle)
        check("standoff_refused", s.fired == nil and state == "refused" and event and event.outcome == "refused"
                and hostile(SC, companion, robber) and hostile(SC, robber, player),
            "fired before=" .. tostring(s.fired) .. " state=" .. tostring(state) .. " event " .. describe(event)
                .. " heard after " .. tostring(s.heardAt and s.heardAt - s.refusedMs) .. " ms"
                .. " companion->robber " .. tostring(hostile(SC, companion, robber)) .. " robber->player "
                .. tostring(hostile(SC, robber, player)) .. " leaving " .. tostring(record and record.personLeaving))
        s.health = robber and U.nativeHealth(robber) or nil
        -- Fight in the open: the player stands in a clear line 2 to 4 m from
        -- the robber and the companion follows (run 2 had a fence between them).
        local spot = robber and clearSpotsFrom(U, robber:getCurrentSquare(), 2, 4)[1]
        s.fightSpot = spot and place(player, spot) and spot or nil
        setPhase("standoff_fight", current)
        return
    end

    if H.phase == "standoff_fight" then
        note("fight")
        local robber, record = actorOf(s.c1)
        local companion = actorOf(s.companion)
        -- The companion's own human threat, as its decisions read it.
        if not s.picked and companion and robber then
            local okay, threat = pcall(SC.FactionBehavior.humanThreatFor, companion, player)
            if okay and threat and threat.actor == robber then s.picked = current - H.phaseStartedAt end
        end
        local health = robber and U.nativeHealth(robber) or 0
        local hurt = not robber or U.isDead(robber) or health < (s.health or 100) - 1
        if not hurt and not waited(60000) then return end
        check("standoff_companion_targets", s.picked ~= nil,
            "the companion's human threat was the robber after " .. tostring(s.picked) .. " ms; fight spot "
                .. where(s.fightSpot))
        check("standoff_companion_joins", hurt,
            "robber health " .. tostring(s.health) .. " -> " .. tostring(health) .. " dead "
                .. tostring(robber == nil or U.isDead(robber)) .. " companion " .. where(companion) .. " robber "
                .. where(robber) .. " after " .. tostring(current - H.phaseStartedAt) .. " ms")
        local saved = SC.Runtime.save()
        finish()
        result(saved and "PASS" or "FAIL", "standoff_resume_saved", "saved=" .. tostring(saved))
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCAddonStandoffProbe = Probe
return Probe
