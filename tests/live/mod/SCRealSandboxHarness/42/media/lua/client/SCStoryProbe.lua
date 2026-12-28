-- SPDX-License-Identifier: MIT
-- Disposable camp clone. API 1.0 scenes, lines and memories (0.27.485) in the
-- real game, used as a story add-on would. stage: brings two companions
-- together, adds a stranger, plays a scene and measures who faces whom, ends
-- six more scenes (stopped, player away, an order, a group order, a zombie, the
-- player's own Talk), asks for one in the middle of a walk, tries add-on orders
-- in the middle of one, plays one with an escorted stranger and one alone 18 m
-- away through a pause, gives a companion memories and saves during a scene.
-- resume loads that clone: the scene is gone, the memories are not.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local FIRST, SECOND = "You came back for me at the bridge.", "You gave me your last tin of beans."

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

local mode = configured("story_mode")
local lf, saved, why, rival
local spoken, thoughts, emotes, order = {}, {}, {}, {}
if mode == "stage" or mode == "resume" then
    local SC = LivingFellows
    lf, why = SC.API.addon({ id = "live.story", name = "Story probe", version = "1", api = "1.0" })
    if lf then
        rival = SC.API.addon({ id = "live.rival", name = "Story probe rival", version = "1", api = "1.0" })
        saved, why = lf.save.data({ first = "", second = "", handle = "" })
        lf.events.on("scene.finished", function(data) order[#order + 1] = "event " .. data.outcome end)
        -- Pass-through observers: what was really said, thought and played.
        local say, think, emote = SC.GameplayUtil.say, SC.AddonPlayer.sceneThought, SC.Relationship.playEmote
        SC.GameplayUtil.say = function(actor, line, ...)
            local accepted, second = say(actor, line, ...)
            if accepted then spoken[#spoken + 1] = { actor = actor, line = line, at = SC.GameplayUtil.nowMs() } end
            return accepted, second
        end
        SC.AddonPlayer.sceneThought = function(owner, line)
            local accepted, second = think(owner, line)
            if accepted then thoughts[#thoughts + 1] = second end
            return accepted, second
        end
        SC.Relationship.playEmote = function(actor, name, ...)
            local accepted, second = emote(actor, name, ...)
            emotes[#emotes + 1] = name .. " " .. tostring(accepted)
            return accepted, second
        end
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

local function place(player, square)
    local x, y, z = square:getX() + 0.5, square:getY() + 0.5, square:getZ()
    player:setX(x); player:setY(y); player:setZ(z)
    player:setNextX(x); player:setNextY(y)
    player:setLastX(x); player:setLastY(y); player:setLastZ(z)
    player:setCurrentSquareFromPosition()
    player:setSquare(player:getCurrentSquare())
    player:setMovingSquare(player:getCurrentSquare())
end

-- Free squares around someone with nothing between, nearest first.
local function clearSquares(U, actor, nearest, farthest)
    local from, found = U.squareOf(actor), {}
    local x, y, z = from:getX(), from:getY(), from:getZ()
    for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
        local previous = from
        for distance = 1, farthest do
            local square = getCell():getGridSquare(x + step[1] * distance, y + step[2] * distance, z)
            if not square or not U.isSquareFree(square) or U.edgeBlocked(previous, square) then break end
            if distance >= nearest then found[#found + 1] = { square = square, distance = distance } end
            previous = square
        end
    end
    table.sort(found, function(a, b) return a.distance < b.distance end)
    return found
end

-- A free square this far off that they can walk to, also round a corner.
local function walkableSquare(SC, actor, nearest, farthest)
    local U, from = SC.GameplayUtil, SC.GameplayUtil.squareOf(actor)
    for distance = farthest, nearest, -1 do
        for turn = 0, 15 do
            local angle = turn * math.pi / 8
            local square = getCell():getGridSquare(from:getX() + math.floor(distance * math.cos(angle) + 0.5),
                from:getY() + math.floor(distance * math.sin(angle) + 0.5), from:getZ())
            if square and U.isSquareFree(square) then
                local path = SC.Navigation.findPath(from, square, { nodeBudget = 256, reachabilityOnly = true })
                if type(path) == "table" and #path > 1 then return square end
            end
        end
    end
end

-- 1 looks straight at the target, -1 straight away.
local function facing(actor, target)
    local dx, dy = target:getX() - actor:getX(), target:getY() - actor:getY()
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 0.05 then return 1 end
    return (actor:getForwardDirectionX() * dx + actor:getForwardDirectionY() * dy) / length
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U, player = LivingFellows, LivingFellows.GameplayUtil, H.player
    H.storyState = H.storyState or {}
    local s = H.storyState
    local function age() return current - H.phaseStartedAt end
    local function note(what, detail) print("SC_REAL_SANDBOX|NOTE|story_" .. what .. "|" .. tostring(detail)) end
    local function removeZombie()
        if s.zombie then pcall(function() s.zombie:removeFromWorld(); s.zombie:removeFromSquare() end) end
        s.zombie = nil
    end
    local function finish()
        removeZombie()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "story_" .. what, tostring(detail))
        finish()
    end
    local function actorOf(id)
        local record = SC.Registry.byId(id)
        return record and record.actor
    end
    local function say(who, line) return { who = who, say = line } end
    local function describe(ending)
        return ending and tostring(ending.outcome) .. "/" .. tostring(ending.reason) .. " after beat "
            .. tostring(ending.beat) or "no ending"
    end
    -- A two-person scene that lasts long enough to be interrupted.
    local function longScene()
        s.ending, order, s.linesBefore = nil, {}, #spoken
        local handle, reason = lf.people.playScene({ people = { anna = s.a, ben = s.b }, beats = {
            say("anna", "Did you hear that?"), { wait = 20 }, say("ben", "This line must never be said."),
        } }, function(data)
            s.ending = data
            order[#order + 1] = "callback " .. tostring(lf.people.sceneStatus(data.handle))
        end)
        s.handle = handle
        return handle, reason
    end
    -- Danger and work pass; a scene that is refused for them is tried again.
    local function started(what)
        if s.handle then return true end
        local handle, reason = longScene()
        if handle then return true end
        if age() > 60000 then fail(what, "playScene refused: " .. tostring(reason)) end
        return false
    end
    local function beatPlayed() return select(3, lf.people.sceneStatus(s.handle)) == 1 end
    local function neverSaid()
        for index = s.linesBefore + 1, #spoken do
            if spoken[index].line == "This line must never be said." then return false end
        end
        return true
    end
    local function memories(id)
        local found = {}
        for _, memory in ipairs(SC.Commands.peek(actorOf(id)).memories or {}) do
            if memory.source == "live.story" then found[memory.text] = memory end
        end
        return found
    end
    -- What everyone is doing, twice a second, for reading a failure afterwards.
    local function trace()
        if current < (s.tracedAt or 0) then return end
        s.tracedAt = current + 500
        for _, name in ipairs({ "a", "b", "c" }) do
            local actor = s[name] and actorOf(s[name])
            if actor then
                local decision, token = SC.Decision.peek(actor) or {}, SC.ActionSupervisor.current(actor)
                local talk = SC.Positioning.activeConversation(actor)
                local senses = SC.Senses.cached(actor, SC.Registry.byId(s[name]).runtime) or {}
                local commands = SC.Commands.peek(actor) or {}
                note("trace", string.format("%s beat %s at %.1f,%.1f moving %s intent %s owner %s order %s hold %s threats %s zombie %s",
                    name, tostring(s.handle and select(3, lf.people.sceneStatus(s.handle))), actor:getX(), actor:getY(),
                    tostring(actor:isMoving()), tostring(decision.intent), token and tostring(token.owner) or "none",
                    tostring(commands.order), talk and tostring(talk.action) or "none", tostring(senses.threatCount),
                    s.zombie and string.format("%.1f m, seen %s", U.distance(actor, s.zombie), tostring(U.canSee(actor, s.zombie))) or "none"))
            end
        end
    end
    local function go(name)
        s.handle = nil
        setPhase("story_" .. name, current)
    end

    if H.phase == "story_load" then
        if not lf or not saved then return fail("load", why) end
        if not s.loadAt then
            disableArrivals(SC)
            s.ghost, s.god, s.loadAt = player:isGhostMode(), player:isGodMod(), current
            player:setGhostMode(true)
            player:setGodMod(true)
            player:getInventory():clear()
            getGameTime():setTimeOfDay(12)
            return
        end
        if age() < 8000 then return end
        if mode == "resume" then
            s.a, s.b = saved.first, saved.second
            if not actorOf(s.a) then
                if age() > 40000 then fail("resume_person", "the companion did not come back: " .. tostring(s.a)) end
                return
            end
            local outcome, reason = lf.people.sceneStatus(saved.handle)
            check("story_scene_not_saved", saved.handle ~= "" and outcome == nil and reason == "scene_not_found",
                saved.handle .. " reads " .. tostring(outcome) .. "/" .. tostring(reason))
            local kept = memories(s.a)
            check("story_memories_saved", kept[FIRST] and not kept[FIRST].told and kept[SECOND] and kept[SECOND].told == true,
                "told " .. tostring(kept[SECOND] and kept[SECOND].told) .. ", untold "
                    .. tostring(kept[FIRST] and not kept[FIRST].told))
            local handle, refused = lf.people.playScene({ people = { anna = s.a }, beats = { { wait = 1 } } })
            check("story_new_handle", handle ~= saved.handle, tostring(handle or refused))
            if handle then lf.people.stopScene(handle) end
            s.want = FIRST
            return go("ask")
        end
        local people = {}
        for _, record in ipairs(SC.Registry.records()) do
            local actor = record.actor
            if record.recruited and actor and not actor:isDead() and not actor:getVehicle() and not U.isSleeping(actor)
                and U.sameFloor(actor, player) and U.distance(actor, player) < 40 then
                people[#people + 1] = { id = record.id, away = U.distance(actor, player) }
            end
        end
        table.sort(people, function(a, b) return a.away < b.away end)
        for index, first in ipairs(people) do
            local near = clearSquares(U, actorOf(first.id), 2, 4)
            if #near >= 3 and people[index == 1 and 2 or 1] then
                s.a, s.b, s.near = first.id, people[index == 1 and 2 or 1].id, near
                break
            end
        end
        if not s.a then return fail("people", #people .. " companions, none with room around them") end
        lf.companions.order(s.a, "stay")
        lf.companions.order(s.b, "stay")
        place(player, s.near[#s.near].square)
        return go("gather")
    end

    -- As an author would: walk the second companion over, then bring a stranger.
    if H.phase == "story_gather" then
        if not s.move then
            local spot = s.near[1].square
            s.move, s.moveWhy = lf.companions.moveTo(s.b, { x = spot:getX(), y = spot:getY(), z = spot:getZ() })
            if not s.move and age() > 30000 then fail("gather", "moveTo refused: " .. tostring(s.moveWhy)) end
            return
        end
        local moved, stopped = lf.companions.moveStatus(s.move)
        if moved == "pending" then return end
        if not s.spawn then
            note("gather", tostring(moved) .. "/" .. tostring(stopped) .. ", apart "
                .. string.format("%.1f m", U.distance(actorOf(s.a), actorOf(s.b)) or -1))
            -- An arrival is picky about its square: try the free ones around all three.
            local spots, tried = {}, 0
            for _, actor in ipairs({ actorOf(s.a), actorOf(s.b), player }) do
                for _, row in ipairs(clearSquares(U, actor, 2, 7)) do spots[#spots + 1] = row.square end
            end
            for _, spot in ipairs(spots) do
                if not s.spawn and U.distance(actorOf(s.a), spot) < 9 then
                    tried = tried + 1
                    s.spawn, s.spawnWhy = lf.people.spawn({ how = "appear", recruited = false, key = "visitor",
                        at = { x = spot:getX(), y = spot:getY(), z = spot:getZ() },
                        identity = { gender = "male", forename = "Carl", surname = "Dunn" }, stayGameHours = 24 })
                end
            end
            note("stranger", tostring(s.spawn or s.spawnWhy) .. " after " .. tried .. " squares")
            if not s.spawn then return fail("stranger", s.spawnWhy) end
            return
        end
        local state, value = lf.people.spawnStatus(s.spawn)
        if state == "pending" and age() < 120000 then return end
        if state ~= "spawned" then return fail("stranger", tostring(state) .. "/" .. tostring(value)) end
        s.c = value
        return go("scene")
    end

    if H.phase == "story_scene" then
        if not s.handle then
            if age() < 3000 then return end
            order, s.ending, s.linesBefore, s.beats, s.samples = {}, nil, #spoken, {}, {}
            local reason
            s.handle, reason = lf.people.playScene({ people = { anna = s.a, ben = s.b, carl = s.c }, beats = {
                say("anna", "You left the gate open."),
                { who = "ben", say = "I closed it. I always close it.", emote = "shrug" },
                { wait = 2 },
                { think = "They've been at this all week." },
                say("carl", "Then somebody's been out there."),
                { who = "anna", emote = "no" },
            } }, function(data)
                s.ending = data
                order[#order + 1] = "callback " .. tostring(lf.people.sceneStatus(data.handle))
            end)
            if not s.handle then
                if age() > 60000 then fail("scene", "playScene refused: " .. tostring(reason)) end
                return
            end
            s.at, s.orders, s.doing = {}, {}, {}
            for _, id in ipairs({ s.a, s.b, s.c }) do
                local actor = actorOf(id)
                s.at[id] = { x = actor:getX(), y = actor:getY() }
                s.orders[id] = SC.Commands.peek(actor) and SC.Commands.peek(actor).order
            end
            check("story_starts_later", #spoken == s.linesBefore, "no line inside playScene")
            return
        end
        if not s.ending then trace() end
        local _, _, beat = lf.people.sceneStatus(s.handle)
        if beat and beat > 0 and not s.beats[beat] then s.beats[beat] = current end
        -- Who looks at whom shortly after each line, and again just before the next.
        -- Someone in a tight room may be stepping aside for a passer-by.
        local aside = false
        for _, id in ipairs({ s.a, s.b, s.c }) do
            local decision = SC.Decision.peek(actorOf(id)) or {}
            local doing = decision.currentKey == "crowd_yield" and "crowd_yield" or tostring(decision.current)
            if doing == "crowd_yield" then aside, s.asideAt = true, current end
            -- What someone last decided stands until their next turn, so the first second still shows the old work.
            if s.beats[1] and current - s.beats[1] >= 1000 and not s.ending then s.doing[doing] = (s.doing[doing] or 0) + 1 end
        end
        aside = aside or current - (s.asideAt or 0) < 1000
        local turns = { [1] = { s.a, s.b }, [2] = { s.b, s.a }, [5] = { s.c, s.b } }
        local turn = turns[beat]
        for _, delay in ipairs({ 1200, 2300 }) do
            local key = tostring(beat) .. ":" .. delay
            if turn and s.beats[beat] and current - s.beats[beat] >= delay and not s.samples[key] then
                local speaker, partner = actorOf(turn[1]), actorOf(turn[2])
                local row = { speaker = facing(speaker, partner), busy = SC.CompanionControl.busy(speaker), listeners = {}, aside = aside }
                for _, id in ipairs({ s.a, s.b, s.c }) do
                    if id ~= turn[1] then row.listeners[#row.listeners + 1] = facing(actorOf(id), speaker) end
                end
                s.samples[key] = row
            end
        end
        for _, picture in ipairs({ 2, 4 }) do
            if beat == picture and s.shot ~= picture and current - s.beats[beat] > 900 then
                s.shot = picture
                getCore():TakeFullScreenshot("lf-story-beat" .. picture .. ".png")
            end
        end
        if not s.ending and age() < 150000 then return end
        s.settled = s.settled or current
        if current - s.settled < 1500 then return end
        check("story_finished", s.ending and s.ending.outcome == "finished" and s.ending.beat == 6, describe(s.ending))
        local lines, wanted = {}, { "You left the gate open.", "I closed it. I always close it.",
            "Then somebody's been out there." }
        for index = s.linesBefore + 1, #spoken do
            local row = spoken[index]
            for _, id in ipairs({ s.a, s.b, s.c }) do
                if row.actor == actorOf(id) then lines[#lines + 1] = row.line end
            end
        end
        check("story_lines", table.concat(lines, "|") == table.concat(wanted, "|"), table.concat(lines, "|"))
        check("story_thought", thoughts[1] == "They've been at this all week.", tostring(thoughts[1]))
        check("story_emotes", emotes[1] == "shrug true" and emotes[2] == "no true", table.concat(emotes, ", "))
        local gaps, paced = {}, true
        for index = 2, 6 do
            local gap = (s.beats[index] or 0) - (s.beats[index - 1] or 0)
            gaps[#gaps + 1] = tostring(gap)
            if gap < 2400 or gap > 9500 then paced = false end
        end
        check("story_pace", paced, "ms between beats " .. table.concat(gaps, ", "))
        for _, key in ipairs({ "1:1200", "1:2300", "2:1200", "2:2300", "5:1200", "5:2300" }) do
            local row, looks = s.samples[key], {}
            local good = row ~= nil and (row.aside or row.speaker > 0.7)
            for _, value in ipairs(row and row.listeners or {}) do
                looks[#looks + 1] = string.format("%.2f", value)
                if value <= 0.7 and not row.aside then good = false end
            end
            check("story_facing_" .. string.gsub(key, ":", "_"), good, row and string.format(
                "speaker %.2f, listeners %s, busy %s, stepping aside %s", row.speaker, table.concat(looks, " "),
                tostring(row.busy), tostring(row.aside)) or "not sampled")
        end
        local kept, farthest, doing, stayed = true, 0, {}, true
        for id, from in pairs(s.at) do
            local actor = actorOf(id)
            local dx, dy = actor:getX() - from.x, actor:getY() - from.y
            farthest = math.max(farthest, math.sqrt(dx * dx + dy * dy))
            if s.orders[id] ~= (SC.Commands.peek(actor) and SC.Commands.peek(actor).order) then kept = false end
        end
        for kind, count in pairs(s.doing) do
            doing[#doing + 1] = kind .. " " .. count
            if kind ~= "conversation" and kind ~= "crowd_yield" then stayed = false end
        end
        check("story_everyone_stayed", stayed and kept and farthest < 4, string.format("%s, moved %.1f m, orders kept %s",
            table.concat(doing, ", "), farthest, tostring(kept)))
        check("story_order", table.concat(order, ", ") == "callback finished, event finished", table.concat(order, ", "))
        return go("stop")
    end

    if H.phase == "story_stop" then
        if not started("stop") then return end
        if not s.stopping then
            if not beatPlayed() then
                if s.ending or age() > 60000 then fail("stop", describe(s.ending)) end
                return
            end
            s.stopping = current
            local okay, reason = lf.people.stopScene(s.handle)
            order[#order + 1] = "returned " .. tostring(okay) .. " " .. tostring(reason)
            return
        end
        if current - s.stopping < 2000 then return end
        local all = table.concat(order, ", ")
        check("story_stop", s.ending and s.ending.reason == "scene_stopped" and s.ending.beat == 1
            and all == "callback interrupted, returned true nil, event interrupted" and neverSaid(), describe(s.ending) .. ": " .. all)
        return go("away")
    end

    if H.phase == "story_away" then
        if not started("away") then return end
        if not s.leftAt then
            if not beatPlayed() then
                if s.ending or age() > 60000 then fail("away", describe(s.ending)) end
                return
            end
            s.home = player:getCurrentSquare()
            local x, y, z = s.home:getX(), s.home:getY(), s.home:getZ()
            for _, step in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
                for distance = 38, 46 do
                    local square = getCell():getGridSquare(x + step[1] * distance, y + step[2] * distance, z)
                    if not s.far and square and U.isSquareFree(square) then s.far = square end
                end
            end
            if not s.far then return fail("away", "no loaded square 38 m away") end
            place(player, s.far)
            s.leftAt = current
            s.orderBefore = SC.Commands.peek(actorOf(s.a)).order
            return
        end
        if not s.ending and current - s.leftAt < 8000 then return end
        check("story_player_away", s.ending and s.ending.reason == "player_too_far" and s.ending.beat == 1 and neverSaid(),
            describe(s.ending) .. " after " .. (current - s.leftAt) .. " ms")
        place(player, s.home)
        s.orderSent, s.carried = nil, nil
        return go("order")
    end

    -- The player's own kind of order goes first: the scene ends and she obeys.
    -- The add-on then carries on from the next beat.
    if H.phase == "story_order" then
        if not s.orderSent then
            if age() < 3000 or not started("order") then return end
            if not beatPlayed() then
                if s.ending or age() > 60000 then fail("order", describe(s.ending)) end
                return
            end
            s.orderSent = current
            s.obeyed = { SC.Commands.issue(s.a, "follow", nil, player) }
            return
        end
        if not s.carried then
            if not s.ending and current - s.orderSent < 8000 then return end
            if not s.orderChecked then
                local order = SC.Commands.peek(actorOf(s.a)).order
                s.orderChecked = true
                check("story_order_ends_scene", s.ending and s.ending.reason == "order_changed" and s.ending.beat == 1
                    and neverSaid() and s.obeyed[1] == true and s.orderBefore ~= "follow" and order == "follow"
                    and SC.Positioning.activeConversation(actorOf(s.b)) == nil,
                    describe(s.ending) .. ", accepted " .. tostring(s.obeyed[1]) .. "/" .. tostring(s.obeyed[2])
                    .. ", order " .. tostring(s.orderBefore) .. " to " .. tostring(order))
            end
            local after = s.ending and s.ending.beat + 1 or 1
            s.linesBefore, s.resumed = #spoken, nil
            local handle, reason = lf.people.playScene({ people = { anna = s.a, ben = s.b }, from = after, beats = {
                say("anna", "Did you hear that?"), { wait = 1 }, say("ben", "It's only the wind."),
            } }, function(data) s.resumed = data end)
            if not handle then
                if current - s.orderSent > 40000 then fail("from", "playScene refused: " .. tostring(reason)) end
                s.resumed = nil
                return
            end
            s.carried = current
            return
        end
        if not s.resumed and current - s.carried < 40000 then return end
        check("story_from", s.resumed and s.resumed.outcome == "finished" and s.resumed.beat == 3
            and #spoken == s.linesBefore + 1 and spoken[#spoken].line == "It's only the wind.",
            describe(s.resumed) .. ", " .. (#spoken - s.linesBefore) .. " line(s)")
        lf.companions.order(s.a, "stay")
        return go("squad")
    end

    -- One order to the whole group ends a scene as an order to one of them does.
    if H.phase == "story_squad" then
        if not s.squadSent then
            if age() < 3000 then return end
            if not s.grouped then
                s.grouped = SC.Commands.issue(s.a, "set_group", { group = "Story" }, player)
                    and SC.Commands.issue(s.b, "set_group", { group = "Story" }, player)
                if not s.grouped then return fail("squad", "the group was refused") end
            end
            if not started("squad") then return end
            if not beatPlayed() then
                if s.ending or age() > 60000 then fail("squad", describe(s.ending)) end
                return
            end
            s.squadSent = current
            s.obeyed = { SC.Commands.issueGroup("Story", "follow", nil, player) }
            return
        end
        if not s.ending and current - s.squadSent < 8000 then return end
        local first, second = SC.Commands.peek(actorOf(s.a)).order, SC.Commands.peek(actorOf(s.b)).order
        check("story_group_order_ends_scene", s.ending and s.ending.reason == "order_changed" and s.ending.beat == 1
            and neverSaid() and s.obeyed[1] == true and first == "follow" and second == "follow",
            describe(s.ending) .. ", accepted " .. tostring(s.obeyed[1]) .. "/" .. tostring(s.obeyed[2])
            .. ", orders " .. tostring(first) .. ", " .. tostring(second))
        if s.ending == nil then lf.people.stopScene(s.handle) end
        lf.companions.order(s.a, "stay")
        lf.companions.order(s.b, "stay")
        return go("walk")
    end

    -- Someone on the way somewhere is left alone. In a scene, only the player's order counts, and is told once.
    if H.phase == "story_walk" then
        local actor = actorOf(s.b)
        local scene = { people = { ben = s.b }, beats = { { wait = 55 } } }
        if not s.walk then
            if age() < 3000 then return end
            local spots = clearSquares(U, actor, 5, 9)
            local goal = spots[#spots] and spots[#spots].square
            if not goal then
                -- People in the camp move about, so the way can open again.
                if age() > 45000 then fail("walk", "no free line of five squares") end
                return
            end
            s.goal = { x = goal:getX(), y = goal:getY(), z = goal:getZ() }
            s.walkFrom, s.walkEnding, s.ending = { actor:getX(), actor:getY() }, nil, nil
            s.walk, s.walkWhy = lf.companions.moveTo(s.b, s.goal, function(data) s.walkEnding = data end)
            if not s.walk and age() > 60000 then fail("walk", "moveTo refused: " .. tostring(s.walkWhy)) end
            return
        end
        if not s.asked then
            local gone = math.sqrt((actor:getX() - s.walkFrom[1]) ^ 2 + (actor:getY() - s.walkFrom[2]) ^ 2)
            if gone < 1 and not s.walkEnding and age() < 30000 then return end
            s.asked = { lf.people.playScene(scene) }
            s.askedRival = { rival.companions.moveTo(s.b, s.goal) }
            s.onTheWay = s.walkEnding == nil and SC.Commands.peek(actor).order == "move_to"
            return
        end
        if not s.walkEnding and age() < 60000 then return end
        if not s.handle then
            check("story_walk_refuses_scene", s.onTheWay and s.asked[1] == nil and s.asked[2] == "person_busy"
                and s.askedRival[2] == "companion_busy" and s.walkEnding and s.walkEnding.outcome == "arrived",
                "asked on the way: " .. tostring(s.asked[1] or s.asked[2]) .. ", the walk ended "
                .. tostring(s.walkEnding and s.walkEnding.outcome) .. "/" .. tostring(s.walkEnding and s.walkEnding.reason))
            s.endings = 0
            local reason
            s.handle, reason = lf.people.playScene(scene, function(data) s.ending, s.endings = data, s.endings + 1 end)
            if not s.handle then return fail("walk", "playScene after the walk refused: " .. tostring(reason)) end
            s.begunAt = current
            return
        end
        if not s.addonsAsked then
            if current - s.begunAt < 5000 then return end
            local serial = SC.Commands.peek(actor).commandSerial
            s.addonsAsked = {}
            for _, addon in ipairs({ lf, rival }) do
                s.addonsAsked[#s.addonsAsked + 1] = tostring(select(2, addon.companions.moveTo(s.b, s.goal)))
                s.addonsAsked[#s.addonsAsked + 1] = tostring(select(2, addon.companions.order(s.b, "guard")))
                s.addonsAsked[#s.addonsAsked + 1] = tostring(select(2, addon.companions.emote(s.b, "wavehi")))
            end
            s.leftAlone = s.ending == nil and SC.Commands.peek(actor).commandSerial == serial
            return
        end
        if not s.playerOrder then
            if current - s.begunAt < 9000 then return end
            s.leftAlone = s.leftAlone and s.ending == nil
            s.playerOrder = { SC.Commands.issue(s.b, "follow", nil, player) }
            s.orderAt = current
            return
        end
        if current - s.orderAt < 5000 then return end
        local answers = table.concat(s.addonsAsked, " ")
        check("story_only_player_orders", s.leftAlone and answers == string.rep("companion_busy ", 5) .. "companion_busy"
            and s.playerOrder[1] == true and s.endings == 1 and s.ending.reason == "order_changed"
            and SC.Commands.peek(actor).order == "follow", "add-ons: " .. answers .. "; left alone "
            .. tostring(s.leftAlone) .. "; the player's Follow: " .. describe(s.ending) .. ", told " .. s.endings .. " time(s)")
        if not s.ending then lf.people.stopScene(s.handle) end
        lf.companions.order(s.b, "stay")
        return go("escorted")
    end

    -- Under escort the stranger is marked recruited, but is still this add-on's alone. They stand still for its
    -- scene while the player walks on, and follow again afterwards.
    if H.phase == "story_escorted" then
        if age() < 3000 then return end
        local from, actor = U.squareOf(player), actorOf(s.c)
        if not s.escort then
            s.escort, s.escortWhy = lf.people.escort(s.c, { at = { x = from:getX() + 60, y = from:getY(), z = 0 }, radius = 4, hours = 4 })
            if not s.escort and age() > 60000 then fail("escorted", "escort refused: " .. tostring(s.escortWhy)) end
            return
        end
        if not s.handle then
            if U.distance(actor, player) > 12 and age() < 60000 then return end
            local marked = SC.Registry.byId(s.c).recruited == true
            local taken, takenWhy = rival.people.playScene({ people = { carl = s.c }, beats = { { wait = 1 } } })
            local heard, heardWhy = rival.people.say(s.c, "I do what anybody says.")
            check("story_escorted_is_ours", marked and not taken and takenWhy == "person_not_found" and not heard
                and heardWhy == "person_not_found", "marked recruited " .. tostring(marked)
                .. "; another add-on: " .. tostring(taken or takenWhy) .. ", " .. tostring(heard or heardWhy))
            if taken then rival.people.stopScene(taken) end
            s.ending, s.endedAt = nil, nil
            local reason
            s.handle, reason = lf.people.playScene({ people = { carl = s.c }, beats = { { wait = 12 } } },
                function(data) s.ending = data end)
            if not s.handle then return fail("escorted", "its own scene refused: " .. tostring(reason)) end
            s.begunAt = current
            return
        end
        if not s.walkedOn then
            if current - s.begunAt < 4500 then return end
            local spot = walkableSquare(SC, actor, 9, 14)
            if not spot then return fail("escorted", "nowhere to walk to 9 to 14 m off") end
            s.stoodAt = { actor:getX(), actor:getY() }
            place(player, spot)
            s.walkedOn = current
            return
        end
        local strayed = math.sqrt((actor:getX() - s.stoodAt[1]) ^ 2 + (actor:getY() - s.stoodAt[2]) ^ 2)
        if not s.ending then
            s.strayed, s.gap = strayed, U.distance(actor, player)
            if current - s.begunAt < 60000 then return end
        end
        local gap = U.distance(actor, player)
        if s.ending and not s.endedAt then s.endedAt = current end
        if s.ending and gap > 5 and current - s.endedAt < 40000 then return end
        check("story_escorted_scene", s.ending and s.ending.outcome == "finished" and s.strayed < 1 and s.gap > 7
            and gap <= 5 and lf.people.escortStatus(s.escort) == "pending", describe(s.ending)
            .. string.format(", moved %.1f m in the scene with the player %.1f m off, then came to %.1f m; escort ", s.strayed or -1,
                s.gap or -1, gap) .. tostring(lf.people.escortStatus(s.escort)))
        lf.people.stopEscort(s.escort)
        return go("far")
    end

    -- Alone and eighteen metres from the player, with a pause in the middle of the wait.
    if H.phase == "story_far" then
        local actor = actorOf(s.a)
        if not s.farFrom then
            if age() < 3000 then return end
            local from, best = U.squareOf(actor), nil
            for dx = -19, 19 do
                for dy = -19, 19 do
                    local square = getCell():getGridSquare(from:getX() + dx, from:getY() + dy, from:getZ())
                    local distance = math.sqrt(dx * dx + dy * dy)
                    if square and distance > 17.3 and distance < 19 and U.isSquareFree(square) then best = best or square end
                end
            end
            if not best then return fail("far", "no free square 18 m away") end
            s.farFrom = U.squareOf(player)
            place(player, best)
            s.held, s.beginHeld = 0, SC.Positioning.beginConversation
            SC.Positioning.beginConversation = function(who, partner, options)
                if who == actor and options and options.action == "addon_scene" then s.held = s.held + 1 end
                return s.beginHeld(who, partner, options)
            end
            return
        end
        if not s.handle then
            s.ending, s.endedAt, s.held = nil, nil, 0
            local reason
            s.handle, reason = lf.people.playScene({ people = { anna = s.a }, beats = { { wait = 12 } } },
                function(data) s.ending = data end)
            if not s.handle and age() > 60000 then fail("far", "playScene refused: " .. tostring(reason)) end
            s.stood = { x = actor:getX(), y = actor:getY() }
            return
        end
        if s.ending and not s.endedAt then s.endedAt = current end
        if not s.waitFrom then
            if beatPlayed() then s.waitFrom = current
            elseif s.ending or age() > 60000 then fail("far", describe(s.ending)) end
            return
        end
        if not s.pausedAt then
            if current - s.waitFrom < 5000 then return end
            s.pausedAt = current
            setGameSpeed(0)
            return
        end
        if not s.resumedAt then
            if current - s.pausedAt < 20000 then return end
            s.wasPaused, s.endedInPause = isGamePaused(), s.ending ~= nil
            setGameSpeed(1)
            s.resumedAt = current
            return
        end
        if not s.ending and current - s.resumedAt < 30000 then return end
        local played = (s.endedAt or current) - s.waitFrom - (s.resumedAt - s.pausedAt)
        local moved = math.sqrt((actor:getX() - s.stood.x) ^ 2 + (actor:getY() - s.stood.y) ^ 2)
        SC.Positioning.beginConversation = s.beginHeld
        check("story_far_stays", s.held == 1 and moved < 0.6, string.format("%.1f m from the player, held %d time(s), moved %.1f m",
            U.distance(actor, player) or -1, s.held, moved))
        check("story_pause", s.wasPaused == true and not s.endedInPause and s.ending and s.ending.outcome == "finished"
            and played > 13800 and played < 17000, string.format("twelve seconds of waiting and the pace took %.1f s of play over a %.1f s pause, %s",
            played / 1000, (s.resumedAt - s.pausedAt) / 1000, describe(s.ending)))
        place(player, s.farFrom)
        return go("danger")
    end

    if H.phase == "story_danger" then
        if not s.zombie and not s.spawnedAt then
            if age() < 3000 or not started("danger") then return end
            if not beatPlayed() then
                if s.ending or age() > 60000 then fail("danger", describe(s.ending)) end
                return
            end
            -- The farthest free square someone in the scene can see: indoors,
            -- one picked by distance alone was behind a wall.
            local from, spot, best = U.squareOf(actorOf(s.a)), nil, 0
            for dx = -9, 9 do
                for dy = -9, 9 do
                    local square = getCell():getGridSquare(from:getX() + dx, from:getY() + dy, from:getZ())
                    local distance = dx * dx + dy * dy
                    if square and distance > best and distance >= 16 and U.isSquareFree(square)
                        and U.canSee(actorOf(s.a), square) then spot, best = square, distance end
                end
            end
            if not spot then return fail("danger", "no square in sight") end
            local okay, list = pcall(addZombiesInOutfit, spot:getX(), spot:getY(), spot:getZ(), 1, nil, 0)
            s.zombie = okay and list and list:size() > 0 and list:get(0) or nil
            if not s.zombie then return fail("danger", "no zombie") end
            s.spawnedAt = current
            return
        end
        if not s.ending then
            trace()
            if current - s.spawnedAt < 30000 then return end
            return fail("danger", "the scene went on beside a zombie for 30 s")
        end
        if not s.warned then
            local okay, reason = lf.people.say(s.a, "Behind you!")
            if not okay and reason == "speech_cooldown" and current - s.spawnedAt < 40000 then return end
            s.warned = { okay, reason, s.zombie:isDead() }
        end
        if current - s.spawnedAt < 26000 then return end
        check("story_danger", s.ending.reason == "danger_nearby" and s.ending.beat == 1 and neverSaid(), describe(s.ending))
        local okay, reason = s.warned[1], s.warned[2]
        check("story_say", okay == true and spoken[#spoken] ~= nil, tostring(okay) .. "/" .. tostring(reason)
            .. ", zombie dead " .. tostring(s.warned[3]))
        removeZombie()
        return go("remember")
    end

    -- Two memories, then an order, which once rebuilt a companion without them.
    if H.phase == "story_remember" then
        if age() < 6000 then return end
        local before = SC.Commands.peek(actorOf(s.a))
        local feelings = { before.trust, before.bond, before.morale, before.stress }
        local one, two = lf.companions.remember(s.a, FIRST), lf.companions.remember(s.a, SECOND)
        local after = SC.Commands.peek(actorOf(s.a))
        check("story_remember", one == true and two == true and feelings[1] == after.trust and feelings[2] == after.bond
            and feelings[3] == after.morale and feelings[4] == after.stress, "trust " .. tostring(after.trust) .. ", bond "
            .. tostring(after.bond) .. ", morale " .. tostring(after.morale) .. " unchanged")
        lf.companions.order(s.a, "guard")
        lf.companions.order(s.a, "stay")
        local kept = memories(s.a)
        check("story_order_keeps", kept[FIRST] ~= nil and kept[SECOND] ~= nil, "after two orders")
        local journal = SC.Journal.build(actorOf(s.a), SC.Commands.peek(actorOf(s.a)), {})
        check("story_journal", journal.memories[1].text == SECOND and journal.memories[2].text == FIRST,
            tostring(journal.memories[1].text))
        s.want = SECOND
        return go("ask")
    end

    -- The player asks. In stage a scene is running, so the talk also ends it.
    if H.phase == "story_ask" then
        if not s.askedAt then
            if mode == "stage" then
                if not started("ask") then return end
                if not beatPlayed() then
                    if s.ending or age() > 60000 then fail("ask", describe(s.ending)) end
                    return
                end
            end
            place(player, clearSquares(U, actorOf(s.a), 1, 3)[1].square)
            s.linesBefore, s.askedAt = #spoken, current
            local accepted, reason = SC.Commands.issue(s.a, "memory", nil, player)
            if not accepted then return fail("ask", "Talk refused: " .. tostring(reason)) end
            return
        end
        local answer
        for index = s.linesBefore + 1, #spoken do
            if spoken[index].actor == actorOf(s.a) then answer = answer or spoken[index].line end
        end
        if not answer and current - s.askedAt < 40000 then return end
        -- The scene notices the talk on its next pulse.
        s.answeredAt = s.answeredAt or current
        if current - s.answeredAt < 1500 then return end
        check("story_told_first_" .. mode, answer == s.want, tostring(answer))
        local kept = memories(s.a)
        check("story_told_mark_" .. mode, kept[s.want] and kept[s.want].told == true, "told " .. tostring(kept[s.want].told))
        if mode == "stage" then
            check("story_talk_ends_scene", s.ending and s.ending.reason == "person_busy" and neverSaid(), describe(s.ending))
            return go("save")
        end
        return finish()
    end

    -- The scene is still running when the game is saved.
    if H.phase == "story_save" then
        if age() < 12000 or not started("save") then return end
        if not beatPlayed() then
            if s.ending or age() > 80000 then fail("save", describe(s.ending)) end
            return
        end
        saved.first, saved.second, saved.handle = s.a, s.b, s.handle
        check("story_saved", SC.Runtime.save(), "saved during " .. s.handle)
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCStoryProbe = Probe
return Probe
