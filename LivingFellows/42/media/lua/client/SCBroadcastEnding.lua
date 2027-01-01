-- SPDX-License-Identifier: MIT
-- The Last Broadcast: what happens when the voice falls silent.
-- The player speaks into the dead microphone, or Marla sees the switch do
-- nothing. After that there is only static, and three evenings on which she
-- shows how she is. An evening counts only if it reached the player, beside
-- her or over the radio, so nobody misses what they were never told.
-- Asking her straight out, promising to stay or to take her along, and
-- evenings in her company each help. Without them she goes to the mall once
-- the player is far away. In the version without suicide she calls from
-- there and can be fetched, or walks home by herself. In the other one she
-- dies. That is said plainly; how is never shown, said or hinted at, and
-- nobody is blamed.
local SC = LivingFellows
local E = {}
SC.BroadcastEnding = E

local OWNER = "living-fellows"
-- In front of the chair at the dead monitors; her desk in the studio.
E.SEAT = { x = 13894, y = 5884, z = 0 }
E.DESK = { x = 883, y = 13044, z = 3 }
E.TAPE = { x = 13895, y = 5886, z = 0 }
E.CABINET = { x = 13895, y = 5887, z = 0 }
E.PAPER = { x = 884, y = 13044, z = 3 }
local STATION = { x = 883, y = 13044, range = 100000 }
local ENOUGH, LATE, HOME_NIGHTS, HEARD_ENOUGH = 3, 21.5, 5, 3
local clearing, cleared = nil, false

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    return (select(1, U().call(object, method, ...)))
end
local function story() return SC.Broadcast.story() end
local function gentle() return SC.Broadcast.isGentle() end

-- How much has been done for her. Three is enough, and no single thing is.
function E.care(state)
    return (state.asked and 2 or 0) + (state.promised and 1 or 0) + (tonumber(state.beside) or 0)
end

function E.safe(state) return state.withHer == true or E.care(state) >= ENOUGH end

local function silence(state)
    if state.silent then return false end
    state.silent = state.night or -1
    state.signs, state.signNight = 0, state.silent
    return true
end

-- Evenings ------------------------------------------------------------------

local SIGNS = {
    { beside = "Here. You have my headphones. I won't need them up here.",
        radio = { "It's Marla. I've put my headphones out for you.", "Come by whenever. <click>" } },
    { beside = "I've put your name on the tapes. All of them. So nobody has to guess.",
        radio = { "It's Marla. I've been labelling tapes.", "Your name's on all of them. <click>" } },
    { beside = "Slept like a child last night. I don't mind the quiet any more. Isn't that something.",
        radio = { "It's Marla. Slept fine.", "The quiet doesn't bother me any more. You take care of yourself. <click>" } },
}
local CALL = { "<bzzt> Is anybody there? It's Marla.", "I'm at the mall. There's nobody here.", "I'm all right. I'll sit here a while. <fzzt>" }
local STILL = { "<fzzt> It's Marla. Still at the mall.", "No hurry. I've got the chair." }
local BACK = { "<click> It's Marla. I'm home.", "I went to see who it was. It was a chair." }
local RELIEF = "I was going to walk out to the mall one of these nights. I'm not now. I wanted you to know that."

local function give(record)
    local bag, mine = call(record and record.actor, "getInventory"), call(SC.BroadcastMarla.player(), "getInventory")
    local phones = call(bag, "getFirstTypeRecurse", "Base.Headphones")
    if phones and mine then U().transferItemVerified(bag, mine, phones) end
end

-- What this evening is once the voice is gone, or nil while it still speaks.
-- done(received) runs when it is over: received is whether it reached the player.
function E.evening(state, night, together, record)
    if not state.silent then return nil end
    if state.gone then
        if state.home and not state.saidHome then
            return { lines = BACK, place = STATION, closing = together and BACK[2] or nil,
                done = function(received) if received then state.saidHome = true end end }
        end
        if gentle() and not state.found and not state.home then
            local first = not state.called
            return { lines = first and CALL or STILL,
                done = function(received) if received then state.called = true end end }
        end
        return { lines = SC.BroadcastMarla.static(night) }
    end
    if E.safe(state) then
        if state.saidSafe or not together then return { lines = SC.BroadcastMarla.static(night) } end
        return { lines = SC.BroadcastMarla.static(night), closing = RELIEF, done = function() state.saidSafe = true end }
    end
    local function beside() if together then state.beside = (state.beside or 0) + 1 end end
    local sign = state.signs < #SIGNS and night > state.signNight and SIGNS[state.signs + 1] or nil
    if not sign then return { lines = SC.BroadcastMarla.static(night), done = beside } end
    local number = state.signs + 1
    return { lines = together and SC.BroadcastMarla.static(night) or sign.radio, place = not together and STATION or nil,
        closing = together and sign.beside or nil,
        done = function(received)
            beside()
            if not received then return end
            state.signs, state.signNight = number, night
            if number == 1 and together then give(record) end
        end }
end

-- She goes -------------------------------------------------------------------

-- True when nothing else should happen this evening.
function E.leave(state, night, tod)
    if not state.silent or state.gone or E.safe(state) then return false end
    if state.signs < #SIGNS or night <= state.signNight or tod < LATE and tod >= 12 then return false end
    if not SC.BroadcastMarla.move(E.SEAT) then return false end
    state.gone, state.goneNight, state.seated = true, night, nil
    return true
end

local function square(at)
    local cell = type(getCell) == "function" and getCell() or nil
    return call(cell, "getGridSquare", at.x, at.y, at.z)
end

local function put(at, item, height)
    return item ~= nil and call(at, "AddWorldInventoryItem", item, 0.5, 0.5, height) ~= nil
end

local function cabinet()
    local objects = call(square(E.CABINET), "getObjects")
    for index = 0, math.min(tonumber(call(objects, "size")) or 0, 32) - 1 do
        local box = call(call(objects, "get", index), "getContainer")
        if box then return box end
    end
end

-- Her last tape: an ordinary evening, and every detail right.
function E.tape(state)
    local last = type(state.last) == "table" and state.last or {}
    local lines = { "Nothing on the air tonight, so I recorded the room." }
    if last.tod then
        local time = SC.BroadcastMemory.time(last.tod)
        lines[#lines + 1] = "You were up here " .. (time:find("^around") and "" or "at ") .. time .. ". "
            .. (last.rain and "It was raining." or "It was dry out.")
    end
    local count = tonumber(state.evenings) or 0
    if count > 1 then lines[#lines + 1] = "That makes " .. count .. " evenings you've sat with me." end
    for index = #(state.log or {}), 1, -1 do
        if state.log[index].right then
            lines[#lines + 1] = "You set me right once. I had it wrong and you had it word for word: " .. state.log[index].voice
            break
        end
    end
    lines[#lines + 1] = "You said goodnight. I heard it. I always heard you."
    lines[#lines + 1] = "Marla"
    return table.concat(lines, "\n\n")
end

local function paper(title, text)
    return SC.Notes.compose({ title = title, text = text, look = "handwritten", item = "Base.LetterHandwritten" })
end

-- On her desk, in both versions, the next time the studio loads.
local function leaveWord(state)
    if state.word then return end
    local at = square(E.PAPER)
    if at and put(at, paper("Note on the desk", "Gone out to the mall. I want to see who it was.\n\nThere's coffee.\n\nMarla"), 0.35) then
        state.word = true
    end
end

-- What she carried goes into the filing cabinet: nothing the player gave her
-- is lost. Then she is gone from the world, before anyone reaches the room.
local function lay(state, record)
    local bag, box = call(record.actor, "getInventory"), cabinet()
    local at = square(E.TAPE)
    if not at then return end
    if not state.emptied then
        local items, all = call(bag, "getItems"), {}
        for index = 0, math.min(tonumber(call(items, "size")) or 0, 400) - 1 do all[#all + 1] = call(items, "get", index) end
        for _, item in ipairs(all) do
            local clothing = U().instanceOf(item, "Clothing") and call(record.actor, "isEquippedClothing", item) == true
            if not clothing and not (box and U().transferItemVerified(bag, box, item)) then
                call(bag, "Remove", item)
                put(at, item, 0)
            end
        end
        state.emptied = true
    end
    if not state.tape then
        local name = call(call(SC.BroadcastMarla.player(), "getDescriptor"), "getForename")
        state.tape = put(at, paper("Tape: " .. tostring(name or "you"), E.tape(state)), 0.35)
    end
    if not SC.Actor.remove(record.actor) then return end
    SC.People.markFate(record, "died")
    state.laid = true
end

local function mourn(actor)
    for _, record in pairs(SC.Registry.records()) do
        if record.recruited == true and record.actor and not U().isDead(record.actor)
            and U().sameFloor(record.actor, actor) and (U().distance(record.actor, actor) or 99) <= 14 then
            SC.AddonDialogue.say(OWNER, record.id, "I wish she'd told us.")
            return
        end
    end
end

local function arrive(state, actor, record)
    if gentle() then
        -- Nobody is sent to fetch her out of a room full of them.
        if record and not cleared and not clearing and (U().distance(record.actor, actor) or 0) > 20 then
            clearing = SC.PlaceClearing.begin({ x = E.SEAT.x, y = E.SEAT.y, z = E.SEAT.z, radius = 6 }, actor)
            cleared = clearing ~= nil
        end
        return
    end
    if record and not state.laid then lay(state, record) end
    if state.laid then
        local x, y, z = U().position(actor)
        if x and math.floor(z) == E.SEAT.z and (x - E.SEAT.x) ^ 2 + (y - E.SEAT.y) ^ 2 <= 25 then
            state.found = true
            call(actor, "setHaloNote", U().text("UI_SC_Broadcast_Died", "Marla died here. She isn't coming back."))
            mourn(actor)
        end
    end
end

-- Once a second from SCBroadcastMarla while the story runs.
function E.pulse(state, actor, record, night)
    if state.coming and record and not SC.AddonDialogue.isOpen()
        and SC.CompanionControl.order(record.id, "follow") == true then state.coming = nil end
    if not state.gone then return end
    leaveWord(state)
    if state.found or state.home then return end
    arrive(state, actor, record)
    if gentle() and night and night - state.goneNight >= HOME_NIGHTS and SC.BroadcastMarla.move(E.DESK) then
        state.home, state.seated = true, nil
    end
end

-- The microphone -------------------------------------------------------------

function E.canSpeak(state)
    return state ~= nil and state.met == true and not state.silent
        and (state.knows == true or (tonumber(state.heard) or 0) >= HEARD_ENOUGH)
end

function E.speak(actor)
    local state = story()
    if not E.canSpeak(state) then return false end
    silence(state)
    state.answered = true
    call(actor, "setHaloNote", U().text("UI_SC_Broadcast_Answer", "\"That was me.\" The hiss stops."))
    return true
end

-- Marla saw the switch click and the light stay on. She isn't alone with it.
function E.sawIt(record)
    local state = story()
    if not state or not state.met or not record or not silence(state) then return false end
    state.withHer, state.saidSafe = true, true
    SC.AddonDialogue.say(OWNER, record.id, "I saw that. You turned it off, and it stayed. I don't think I want these on any more.")
    return true
end

function E.menu(playerIndex, context, objects, test)
    if test or not SC.Broadcast.isActive() then return end
    local actor = type(getSpecificPlayer) == "function" and getSpecificPlayer(playerIndex) or nil
    for _, object in ipairs(objects or {}) do
        if SC.BroadcastMall.isStuck(object) then
            if actor and E.canSpeak(story()) and (U().distance(actor, object) or 99) <= 2.5 then
                context:addOption(U().text("UI_SC_Broadcast_Speak", "Say something into the microphone"), actor, E.speak)
            end
            return
        end
    end
end

-- Conversations --------------------------------------------------------------

local function ask() local state = story() if state then state.asked = true end return state ~= nil end
local function promise() local state = story() if state then state.promised = true end return state ~= nil end
-- She comes along once the talk is over: setting off would cut it short.
local function come() story().coming = true return promise() end
local function fetched() local state = story() state.found, state.coming = true, true return true end
local function full() return not gentle() end

local function questions(list)
    local result = {
        { label = "Are you thinking about killing yourself?", next = "asked", when = full, act = ask },
        { label = "Are you thinking of going out there alone?", next = "walk", when = gentle, act = ask },
    }
    for _, choice in ipairs(list) do result[#result + 1] = choice end
    return result
end
local function offers()
    return { { label = "I'm staying tonight.", next = "stay", act = promise },
        { label = "Come with me. Don't sit here alone.", next = "come", act = come } }
end

function E.talks()
    return {
        { name = "marla_really", start = "fine", label = "Ask how she really is", under = "support",
            available = function()
                local state = story()
                return state ~= nil and state.silent ~= nil and (state.signs or 0) > 0 and not state.gone and not state.asked
            end,
            nodes = {
                fine = { text = { "Me? Fine. I'm always fine." },
                    choices = questions({ { label = "That's not what I asked.", next = "quiet" }, { label = "All right. Goodnight, Marla.", close = true } }) },
                quiet = { text = { "It's the quiet. I had somebody every night for months. Now I've got a clock." },
                    choices = questions({ { label = "I'm staying tonight.", next = "stay", act = promise }, { label = "Goodnight, Marla.", close = true } }) },
                asked = { text = { "Nobody ever asks it straight.", "Yes. Some nights. I had my coat on, the other evening." }, choices = offers() },
                walk = { text = { "I had my coat on, the other evening. It's a long way, and nobody at the end of it." }, choices = offers() },
                stay = { text = { "Then put the kettle on. And sit on my good side." }, choices = { { label = "I will.", close = true } } },
                come = { text = { "All right. Let me get my bag. The clock can mind itself." }, choices = { { label = "Take your time.", close = true } } },
            } },
        { name = "marla_mall", start = "hello", label = "Ask what she found", under = "check_in",
            available = function() local state = story() return state ~= nil and E.waiting(state) end,
            nodes = {
                hello = { text = { "You came. I didn't think that thing still carried.", "It was on when I got here. Nobody in the chair." },
                    choices = { { label = "Who was it?", next = "who" }, { label = "Are you all right?", next = "well" } } },
                who = { text = { "I don't know. I said my name, and nothing came back.", "Then I thought, I know somebody who answers." },
                    choices = { { label = "Let's go home.", close = true, act = fetched } } },
                well = { text = { "I am now. I wasn't, walking here. I'll tell you about it, but not in this room." },
                    choices = { { label = "Let's go home.", close = true, act = fetched } } },
            } },
    }
end

-- She sits in the mall, alive, and nobody has come yet.
function E.waiting(state) return gentle() and state.gone == true and not state.found and not state.home end

function E.install()
    if E.listener then return true end
    if not Events or not Events.OnFillWorldObjectContextMenu then return false end
    E.listener = function(...) E.menu(...) end
    Events.OnFillWorldObjectContextMenu.Add(E.listener)
    return true
end

function E.reset() clearing, cleared = nil, false end

return E
