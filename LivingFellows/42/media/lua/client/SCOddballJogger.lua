-- SPDX-License-Identifier: MIT
-- Denny Ruckle went out for his morning run in July and never stopped. He is
-- very fit, never looks for a fight, sprints from every zombie and hides where he can.
-- Zombies chase him as always: he only gets out of their sight.

local SC = LivingFellows
SC.OddballJogger = SC.OddballJogger or {}
local Jogger = SC.OddballJogger
local ID = "jogger_denny_ruckle"
local BOTTLE = "Base.WaterBottle"
local FIT = { { id = "Fitness", level = 10 }, { id = "Sprinting", level = 10 } }
local GIFTS = { "Base.Whistle", "Base.GranolaBar" }
-- He starts to run early, and comes out again when it has been quiet a while.
local AFRAID, CAUGHT, CALM_MS = 14, 6, 30000
local GIVE_UP_MS, LAP_MS = 9000, 20000
-- Standing still this long on the way means: no way through, take another.
local STUCK_MS, LAP_STUCK_MS = 1600, 3500
-- Two bottles of water make a friend. A blow frightens him for a whole day.
local FRIEND_WATER, SCARED_HOURS = 2, 24

-- Where each one runs or hides. Only for this session: after a load he looks
-- around and decides again.
local running = setmetatable({}, { __mode = "k" })

local LINES = {
    greet = { "Hold on. Let me just stop my watch. Okay. Hi.",
        "Morning! Is it still morning?",
        "You walk? On purpose?" },
    flee = { "Nope.", "Oh no. No, no, no.", "Not today. Bye.", "On your left!" },
    hurt = { "Ow! What was that for?", "Hey! I didn't do anything!" },
    away = { "Stay away from me!", "I'm faster than you. Don't try it." },
    hide = { "Shh. I'm not here.", "If anybody asks, I went north.", "Don't look at me. They'll look at me." },
    out = { "Are they gone? I counted to a hundred. Twice.", "Okay. That was good interval training.",
        "My leg's asleep. Best hide all week, though." },
    thirsty = { "You wouldn't have a bottle of water, would you?", "I've been licking dew off mailboxes." },
    first = { "Oh, that's good. Here, have my whistle. I can't blow it anyway. They come.",
        "You're a good person. Take the whistle. It only ever gets me in trouble." },
    second = { "Two bottles. Nobody's done that. Here, have one of my bars. I'm sick of them by noon." },
    home = { "Karen had pancakes on when I left. I said forty minutes. I ran past the house last week. I didn't stop." },
    nothing = { "All quiet where I've been. I don't trust it." },
}

local function U() return SC.GameplayUtil end
local function story(group) return SC.OddballKit.story(group, ID, "running") end
local function actorFor(group) return SC.OddballKit.livingActor(group) end

local function say(actor, value, pool)
    value.lines = type(value.lines) == "table" and value.lines or {}
    return SC.Oddballs.say(actor, SC.OddballKit.nextLine(LINES[pool], value, pool), { id = ID, beat = pool })
end

-- Somebody he can't trust right now: he runs from them, and never hits back.
local function scared(value, group)
    if group.standing == "Hostile" then return true end
    local now = SC.OddballKit.ageHours()
    return value.scaredUntil ~= nil and now ~= nil and now < value.scaredUntil
end

local function bottleOf(player)
    return SC.OddballKit.itemWhere(player, function(kind) return kind == BOTTLE end, 160, 8)
end

-- Nobody is fitter. Only the first time: after that his save remembers it.
function Jogger.onSpawn(group, actor)
    local value = story(group)
    if not value or not actor then return false, "jogger_unavailable" end
    if value.fit == true then return true, "jogger_ready" end
    local fit, reason = SC.Persistence.applySkills(actor, FIT)
    if fit ~= true then return false, reason or "jogger_skills_unavailable" end
    value.fit = true
    return true, "jogger_ready"
end

function Jogger.pulse(group, player, current)
    local value, actor = story(group), actorFor(group)
    if not value then return false, "wrong_oddball" end
    local state = actor and running[actor]
    if scared(value, group) then return true, value.stage end
    if value.greeted ~= true and not (state and state.fleeing) and SC.OddballKit.seenWithin(actor, player, 7) then
        value.greeted, value.askAt = true, (tonumber(current) or U().nowMs()) + 6000
        SC.Oddballs.markMet(group, "direct")
        say(actor, value, "greet")
    elseif value.askAt and not (state and state.fleeing) and (tonumber(current) or U().nowMs()) >= value.askAt then
        value.askAt = nil
        if (tonumber(value.water) or 0) == 0 and SC.OddballKit.seenWithin(actor, player, 7) then say(actor, value, "thirsty") end
    end
    return true, value.stage
end

function Jogger.avoidsZombieCombat() return true end

function Jogger.canRecruit(group)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    if scared(value, group) then return false, "jogger_scared" end
    if (tonumber(value.water) or 0) < FRIEND_WATER then return false, "jogger_needs_water" end
    return true
end

-- Zombies near enough to matter, and the nearest of them.
local function danger(actor, snapshot)
    local list, nearest, closest = {}, nil, math.huge
    for _, threat in ipairs(type(snapshot) == "table" and snapshot.threats or {}) do
        local zombie = type(threat) == "table" and threat.actor
        local range = zombie and U().distance(actor, zombie) or math.huge
        if range <= AFRAID then
            list[#list + 1] = zombie
            if range < closest then nearest, closest = zombie, range end
        end
    end
    return list, nearest, closest
end

function Jogger.intentFor(actor, player, snapshot, group)
    local value = story(group)
    if not value then return nil end
    local list, nearest, closest = danger(actor, snapshot)
    local zombie, zombies, fromPlayer = nearest, #list, false
    -- The player who hurt him counts like a zombie, as long as he knows where they are.
    if player and scared(value, group) then
        local range = U().distance(actor, player)
        if range <= CAUGHT or range <= AFRAID and U().canSee(actor, player) == true then
            list[#list + 1] = player
            if range < closest then nearest, closest, fromPlayer = player, range, true end
        end
    end
    local state = running[actor]
    if nearest then
        return { mode = "jogger_flee", priority = 82, target = nearest, closest = closest, threats = list,
            zombie = zombie, zombies = zombies, fromPlayer = fromPlayer }
    end
    if state and state.fleeing then return { mode = "jogger_hide", priority = 82 } end
    return { mode = "jogger_lap", priority = 40 }
end

-- Does the straight way from (x, y) to (tx, ty) go within two metres of them?
local function passes(x, y, tx, ty, zx, zy)
    local wayX, wayY = tx - x, ty - y
    local share = ((zx - x) * wayX + (zy - y) * wayY) / math.max(1, wayX * wayX + wayY * wayY)
    share = math.max(0, math.min(1, share))
    return (x + wayX * share - zx) ^ 2 + (y + wayY * share - zy) ^ 2 < 4
end

-- A spot to hide: away from every zombie, better inside another room than
-- theirs, better with a wall behind him.
local function hidingSpot(actor, threats, tried)
    local x, y, z = U().position(actor)
    if not x then return nil end
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    local rooms, best, bestScore = {}, nil, -math.huge
    for _, zombie in ipairs(threats) do
        local room = select(1, U().call(U().squareOf(zombie), "getRoom"))
        if room then rooms[room] = true end
    end
    for radius = 6, 14, 2 do
        for step = 0, 15 do
            local angle = step * math.pi / 8
            local sx, sy = x + math.floor(math.cos(angle) * radius + 0.5), y + math.floor(math.sin(angle) * radius + 0.5)
            local square = U().gridSquare(sx, sy, z)
            local room = square and select(1, U().call(square, "getRoom"))
            if square and not tried[sx .. "," .. sy] and not (room and tried[room]) and U().isSquareFree(square) then
                local score = -radius * 0.3
                if room and not rooms[room] then score = score + 12 end
                score = score + (SC.Idle and SC.Idle.place(square, false) or 0) * 0.5
                for index = 1, math.min(#threats, 6) do
                    local zx, zy = U().position(threats[index])
                    local gap = zx and math.sqrt((sx - zx) ^ 2 + (sy - zy) ^ 2) or 0
                    score = score + math.min(gap, 16) * 0.8
                    if gap < CAUGHT + 1 then score = score - 20 end
                    if zx and passes(x, y, sx, sy, zx, zy) then score = score - 25 end
                end
                if score > bestScore then best, bestScore = square, score end
            end
        end
    end
    return best
end

-- Has he stood on the same half metre for that long?
local function stuck(actor, state, current, limit)
    local x, y = U().position(actor)
    if not x then return false end
    if not state.fromX or (x - state.fromX) ^ 2 + (y - state.fromY) ^ 2 > 0.25 then
        state.fromX, state.fromY, state.fromAt = x, y, current
    end
    return current - state.fromAt >= limit
end

local function go(actor, square, sprint)
    if not square or not SC.Navigation or type(SC.Navigation.request) ~= "function" then return false, "jogger_no_route" end
    -- On the game's own route the animation sets the pace, more than twice as
    -- fast as our small steps.
    -- continuousApproach: he never raises a weapon at a blind corner, which
    -- would slow him to a walk.
    return SC.Navigation.request(actor, square, "run", { action = "faction_jogger", sprint = sprint,
        engineRoute = true, continuousApproach = true, arrivalDistance = 1 })
end

local function flee(actor, value, intent, current)
    local state = running[actor]
    if not state or not state.fleeing then
        state = { fleeing = true, tried = {} }
        running[actor] = state
        say(actor, value, intent.fromPlayer and "away" or "flee")
    end
    state.quietSince = nil
    -- What he tells later is what he really saw.
    if intent.zombie then
        local zx, zy = U().position(intent.zombie)
        if zx then value.sawX, value.sawY, value.sawCount = math.floor(zx), math.floor(zy), intent.zombies end
    end
    local there = state.spot and U().distance(actor, state.spot) <= 1.5
    if there and intent.closest > CAUGHT then
        if state.hidden ~= true then
            state.hidden = true
            say(actor, value, "hide")
        end
        return true, "jogger_hidden"
    end
    local blocked = state.spot and not there
        and (state.refused or stuck(actor, state, current, STUCK_MS) or current - state.since > GIVE_UP_MS)
    if not state.spot or there or blocked then
        if state.spot then
            local sx, sy = U().position(state.spot)
            if sx then state.tried[math.floor(sx) .. "," .. math.floor(sy)] = true end
            -- No way into that room: none of its other squares either.
            local room = blocked and select(1, U().call(state.spot, "getRoom"))
            if room then state.tried[room] = true end
        end
        state.hidden, state.refused, state.fromX = nil, nil, nil
        state.spot, state.since = hidingSpot(actor, intent.threats, state.tried), current
        if not state.spot then state.tried = {} end
        stuck(actor, state, current, STUCK_MS) -- the clock starts now
    end
    local accepted, reason = go(actor, state.spot, true)
    state.refused = state.spot ~= nil and accepted ~= true and reason ~= "arrived" or nil
    return true, "jogger_runs"
end

local function wait(actor, value, current)
    local state = running[actor]
    if not state or not state.fleeing then return false, "jogger_calm" end
    state.quietSince = state.quietSince or current
    if current - state.quietSince >= CALM_MS then
        running[actor] = { lapAt = current + 4000 }
        say(actor, value, "out")
        return true, "jogger_comes_out"
    end
    if state.spot and U().distance(actor, state.spot) > 1.5 then go(actor, state.spot, true) end
    return true, "jogger_hidden"
end

-- Laps around the place where he was first seen, or where he ended up since.
local function lap(actor, player, value, current)
    local x, y, z = U().position(actor)
    if not x then return false, "jogger_idle" end
    if not value.homeX or (x - value.homeX) ^ 2 + (y - value.homeY) ^ 2 > 3600 then
        value.homeX, value.homeY = math.floor(x), math.floor(y)
    end
    local state = running[actor] or { lapAt = current + 6000 }
    running[actor] = state
    -- He really stops for someone who comes up to him, and stays until they go.
    if player and U().distance(actor, player) <= (state.talking and 8 or 5) then
        if state.lap then
            SC.Navigation.cancel(actor, "jogger_talks")
            U().stop(actor)
        end
        state.talking, state.lap, state.lapAt = true, nil, current + 2000
        return false, "jogger_talks"
    end
    state.talking = nil
    if state.lap then
        if U().distance(actor, state.lap) <= 2 or current - state.lapFrom > LAP_MS
            or stuck(actor, state, current, LAP_STUCK_MS) then
            state.lap, state.lapAt, state.fromX = nil, current + 3000, nil
        else
            go(actor, state.lap, false)
            return true, "jogger_laps"
        end
    end
    if current < (state.lapAt or 0) then return false, "jogger_idle" end
    state.corner = (state.corner or 0) % 8 + 1
    local angle = state.corner * math.pi / 4
    local square = U().gridSquare(value.homeX + math.floor(math.cos(angle) * 11), value.homeY + math.floor(math.sin(angle) * 11), math.floor(z or 0))
    if square and U().isSquareFree(square) and select(1, U().call(square, "getRoom")) == nil then
        state.lap, state.lapFrom, state.fromX = square, current, nil
        go(actor, square, false)
        return true, "jogger_laps"
    end
    state.lapAt = current + 500
    return false, "jogger_idle"
end

function Jogger.update(actor, player, _, intent, group)
    local value, current = story(group), U().nowMs()
    if not value or not intent then return false, "jogger_idle" end
    if intent.mode == "jogger_flee" then return flee(actor, value, intent, current) end
    if intent.mode == "jogger_hide" then return wait(actor, value, current) end
    if intent.mode == "jogger_lap" then return lap(actor, player, value, current) end
    return false, "jogger_idle"
end

local function news(value, player)
    local x, y = U().position(player)
    if not value.sawX or not x then return nil end
    local dx, dy = value.sawX - x, value.sawY - y
    local away = math.sqrt(dx * dx + dy * dy)
    local way = math.abs(dx) > math.abs(dy) and (dx > 0 and "east" or "west") or (dy > 0 and "south" or "north")
    local many = value.sawCount == 1 and "One of them" or value.sawCount < 5 and "A few of them" or "A whole crowd"
    if away < 10 then return many .. ", right here. I nearly ran right into them." end
    return string.format("%s, about %d metres %s of here. I didn't wave.", many, math.floor(away / 10 + 0.5) * 10, way)
end

function Jogger.menuOptions(group, player)
    local value, actor = story(group), actorFor(group)
    if not value or scared(value, group) or not SC.OddballKit.seenWithin(actor, player, 7) then return {} end
    local options = { { id = "ask_news", label = "Ask what he's seen", enabled = true } }
    if (tonumber(value.water) or 0) < FRIEND_WATER then
        local has = bottleOf(player) ~= nil
        options[#options + 1] = { id = "give_water", label = "Give him a bottle of water", enabled = has,
            detail = not has and "You need a water bottle." or nil }
        return options
    end
    if value.toldHome ~= true then
        options[#options + 1] = { id = "ask_home", label = "Ask why he still runs", enabled = true }
    end
    local joining = SC.FactionRecruitment and SC.FactionRecruitment.summary(group.id)
    if joining and joining.status == "trial" then
        options[#options + 1] = { id = "recruitment_decide", label = "Ask Denny for his answer",
            enabled = joining.canDecide == true }
    else
        options[#options + 1] = { id = "recruit", label = "Ask Denny to run with you", enabled = true }
    end
    return options
end

-- He comes along on a trial first, like everybody else.
local function join(group, player)
    local allowed, reason = Jogger.canRecruit(group)
    local recruitment = SC.FactionRecruitment
    if not allowed then return false, reason end
    if not recruitment then return false, "recruitment_unavailable" end
    local summary = recruitment.summary(group.id)
    if not summary or summary.status ~= "candidate" then
        local asked, refusal = recruitment.ask(group.id, player, false)
        if not asked then return false, refusal end
    end
    return recruitment.startTrial(group.id, player, false)
end

-- No revenge: he is off, and for a day nobody talks to him. Hit on a trial
-- run, he ends it on the spot.
local function hurt(group, value, actor, player)
    value.scaredUntil = (SC.OddballKit.ageHours() or 0) + SCARED_HOURS
    if actor then
        say(actor, value, "hurt")
        -- He would finish bandaging the very person who just hit him.
        if SC.Medical and SC.Medical.cancel then SC.Medical.cancel(actor, "player_hit", true) end
    end
    local recruitment = SC.FactionRecruitment
    local summary = recruitment and recruitment.summary(group.id)
    if summary and summary.status == "trial" then recruitment.decide(group.id, player, "return") end
    return true, "jogger_scared"
end

function Jogger.action(group, action, player)
    local value, actor = story(group), actorFor(group)
    if not value then return false, "wrong_oddball" end
    if action == "hurt" then return hurt(group, value, actor, player) end
    if scared(value, group) then return false, "jogger_scared" end
    if not SC.OddballKit.seenWithin(actor, player, 7) then return false, "jogger_too_far" end
    if action == "ask_news" then
        local line = news(value, player)
        if line then SC.Oddballs.say(actor, line, { id = ID, beat = "news" }) else say(actor, value, "nothing") end
        return true, "jogger_news"
    end
    if action == "recruit" then return join(group, player) end
    if action == "recruitment_decide" and SC.FactionRecruitment then
        return SC.FactionRecruitment.decide(group.id, player)
    end
    if action == "ask_home" and (tonumber(value.water) or 0) >= FRIEND_WATER then
        value.toldHome = true
        say(actor, value, "home")
        return true, "jogger_home"
    end
    if action ~= "give_water" or (tonumber(value.water) or 0) >= FRIEND_WATER then return false, "jogger_no_such_choice" end
    local bottle, inventory = bottleOf(player), U().inventory(actor)
    local source = bottle and select(1, U().call(bottle, "getContainer"))
    if not bottle or not source or not inventory
        or U().transferItemVerified(source, inventory, bottle) ~= true then return false, "jogger_water_not_given" end
    value.water = (tonumber(value.water) or 0) + 1
    -- The thank-you. He may have lost it: then the thanks are all there is.
    local gift = SC.OddballKit.itemOfType(actor, GIFTS[value.water], 160, 8)
    local from = gift and select(1, U().call(gift, "getContainer"))
    if gift and from then U().transferItemVerified(from, U().inventory(player), gift) end
    say(actor, value, value.water == 1 and "first" or "second")
    return true, "jogger_water_given"
end

return Jogger
