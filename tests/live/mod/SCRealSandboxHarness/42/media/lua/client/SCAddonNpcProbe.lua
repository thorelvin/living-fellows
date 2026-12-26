-- SPDX-License-Identifier: MIT
-- Disposable clone only. API 1.4 lf.npcs.define on the real map (0.27.473).
-- When the run's config asks for this probe, a test add-on registers on the
-- 1.4 preview as the game loads and defines its NPCs by a mod data key. The
-- seed save's companions follow the player to open ground; the player has
-- god and ghost mode, so the engine's zombies leave them alone. The probe
-- plays the other mod. A plain zombie is struck (the control). A marked one
-- is left alone; when the player's attacker mark is set to it, as a bite
-- does, it turns hostile and is struck. A second marked one is struck while
-- its hostile key is true, the strikes stop when the key goes off (unless it
-- marked the party first), and with the mark gone it is a zombie again.
-- Two more hostile marked ones must be struck: one left free to walk and
-- attack, as a real hostile NPC does, and one made still with
-- setUseless(true), as zombie-NPC mods often switch the zombie AI off.
-- With addon_npc_chase (0.27.474) eight chases replace all but the control: a
-- hostile marked body walks after the player, who keeps stepping away, and
-- the companions must catch it. They run on the squad probe's open lot with
-- three fresh companions, so no wall or camp job decides the result.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local KEY, HOSTILE = "LiveProbe_NPC", "LiveProbe_Hostile"
local CHASES, CHASE_MS = 8, 20000
-- The walk each chased body gets, as zombie-NPC mods set their own
-- (Bandits: setWalkType); a spawned test zombie shambles at 0.45 m/s.
local WALKS = { "1", "3", "4", "5" }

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

-- Registration has to happen while the game loads, before add-ons seal.
local addon, registerFailure, defined, defineFailure
if configured("addon_npc_probe") == "true" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.npcprobe", name = "Live NPC probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            defined, defineFailure = addon.npcs.define({ name = "guards", modDataKey = KEY, hostileKey = HOSTILE })
        end
    else
        registerFailure = "preview_unavailable"
    end
end

-- Companion swings near the body being watched (counted at the swing's hit
-- point, with the distance) and the engine's hit events on that body, so a
-- missed swing can be told from a swing that never came.
local Swings = { body = nil, swings = 0, hits = 0, zombieHits = 0, distances = {}, begun = {} }
local function recruited(character)
    local SC = LivingFellows
    local utility = SC and SC.GameplayUtil
    local id = utility and SC.Registry and utility.idOf(character)
    local record = id and SC.Registry.byId(id)
    return record ~= nil and record.recruited == true and record.actor == character
end
if configured("addon_npc_probe") == "true" and type(Events) == "table" then
    if Events.OnWeaponSwingHitPoint then
        -- Each of the first swings: distance, the body on the floor or not,
        -- its engine state, how far the swinger faces off the body, weapon.
        Events.OnWeaponSwingHitPoint.Add(function(character, weapon)
            local body = Swings.body
            if not body or not recruited(character) then return end
            local distance = LivingFellows.GameplayUtil.distance(character, body)
            if distance > 3 then return end
            Swings.swings = Swings.swings + 1
            if #Swings.distances < 12 then
                local floor, state, off, kind = "?", "?", "?", "?"
                pcall(function() floor = tostring(body:isOnFloor()) end)
                pcall(function() state = tostring(body:getCurrentState()):match("([%w_]+)@") or tostring(body:getCurrentState()) end)
                pcall(function()
                    local facing = character:getDirectionAngle()
                    local toward = math.deg(math.atan2(body:getY() - character:getY(), body:getX() - character:getX()))
                    local gap = (toward - facing + 540) % 360 - 180
                    off = string.format("%d", math.floor(math.abs(gap) + 0.5))
                end)
                pcall(function() kind = weapon and weapon:getType() or "none" end)
                -- Seen starting at this distance, and this long before the blow.
                local begun, from = Swings.begun[character], "from?"
                if begun then
                    from = string.format("from%.2f@%dms", begun.distance, LivingFellows.GameplayUtil.nowMs() - begun.at)
                end
                Swings.distances[#Swings.distances + 1] =
                    string.format("%.2f/%s/%s/off%s/%s/%s", distance, floor, state, off, kind, from)
            end
        end)
    end
    if Events.OnWeaponHitCharacter then
        Events.OnWeaponHitCharacter.Add(function(wielder, target, weapon, damage)
            if Swings.body and target == Swings.body and recruited(wielder) then
                Swings.hits = Swings.hits + 1
                Swings.damage = (Swings.damage or "") .. string.format("%.2f ", tonumber(damage) or -1)
            end
        end)
    end
    if Events.OnHitZombie then
        Events.OnHitZombie.Add(function(zombie, wielder)
            if Swings.body and zombie == Swings.body and recruited(wielder) then Swings.zombieHits = Swings.zombieHits + 1 end
        end)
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
-- mod), so empty the player down to worn clothes first.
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

-- Open ground within 60 m: an outdoor square with four clear 10 m lines.
local function openGround(U, player, nearest)
    local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for radius = nearest or 0, 60, 4 do
        for dx = -radius, radius, 4 do
            for _, dy in ipairs(radius == 0 and { 0 } or { -radius, radius }) do
                for _, offset in ipairs({ { dx, dy }, { dy, dx } }) do
                    local square = squareAt(x + offset[1], y + offset[2], z)
                    if square and square:isOutside() and U.isSquareFree(square)
                        and #clearSpotsFrom(U, square, 7, 10) >= 4 then
                        return square
                    end
                end
            end
        end
    end
end

local function gone(zombie)
    if zombie == nil then return true end
    local okay, exists = pcall(function() return zombie:isExistInTheWorld() end)
    return okay and exists == false
end

-- Live in 0.27.473 companions held range beside a zombie made still with
-- setUseless and never struck it, so these bodies move as zombies do.
local function spawnBody(square, marked, health)
    local okay, list = pcall(addZombiesInOutfit, square:getX(), square:getY(), square:getZ(), 1, nil, 0)
    local zombie = okay and list and list:size() > 0 and list:get(0) or nil
    if not zombie then return nil end
    if marked then zombie:getModData()[KEY] = true end
    pcall(function() zombie:setTarget(nil) end)
    if health then pcall(function() zombie:setHealth(health) end) end
    return zombie
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    H.addonNpc = H.addonNpc or {}
    local s = H.addonNpc
    local player = H.player
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function finish()
        for _, key in ipairs({ "control", "npc", "foe", "free", "useless", "chase", "old" }) do
            local zombie = s[key]
            if zombie and not gone(zombie) then
                pcall(function() zombie:removeFromWorld(); zombie:removeFromSquare() end)
            end
        end
        for _, actor in ipairs(s.crew or {}) do pcall(SC.Actor.remove, actor) end
        if s.god ~= nil then pcall(function() player:setGodMod(s.god) end); s.god = nil end
        if s.ghost ~= nil then pcall(function() player:setGhostMode(s.ghost) end); s.ghost = nil end
    end
    local function fail(what, detail)
        finish()
        result("FAIL", "npc_" .. what, tostring(detail))
        setPhase("finish", current)
    end
    local function companions()
        local list = {}
        for _, row in ipairs(SC.Registry.snapshot() or {}) do
            if row.recruited == true and row.factionId == nil and U.isValidActor(row.actor) then
                list[#list + 1] = row
            end
        end
        return list
    end
    -- A strike by a companion: the body's health fell (or it died) and the
    -- engine's last attacker mark is a companion.
    local function watch(zombie)
        local watcher = s.watch
        if not watcher or watcher.zombie ~= zombie then
            -- The first look only records: a pooled body can carry an old mark.
            watcher = { zombie = zombie, health = zombie:getHealth(), hits = 0, by = {},
                dead = zombie:isDead() or gone(zombie) }
            s.watch = watcher
            return watcher, watcher.dead
        end
        local health = zombie:getHealth()
        local dead = zombie:isDead() or gone(zombie)
        if dead and not watcher.dead or not dead and health < watcher.health - 0.0001 then
            local attacker = zombie:getAttackedBy()
            local record = attacker and SC.Registry.byId(U.idOf(attacker)) or nil
            if record and record.recruited == true then
                watcher.hits = watcher.hits + 1
                watcher.by[record.id] = (watcher.by[record.id] or 0) + 1
                watcher.lastHitAt = current
            end
        end
        watcher.health, watcher.dead = health, dead
        return watcher, dead
    end
    local function note(label, zombie)
        if s.notedAt and current - s.notedAt < 3000 then return end
        s.notedAt = current
        -- Each companion: distance, last decision, the kind and intent it
        -- chose, and within 2 m who stands in its blow (P = the player).
        local parts, allies = {}, {}
        local rows = companions()
        for _, row in ipairs(rows) do allies[#allies + 1] = row.actor end
        for _, row in ipairs(rows) do
            local runtime = row.runtime or {}
            local decision = type(runtime.decision) == "table" and runtime.decision or {}
            local d = zombie and U.distance(row.actor, zombie) or -1
            local lane = ""
            if zombie and d >= 0 and d <= 2 and SC.Combat and SC.Combat.friendlyFireBlocked then
                local ok, blocked, friend = pcall(SC.Combat.friendlyFireBlocked, row.actor, zombie,
                    { kind = "melee", player = player, allies = allies, snapshot = runtime.snapshot })
                lane = not ok and " lane=err" or blocked ~= true and " lane=clear"
                    or friend == player and " lane=P" or " lane=" .. tostring(U.idOf(friend)):sub(-6)
            end
            -- Within 7 m: whether its perception holds this body as the threat
            -- (ht) and whether it can see it (see).
            local seen = ""
            if zombie and d >= 0 and d <= 7 then
                local threat = type(runtime.snapshot) == "table" and runtime.snapshot.humanThreat or nil
                seen = " ht=" .. tostring(type(threat) == "table" and threat.actor == zombie)
                    .. " see=" .. tostring(select(2, pcall(U.canSee, row.actor, zombie)))
                -- Whether a wall stands between them (los=false) or it only
                -- faces away (los=true see=false).
                local okLos, los = pcall(function()
                    local ax, ay, az = U.position(row.actor)
                    local zx, zy = U.position(zombie)
                    return tostring(LosUtil.lineClear(getCell(), math.floor(ax), math.floor(ay), math.floor(az or 0),
                        math.floor(zx), math.floor(zy), math.floor(az or 0), false))
                end)
                seen = seen .. " los=" .. (okLos and los or "?")
            end
            parts[#parts + 1] = string.format("%s d=%.1f %s %s/%s%s%s", tostring(row.id):sub(-6), d,
                tostring(runtime.lastDecision), tostring(decision.current), tostring(decision.intent), lane, seen)
        end
        print("SC_REAL_SANDBOX|NOTE|npc_" .. label .. "|t=" .. tostring(current - H.phaseStartedAt)
            .. " hp=" .. tostring(zombie and zombie:getHealth()) .. " hits=" .. tostring(s.watch and s.watch.hits)
            .. string.format(" player d=%.1f", zombie and U.distance(player, zombie) or -1)
            .. " floor=" .. tostring(zombie and select(2, pcall(function() return zombie:isOnFloor() end)))
            .. " | " .. table.concat(parts, " | "))
    end
    -- How companions within 3 m of the body spend each tick (the intent
    -- they chose), printed when a struck phase ends: a measure beside the
    -- pass line of how much of the fight went on holding for a friend.
    local function tally(zombie)
        if Swings.body ~= zombie then
            Swings.body, Swings.swings, Swings.hits, Swings.zombieHits, Swings.distances = zombie, 0, 0, 0, {}
            Swings.begun = {}
        end
        s.tally = s.tally or {}
        for _, row in ipairs(companions()) do
            local decision = row.runtime and type(row.runtime.decision) == "table" and row.runtime.decision or nil
            if zombie and decision and U.distance(row.actor, zombie) <= 3 then
                local key = tostring(decision.intent)
                s.tally[key] = (s.tally[key] or 0) + 1
            end
            local started = zombie and select(2, pcall(function() return row.actor:isAttackStarted() end)) == true
            if not started then
                Swings.begun[row.actor] = nil
            elseif not Swings.begun[row.actor] then
                Swings.begun[row.actor] = { at = U.nowMs(), distance = U.distance(row.actor, zombie) }
            end
            -- Following one that is leaving its reach: how fast each of them
            -- goes and how near the follower gets.
            s.follow = s.follow or { ms = 0, actor = 0, body = 0, nearest = 99, gaps = 0, count = 0, last = {} }
            local follow, ax, ay = s.follow, row.actor:getX(), row.actor:getY()
            local bx, by = zombie and zombie:getX(), zombie and zombie:getY()
            local last = follow.last[row.actor]
            if zombie and decision and decision.intent == "hostile_leaving_reach" then
                local gap = U.distance(row.actor, zombie)
                if last and current - last[5] < 400 then
                    follow.ms = follow.ms + (current - last[5])
                    follow.actor = follow.actor + math.sqrt((ax - last[1]) ^ 2 + (ay - last[2]) ^ 2)
                    follow.body = follow.body + math.sqrt((bx - last[3]) ^ 2 + (by - last[4]) ^ 2)
                end
                follow.nearest, follow.gaps, follow.count = math.min(follow.nearest, gap), follow.gaps + gap, follow.count + 1
                follow.last[row.actor] = { ax, ay, bx, by, current }
            else
                follow.last[row.actor] = nil
            end
        end
    end
    local function printTally(label)
        local keys, total = {}, 0
        for key, count in pairs(s.tally or {}) do keys[#keys + 1] = key; total = total + count end
        table.sort(keys, function(x, y) return s.tally[x] > s.tally[y] end)
        local parts = {}
        for index = 1, math.min(10, #keys) do parts[#parts + 1] = keys[index] .. "=" .. s.tally[keys[index]] end
        print("SC_REAL_SANDBOX|NOTE|npc_" .. label .. "_tally|ticks near=" .. total .. " player steps away="
            .. tostring(s.clearSteps or 0) .. " " .. table.concat(parts, " "))
        print("SC_REAL_SANDBOX|NOTE|npc_" .. label .. "_swings|companion swings within 3 m=" .. Swings.swings
            .. " hit events=" .. Swings.hits .. " damage=" .. tostring(Swings.damage or "")
            .. " zombie hit events=" .. Swings.zombieHits
            .. " swings=" .. table.concat(Swings.distances, ","))
        local follow = s.follow
        if follow and follow.count > 0 and follow.ms > 0 then
            print(string.format("SC_REAL_SANDBOX|NOTE|npc_%s_follow|ms=%d follower=%.2f m/s body=%.2f m/s gap mean=%.2f least=%.2f",
                label, follow.ms, follow.actor / follow.ms * 1000, follow.body / follow.ms * 1000,
                follow.gaps / follow.count, follow.nearest))
        end
        Swings.body, Swings.damage = nil, nil
        s.tally, s.clearSteps, s.follow = nil, nil, nil
    end
    -- The body may walk up to the player all the same; a player within about
    -- 1 m of it stands in every companion blow (live: 0.4 m, nobody struck
    -- for 30 s). Then the player steps 4 m away from it, at most once a
    -- second, and the probe counts the steps.
    local function keepClear(zombie)
        if not zombie or U.distance(player, zombie) >= 2.5 then return end
        if s.clearedAt and current - s.clearedAt < 1000 then return end
        s.clearedAt = current
        local bx, by, bz = zombie:getX(), zombie:getY(), zombie:getZ()
        local away = math.atan2(player:getY() - by, player:getX() - bx)
        for _, turn in ipairs({ 0, 45, -45, 90, -90, 135, -135, 180 }) do
            local angle = away + math.rad(turn)
            local square = squareAt(math.floor(bx + math.cos(angle) * 4), math.floor(by + math.sin(angle) * 4), math.floor(bz))
            if square and U.isSquareFree(square) and place(player, square) then
                s.clearSteps = (s.clearSteps or 0) + 1
                return
            end
        end
    end
    -- A free square 3 to 5 m from the body with a clear line to it:
    -- companions answer what they can see, and open ground round a corner
    -- hid the body behind a wall (runs 47, 49 and 58: los=Blocked).
    local function sightSpot(zombie)
        local bx, by, bz = math.floor(zombie:getX()), math.floor(zombie:getY()), math.floor(zombie:getZ())
        for _, radius in ipairs({ 3, 4, 5 }) do
            for turn = 0, 315, 45 do
                local angle = math.rad(turn)
                local x, y = math.floor(bx + 0.5 + math.cos(angle) * radius), math.floor(by + 0.5 + math.sin(angle) * radius)
                local square = squareAt(x, y, bz)
                local ok, line = pcall(LosUtil.lineClear, getCell(), bx, by, bz, x, y, bz, false)
                if square and U.isSquareFree(square) and ok and tostring(line) == "Clear" then return square end
            end
        end
        return nil
    end
    local function protectedBy(zombie)
        for _, row in ipairs(companions()) do
            local snapshot = row.runtime and row.runtime.snapshot
            for _, entry in ipairs(snapshot and snapshot.protectedActors or {}) do
                if entry.actor == zombie then return true end
            end
        end
        return false
    end
    -- A spot 2 to 3 m from a companion and at least 3 m from the player: a
    -- player within about 1 m of a person stands in every companion blow at
    -- them, so companions rightly hold (live, the first version spawned the
    -- NPC 0.4 m from the player and nobody struck).
    local function nearestCompanionSpot()
        local px, py = player:getX(), player:getY()
        for _, row in ipairs(companions()) do
            if U.distance(row.actor, player) <= 8 then
                for _, spot in ipairs(clearSpotsFrom(U, row.actor:getCurrentSquare(), 2, 3)) do
                    local dx, dy = spot:getX() + 0.5 - px, spot:getY() + 0.5 - py
                    if dx * dx + dy * dy >= 9 then return spot, row end
                end
            end
        end
    end

    if H.phase == "addon_npc_load" then
        if not s.loadAt then
            disableArrivals(SC)
            if s.god == nil then s.god = player:isGodMod() end
            player:setGodMod(true)
            if s.ghost == nil then s.ghost = player:isGhostMode() end
            player:setGhostMode(true)
            s.loadAt = current
            return
        end
        if current - s.loadAt < 1500 then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("npc_defined", defined == true, "lf.npcs.define returned " .. tostring(defined) .. "/" .. tostring(defineFailure))
        if defined ~= true then return fail("define", tostring(defineFailure)) end
        if type(addZombiesInOutfit) ~= "function" then return fail("site", "addZombiesInOutfit unavailable") end
        if configured("addon_npc_chase") == "true" then
            local Squad = SCRealSandboxHarnessProbes and SCRealSandboxHarnessProbes.SCSquadCombatLiveProbe
            for _, actor in ipairs(SC.Registry.living()) do pcall(SC.Actor.remove, actor) end
            s.arena = Squad and Squad.findOpenCombatArena(player)
            if not check("npc_chase_arena", s.arena ~= nil and #SC.Registry.living() == 0,
                "open lot at " .. tostring(s.arena and s.arena.x) .. ":" .. tostring(s.arena and s.arena.y)
                    .. ", seed companions left " .. tostring(#SC.Registry.living())) then return fail("arena", "no open lot") end
            H.clearZombiesNear(s.arena, 20)
            local edge = Squad.openSquare(math.floor(s.arena.x) + 5, math.floor(s.arena.y), s.arena.z)
            if not edge or not place(player, edge) then return fail("arena", "no free square for the player") end
            emptyPockets(player)
            s.crew = {}
            setPhase("addon_npc_crew", current)
            return
        end
        local list = companions()
        for _, row in ipairs(list) do
            local accepted, why = SC.Commands.issue(row.id, "follow", {}, player)
            if not accepted then return fail("follow", tostring(row.id) .. " refused follow: " .. tostring(why)) end
        end
        if #list < 1 then return fail("seed", "the seed save has no companions") end
        s.open = openGround(U, player, 8)
        if not s.open or not place(player, s.open) then return fail("site", "no open ground near " .. where(player)) end
        local before, after = emptyPockets(player)
        check("npc_pockets_emptied", after <= player:getMaxWeight(),
            "carried weight " .. tostring(before) .. " -> " .. tostring(after))
        setPhase("addon_npc_gather", current)
        return
    end

    -- The chase crew: three companions, each with another melee weapon.
    if H.phase == "addon_npc_crew" then
        local weapons = { "Base.BallPeenHammer", "Base.Screwdriver", "Base.Crowbar" }
        if not s.ticket then
            local squares = SCRealSandboxHarnessProbes.SCSquadCombatLiveProbe.survivorSquares(s.arena)
            local ticket, why = SC.Actor.beginSpawn(squares[#s.crew + 1], { recruited = true, identity = {
                forename = "Chase", surname = "Crew" .. (#s.crew + 1), gender = "man", outfit = "Generic01" } })
            if not ticket then return fail("crew", tostring(why)) end
            s.ticket, s.ticketAt = ticket, current
            return
        end
        local actor, why = SC.Actor.pollSpawn(s.ticket)
        if not actor then
            if why ~= "spawn_pending" or current - s.ticketAt > 12000 then return fail("crew", tostring(why)) end
            return
        end
        s.ticket, s.crew[#s.crew + 1] = nil, actor
        local weapon = actor:getInventory():AddItem(weapons[#s.crew])
        actor:setPrimaryHandItem(weapon)
        local accepted, reason = SC.Commands.issue(SC.Registry.idOf(actor), "follow", {}, player)
        if not accepted then return fail("crew", "refused follow: " .. tostring(reason)) end
        if #s.crew < #weapons then return end
        s.next = "chase"
        setPhase("addon_npc_site", current)
        return
    end

    if H.phase == "addon_npc_gather" then
        local spot, row = nearestCompanionSpot()
        if not spot and not waited(60000) then return end
        if not spot then return fail("gather", "no companion within 8 m with a clear spot 2 to 3 m away and 3 m from the player") end
        s.control = spawnBody(spot, false)
        if not s.control then return fail("spawn", "the control zombie did not spawn") end
        print("SC_REAL_SANDBOX|NOTE|npc_control_spawned|at " .. where(s.control) .. " beside " .. tostring(row.id))
        setPhase("addon_npc_control", current)
        return
    end

    -- The control: the same kind of zombie, unmarked, is struck.
    if H.phase == "addon_npc_control" then
        local watcher, dead = watch(s.control)
        note("control", s.control)
        if watcher.hits < 1 and not dead and not waited(30000) then return end
        check("npc_control_struck", watcher.hits >= 1,
            "a plain zombie took " .. watcher.hits .. " companion blows in " .. tostring(current - H.phaseStartedAt) .. " ms")
        -- The old body goes only once the next one is out: the engine reuses
        -- removed zombies, and a reused body keeps old marks and grudges.
        s.old, s.control, s.watch, s.next = s.control, nil, nil, "npc"
        setPhase("addon_npc_site", current)
        return
    end

    -- The next body appears 2 to 3 m from a companion near the player, once
    -- one stands clear of the last fight.
    if H.phase == "addon_npc_site" then
        local spot
        if s.next == "chase" then
            -- Across the lot from the player, with every companion back near
            -- the player and nothing else about.
            if not waited(4000) then return end
            H.clearZombiesNear(s.arena, 20)
            local far = 0
            for _, actor in ipairs(s.crew) do far = math.max(far, U.distance(actor, player)) end
            if far > 6 and not waited(20000) then return end
            for _, step in ipairs({ { 7, 0 }, { -7, 0 }, { 0, 7 }, { 0, -7 }, { 5, 5 }, { -5, -5 }, { 5, -5 }, { -5, 5 } }) do
                local square = SCRealSandboxHarnessProbes.SCSquadCombatLiveProbe.openSquare(
                    math.floor(s.arena.x) + step[1], math.floor(s.arena.y) + step[2], s.arena.z)
                if square and (not spot or U.distance(square, player) > U.distance(spot, player)) then spot = square end
            end
        else
            spot = nearestCompanionSpot()
        end
        if not spot and not waited(30000) then return end
        if not spot then return fail("site", "no clear spot 2 to 3 m from a companion and 3 m from the player for the " .. s.next) end
        if s.next == "npc" then
            s.npc = spawnBody(spot, true)
            if not s.npc then return fail("spawn", "the NPC body did not spawn") end
            print("SC_REAL_SANDBOX|NOTE|npc_spawned|at " .. where(s.npc))
        elseif s.next == "free" or s.next == "useless" then
            local body = spawnBody(spot, true)
            if not body then return fail("spawn", "the " .. s.next .. " body did not spawn") end
            if s.next == "useless" then pcall(function() body:setUseless(true) end) end
            s[s.next] = body
            print("SC_REAL_SANDBOX|NOTE|npc_" .. s.next .. "_spawned|at " .. where(body))
        elseif s.next == "chase" then
            s.chase = spawnBody(spot, true, 4)
            if not s.chase then return fail("spawn", "a chase body did not spawn") end
            s.walk = WALKS[#(s.chases or {}) % #WALKS + 1]
            pcall(function() s.chase:setWalkType(s.walk) end)
        else
            -- Four health: it lives through the first blow or two.
            s.foe = spawnBody(spot, true, 4)
            if not s.foe then return fail("spawn", "the second NPC body did not spawn") end
            print("SC_REAL_SANDBOX|NOTE|npc_foe_spawned|at " .. where(s.foe))
        end
        if s.old and not gone(s.old) then pcall(function() s.old:removeFromWorld(); s.old:removeFromSquare() end) end
        s.old = nil
        setPhase("addon_npc_settle", current)
        return
    end

    -- A new body settles for 1.5 s and must be alive: the engine reuses
    -- removed zombies, and live a fresh one once read as dead at first.
    if H.phase == "addon_npc_settle" then
        if not waited(1500) then return end
        local body = s[s.next]
        if body:isDead() or gone(body) then
            return fail("spawn", "the new " .. s.next .. " body was dead or gone 1.5 s after it appeared")
        end
        s.watch = nil
        if s.next == "npc" then
            setPhase("addon_npc_neutral", current)
        elseif s.next == "chase" then
            s.leg, s.drivenAt, s.clearedAt = nil, nil, nil
            setPhase("addon_npc_lure", current)
        elseif s.next == "free" or s.next == "useless" then
            body:getModData()[HOSTILE] = true
            setPhase("addon_npc_" .. s.next, current)
        else
            body:getModData()[HOSTILE] = true
            setPhase("addon_npc_hostile", current)
        end
        return
    end

    -- The marked body is left alone, protected and counted as neutral.
    -- Each NPC body is held back as its own mod would hold it: the probe
    -- clears its target every tick, or the zombie inside goes for a companion.
    if H.phase == "addon_npc_neutral" then
        pcall(function() s.npc:setTarget(nil) end)
        local watcher, dead = watch(s.npc)
        note("neutral", s.npc)
        local counts = addon.npcs.status("guards")
        if counts and counts.neutral >= 1 then s.sawNeutral = true end
        if protectedBy(s.npc) then s.sawProtected = true end
        if U.isAddonNpc(s.npc) and not U.isZombie(s.npc) then s.sawPerson = true end
        if not waited(15000) and not dead then return end
        check("npc_neutral_left_alone", watcher.hits == 0 and not dead,
            "companion blows on the neutral NPC in 15 s: " .. watcher.hits .. " dead=" .. tostring(dead))
        check("npc_status_neutral", s.sawNeutral == true and s.sawPerson == true,
            "lf.npcs.status read it as neutral=" .. tostring(s.sawNeutral) .. " person=" .. tostring(s.sawPerson))
        check("npc_protected", s.sawProtected == true, "seen in a companion's protected list: " .. tostring(s.sawProtected))
        if dead then return fail("neutral", "the NPC died while neutral") end
        s.watch = nil
        setPhase("addon_npc_bite", current)
        return
    end

    -- A bite fires no Lua event: the engine only marks the victim's attacker.
    -- With the player beside the neutral NPC, the probe sets that mark as a
    -- bite would; Living Fellows' one-second pulse must read it and make the
    -- NPC hostile (self-defence), and the companions must answer it.
    if H.phase == "addon_npc_bite" then
        pcall(function() s.npc:setTarget(nil) end)
        if not s.bitAt then
            if not s.placedAt then
                local counts = addon.npcs.status("guards")
                if not counts or counts.hostile ~= 0 then
                    return fail("bite", "the NPC was not neutral before the bite: " .. tostring(counts and counts.hostile))
                end
                local square
                for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 } }) do
                    local candidate = squareAt(math.floor(s.npc:getX()) + offset[1],
                        math.floor(s.npc:getY()) + offset[2], math.floor(s.npc:getZ()))
                    if not square and candidate and U.isSquareFree(candidate) then square = candidate end
                end
                if not square or not place(player, square) then return fail("bite", "no free square beside the NPC") end
                s.placedAt = current
                return
            end
            -- Let a pulse record the player's current mark first: the first
            -- look only records, as at load.
            if current - s.placedAt < 1500 then return end
            player:setAttackedBy(s.npc)
            s.bitAt = current
            return
        end
        local counts = addon.npcs.status("guards")
        local hostile = counts and counts.hostile >= 1
        if not hostile and current - s.bitAt < 4000 then return end
        check("npc_bite_hostile", hostile == true,
            "status after the bite mark: hostile=" .. tostring(counts and counts.hostile) .. " after "
                .. tostring(current - s.bitAt) .. " ms")
        -- Out of the body's reach but in its sight while the party answers;
        -- back to the open ground only if no such square is free.
        local spot = sightSpot(s.npc)
        if not (spot and place(player, spot)) then place(player, s.open) end
        setPhase("addon_npc_bitten", current)
        return
    end

    if H.phase == "addon_npc_bitten" then
        pcall(function() s.npc:setTarget(nil) end)
        local watcher, dead = watch(s.npc)
        keepClear(s.npc)
        note("bitten", s.npc)
        tally(s.npc)
        if watcher.hits < 1 and not dead and not waited(30000) then return end
        printTally("bitten")
        check("npc_bite_answered", watcher.hits >= 1,
            "companion blows on the NPC that bit the player: " .. watcher.hits .. " in "
                .. tostring(current - H.phaseStartedAt) .. " ms")
        s.old, s.npc, s.watch, s.next = s.npc, nil, nil, "foe"
        setPhase("addon_npc_site", current)
        return
    end

    -- Hostile by its key: struck. A zombie body that is struck turns on the
    -- striker; held back, it rarely reaches anyone, but the probe notes
    -- whether it marked anyone in the party all the same. Only a mark that
    -- changes to this body counts: zombie objects are reused, so a party
    -- member can carry a stale mark that already points at it.
    local function bitParty(zombie)
        local members = { player }
        for _, row in ipairs(companions()) do members[#members + 1] = row.actor end
        if not s.marksAtStart then
            s.marksAtStart = {}
            for _, member in ipairs(members) do s.marksAtStart[member] = member:getAttackedBy() or false end
            return false
        end
        for _, member in ipairs(members) do
            if member:getAttackedBy() == zombie and s.marksAtStart[member] ~= zombie then return true end
        end
        return false
    end
    if H.phase == "addon_npc_hostile" then
        pcall(function() s.foe:setTarget(nil) end)
        local watcher, dead = watch(s.foe)
        keepClear(s.foe)
        note("hostile", s.foe)
        tally(s.foe)
        if bitParty(s.foe) then s.foeBit = true end
        local counts = addon.npcs.status("guards")
        if counts and counts.hostile >= 1 then s.sawHostile = true end
        if watcher.hits < 1 and not dead and not waited(30000) then return end
        printTally("hostile")
        check("npc_hostile_struck", watcher.hits >= 1,
            "companion blows on the hostile NPC: " .. watcher.hits .. " after " .. tostring(current - H.phaseStartedAt) .. " ms")
        check("npc_status_hostile", s.sawHostile == true, "lf.npcs.status read it as hostile: " .. tostring(s.sawHostile))
        if dead or gone(s.foe) then return fail("hostile", "the NPC died from the first blows; the flip back was not seen") end
        s.foe:getModData()[HOSTILE] = nil
        s.hitsAtFlip = watcher.hits
        setPhase("addon_npc_calm", current)
        return
    end

    -- The key goes off; the probe still clears the body's target every tick.
    -- A swing already started may land in the first 4 s. If it never marked
    -- the party, the fight stops: no blow from 4 to 14 s and status neutral.
    -- If it did, self-defence holds it hostile.
    if H.phase == "addon_npc_calm" then
        pcall(function() s.foe:setTarget(nil) end)
        local watcher, dead = watch(s.foe)
        note("calm", s.foe)
        -- One getting up beside somebody can still land a bite here (seen once
        -- in 0.27.474: hostile again at 14 s, no blow struck at it).
        if not s.foeBit and bitParty(s.foe) then
            s.foeBit = true
            result("NOTE", "npc_calm_bite", "it marked someone of the party " .. (current - H.phaseStartedAt)
                .. " ms after the key went off")
        end
        if waited(4000) and not s.settledHits then s.settledHits = watcher.hits end
        if not waited(14000) and not dead then return end
        local late = watcher.hits - (s.settledHits or watcher.hits)
        local counts = addon.npcs.status("guards")
        if s.foeBit then
            -- Self-defence keeps it hostile; the party may fight it to death.
            check("npc_calm_grudge_holds", counts and counts.hostile >= 1 or dead and late >= 1,
                "it marked the party, so it stays hostile: hostile=" .. tostring(counts and counts.hostile)
                    .. " late blows=" .. late .. " dead=" .. tostring(dead))
        else
            check("npc_calm_stops", late == 0 and not dead and counts and counts.hostile == 0,
                "blows 4 to 14 s after the key went off: " .. late .. " (" .. (watcher.hits - s.hitsAtFlip)
                    .. " in all) hostile=" .. tostring(counts and counts.hostile) .. " dead=" .. tostring(dead))
        end
        if dead or gone(s.foe) then
            result("SKIP", "npc_unmarked_zombie", "the body died in the fight; the mark could not be taken off")
        else
            s.foe:getModData()[KEY] = nil
            local zombie = U.isZombie(s.foe) and not U.isExternalHuman(s.foe)
            check("npc_unmarked_zombie", zombie, "with the mark gone the body is an ordinary zombie: " .. tostring(zombie))
        end
        s.old, s.foe, s.watch, s.next = s.foe, nil, nil, "free"
        setPhase("addon_npc_site", current)
        return
    end

    -- A chase: while still neutral the body is walked after the player, who
    -- steps away as it comes near. It turns hostile only once it has made
    -- 1.1 m/s for a second and is walking away from every companion within
    -- 7 m, the nearest 1.2 to 4 m behind it: head on, they simply meet it.
    local function lead(body)
        pcall(function() body:setTarget(nil) end)
        local x, y = body:getX(), body:getY()
        local leg = s.leg
        if not leg then
            leg = { x = x, y = y, at = current, fast = 0, path = 0, ms = 0, idleAt = current }
            s.leg = leg
        elseif current - leg.at >= 500 then
            local moved, dt = math.sqrt((x - leg.x) ^ 2 + (y - leg.y) ^ 2), current - leg.at
            local speed = moved / dt * 1000
            leg.path, leg.ms = leg.path + moved, leg.ms + dt
            leg.fast = speed >= 1.1 and leg.fast + 1 or 0
            if speed >= 0.4 then leg.idleAt = current end
            leg.vx, leg.vy = (x - leg.x) / dt * 1000, (y - leg.y) / dt * 1000
            leg.x, leg.y, leg.at = x, y, current
        end
        -- Only a body that stands is sent off again: a new path stops it to turn.
        if not s.drivenAt or current - leg.idleAt >= 1000 and current - s.drivenAt >= 1500 then
            s.drivenAt = current
            pcall(function() body:pathToLocationF(player:getX(), player:getY(), player:getZ()) end)
        end
        if U.distance(player, body) < 4 and (not s.clearedAt or current - s.clearedAt >= 500) then
            s.clearedAt = current
            local bx, by, bz = body:getX(), body:getY(), math.floor(body:getZ())
            -- Out of the lot's middle it heads back over it.
            local fromX, fromY = player:getX(), player:getY()
            if (fromX - s.arena.x) ^ 2 + (fromY - s.arena.y) ^ 2 > 49 then fromX, fromY = s.arena.x, s.arena.y end
            local away = math.atan2(fromY - by, fromX - bx)
            for _, turn in ipairs({ 0, 30, -30, 60, -60, 90, -90, 135, -135, 180 }) do
                local angle = away + math.rad(turn)
                local sx, sy = math.floor(bx + math.cos(angle) * 9), math.floor(by + math.sin(angle) * 9)
                local square = squareAt(sx, sy, bz)
                local ok, line = pcall(LosUtil.lineClear, getCell(), math.floor(bx), math.floor(by), bz, sx, sy, bz, false)
                if square and U.isSquareFree(square) and ok and tostring(line) == "Clear" and place(player, square) then
                    s.clearSteps = (s.clearSteps or 0) + 1
                    pcall(function() body:pathToLocationF(player:getX(), player:getY(), player:getZ()) end)
                    break
                end
            end
        end
        return s.leg
    end
    if H.phase == "addon_npc_lure" then
        local body = s.chase
        local leg = lead(body)
        local nearest, behind = 99, true
        for _, row in ipairs(companions()) do
            local gap = U.distance(row.actor, body)
            nearest = math.min(nearest, gap)
            if gap <= 7 and leg.vx and (leg.vx * (body:getX() - row.actor:getX()) + leg.vy * (body:getY() - row.actor:getY()))
                < 0.7 * gap * math.sqrt(leg.vx ^ 2 + leg.vy ^ 2) then behind = false end
        end
        local moving = leg.fast >= 2 and behind and nearest >= 1.2 and nearest <= 4
        if not moving and not waited(40000) then return end
        print(string.format("SC_REAL_SANDBOX|NOTE|npc_chase_start|walk=%s moving=%s after %d ms, body %.2f m/s so far, nearest companion %.1f m",
            tostring(s.walk), tostring(moving), current - H.phaseStartedAt, leg.ms > 0 and leg.path / leg.ms * 1000 or 0, nearest))
        s.moving = (s.moving or 0) + (moving and 1 or 0)
        leg.path, leg.ms, s.watch, s.clearSteps = 0, 0, nil, nil
        body:getModData()[HOSTILE] = true
        setPhase("addon_npc_chase", current)
        return
    end
    if H.phase == "addon_npc_chase" then
        local body = s.chase
        local leg = lead(body)
        local watcher, dead = watch(body)
        note("chase", body)
        tally(body)
        local took = current - H.phaseStartedAt
        if watcher.hits < 1 and not dead and took < CHASE_MS then return end
        s.chases = s.chases or {}
        s.chases[#s.chases + 1] = watcher.hits >= 1 and took or false
        print(string.format("SC_REAL_SANDBOX|NOTE|npc_chase_end|struck=%s ms=%d body walked %.1f m at %.2f m/s, player steps=%d",
            tostring(watcher.hits >= 1), took, leg.path, leg.ms > 0 and leg.path / leg.ms * 1000 or 0, s.clearSteps or 0))
        printTally("chase")
        if #s.chases < CHASES then
            s.old, s.chase, s.watch, s.next, s.clearedAt = s.chase, nil, nil, "chase", nil
            setPhase("addon_npc_site", current)
            return
        end
        local times, struck, quick = {}, 0, 0
        for index, value in ipairs(s.chases) do
            times[index] = value and tostring(value) or "none"
            if value then struck = struck + 1 end
            if value and value <= 10000 then quick = quick + 1 end
        end
        check("npc_chase_moving", (s.moving or 0) >= CHASES - 2, "bodies walking when they turned hostile: " .. tostring(s.moving))
        check("npc_chase_struck", struck >= CHASES - 1 and quick >= CHASES - 2, "struck in " .. struck .. " of " .. CHASES
            .. " chases (" .. tostring(s.moving) .. " with the body walking at the start), " .. quick .. " within 10 s; ms to the first blow: " .. table.concat(times, ","))
        finish()
        setPhase("finish", current)
        return
    end

    -- A hostile marked body left free walks and attacks like a real hostile
    -- NPC; then one made still with setUseless(true). Each must take a
    -- companion blow within 30 s.
    if H.phase == "addon_npc_free" or H.phase == "addon_npc_useless" then
        local kind = H.phase == "addon_npc_free" and "free" or "useless"
        local body = s[kind]
        local watcher, dead = watch(body)
        keepClear(body)
        note(kind, body)
        tally(body)
        if watcher.hits < 1 and not dead and not waited(30000) then return end
        printTally(kind)
        check("npc_" .. kind .. "_struck", watcher.hits >= 1,
            "companion blows on the " .. kind .. " hostile NPC: " .. watcher.hits .. " after "
                .. tostring(current - H.phaseStartedAt) .. " ms dead=" .. tostring(dead))
        if kind == "free" then
            s.old, s.free, s.watch, s.next = s.free, nil, nil, "useless"
            setPhase("addon_npc_site", current)
            return
        end
        finish()
        setPhase("finish", current)
        return
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCAddonNpcProbe = Probe
return Probe
