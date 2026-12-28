-- SPDX-License-Identifier: MIT
-- Disposable clone only. The Turnoff (addons/examples/the-turnoff) in the real
-- game, played through its own menu rows and conversation buttons, with a second
-- add-on that reaches for Nora at every point. whole: from her arrival to the
-- end. stage: up to the walk back, then saves with the escort under way. resume:
-- loads that clone (-SeedSave) and finishes the story. With a save from an older
-- release as -SeedSave, whole is the upgrade check before API 1.0 is published.
require "SCApiBenchProbe"

local Probe = {}
local Bench = SCRealSandboxHarnessProbes.SCApiBenchProbe
local OWNER, QUEST, HEAR, TALK = "example.turnoff", "turnoff", "Hear Nora out", "Talk about the turnoff"
local FIRST = "My brother said he'd wait at the turnoff. That's where I was headed."
local THOUGHT = "She keeps looking past me, back the way I came."
local LAST = "Walk back there with me? I don't much like that road on my own."
local HERE = "He isn't here. He might've gone on ahead."
local MEMORY = "You walked back to the turnoff with me when I needed to look."

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader("LivingFellowsHarness/config.ini")
        or type(getFileReader) == "function" and getFileReader("LivingFellowsHarness/config.ini", true) or nil
    local found
    while reader do
        local line = reader:readLine()
        if line == nil then reader:close(); break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    return found
end

local rival, spoken, thoughts, endings = nil, {}, {}, {}
if (configured("turnoff_mode") or "") ~= "" then
    local SC = LivingFellows
    rival = SC.API.addon({ id = "live.rival", name = "Turnoff probe rival", version = "1", api = "1.0" })
    -- Pass-through observers: what was really said, thought and ended.
    local say, think, ended = SC.GameplayUtil.say, SC.AddonPlayer.sceneThought, SC.Lifecycle.publishSceneFinished
    SC.GameplayUtil.say = function(actor, line, ...)
        local accepted, second = say(actor, line, ...)
        if accepted then spoken[#spoken + 1] = line end
        return accepted, second
    end
    SC.AddonPlayer.sceneThought = function(owner, line)
        local accepted, second = think(owner, line)
        if accepted then thoughts[#thoughts + 1] = second end
        return accepted, second
    end
    SC.Lifecycle.publishSceneFinished = function(owner, handle, outcome, reason, beat)
        endings[#endings + 1] = { owner = owner, outcome = outcome, reason = reason, beat = beat }
        return ended(owner, handle, outcome, reason, beat)
    end
end

local function times(list, line)
    local count = 0
    for _, value in ipairs(list) do if value == line then count = count + 1 end end
    return count
end

local function build(SC, s, player, mode)
    local U, steps = SC.GameplayUtil, {}
    local function add(name, action, patience) steps[#steps + 1] = { name = name, action = action, patience = patience } end
    local function nora()
        local id = SC.People.find(OWNER, "nora")
        local record = id and SC.Registry.byId(id)
        return record and record.actor and record or nil
    end
    local function distance(record, point)
        return U.distance(record.actor, { x = point.x + 0.5, y = point.y + 0.5, z = point.z })
    end
    local function free(x, y, z)
        local square = getCell():getGridSquare(x, y, z)
        return square and square:isFree(false) and square:TreatAsSolidFloor() and square or nil
    end
    -- A free square this far from her that can be walked to.
    local function walkable(record, nearest, farthest)
        local from = U.squareOf(record.actor)
        for step = nearest, farthest do
            for _, way in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 } }) do
                local square = free(from:getX() + way[1] * step, from:getY() + way[2] * step, from:getZ())
                if square then
                    local path = SC.Navigation.findPath(from, square, { nodeBudget = 192, reachabilityOnly = true })
                    if type(path) == "table" and #path > 1 then return square end
                end
            end
        end
    end
    local function beside(record)
        if U.sameFloor(player, record.actor) and U.distance(player, record.actor) <= 5
            and U.canSee(player, record.actor:getCurrentSquare()) then return true end
        local actor = record.actor
        local spot = Bench.besideOnClearLine(math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ()))
        if spot then player:teleportTo(spot.x + 0.5, spot.y + 0.5, spot.z) end
        return false
    end
    -- What the other add-on gets for each way of reaching for Nora.
    local function reach(record)
        local id, here = record.id, U.squareOf(record.actor)
        local at = { x = here:getX(), y = here:getY(), z = here:getZ() }
        local function why(value, reason) return value and "ACCEPTED" or tostring(reason) end
        return table.concat({
            why(rival.people.playScene({ people = { nora = id }, beats = { { wait = 1 } } })),
            why(rival.people.say(id, "I do what anybody says.")),
            why(rival.people.escort(id, { at = at, radius = 4, hours = 1 })),
            why(rival.people.leave(id)),
            why(rival.companions.moveTo(id, at)),
            why(rival.companions.order(id, "stay")),
        }, " ")
    end
    local STRANGER = "person_not_found person_not_found person_not_found person_not_found companion_not_found companion_not_found"

    add("nora_here", function()
        local record = nora()
        if not rival then return false, "the other add-on is missing" end
        if not record then return nil, "waiting for her to walk in" end
        if mode == "resume" then
            local entry = SC.Quests.get(OWNER, QUEST)
            s.at = entry and entry.at
            return s.at ~= nil and entry.state == "open", "she is back, and the Notebook entry is open"
        end
        local request
        for _, row in pairs(SC.People.export().requests) do if row.owner == OWNER then request = row end end
        s.at = request and request.at
        if not s.at or distance(record, s.at) > 6 then return nil, "still walking in" end
        return record.recruited == false, record.id
    end, 420000)

    if mode ~= "resume" then
        add("hear_her_out", function()
            local record = nora()
            if not record or not beside(record) then return end
            local clicked, why = Bench.clickMenu(SC, record.actor, HEAR)
            if clicked and SC.AddonScenes.hasPerson(record.id) then return true, "her scene is running" end
            return nil, why
        end)
        add("rival_in_her_scene", function()
            if times(spoken, FIRST) == 0 then return end
            local record = nora()
            local answers = reach(record)
            return answers == STRANGER and SC.AddonScenes.hasPerson(record.id), answers
        end)
        add("walks_off_in_the_scene", function(age)
            local record = nora()
            if not s.left then
                local from = U.squareOf(record.actor)
                for step = 34, 44 do
                    for _, way in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        s.left = s.left or free(from:getX() + way[1] * step, from:getY() + way[2] * step, from:getZ())
                    end
                end
                if not s.left then return nil, "no free square 34 m away" end
                player:teleportTo(s.left:getX() + 0.5, s.left:getY() + 0.5, s.left:getZ())
                return
            end
            local ending = endings[#endings]
            if not ending then return end
            if age < 4000 then return end
            return ending.owner == OWNER and ending.reason == "player_too_far" and ending.beat >= 1 and ending.beat < 3
                and times(spoken, LAST) == 0, "ended " .. tostring(ending.reason) .. " after beat " .. tostring(ending.beat)
        end)
        add("carries_on", function()
            local record = nora()
            if not record or not beside(record) then return end
            if not s.again then
                local clicked, why = Bench.clickMenu(SC, record.actor, HEAR)
                if not clicked then return nil, why end
                s.again = true
            end
            if times(spoken, LAST) == 0 then return end
            return times(spoken, FIRST) == 1 and times(thoughts, THOUGHT) == 1 and times(spoken, LAST) == 1,
                "each line once: " .. times(spoken, FIRST) .. "/" .. times(thoughts, THOUGHT) .. "/" .. times(spoken, LAST)
        end)
        -- The promise is given away from the spot, so there is a way to walk back.
        add("leads_her_off", function()
            local record = nora()
            if not s.away then
                s.away = walkable(record, 9, 13)
                if not s.away then return nil, "no walkable square 9 to 13 m off" end
                player:teleportTo(s.away:getX() + 0.5, s.away:getY() + 0.5, s.away:getZ())
                return
            end
            local option, menu = Bench.personMenu(SC, record.actor, TALK)
            menu:setVisible(false)
            if not option or option.notAvailable then return nil, "waiting for " .. TALK end
            return Bench.clickMenu(SC, record.actor, TALK)
        end)
        add("promises", function(age)
            local view = SC.AddonDialogue.current()
            if not view then
                -- She walks over first. A conversation that ended on the way is asked for again.
                if not SC.AddonDialogue.isOpen() and age > (s.askedAt or 0) + 5000 then
                    s.askedAt = age
                    Bench.clickMenu(SC, nora().actor, TALK)
                end
                return
            end
            if view.node ~= "talk" or age < 600 then return end
            return Bench.clickButton("I'll walk back with you."), "promised"
        end)
        add("escort_starts", function()
            local record = nora()
            if not record or not SC.PeopleEscort.isEscorted(record) then return end
            s.startedFrom = distance(record, s.at)
            return s.startedFrom > 4, string.format("%.1f m from the turnoff", s.startedFrom)
        end)
    end
    add("rival_and_the_escort", function(age)
        local record = nora()
        if not record or not SC.PeopleEscort.isEscorted(record) then return end
        if age < 2000 then return end
        local answers = reach(record)
        return answers == STRANGER and SC.PeopleEscort.isEscorted(record), answers
    end)
    if mode == "stage" then
        add("saved_on_the_way", function()
            local entry = SC.Quests.get(OWNER, QUEST)
            if not entry then return end
            local okay, why = SC.Runtime.save()
            return okay == true and SC.PeopleEscort.isEscorted(nora()), tostring(why or "saved with the escort under way")
        end)
        return steps
    end
    add("walks_back", function()
        local record = nora()
        if not s.led then
            player:teleportTo(s.at.x + 0.5, s.at.y + 0.5, s.at.z)
            s.led = true
        end
        if not record or SC.PeopleEscort.isEscorted(record) or times(spoken, HERE) == 0 then
            return nil, record and string.format("she is %.1f m away", distance(record, s.at)) or "she isn't loaded"
        end
        -- The note is written on the story's next round.
        local entry = SC.Quests.get(OWNER, QUEST)
        if not entry or not entry.steps[1].done or not entry.steps[2].done then return nil, "the note isn't written yet" end
        return distance(record, s.at) <= 4.5 and record.recruited == false, string.format("%.1f m from the turnoff, both steps ticked", distance(record, s.at))
    end)
    add("asks_her_to_stay", function()
        local record = nora()
        if not record or not beside(record) then return end
        local clicked, why = Bench.clickMenu(SC, record.actor, TALK)
        if clicked then return true, why end
        return nil, why
    end)
    add("we_can_look_together", function(age)
        local view = SC.AddonDialogue.current()
        if not view then
            if not SC.AddonDialogue.isOpen() and age > (s.askedStay or 0) + 5000 then
                s.askedStay = age
                Bench.clickMenu(SC, nora().actor, TALK)
            end
            return
        end
        if age < 600 then return end
        if view.node == "talk" then Bench.clickButton("Stay with me. We can look together."); return end
        -- The next page's button is drawn a frame after its text.
        return Bench.clickButton("All right.") or nil, "she'd come along"
    end)
    add("joins", function()
        local record = nora()
        if not record or not beside(record) then return end
        if not record.recruited then
            -- The same command as Talk's Invite to join button.
            local okay, why = SC.Commands.issue(record.id, "recruit", nil, player)
            if not okay then return nil, tostring(why) end
        end
        for _, memory in ipairs(SC.Commands.peek(record.actor).memories or {}) do
            if memory.text == MEMORY then
                local entry = SC.Quests.get(OWNER, QUEST)
                if not entry or entry.state ~= "done" then return nil, "the entry is " .. tostring(entry and entry.state) end
                return true, "she joined, remembers it, and the entry is done"
            end
        end
    end)
    -- Now she is a companion, and any add-on may ask for her.
    add("scene_during_her_walk", function()
        local record = nora()
        if not s.move then
            local goal = walkable(record, 7, 11)
            if not goal then return nil, "no walkable square 7 to 11 m off" end
            local why
            s.moveFrom = { record.actor:getX(), record.actor:getY() }
            s.move, why = rival.companions.moveTo(record.id, { x = goal:getX(), y = goal:getY(), z = goal:getZ() })
            return nil, "moveTo: " .. tostring(why)
        end
        if not s.asked then
            local gone = math.sqrt((record.actor:getX() - s.moveFrom[1]) ^ 2 + (record.actor:getY() - s.moveFrom[2]) ^ 2)
            local state = rival.companions.moveStatus(s.move)
            if state ~= "pending" then return false, "the walk ended before she had moved: " .. tostring(state) end
            if gone < 1 then return end
            s.asked = tostring(select(2, rival.people.playScene({ people = { nora = record.id }, beats = { { wait = 5 } } })))
        end
        local state, reason = rival.companions.moveStatus(s.move)
        if state == "pending" then return end
        return s.asked == "person_busy" and state == "arrived", "asked on the way: " .. s.asked .. ", the walk "
            .. tostring(state) .. "/" .. tostring(reason)
    end)
    add("group_order_mid_scene", function(age)
        local record = nora()
        if not s.pair then
            for _, other in ipairs(SC.Registry.records()) do
                if other.recruited and other.id ~= record.id and other.actor and not U.isDead(other.actor)
                    and not other.actor:getVehicle() and not U.isSleeping(other.actor) and not s.pair then s.pair = other end
            end
            if not s.pair then return false, "nobody else in the group" end
            for _, id in ipairs({ record.id, s.pair.id }) do SC.Commands.issue(id, "set_group", { group = "Turnoff" }, player) end
            SC.Commands.issue(s.pair.id, "follow", nil, player)
            SC.Commands.issue(record.id, "stay", nil, player)
            beside(record)
            return
        end
        if not s.together then
            s.before, s.told = #endings, 0
            local why
            s.together, why = rival.people.playScene({ people = { nora = record.id, other = s.pair.id }, beats = {
                { who = "nora", say = "Did you hear that?" }, { wait = 30 } } }, function() s.told = s.told + 1 end)
            if not s.together then
                if why == "person_too_far" and U.distance(record.actor, s.pair.actor) > 12 then beside(record) end
                return nil, "playScene: " .. tostring(why)
            end
            s.sceneAt = age
            return
        end
        if select(3, rival.people.sceneStatus(s.together)) ~= 1 and not s.orderAt then return end
        if not s.orderAt then
            s.orderAt = age
            s.order = { SC.Commands.issueGroup("Turnoff", "follow", nil, player) }
            return
        end
        if age - s.orderAt < 5000 then return end
        local ending = endings[#endings]
        local first, second = SC.Commands.peek(record.actor).order, SC.Commands.peek(s.pair.actor).order
        return s.order[1] == true and #endings == s.before + 1 and s.told == 1 and ending.reason == "order_changed"
            and first == "follow" and second == "follow", tostring(ending and ending.reason) .. ", told " .. s.told
            .. " time(s), orders " .. tostring(first) .. " and " .. tostring(second)
    end)
    add("saved_at_the_end", function()
        local okay, why = SC.Runtime.save()
        return okay == true, tostring(why or "saved")
    end)
    return steps
end

function Probe.step(H, current, check, result, setPhase)
    local SC, player, mode = LivingFellows, H.player, H.config.turnoff_mode
    if not H.turnoffProbe then
        local removed, load = Bench.makeRoom(player)
        local s = { index = 1, ghost = player:isGhostMode(), god = player:isGodMod() }
        local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
        for option, setting in pairs({ EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
            HouseholdSpawnsEnabled = "factionEnabled", OddballsEnabled = "oddballsEnabled",
            BanditCampsEnabled = "banditFactionEnabled" }) do
            if sandbox then sandbox[option] = false end
            SC.Config._setForTests(setting, false)
        end
        player:setGhostMode(true)
        player:setGodMod(true)
        getGameTime():setTimeOfDay(11)
        s.steps = build(SC, s, player, mode)
        H.turnoffProbe = s
        print("SC_TURNOFF|setup|" .. mode .. "|emptied " .. removed .. " items, load " .. load)
        return setPhase("turnoff_" .. s.steps[1].name, current)
    end
    local s = H.turnoffProbe
    local function finish()
        player:setGhostMode(s.ghost)
        player:setGodMod(s.god)
        setPhase("finish", current)
    end
    local step, age = s.steps[s.index], current - H.phaseStartedAt
    local called, passed, detail = pcall(step.action, age)
    if not called then
        result("FAIL", "turnoff_" .. step.name, tostring(passed))
        return finish()
    end
    if passed == nil then
        if detail then s.waitDetail = detail end
        if age >= (step.patience or 120000) then
            result("FAIL", "turnoff_" .. step.name, "waited " .. math.floor(age / 1000) .. " s (" .. tostring(s.waitDetail) .. ")")
            return finish()
        end
        return
    end
    check("turnoff_" .. step.name, passed, detail or step.name)
    print("SC_TURNOFF|" .. mode .. "|" .. step.name .. "|" .. tostring(detail))
    if not passed then return finish() end
    s.index, s.waitDetail = s.index + 1, nil
    if s.steps[s.index] then setPhase("turnoff_" .. s.steps[s.index].name, current) else finish() end
end

SCRealSandboxHarnessProbes.SCTurnoffProbe = Probe
return Probe
