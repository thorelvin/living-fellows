-- SPDX-License-Identifier: MIT
-- The trestle hermit changes with the clock: trade by daylight, hunt by
-- night. His calls use a real nearby fellow's name when one is available.

local SC = LivingFellows
SC.OddballGoatman = SC.OddballGoatman or {}
local Goatman = SC.OddballGoatman
local ID = "trestle_goatman"

local function U() return SC.GameplayUtil end
local function story(group) return SC.OddballKit.story(group, ID, "hermit") end
local function actorFor(group) return SC.OddballKit.actor(group) end
local function night()
    local clock = type(getGameTime) == "function" and getGameTime() or nil
    local raw = clock and select(1, U().call(clock, "getTimeOfDay"))
    local hour = tonumber(raw)
    return hour ~= nil and (hour >= 19 or hour < 5)
end
local function near(group, player) return SC.OddballKit.seenWithin(actorFor(group), player, 10) end
local function itemFor(actor, kind) return SC.OddballKit.itemOfType(actor, kind, 140, 8) end
local function voiceToMimic(actor)
    for _, fellow in ipairs(SC.Registry and SC.Registry.living() or {}) do
        local record = SC.Registry.byId(U().idOf(fellow))
        if fellow ~= actor and record and record.recruited == true
            and U().distance(actor, fellow) <= 25 then
            local name = select(1, U().call(fellow, "getDisplayName"))
            if type(name) == "string" and name ~= "" then return name end
        end
    end
    return nil
end

function Goatman.onSpawn(group, actor)
    local value = story(group)
    if not value or not actor then return false, "goatman_unavailable" end
    local inventory = U().inventory(actor)
    if value.gearSeeded ~= true and inventory then
        local axe = itemFor(actor, "Base.Axe")
            or U().addItem(inventory, "Base.Axe")
        if axe then U().call(actor, "setPrimaryHandItem", axe)
            value.gearSeeded = true end
    end
    if value.stockSeeded ~= true and inventory then
        local bone = U().addItem(inventory, "Base.AnimalBone")
        local hide = U().addItem(inventory, "Base.DeerHide")
        if bone and hide then value.stockSeeded = true end
    end
    return true, "goatman_at_trestle"
end

function Goatman.pulse(group, player, current)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    local actor = actorFor(group)
    if not actor then return false, "goatman_unloaded" end
    if night() then
        if value.nightAggression ~= true and value.permanentHostile ~= true then
            value.nightAggression = true
            value.stage = "mimic_hunt"
            SC.Factions.forceStanding(group.id, "Hostile")
        end
        if player and U().distance(actor, player) <= 20
            and current >= (tonumber(value.nextCallAt) or 0) then
            value.nextCallAt = current + 65000
            local name = voiceToMimic(actor)
            SC.Oddballs.say(actor, name and
                (name .. "! Help! Over here! I can't move my leg!")
                or "Help! Over here! I can't move my leg!",
                { id = ID, beat = "lure" })
            SC.Oddballs.markMet(group, "direct")
        end
    elseif value.nightAggression == true and value.permanentHostile ~= true then
        value.nightAggression = false
        value.stage = "hermit"
        SC.Factions.forceStanding(group.id, "Wary")
        SC.Oddballs.say(actor, "They used to come out on dares. Now nobody comes at all.",
            { id = ID, beat = "dusk" })
    elseif near(group, player) and value.greeted ~= true then
        value.greeted = true
        SC.Oddballs.markMet(group, "direct")
        SC.Oddballs.say(actor, "By daylight I'm just a man with too many bones. Don't come by after dark.",
            { id = ID, beat = "daylight" })
    end
    return true, value.stage
end

function Goatman.intentFor(actor, player, snapshot, group)
    local value = story(group)
    if not value then return nil end
    if group.standing == "Hostile" then
        return { mode = "hostile", priority = 110 }
    end
    local threats = type(snapshot) == "table"
        and (tonumber(snapshot.threatCount) or #(snapshot.threats or {})) or 0
    if threats > 0 then return { mode = "zombie_defense", priority = 18 } end
    if value.site and value.site.haunt then
        return { mode = "goatman_watch_tracks", priority = 35 }
    end
    return { mode = "oddball_idle", priority = 28 }
end

function Goatman.update(actor, player, runtime, intent, group)
    if not intent or intent.mode ~= "goatman_watch_tracks" then
        return false, "goatman_idle"
    end
    local point = story(group).site.haunt
    local destination = U().gridSquare(point.x, point.y, point.z or 0)
    if not destination then return false, "trestle_unloaded" end
    if U().distance(actor, destination) <= 3 then
        return true, "watching_trestle"
    end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then
        return false, "trestle_navigation_unavailable"
    end
    return SC.Navigation.request(actor, destination, "walk", {
        action = "goatman_trestle_watch", arrivalDistance = 2.5 })
end

function Goatman.canRecruit() return false, "goatman_is_a_hermit" end

function Goatman.menuOptions(group, player)
    local value = story(group)
    if not value or night() or not near(group, player) then return {} end
    return {
        { id = "ask_tracks", label = "Ask about the trestle",
            enabled = true },
        { id = "trade_bones", label = "Trade beans for bones or hide",
            enabled = itemFor(player, "Base.TinnedBeans") ~= nil
                and (itemFor(actorFor(group), "Base.AnimalBone") ~= nil
                    or itemFor(actorFor(group), "Base.DeerHide") ~= nil) },
    }
end

function Goatman.action(group, action, player)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    if action == "hurt" then
        value.permanentHostile = true
        return SC.Factions.forceStanding(group.id, "Hostile")
    end
    if night() or not near(group, player) then
        return false, "trestle_trade_by_day_only"
    end
    local actor = actorFor(group)
    if action == "ask_tracks" then
        SC.Oddballs.say(actor, "They used to dare each other onto the rails. Tracks hold a voice a long way.",
            { id = ID, beat = "tracks" })
        return true, "trestle_tale_told"
    end
    if action ~= "trade_bones" then return false, "goatman_choice_unavailable" end
    local beans = itemFor(player, "Base.TinnedBeans")
    local goods = itemFor(actor, "Base.AnimalBone")
        or itemFor(actor, "Base.DeerHide")
    local source = beans and select(1, U().call(beans, "getContainer"))
    local goodsSource = goods and select(1,
        U().call(goods, "getContainer"))
    local playerInventory, hermitInventory = U().inventory(player),
        U().inventory(actor)
    if not source or not goodsSource or not playerInventory
        or not hermitInventory then return false, "trestle_goods_missing" end
    if not U().transferItemVerified(source, hermitInventory, beans) then
        return false, "trestle_payment_failed"
    end
    if not U().transferItemVerified(goodsSource, playerInventory, goods) then
        U().transferItemVerified(hermitInventory, source, beans)
        return false, "trestle_goods_transfer_failed"
    end
    SC.Oddballs.say(actor, "Bones and hide for beans. Not a bad daylight bargain.",
        { id = ID, beat = "trade" })
    return true, "finite_trestle_trade"
end

function Goatman.configureResident(context, tools)
    local site, spawn = context.site, context.spawn
    local player = context.player
    local allowSeen = context.allowSeen
    local woods
    for radius = 8, 24, 4 do
        for angle = 0, 15 do
            local theta = angle * math.pi / 8
            local candidate = U().gridSquare(
                math.floor(spawn.x + math.cos(theta) * radius),
                math.floor(spawn.y + math.sin(theta) * radius), 0)
            if candidate and tools.roomName(candidate) == nil
                and (tools.candidateUnseen(candidate, player, allowSeen)
                    or select(1, U().call(candidate, "getTree"))) then
                local floor = select(1, U().call(candidate, "getFloor"))
                local sprite = floor and select(1,
                    U().call(floor, "getSprite"))
                local texture = sprite and select(1,
                    U().call(sprite, "getName")) or ""
                if tools.candidateUnseen(candidate, player, allowSeen)
                    and type(texture) == "string"
                    and string.find(string.lower(texture), "rail", 1, true) then
                    site.haunt = tools.point(candidate)
                    site.hauntKind = "rail"
                    break
                end
                if not woods and select(1,
                    U().call(candidate, "getTree")) then
                    for _, offset in ipairs({ { 1, 0 }, { -1, 0 },
                        { 0, 1 }, { 0, -1 } }) do
                        local adjacent = U().gridSquare(
                            math.floor(spawn.x + math.cos(theta) * radius)
                                + offset[1],
                            math.floor(spawn.y + math.sin(theta) * radius)
                                + offset[2], 0)
                        if adjacent and tools.candidateUnseen(adjacent,
                            player, allowSeen) then
                            woods = tools.point(adjacent); break
                        end
                    end
                end
            end
        end
        if site.haunt then break end
    end
    site.haunt = site.haunt or woods
    site.hauntKind = site.hauntKind or "woods"
    if not site.haunt then return nil end
    return site
end

return Goatman
