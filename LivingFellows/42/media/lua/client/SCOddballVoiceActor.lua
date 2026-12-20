-- SPDX-License-Identifier: MIT
-- The sound is emitted by Vera's real actor, from her protected bedroom.
local SC = LivingFellows
SC.OddballVoiceActor = SC.OddballVoiceActor or {}
local VoiceActor = SC.OddballVoiceActor
local ID = "voice_actor_vera_quill"
local VOICES = { "FemaleZombieVoiceA", "FemaleZombieVoiceB",
    "FemaleZombieVoiceC" }
local STORY = {
    "Don't shoot. That was me. I did creature voices before the world ended.",
    "Radio plays, cheap horror pictures, a few adverts nobody remembers.",
    "When the dead came, I knew the sound before I saw the first one.",
    "They came past this house. I copied them through the door. They kept walking.",
    "Sometimes I practice to remind myself my own throat still belongs to me.",
    "The hard part isn't sounding dead. It's stopping when I hear one answer.",
}
local AFTER = {
    "That one was a rehearsal. The real thing never needs one.",
    "I used to get paid for a good scream. Now I save it.",
    "Keep your voice down. Sound travels farther than kindness.",
}

local function U() return SC.GameplayUtil end
local function story(group) return SC.OddballKit.story(group, ID) end
local function actorFor(group) return SC.OddballKit.actor(group) end
local function near(group, player, radius) return SC.OddballKit.seenWithin(actorFor(group), player, radius) end
local function bedroomDoor(value)
    local post = value and value.site and value.site.bedroomDoor
    local square = post and U().gridSquare(post.x, post.y, post.z or 0)
    local objects = square and select(1, U().call(square, "getObjects"))
    local door = objects and SC.NativeList
        and SC.NativeList.get(objects, post.objectIndex)
    return door and U().instanceOf(door, "IsoDoor") and door or nil
end

function VoiceActor.pulse(group, player, current)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    local actor = actorFor(group)
    if not actor or not player then return false, "voice_actor_unloaded" end
    if not value.bedroomOpen then
        local door = bedroomDoor(value)
        -- An unloaded square or changed object index is not evidence that
        -- the player opened the room. Keep its protection until the door is
        -- visibly open or the room guard has independently confirmed entry.
        if (door and select(1, U().call(door, "IsOpen")) == true)
            or value.roomGuardDone == true then
            value.bedroomOpen = true
            if SC.OddballRoomGuard then
                SC.OddballRoomGuard.release(group.id)
            end
        end
    end
    local distance = U().distance(actor, player)
    if distance <= 13 and current >= (tonumber(value.nextVoiceAt) or 0) then
        SC.Oddballs.markMet(group, "direct")
        local index = ((tonumber(value.voiceIndex) or 0) % #VOICES) + 1
        value.voiceIndex = index
        local _, played = U().call(actor, "playSound", VOICES[index])
        if not played and SC.Diagnostics
            and type(SC.Diagnostics.report) == "function"
            and not value.soundFailureReported then
            value.soundFailureReported = true
            SC.Diagnostics.report("oddballs", group.id,
                "Vera's zombie voice sound was unavailable", VOICES[index])
        end
        value.nextVoiceAt = current + (value.confronted and 65000 or 22000)
    end
    if value.confronted and value.lineIndex
        and value.lineIndex <= #STORY and near(group, player, 8)
        and current >= (tonumber(value.nextLineAt) or 0) then
        SC.Oddballs.say(actor, STORY[value.lineIndex], { id = ID, beat = "story" })
        value.lineIndex = value.lineIndex + 1
        value.nextLineAt = current + 9500
    elseif value.confronted and value.lineIndex
        and value.lineIndex > #STORY and near(group, player, 8)
        and current >= (tonumber(value.nextAsideAt) or 0) then
        local index = ((tonumber(value.asideIndex) or 0) % #AFTER) + 1
        value.asideIndex = index
        SC.Oddballs.say(actor, AFTER[index], { id = ID, beat = "aftermath" })
        value.nextAsideAt = current + 90000
    end
    return true, value.confronted and "voice_actor_known" or "zombie_imitation"
end

function VoiceActor.intentFor(actor, player, snapshot, group)
    if not story(group) then return nil end
    local threats = snapshot and (tonumber(snapshot.threatCount)
        or #(snapshot.threats or {})) or 0
    if threats > 0 then return { mode = "zombie_defense", priority = 18 } end
    return { mode = "oddball_idle", priority = 28 }
end

function VoiceActor.menuOptions(group, player)
    local value = story(group)
    if not value or not near(group, player, 7) then return {} end
    return { { id = value.confronted and "ask_voice" or "confront",
        label = value.confronted and "Ask Vera to do the voice again"
            or "Confront the woman making zombie sounds",
        enabled = true } }
end

function VoiceActor.action(group, action, player)
    local value = story(group)
    if not value then return false, "wrong_oddball" end
    local actor = actorFor(group)
    if action == "hurt" then
        if actor then SC.Oddballs.say(actor, "I'm alive! That's my voice, not a bite!",
            { id = ID, beat = "rescue" }) end
        return true, "voice_actor_not_hostile"
    end
    if not actor or not near(group, player, 7) then
        return false, "voice_actor_too_far" end
    if action == "confront" then
        value.confronted = true
        value.lineIndex = 1
        value.nextLineAt = U().nowMs()
        value.nextVoiceAt = U().nowMs() + 65000
        SC.Oddballs.markMet(group, "direct")
        SC.Oddballs.say(actor, STORY[1], { id = ID, beat = "story" })
        value.lineIndex = 2
        value.nextLineAt = U().nowMs() + 9500
        return true, "voice_actor_revealed"
    elseif action == "ask_voice" then
        local index = ((tonumber(value.voiceIndex) or 0) % #VOICES) + 1
        value.voiceIndex = index
        U().call(actor, "playSound", VOICES[index])
        value.nextVoiceAt = U().nowMs() + 65000
        return true, "voice_actor_demonstrated"
    end
    return false, "unknown_voice_actor_action"
end

function VoiceActor.canRecruit()
    return false, "voice_actor_will_stay_in_her_room"
end

-- Saved-story checks the faction restore runs for this encounter only
-- (SC.Oddballs.storyRules); paths and wording match the restore's own.
SC.OddballVoiceActor.storyRules = {
    validate = function(story, path, kit)
        return kit.position(story.site.bedroomDoor, path .. ".site.bedroomDoor", true)
    end,
}

function VoiceActor.configureResident(context, tools)
    local site, house, spawn = context.site, context.house, context.spawn
    local opening = tools.closedRoomDoor(house, spawn)
    if not opening then return nil end
    local bedroom = select(1, U().call(
        U().gridSquare(spawn.x, spawn.y, spawn.z or 0), "getRoom"))
    for _, windowPost in ipairs(house.openings or {}) do
        if windowPost.kind == "window" then
            local windowSquare = U().gridSquare(windowPost.x,
                windowPost.y, windowPost.z or 0)
            local windowObjects = windowSquare and select(1,
                U().call(windowSquare, "getObjects"))
            local window = windowObjects and SC.NativeList
                and SC.NativeList.get(windowObjects,
                    windowPost.objectIndex) or nil
            local north = window and select(1,
                U().call(window, "getNorth"))
            if type(north) == "boolean" then
                local opposite = U().gridSquare(windowPost.x
                    - (north and 0 or 1), windowPost.y
                    - (north and 1 or 0), windowPost.z or 0)
                local here = select(1, U().call(windowSquare, "getRoom"))
                local there = select(1, U().call(opposite, "getRoom"))
                if (here == bedroom or there == bedroom)
                    and (select(1, U().call(window, "IsOpen")) == true
                        or select(1, U().call(window,
                            "isSmashed")) == true) then
                    return nil
                end
            end
        end
    end
    site.bedroomDoor = opening
    return site
end

return VoiceActor
