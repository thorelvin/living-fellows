-- SPDX-License-Identifier: MIT
-- Session-only authored dialogue. Everyone in a scene stops and stays through
-- the same hold as LF's own conversations, then carries on with their order.
local SC = LivingFellows
local Scenes = {}
SC.AddonScenes = Scenes

local SCENE_FIELDS = { people = true, beats = true, from = true }
local BEAT_FIELDS = { who = true, say = true, emote = true, think = true, wait = true }
local PEOPLE_MAX, BEATS_MAX, ACTIVE_MAX, HISTORY_MAX = 4, 32, 4, 32
local ACTION, STOP_MS = "addon_scene", 1000
local active, byHandle, byPerson, endings = {}, {}, {}, {}
local serial, prefix = 0, nil

local function U() return SC.GameplayUtil end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function pathFor(parent, key)
    if type(key) == "string" then return parent .. "." .. key end
    if type(key) == "number" then return parent .. "[" .. key .. "]" end
    return parent
end

local function copyPeople(people)
    if not plain(people) then return nil, "people", "must map 1 to 4 names to person IDs" end
    local names = {}
    for name in pairs(people) do
        if not SC.StableValue.isAddonName(name) then
            return nil, pathFor("people", name), "must use the add-on Name format"
        end
        names[#names + 1] = name
        if #names > PEOPLE_MAX then return nil, "people", "allows at most 4 people" end
    end
    if #names == 0 then return nil, "people", "must name at least one person" end
    table.sort(names)
    local peopleCopy, seen = {}, {}
    for index, name in ipairs(names) do
        local id = people[name]
        if not SC.Registry.isValidId(id) then return nil, "people." .. name, "must be a person ID" end
        if seen[id] then return nil, "people." .. name, "may name each person once" end
        peopleCopy[index], seen[id] = id, true
        names[name] = index
    end
    return peopleCopy, names
end

local function copyBeat(beat, path, names)
    if not plain(beat) then return nil, path, "must be a plain beat table" end
    for key in pairs(beat) do
        if not BEAT_FIELDS[key] then return nil, pathFor(path, key), "is not a beat field" end
    end
    local who, say, emote, think, wait = beat.who, beat.say, beat.emote, beat.think, beat.wait
    if wait ~= nil and not (type(wait) == "number" and wait >= 0.5 and wait <= 60) then
        return nil, path .. ".wait", "must be a number of seconds from 0.5 to 60"
    end
    if think ~= nil and (who ~= nil or say ~= nil or emote ~= nil) then
        return nil, path .. ".think", "may only be used with wait"
    end
    if who ~= nil or say ~= nil or emote ~= nil then
        if type(who) ~= "string" or not names[who] then return nil, path .. ".who", "must name a scene person" end
        if say == nil and emote == nil then return nil, path .. ".who", "needs say or emote" end
    elseif think == nil and wait == nil then
        return nil, path, "must include speech, an emote, a thought or a pause"
    end
    if say ~= nil then
        local copied, _, rule = SC.AddonDialogue.copyLine(say)
        if not copied then return nil, path .. ".say", rule end
        say = copied
    end
    if emote ~= nil and not SC.Relationship.isEmote(emote) then
        return nil, path .. ".emote", "must be one of the game's emote names"
    end
    if think ~= nil then
        local copied, rule = SC.AddonPlayer.checkThought(think)
        if not copied then return nil, path .. ".think", rule end
        think = copied
    end
    return { who = names[who], say = say, emote = emote, think = think, wait = wait or 0 }
end

local function copyScene(scene)
    if not plain(scene) then return nil, "scene", "must be a plain scene table" end
    for key in pairs(scene) do
        if not SCENE_FIELDS[key] then return nil, pathFor("scene", key), "is not a scene field" end
    end
    local people, names, rule = copyPeople(scene.people)
    if not people then return nil, names, rule end
    local beats = scene.beats
    if not plain(beats) or #beats < 1 or #beats > BEATS_MAX then
        return nil, "beats", "must be a list of 1 to 32 beats"
    end
    for key in pairs(beats) do
        if type(key) ~= "number" or key < 1 or key > #beats or key % 1 ~= 0 then
            return nil, "beats", "must be a list of 1 to 32 beats"
        end
    end
    local from = scene.from
    if from == nil then from = 1 end
    -- One past the last beat ends at once, so "the last beat played, plus one" is always right.
    if type(from) ~= "number" or from % 1 ~= 0 or from < 1 or from > #beats + 1 then
        return nil, "from", "must be the number of a beat, or one past the last"
    end
    local copied = {}
    for index = 1, #beats do
        local beat, path, why = copyBeat(beats[index], "beats[" .. index .. "]", names)
        if not beat then return nil, path, why end
        copied[index] = beat
    end
    return { people = people, beats = copied, beat = from - 1 }
end

local function closeEnough(first, second, range)
    return U().sameFloor(first, second) and (U().distance(first, second) or math.huge) <= range
end

local function ready(scene, starting)
    local dialogue, records = SC.AddonDialogue, {}
    for index, id in ipairs(scene.people) do
        local record = SC.Registry.byId(id)
        if not record or not dialogue.admits(record, scene.owner) then
            if starting then return nil, "person_not_found" end
            return nil, "person_unavailable"
        end
        records[index] = record
    end
    local actors = {}
    for index, record in ipairs(records) do
        if not dialogue.present(record, scene.actors and scene.actors[index]) or dialogue.away(record) then
            return nil, "person_unavailable"
        end
        actors[index] = record.actor
    end
    for index, actor in ipairs(actors) do
        local id = scene.people[index]
        if starting and (byPerson[id] or SC.CompanionControl.onErrand(actor))
            or dialogue.inPlayerConversation(id, actor) then return nil, "person_busy" end
    end
    for index, actor in ipairs(actors) do
        if dialogue.danger(actor, records[index]) then return nil, "danger_nearby" end
    end
    local range = U().config(starting and "addonSceneStartPersonRange" or "addonSceneEndPersonRange")
    for index = 2, #actors do
        if not closeEnough(actors[1], actors[index], range) then return nil, "person_too_far" end
    end
    local player = SC.AddonPlayer.livePlayer()
    if not player then return nil, "player_unavailable" end
    range = U().config(starting and "addonSceneStartPlayerRange" or "addonSceneEndPlayerRange")
    for _, actor in ipairs(actors) do
        if closeEnough(actor, player, range) then return actors end
    end
    return nil, "player_too_far"
end

local function seated(actor)
    return U().call(actor, "isSitOnGround") == true or U().call(actor, "isSittingOnFurniture") == true
end

-- A camp activity on foot is put aside. Someone in a chair or bed stays there.
local function stopActivity(scene, actor, now)
    local downtime = SC.Downtime
    local quiet = downtime and downtime.peek(actor)
    local activity = quiet and quiet.active
    if not activity or activity.seated == true or activity.furnitureEntered == true or seated(actor)
        or now < (scene.stopAt[actor] or 0) then return end
    scene.stopAt[actor] = now + STOP_MS
    downtime.cancel(actor, ACTION)
end

-- Keeps everyone in place for another hold period, or says who ended that: one
-- of LF's own conversations, or an order. An order always wins over a scene.
local function hold(scene, now)
    local positioning = SC.Positioning
    for index, actor in ipairs(scene.actors) do
        if scene.ended then return false, scene.ended end
        if not positioning.holdConversation(actor, ACTION)
            and positioning.activeConversation(actor) then return false, "person_busy" end
        if not positioning.activeConversation(actor) then
            positioning.beginConversation(actor, scene.looksAt[index], { action = ACTION, stay = true,
                onCancel = function(why)
                    if why == "conversation_replaced" then scene.ended = "person_busy"
                    elseif why == "conversation_interrupted_by_order" then scene.ended = "order_changed" end
                end })
        end
        stopActivity(scene, actor, now)
    end
    return true
end

-- The first beat waits a moment for work in hand to wind down.
local function settled(scene, clock)
    if clock - scene.startedAt >= U().config("addonSceneSettleMs") then return true end
    for _, actor in ipairs(scene.actors) do
        local conversation = SC.Positioning.activeConversation(actor)
        if not (conversation and conversation.settled) and not seated(actor) then return false end
    end
    return true
end

local function release(scene)
    local positioning = SC.Positioning
    for _, actor in ipairs(scene.actors) do
        local conversation = positioning.activeConversation(actor)
        if conversation and conversation.action == ACTION then
            positioning.cancelConversation(actor, "addon_scene_ended")
        end
    end
end

local function wake(on)
    if SC.Scheduler then SC.Scheduler.setEnabled("addon-scenes", on) end
end

function Scenes.isRunning()
    return #active > 0
end

function Scenes.hasPerson(id)
    return byPerson[id] ~= nil
end

function Scenes.start(owner, rawScene, callback)
    local scene, path, rule = copyScene(rawScene)
    if not scene then return nil, "scene_invalid", path, rule end
    scene.owner = owner
    local actors, reason = ready(scene, true)
    if not actors then return nil, reason end
    if #active >= ACTIVE_MAX then return nil, "scene_limit_reached" end
    if SC.Banter then SC.Banter.releaseExchangeFor(actors) end
    serial = serial + 1
    -- Unique across restarts: an add-on may have saved an older handle.
    if not prefix then prefix = "lf-scene:" .. tostring(math.floor(U().nowMs())) .. ":" end
    scene.handle = prefix .. tostring(serial)
    scene.topic = "addon.scene." .. scene.handle
    scene.actors, scene.callback = actors, callback
    scene.looksAt, scene.stopAt = {}, {}
    for index in ipairs(actors) do
        scene.looksAt[index] = actors[index == 1 and 2 or 1]
    end
    if #actors == 1 then scene.looksAt[1] = SC.AddonPlayer.livePlayer() end
    byHandle[scene.handle] = scene
    for _, id in ipairs(scene.people) do byPerson[id] = scene end
    active[#active + 1] = scene
    scene.startedAt = U().playMs()
    hold(scene, U().nowMs())
    if #active == 1 then wake(true) end
    return scene.handle
end

local function remove(scene)
    byHandle[scene.handle] = nil
    for _, id in ipairs(scene.people) do byPerson[id] = nil end
    for index, running in ipairs(active) do
        if running == scene then table.remove(active, index); break end
    end
    release(scene)
    if #active == 0 then wake(false) end
end

local function finish(scene, outcome, reason)
    remove(scene)
    local history = endings[scene.owner] or {}
    endings[scene.owner] = history
    local result = { handle = scene.handle, outcome = outcome, reason = reason, beat = scene.beat }
    history[#history + 1] = result
    if #history > HISTORY_MAX then table.remove(history, 1) end
    SC.Lifecycle.publishSceneFinished(scene.owner, scene.handle, outcome, reason, scene.beat)
    if scene.callback then scene.callback(U().copyShallow(result)) end
end

function Scenes.stop(owner, handle)
    local scene = type(handle) == "string" and byHandle[handle]
    if not scene or scene.owner ~= owner then return false, "scene_not_found" end
    finish(scene, "interrupted", "scene_stopped")
    return true
end

function Scenes.status(owner, handle)
    local scene = type(handle) == "string" and byHandle[handle]
    if scene and scene.owner == owner then return "pending", nil, scene.beat end
    for _, result in ipairs(endings[owner] or {}) do
        if result.handle == handle then return result.outcome, result.reason, result.beat end
    end
    return nil, "scene_not_found"
end

local function free(actor)
    return not SC.CompanionControl.busy(actor) and not seated(actor)
end

-- The speaker looks at whoever spoke before, or speaks next. The others look
-- at the speaker. The hold turns them, except someone seated.
local function turn(scene, who)
    local speaker, other = scene.actors[who], scene.lastSpeaker
    if not other or other == who then
        other = nil
        for index = scene.beat + 2, #scene.beats do
            local beat = scene.beats[index]
            if beat.say and beat.who ~= who then other = beat.who; break end
        end
    end
    for index, actor in ipairs(scene.actors) do
        local target = who ~= index and speaker or other and scene.actors[other]
        if target then
            scene.looksAt[index] = target
            SC.Positioning.turnConversation(actor, ACTION, target)
        end
    end
end

local function playBeat(scene, beat, now, waited)
    if beat.think then return SC.AddonPlayer.sceneThought(scene.owner, beat.think) end
    if not beat.who then return true end
    local actor = scene.actors[beat.who]
    local dialogue = SC.Dialogue
    local spoken
    if beat.say then
        if dialogue.lastDisplayUntil(actor) > now and dialogue.lastSpokenTopic(actor) ~= scene.topic then
            return false
        end
        turn(scene, beat.who)
        spoken = SC.AddonDialogue.emitLine(actor, scene.topic, beat.say)
        if not spoken then return false end
        scene.lastSpeaker = beat.who
        SC.Banter.spendBudget(now)
    end
    if beat.emote then
        local expired = not beat.say and waited >= U().config("addonSceneEmoteWaitMs")
        if not expired then
            local played = free(actor) and SC.Relationship.playEmote(actor, beat.emote)
            -- After a line the gesture is a bonus. Alone it is the beat: try again.
            if not played and not beat.say then return false end
        end
    end
    return true, spoken
end

local function advance(scene, now)
    local _, reason = ready(scene, false)
    if not reason then
        local _, taken = hold(scene, now)
        reason = taken
    end
    if reason then finish(scene, "interrupted", reason); return end
    -- Lines and waits keep time with play: a pause is not waiting.
    local clock = U().playMs()
    if scene.nextAt and clock < scene.nextAt or not scene.nextAt and not settled(scene, clock) then return end
    local beat = scene.beats[scene.beat + 1]
    if not beat then finish(scene, "finished"); return end
    scene.waitingAt = scene.waitingAt or clock
    local waited = clock - scene.waitingAt
    if (beat.say or beat.think) and waited >= U().config("addonSceneBeatWaitMs") then
        finish(scene, "interrupted", "person_unavailable")
        return
    end
    local played, line = playBeat(scene, beat, now, waited)
    if not played then return end
    local pace = U().config("addonScenePaceBaseMs") + U().config("addonScenePaceByteMs") * (line and #line or 0)
    pace = math.max(U().config("addonScenePaceMinMs"), math.min(U().config("addonScenePaceMaxMs"), pace))
    scene.beat = scene.beat + 1
    scene.waitingAt, scene.nextAt = nil, clock + pace + beat.wait * 1000
end

function Scenes.pulse()
    if #active == 0 or type(isGamePaused) == "function" and isGamePaused() then return end
    local now, batch = U().nowMs(), {}
    for index, scene in ipairs(active) do batch[index] = scene end
    -- A callback may stop another scene or start its successor.
    for _, scene in ipairs(batch) do
        if byHandle[scene.handle] == scene then advance(scene, now) end
    end
end

function Scenes.dropOwner(owner)
    for index = #active, 1, -1 do
        if active[index].owner == owner then remove(active[index]) end
    end
    endings[owner] = nil
end

function Scenes.reset()
    for _, scene in ipairs(active) do release(scene) end
    active, byHandle, byPerson, endings = {}, {}, {}, {}
    wake(false)
end

return Scenes
