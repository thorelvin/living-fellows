-- SPDX-License-Identifier: MIT
-- The Last Broadcast: Marla at her desk, the first talk, and the evenings.
-- Once a night, after dark, the voice in the mall tells one thing that
-- happened. It is a real transmission from a place with nobody in it, so a
-- radio tuned to it gets every word. Marla writes down what she thinks she
-- heard. Nothing here runs in a save without the story.
local SC = LivingFellows
local M = {}
SC.BroadcastMarla = M

local OWNER, PERSON = "living-fellows", "marla"
M.CHANNEL = 146500
-- Crossroads Mall. Nobody there has a working microphone.
M.PLACE = { x = 13932, y = 5830, range = 100000 }
local CODE = "LF_LAST_BROADCAST"
local AGAIN_MS, SEAT_MS = 90000, 2000
local FIRST_TALK_MS, HUSH_MS, LINE_MS, READ_MS, GIVE_UP_MS = 8000, 4000, 6000, 5000, 20000
local EVENING, NIGHT_ENDS, LOG, NEAR_M = 20.5, 2, 14, 14

local evening, expected, serial, talkAt, seatAt = nil, {}, 0, nil, 0

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    return (select(1, U().call(object, method, ...)))
end
local function now() return U().nowMs() end
function M.player() return type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil end

-- An evening without words. The game writes sounds on the radio like this,
-- and speech as plain text.
function M.static(night) return { ({ "<bzzt>", "<fzzt>", "<wzzt>" })[1 + math.abs(night) % 3] } end

-- What is saved about her: met, given, seated, night (the last evening
-- used), heard (messages the player heard), exact (times the player set her
-- right), log = { { voice, written, heard, right } }.
local function story() return SC.Broadcast.story() end

local player = M.player

local function marla()
    local id = SC.People and SC.People.find(OWNER, PERSON)
    local record = id and SC.Registry.byId(id)
    if record and record.actor and not U().isDead(record.actor) then return record, id end
end

local function clock()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local age, tod = tonumber(call(time, "getWorldAgeHours")), tonumber(call(time, "getTimeOfDay"))
    if age and tod then return age, tod end
end

-- One number for one evening: the hours after midnight still belong to it.
function M.nightOf(age, tod) return math.floor((age - tod + 0.001) / 24) - (tod < NIGHT_ENDS and 1 or 0) end
local function isEvening(tod) return tod >= EVENING or tod < NIGHT_ENDS end

-- What she makes of it: better the more often she was set right, and a little
-- by listening together.
function M.clarity(state)
    return math.min(3, 1 + (state.exact or 0) + math.floor((state.heard or 0) / 4))
end

local function near(record, actor)
    return record and U().sameFloor(record.actor, actor) and (U().distance(record.actor, actor) or math.huge) <= NEAR_M
end

-- Her record when she stands near the player.
function M.beside(actor)
    local record = marla()
    return near(record, actor) and record or nil
end

-- A radio in the hands or on the body, switched on and on her channel.
local function listening(actor)
    local data = call(call(actor, "getEquipedRadio"), "getDeviceData")
    return data ~= nil and call(data, "getIsTurnedOn") == true and call(data, "getChannel") == M.CHANNEL
        and (tonumber(call(data, "getPower")) or 0) > 0
end

local function send(text, place)
    place = place or M.PLACE
    local api = type(getZomboidRadio) == "function" and getZomboidRadio() or nil
    if not api then return false end
    serial = serial + 1
    local guid = "LF_LB_" .. tostring(math.floor(now())) .. "_" .. serial
    expected[guid] = { text = text, expires = now() + 15000 }
    local okay = pcall(function()
        api:SendTransmission(place.x, place.y, M.CHANNEL, text, guid, CODE, 0.72, 0.78, 0.7, place.range, false)
    end)
    if not okay then expected[guid] = nil end
    return okay
end

-- The game says which radio got it. One the player carries has no place.
function M.onDeviceText(guid, code, x, y, _, _, device)
    local row = expected[tostring(guid)]
    if not row or tostring(code) ~= CODE or now() > row.expires then return end
    local actor = player()
    if not actor or U().isDead(actor) then return end
    x, y = tonumber(x), tonumber(y)
    if device and x and y and x >= 0 and y >= 0 then
        local px, py = U().position(actor)
        if not px or (px - x) ^ 2 + (py - y) ^ 2 > NEAR_M ^ 2 then return end
    end
    if evening then evening.received = true end
end

local HUSH = { "Shh. There it is.", "Wait. Hold still a minute.", "It's on. Listen.", "Here we go. Same as always." }
local STATIC = { "Nothing tonight. Just the hiss.", "Only static. It does that.", "Quiet tonight. I'll keep the page open." }

-- The first evening is number -1, and Kahlua keeps the minus in a remainder.
local function pick(list, night) return list[1 + math.abs(night) % #list] end

local function say(text)
    local record, id = marla()
    if not record then return true end
    local said, why = SC.AddonDialogue.say(OWNER, id, text)
    return said == true or why ~= "speech_cooldown" and why ~= "person_busy"
end

-- A spoken line and a conversation line hold 189 bytes. Too long, and the
-- last sentence goes: she ran out of page.
local function fit(text, room)
    while #text > room do
        local shorter = text:match("^(.*[%.%?!]) .-$")
        if not shorter then return text:sub(1, room) end
        text = shorter
    end
    return text
end

local function remember(state, row)
    state.log = type(state.log) == "table" and state.log or {}
    state.log[#state.log + 1] = row
    while #state.log > LOG do table.remove(state.log, 1) end
end

-- Once, when an evening finds the player in the mall itself: the walk they
-- are on. She gets every word of this one.
local function walking(state, actor)
    local x, y = U().position(actor)
    if state.walk or not x or x < 13868 or x > 14001 or y < 5745 or y > 5919 then return nil end
    state.walk = true
    local lines = { "Somebody walked into the Crossroads Mall tonight.", "They haven't said anything yet.", "They're listening to this." }
    local voice = table.concat(lines, " ")
    return { kind = "walk", voice = voice, written = voice, lines = lines }
end

local function begin(state, actor, record, age, tod, current)
    local together = near(record, actor) and not U().isSleeping(record.actor)
    if not together and not listening(actor) then return end
    local night = M.nightOf(age, tod)
    -- The evening she walks out is a silent one. It's a long way.
    if SC.BroadcastEnding.leave(state, night, tod) then state.night = night return end
    state.night = night
    if together then
        state.evenings = (tonumber(state.evenings) or 0) + 1
        local climate = type(getClimateManager) == "function" and getClimateManager() or nil
        state.last = { tod = tod, rain = call(climate, "isRaining") == true }
    end
    local special = SC.BroadcastEnding.evening(state, night, together, record)
    local message = not special and (walking(state, actor) or SC.Broadcast.message(M.clarity(state))) or nil
    evening = { together = together and not (special and SC.BroadcastEnding.waiting(state)), message = message,
        lines = special and special.lines or message and message.lines or M.static(night), line = 0,
        place = special and special.place, closing = special and special.closing, done = special and special.done,
        quiet = special ~= nil, phase = "hush", nextAt = current, since = current }
end

-- She presses a headphone closer, sitting or standing. Only a movement: if
-- she is busy it waits for the next line; if the player turned small
-- movements off it is left out.
local function lean(e)
    if not e.together or e.leaned then return end
    local record = marla()
    local off = SC.UserOptions and SC.UserOptions.get and SC.UserOptions.get("naturalBehaviour") == "off"
    if off or not record or not record.actor or not SC.Idle.isFree(record.actor, player()) then return end
    e.leaned = U().move(record.actor, "walk", { action = "ext_gesture", ext = "PainHead1", humanAnimationOnly = true }) == true
end

-- Each step waits for its time. A line she can't say yet is tried again.
local function play(state, current)
    local e = evening
    if current < e.nextAt then return end
    if e.phase == "hush" then
        if e.together and not e.quiet and not say(pick(HUSH, state.night)) and current - e.since < GIVE_UP_MS then return end
        lean(e)
        e.phase, e.nextAt = "voice", current + (e.together and not e.quiet and HUSH_MS or 0)
    elseif e.phase == "voice" then
        e.line = e.line + 1
        if e.lines[e.line] then
            lean(e)
            send(e.lines[e.line], e.place)
            e.nextAt = current + LINE_MS
        else
            e.phase, e.since = "write", current
        end
    else
        local message = e.message
        local line = message and message.written or e.closing or pick(STATIC, state.night)
        if e.together and not say(message and "I've got: " .. fit(line, 175) or line) and current - e.since < GIVE_UP_MS then return end
        if message then
            if e.received then state.heard = (state.heard or 0) + 1 end
            remember(state, { voice = message.voice, written = message.written, heard = e.received == true or nil })
        end
        -- A line of hers that danger cut off didn't reach anyone.
        local received = e.received == true
        if e.closing and e.together then received = current - e.since < GIVE_UP_MS end
        if e.done then e.done(received) end
        evening = nil
    end
end

local function seat(state, id, current)
    if state.seated or current < seatAt then return end
    seatAt = current + SEAT_MS
    -- Once: she keeps her desk. After that she takes orders like anyone.
    local accepted = SC.CompanionControl.order(id, "stay")
    if accepted then state.seated = true end
end

function M.pulse(actor, current)
    local state = story()
    if not state or not actor or U().isDead(actor) then return false end

    for guid, row in pairs(expected) do if current > row.expires then expected[guid] = nil end end
    local record, id = marla()
    if record then seat(state, id, current) end
    local age, tod = clock()
    SC.BroadcastEnding.pulse(state, actor, record, age and M.nightOf(age, tod))
    if evening then play(state, current) return true end
    if call(actor, "isAsleep") == true or SC.AddonDialogue.isOpen() then return true end
    if not state.met then
        if record and near(record, actor) then
            talkAt = talkAt or current + FIRST_TALK_MS
            if current >= talkAt then
                -- She starts it herself, and again later if it was cut short.
                -- Meanwhile it waits in the Talk tab.
                local opened = SC.AddonDialogue.open(OWNER, id, "marla_first")
                talkAt = current + (opened and AGAIN_MS or FIRST_TALK_MS)
            end
        end
        return true
    end
    if record and SC.BroadcastEnding.waiting(state) and near(record, actor) then
        if current >= (talkAt or 0) then
            talkAt = current + (SC.AddonDialogue.open(OWNER, id, "marla_mall") and AGAIN_MS or 3000)
        end
        return true
    end
    if not age or not isEvening(tod) or state.night == M.nightOf(age, tod) then return true end
    if (tonumber(call(call(actor, "getStats"), "getNumChasingZombies")) or 0) > 0 then return true end
    begin(state, actor, record, age, tod, current)
    return true
end

-- Puts her somewhere else while nobody can see it: she is packed away as the
-- save keeps her, with all she owns and remembers, and comes back when the
-- new place loads. True once it is done; false means try again later.
M.AWAY_M = 120
function M.move(at)
    local actor, id = player(), SC.People and SC.People.find(OWNER, PERSON)
    if not actor or not id then return false, "not_here" end
    local px, py = U().position(actor)
    if not px or (px - at.x) ^ 2 + (py - at.y) ^ 2 < M.AWAY_M ^ 2 then return false, "too_near" end
    local record = SC.Registry.byId(id)
    if record then
        if not record.actor or U().isDead(record.actor) then return false, "not_here" end
        if (U().distance(record.actor, actor) or 0) < M.AWAY_M or call(record.actor, "getVehicle") ~= nil then
            return false, "too_near"
        end
        if SC.AddonDialogue.isOpen() then return false, "busy" end
        local kept, why = SC.Persistence.retainForHandover(record)
        if not kept then return false, why end
        -- Still in the world after all: the save entry clears itself.
        local removed, reason = SC.Actor.remove(record.actor)
        if not removed then return false, reason end
    end
    return SC.Persistence.movePending(id, at)
end

-- The walkie-talkie, already on her channel, and the keys to the three doors.
function M.give(actor, record)
    local state = story()
    if not state or state.given or not actor then return false end
    local bag = call(actor, "getInventory")
    local radio = bag and call(bag, "AddItem", "Base.WalkieTalkie4")
    local data = radio and call(radio, "getDeviceData")
    if not data then return false end
    call(data, "setHasBattery", true)
    call(data, "setPower", 1)
    call(data, "setChannel", M.CHANNEL)
    call(data, "setIsTurnedOn", true)
    -- Earphones. Without them the game lets zombies hear every line and every
    -- hiss, two floors away, and this radio is meant to stay on.
    call(data, "setHeadphoneType", 1)
    local square = record and U().squareOf(record.actor)
    local number = tonumber((call(call(call(square, "getBuilding"), "getDef"), "getKeyId")))
    if number and number >= 0 then
        local key = call(bag, "AddItem", "Base.Key1")
        call(key, "setKeyId", number)
        call(key, "setName", U().text("UI_SC_Broadcast_Key", "Radio station key"))
    end
    state.given = true
    return true
end

local function last()
    local state = story()
    local log = state and state.log
    return type(log) == "table" and log[#log] or nil
end

local function wrong()
    local row = last()
    return row ~= nil and row.heard == true and not row.right and row.written ~= row.voice
end

local function setRight()
    local state, row = story(), last()
    if not row or row.right then return false end
    row.right, row.written = true, row.voice
    state.exact = (state.exact or 0) + 1
    return true
end

local function recognised()
    local state = story()
    return state ~= nil and not state.knows and not state.silent and (tonumber(state.heard) or 0) >= 3
end
local function known() story().knows = true return true end

local function definitions()
    return {
        { name = "marla_first", start = "hello", label = "Ask what she's listening to", under = "check_in",
            available = function() local state = story() return state ~= nil and not state.met end,
            nodes = {
                hello = { text = { "There you are. Stand where I can see your mouth. This ear is gone, and the other one's packing.",
                    "I'm Marla. I did nights here for nineteen years. Nobody ever told me to stop." },
                    choices = { { label = "What are you listening to?", next = "mall" }, { label = "Are you all right up here?", next = "fine" } } },
                fine = { text = { "I've got coffee, three locked doors and a voice in my ear. I've had worse years." },
                    choices = { { label = "What voice?", next = "mall" } } },
                mall = { text = { "Somebody's sending from the Crossroads Mall. Every night, after dark. It started before all this.",
                    "I write it down. Small things. Where somebody went. How long they stood there." },
                    choices = { { label = "Who is it?", next = "who" }, { label = "What do they want?", next = "want" } } },
                who = { text = { "They don't say. I don't think they know I'm here." },
                    choices = { { label = "Can I listen too?", next = "give", gives = true } } },
                want = { text = { "Nothing. That's what I like about them." },
                    choices = { { label = "Can I listen too?", next = "give", gives = true } } },
                give = { text = { "Take this. Hold it, leave it on, and don't touch the dial.",
                    "Keep the earphones in. They come to the noise.",
                    "And the keys. Three doors down to the street. Lock them behind you.",
                    "If I've written something wrong, tell me. Nobody ever does." },
                    choices = { { label = "I will.", close = true } } },
            } },
        { name = "marla_notes", start = "page", label = "Ask what she wrote down", under = "check_in",
            available = function() return last() ~= nil end,
            values = function() local row = last() return { written = row and fit(row.written, 185) or "-", voice = row and fit(row.voice, 185) or "-" } end,
            nodes = {
                page = { text = { "Here. Last one on the page.", "{written}" },
                    choices = { { label = "That's not what they said.", next = "tell", when = wrong },
                        { label = "That was me. In the message.", next = "me", when = recognised, act = known }, { label = "Goodnight, Marla.", close = true } } },
                tell = { text = { "No? Slowly, then. Left side of me. No, my left." },
                    choices = { { label = "{voice}", next = "right", rights = true } } },
                me = { text = { "Was it.", "Then who's been telling them?" }, choices = { { label = "I don't know.", close = true } } },
                right = { text = { "Huh.", "That's a different night altogether.", "I'll write it again. Thank you." },
                    choices = { { label = "Goodnight, Marla.", close = true } } },
            } },
    }
end

-- Bound once a session, like an add-on's own conversations.
function M.bind()
    local Dialogue = SC.AddonDialogue
    local all = definitions()
    for _, talk in ipairs(SC.BroadcastEnding.talks()) do all[#all + 1] = talk end
    for _, source in ipairs(all) do
        if not Dialogue.has(OWNER, source.name) then
            for _, node in pairs(source.nodes) do
                for _, choice in ipairs(node.choices) do
                    if choice.gives then
                        choice.run = function()
                            local state = story()
                            if not state or not state.given and not M.give(player(), (marla())) then return false end
                            state.met = true
                            return true
                        end
                    elseif choice.rights then choice.run = setRight
                    elseif choice.act then choice.run = choice.act end
                    choice.available = choice.when
                end
            end
            local function plain(callback, id) return pcall(callback, id) end
            local accepted, reason, path = Dialogue.bind(OWNER, { name = source.name, start = source.start, nodes = source.nodes,
                values = source.values, topic = { label = source.label, under = source.under, available = source.available } },
                { maxValues = 32, enabled = function() return story() ~= nil end, values = plain, available = plain, run = plain,
                    invalid = function(name, where, why)
                        SC.Diagnostics.report("last-broadcast", nil, "conversation " .. tostring(name), tostring(where) .. " " .. tostring(why))
                    end })
            if accepted then accepted, reason, path = Dialogue.bindTopic(OWNER, source.name, "Living Fellows") end
            if not accepted then
                SC.Diagnostics.report("last-broadcast", nil, "conversation unavailable", source.name .. " " .. tostring(reason) .. " " .. tostring(path))
            end
        end
    end
end

function M.install()
    if M.listener then return true end
    if not Events or not Events.OnDeviceText then return false end
    M.listener = function(...) if SC.Broadcast.isActive() then M.onDeviceText(...) end end
    Events.OnDeviceText.Add(M.listener)
    return true
end

function M.reset() evening, expected, talkAt, seatAt = nil, {}, nil, 0 end

return M
