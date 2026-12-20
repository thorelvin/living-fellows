-- SPDX-License-Identifier: MIT
-- Earl sets his own fuel-lined room alight when a player takes a scene can
-- or attacks him.
local SC = LivingFellows
SC.OddballPyromaniac = SC.OddballPyromaniac or {}
local Pyro = SC.OddballPyromaniac
local ID = "pyromaniac_earl_kessler"
local FUEL = "Base.PetrolCan"
local THREATS = {
    "Those cans stay where they are. Every one of them.",
    "I counted the cans twice. I'll know if one walks away.",
    "This place is full of old ghosts. The gasoline keeps them quiet.",
}
local CURSES = {
    "Thieving bastard! You want my fuel? Then watch it burn!",
    "You stole from me! Damn you. I'll light the whole bloody room!",
    "Hands off my cans! Too late now. Fire takes the lot of us!",
}
local ATTACK_SHOUTS = {
    "You want a fight? Then dance in the fire with me!",
    "Hit me again! I'll turn this whole place into a funeral pyre!",
    "You brought the spark, you fool! Now watch the walls burn!",
    "Ha! Blood and gasoline! Let's see which burns brighter!",
}
local LAUGHS = {
    "Ha! Ha! That's a fine bright ending!",
    "Look at it go! Ha ha ha!",
    "Burn, you miserable old walls! Ha!",
    "Ha ha! At least this house knows how to keep me warm!",
}
local AFTER = {
    "I thought the fire would finish me. Somehow it didn't.",
    "I can still smell the smoke when there isn't any.",
    "I don't feel much like laughing now.",
}

local function U() return SC.GameplayUtil end
local function story(group) return SC.OddballKit.story(group, ID) end
local function actorFor(group) return SC.OddballKit.actor(group) end
local function postSquare(post)
    return post and U().gridSquare(post.x, post.y, post.z or 0) or nil
end
local function near(actor, player, radius)
    return actor and player and U().distance(actor, player) <= radius
        and U().canSee(player, actor) == true
end
local function logFailure(group, detail)
    local value = story(group)
    if value and value.lastPyroFailure == detail then return end
    if value then value.lastPyroFailure = detail end
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("oddballs", group.id,
            "pyromaniac scene could not start", tostring(detail))
    end
end

local function seedFuel(group)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    value.fuelSpawned = value.fuelSpawned or {}
    local count = 0
    for index, post in ipairs(value.site.fuelPosts or {}) do
        if value.fuelSpawned[index] == true then
            count = count + 1
        else
            local square = postSquare(post)
            -- Build 42 returns the InventoryItem itself from
            -- AddWorldInventoryItem, not its IsoWorldInventoryObject. Older
            -- builds spawned a new untagged can every pulse because getItem()
            -- was called on that InventoryItem. Adopt those cans in saved
            -- scenes before adding anything new, and tag every duplicate so
            -- taking any one still starts Earl's warning.
            local adopted = 0
            local worldObjects = square and select(1,
                U().call(square, "getWorldObjects")) or nil
            if worldObjects then
                U().each(worldObjects, 512, function(worldObject)
                    local item = select(1, U().call(worldObject, "getItem"))
                    if item and U().itemType(item) == FUEL then
                        local data = U().modData(item)
                        if data and (data.lfPyroFuelGroupId == nil
                            or data.lfPyroFuelGroupId == group.id) then
                            data.lfPyroFuelGroupId = group.id
                            data.lfPyroFuelIndex = index
                            adopted = adopted + 1
                        end
                    end
                end)
            end
            local item = nil
            if adopted == 0 and square then
                item = select(1, U().call(square,
                    "AddWorldInventoryItem", FUEL, 0.45, 0.45, 0))
            end
            local data = item and U().itemType(item) == FUEL
                and U().modData(item) or nil
            if data then
                data.lfPyroFuelGroupId = group.id
                data.lfPyroFuelIndex = index
            end
            if adopted > 0 or data then
                value.fuelSpawned[index] = true
                count = count + 1
            else
                logFailure(group, "fuel can " .. tostring(index) .. " unavailable")
            end
        end
    end
    return count >= 2, count >= 2 and "fuel_seeded" or "fuel_seed_failed"
end

local function players(player)
    local result, seen = {}, {}
    if player then result[1], seen[player] = player, true end
    if type(getSpecificPlayer) == "function" then
        local count = 1
        if type(getNumActivePlayers) == "function" then
            local okay, active = pcall(getNumActivePlayers)
            if okay then count = math.max(1, math.min(4, tonumber(active) or 1)) end
        end
        for index = 0, count - 1 do
            local okay, candidate = pcall(getSpecificPlayer, index)
            if okay and candidate and not seen[candidate] then
                result[#result + 1], seen[candidate] = candidate, true
            end
        end
    end
    return result
end

local function stolenCan(group, player)
    for _, candidate in ipairs(players(player)) do
        local inventory = U().inventory(candidate)
        for _, item in ipairs(U().inventoryItemsDeep(inventory, 400, 24)) do
            if U().itemType(item) == FUEL then
                local data = U().modData(item)
                if data and data.lfPyroFuelGroupId == group.id then
                    return candidate, item
                end
            end
        end
    end
    return nil
end

local function houseFire(group)
    local value = story(group)
    local bounds = value and value.site and value.site.house
        and value.site.house.bounds or group.house and group.house.bounds
    if type(bounds) ~= "table" then return true end
    local x1, x2 = tonumber(bounds.x1), tonumber(bounds.x2)
    local y1, y2 = tonumber(bounds.y1), tonumber(bounds.y2)
    if not x1 or not x2 or not y1 or not y2 then return true end
    -- Bounded scan; a large commercial building cannot stall a frame.
    if (x2 - x1 + 1) * (y2 - y1 + 1) > 900 then return true end
    local floor = math.floor(tonumber(value.site.spawn.z) or 0)
    for z = math.max(0, floor - 1), math.min(7, floor + 1) do
        for x = x1, x2 do
            for y = y1, y2 do
                local square = U().gridSquare(x, y, z)
                if square and select(1, U().call(square, "haveFire")) == true then
                    return true
                end
            end
        end
    end
    return false
end

local function raiseUnhappiness(actor)
    if not actor or not CharacterStat or not CharacterStat.UNHAPPINESS then
        return false end
    local stats = select(1, U().call(actor, "getStats"))
    if not stats then return false end
    local level = select(1, U().call(stats, "get",
        CharacterStat.UNHAPPINESS))
    level = tonumber(level) or 0
    return select(2, U().call(stats, "set", CharacterStat.UNHAPPINESS,
        math.max(level, 70))) == true
end

local function ignite(group, actor, current, openingAlreadyShouted)
    local value = story(group)
    if value.stage ~= "warning" then return false, "not_primed" end
    if not IsoFireManager or type(getCell) ~= "function" then
        logFailure(group, "native fire API unavailable")
        return false, "native_fire_unavailable"
    end
    local cell = getCell()
    local lit = 0
    for _, post in ipairs(value.site.fuelPosts or {}) do
        local square = postSquare(post)
        if square then
            local okay = pcall(function()
                IsoFireManager.StartFire(cell, square, true, 100, 500)
            end)
            if okay then lit = lit + 1 end
        end
    end
    if lit == 0 then
        logFailure(group, "fuel squares unloaded or fire start rejected")
        return false, "fuel_fire_unavailable"
    end
    value.stage = "burning"
    value.ignitedAt = current
    value.nextLaughAt = current
    value.clearSince = nil
    SC.Oddballs.markMet(group, "direct")
    if not openingAlreadyShouted then SC.Oddballs.say(actor, LAUGHS[1], { id = ID, beat = "opening" }) end
    value.laughIndex = openingAlreadyShouted and 0 or 1
    value.nextLaughAt = current + 5500
    return true, "house_ignited"
end

function Pyro.onSpawn(group, actor)
    local value = story(group)
    if not value or not actor then return false, "pyromaniac_unavailable" end
    if value.stage == "survived" then
        raiseUnhappiness(actor)
        return true, "survivor_returned"
    end
    if value.stage == "burning" or value.stage == "warning" then
        return true, "scene_already_triggered"
    end
    SC.Factions.forceStanding(group.id, "Tolerated")
    return seedFuel(group)
end

function Pyro.pulse(group, player, current)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    local actor = actorFor(group)
    if not actor then return false, "pyromaniac_unloaded_or_dead" end
    if value.stage == "unmet" then
        if not value.fuelSpawned or #value.fuelSpawned < 2 then seedFuel(group) end
        if near(actor, player, 8)
            and current >= (tonumber(value.nextThreatAt) or 0) then
            local index = ((tonumber(value.threatIndex) or 0) % #THREATS) + 1
            value.threatIndex = index
            value.nextThreatAt = current + 38000
            SC.Oddballs.markMet(group, "direct")
            SC.Oddballs.say(actor, THREATS[index], { id = ID, beat = "threats" })
        end
        local thief = stolenCan(group, player)
        if thief then
            value.stage = "warning"
            value.igniteAt = current + 1800
            SC.Oddballs.markMet(group, "direct")
            local index = (U().stableHash(group.id) % #CURSES) + 1
            SC.Oddballs.say(actor, CURSES[index], { id = ID, beat = "curses" })
        end
    elseif value.stage == "warning" and current >= (value.igniteAt or 0) then
        local lit, reason = ignite(group, actor, current)
        if not lit then value.igniteAt = current + 5000 end
        return lit, reason
    elseif value.stage == "burning" then
        if current >= (tonumber(value.nextLaughAt) or 0) then
            local index = ((tonumber(value.laughIndex) or 0) % #LAUGHS) + 1
            SC.Oddballs.say(actor, LAUGHS[index], { id = ID, beat = "laughs" })
            value.laughIndex = index
            value.nextLaughAt = current + 6000
        end
        if current - (tonumber(value.ignitedAt) or current) >= 25000
            and current >= (tonumber(value.nextFireCheckAt) or 0) then
            value.nextFireCheckAt = current + 5000
            if houseFire(group) then
                value.clearSince = nil
            else
                value.clearSince = value.clearSince or current
                if current - value.clearSince >= 10000 then
                    value.stage = "survived"
                    value.depressed = true
                    raiseUnhappiness(actor)
                    SC.Factions.forceStanding(group.id, "Trusted")
                    SC.Oddballs.say(actor, AFTER[1], { id = ID, beat = "extinguished" })
                    value.nextAfterAt = current + 90000
                    return true, "survived_the_fire"
                end
            end
        end
    elseif value.stage == "survived" and player and near(actor, player, 8)
        and current >= (tonumber(value.nextAfterAt) or 0) then
        local index = ((tonumber(value.afterIndex) or 0) % #AFTER) + 1
        SC.Oddballs.say(actor, AFTER[index], { id = ID, beat = "aftermath" })
        value.afterIndex = index
        value.nextAfterAt = current + 90000
    end
    return true, value.stage
end

function Pyro.intentFor(actor, player, snapshot, group)
    local value = story(group)
    if not value then return nil end
    if value.stage == "warning" or value.stage == "burning" then
        return { mode = "pyromaniac_stay", priority = 170 }
    end
    local threats = snapshot and (tonumber(snapshot.threatCount)
        or #(snapshot.threats or {})) or 0
    if threats > 0 then return { mode = "zombie_defense", priority = 18 } end
    return { mode = "oddball_idle", priority = 28 }
end

function Pyro.update(actor, player, runtime, intent, group)
    if not story(group) or not intent or intent.mode ~= "pyromaniac_stay" then
        return false, "not_holding_room" end
    U().stop(actor)
    return true, "stays_with_the_fire"
end

function Pyro.canRecruit(group)
    local value = story(group)
    return value and value.stage == "survived" and value.depressed == true
        and group.standing == "Trusted" or false,
        "survive_the_fire_first"
end

function Pyro.menuOptions(group, player)
    local value = story(group)
    local actor = actorFor(group)
    if not value or not near(actor, player, 7) then return {} end
    if value.stage == "survived" then
        return { { id = "recruit", label = "Ask Earl to leave the ashes with you",
            enabled = Pyro.canRecruit(group) == true } }
    end
    return { { id = "ask_cans", label = "Ask Earl about the gasoline",
        enabled = value.stage == "unmet" } }
end

function Pyro.action(group, action, player)
    local value = story(group)
    local actor = actorFor(group)
    if not value then return false, "wrong_oddball" end
    if action == "hurt" then
        if value.stage == "unmet" or value.stage == "warning" then
            local current = U().nowMs()
            value.stage = "warning"
            value.igniteAt = current
            SC.Oddballs.markMet(group, "direct")
            if value.attackTriggered ~= true then
                value.attackTriggered = true
                local index = (U().stableHash(group.id) % #ATTACK_SHOUTS) + 1
                if actor then SC.Oddballs.say(actor, ATTACK_SHOUTS[index], { id = ID, beat = "attacked" }) end
            end
            -- The weapon-hit event is already proof of an attack. Do not wait
            -- for a later encounter pulse before lighting the prepared room.
            local lit, reason = ignite(group, actor, current, true)
            if not lit then value.igniteAt = current + 1000 end
            return true, reason
        end
        return true, "pyromaniac_not_chasing"
    end
    if not near(actor, player, 7) then return false, "pyromaniac_too_far" end
    if action == "ask_cans" and value.stage == "unmet" then
        SC.Oddballs.say(actor, "Mine. You leave them alone and I leave you alone.",
            { id = ID, beat = "protect_fire" })
        return true, "fuel_warning"
    elseif action == "recruit" and Pyro.canRecruit(group) == true
        and SC.FactionRecruitment then
        local asked, reason = SC.FactionRecruitment.ask(group.id, player, false)
        if not asked then return false, reason end
        return SC.FactionRecruitment.startTrial(group.id, player, false)
    end
    return false, "pyromaniac_action_unavailable"
end

function Pyro.pulseRecruited(group, actor, player, current)
    local value = story(group)
    if not value or value.depressed ~= true then return false end
    if value.recruitedMoodApplied ~= true then
        value.recruitedMoodApplied = raiseUnhappiness(actor)
    end
    if player and current >= (tonumber(value.nextRecruitedLineAt) or 0) then
        value.nextRecruitedLineAt = current + 240000
        local index = ((tonumber(value.recruitedLineIndex) or 0) % #AFTER) + 1
        value.recruitedLineIndex = index
        SC.Oddballs.say(actor, AFTER[index], { id = ID, beat = "aftermath" })
    end
    return true, "depressed_survivor"
end

-- Saved-story checks the faction restore runs for this encounter only
-- (SC.Oddballs.storyRules); paths and wording match the restore's own.
SC.OddballPyromaniac.storyRules = {
    acceptSite = function(site, _, kit)
        if type(site.fuelPosts) ~= "table" or #site.fuelPosts < 2
            or #site.fuelPosts > 6 then
            return false, "pyromaniac_fuel_posts_unavailable"
        end
        local seen = { [kit.positionKey(site.spawn)] = true }
        for _, post in ipairs(site.fuelPosts) do
            local key = kit.positionKey(post)
            if key == nil or seen[key] or not U().gridSquare(
                post.x, post.y, post.z or 0) then
                return false, "pyromaniac_fuel_posts_unavailable"
            end
            seen[key] = true
        end
        return true
    end,
    validate = function(story, path, kit)
        return kit.positions(story.site.fuelPosts, path .. ".site.fuelPosts", 2, 6, {
            duplicate = "duplicate fuel post",
            seen = { [kit.positionKey(story.site.spawn)] = true },
        })
    end,
}

function Pyro.configureResident(context, tools)
    local site, house, spawn = context.site, context.house, context.spawn
    local bounds = house.bounds or {}
    if not bounds.x1 or not bounds.x2 or not bounds.y1 or not bounds.y2
        or (bounds.x2 - bounds.x1 + 1) * (bounds.y2 - bounds.y1 + 1) > 900 then
        return nil
    end
    local spawnSquare = U().gridSquare(spawn.x, spawn.y, spawn.z or 0)
    local spawnRoom = select(1, U().call(spawnSquare, "getRoom"))
    local candidates, seen = {}, {}
    for _, position in ipairs(house.interior or {}) do
        local option = U().gridSquare(position.x, position.y, position.z or 0)
        local room = option and select(1, U().call(option, "getRoom"))
        local dx, dy = position.x - spawn.x, position.y - spawn.y
        if option and spawnRoom and room == spawnRoom
            and (position.z or 0) == (spawn.z or 0)
            and dx * dx + dy * dy <= 25 and dx * dx + dy * dy > 0
            and U().isSquareFree(option) then
            local candidate = tools.point(option)
            local key = candidate and tostring(candidate.x) .. ":"
                .. tostring(candidate.y) or nil
            if key and not seen[key] then
                seen[key] = true
                candidates[#candidates + 1] = candidate
            end
        end
    end
    if #candidates < 2 then return nil end
    local hash = type(U().stableHash) == "function"
        and U().stableHash(tostring(house.id) .. ":pyro-fuel") or 0
    local wanted = math.min(#candidates, 2 + hash % 5)
    site.fuelPosts = {}
    local used = {}
    for _ = 1, wanted do
        local best, bestDistance, bestTie
        for _, candidate in ipairs(candidates) do
            local key = tostring(candidate.x) .. ":" .. tostring(candidate.y)
            if not used[key] then
                local minSquared = #site.fuelPosts == 0
                    and (candidate.x - spawn.x) ^ 2
                        + (candidate.y - spawn.y) ^ 2
                    or math.huge
                for _, existing in ipairs(site.fuelPosts) do
                    local dx, dy = candidate.x - existing.x,
                        candidate.y - existing.y
                    minSquared = math.min(minSquared, dx * dx + dy * dy)
                end
                if #site.fuelPosts == 0 or minSquared >= 4 then
                    local tie = type(U().stableHash) == "function"
                        and U().stableHash(tostring(house.id) .. ":pyro:"
                            .. key) or 0
                    if best == nil or minSquared > bestDistance
                        or minSquared == bestDistance and tie > bestTie then
                        best, bestDistance, bestTie = candidate,
                            minSquared, tie
                    end
                end
            end
        end
        if not best then break end
        site.fuelPosts[#site.fuelPosts + 1] = best
        used[tostring(best.x) .. ":" .. tostring(best.y)] = true
    end
    if #site.fuelPosts < 2 then return nil end
    return site
end

return Pyro
