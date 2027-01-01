-- SPDX-License-Identifier: MIT
-- The Last Broadcast: what the voice remembers about the player, and how it says it.
-- Plain data in, plain data out. No world scans, no actors, no random numbers: the
-- same save tells the same story. The reader that looks at the game lives elsewhere.

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local M = {}
SC.BroadcastMemory = M

local LIMIT, TOLD_LIMIT = 40, 60
local DAY = 24
-- Hours of game time.
local INSIDE, DOORWAY, SAFE, ASLEEP, AWAY = 0.05, 0.15, 0.05, 1, 0.05
local CHASED = 3
-- The strongest memories come first. Plain visits only fill an otherwise empty evening.
local WEIGHT = { left = 9, died = 8, returned = 7, waited = 6, slept = 5, hurt = 5, met = 4, ran = 3, entered = 1 }
-- The dead are few and quiet: at most one such message in this many days.
local DEATH_PAUSE = 72

local NOUNS = {
    { "pharmacy", "a pharmacy" }, { "church", "a church" }, { "library", "a library" }, { "bank", "a bank" },
    { "classroom", "a school" }, { "bar", "a bar" }, { "dining", "a diner" }, { "restaurant", "a diner" },
    { "medical", "a clinic" }, { "clinic", "a clinic" }, { "police", "a police station" },
    { "fire", "a fire station" }, { "gasstore", "a gas station" }, { "fossoil", "a gas station" },
    { "warehouse", "a warehouse" }, { "grocery", "a grocery store" }, { "store", "a store" }, { "shop", "a shop" },
    { "motelroom", "a motel" }, { "bedroom", "a house" }, { "livingroom", "a house" }, { "kitchen", "a house" },
}
-- Short room names must match whole: "bar" is not in "barn" or "barbershop".
local WHOLE = { bar = true, bank = true, fire = true, church = true }

function M.noun(rooms)
    for _, entry in ipairs(NOUNS) do
        for _, room in ipairs(rooms or {}) do
            if room == entry[1] or not WHOLE[entry[1]] and string.find(room, entry[1], 1, true) then return entry[2] end
        end
    end
    return "a building"
end

local ORDINAL = { ["1st"] = "First", ["2nd"] = "Second", ["3rd"] = "Third", ["4th"] = "Fourth", ["5th"] = "Fifth",
    ["6th"] = "Sixth", ["7th"] = "Seventh", ["8th"] = "Eighth", ["9th"] = "Ninth", ["10th"] = "Tenth" }
local ROAD = { St = "Street", Dr = "Drive", Rd = "Road", Ave = "Avenue", Ln = "Lane", Blvd = "Boulevard",
    Hwy = "Highway", Ct = "Court", Pl = "Place" }

-- "4th St" is how a map writes it. A voice says "Fourth Street".
function M.street(name)
    if type(name) ~= "string" or name == "" then return nil end
    local words = {}
    for word in string.gmatch(name, "%S+") do
        words[#words + 1] = ORDINAL[word] or #words > 0 and ROAD[(string.gsub(word, "%.$", ""))] or word
    end
    return table.concat(words, " ")
end

local HOURS = { "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven" }
function M.time(tod)
    local quarter = math.floor((tod % DAY) * 4 + 0.5)
    local hour, part = math.floor(quarter / 4) % DAY, quarter % 4
    local function name(h)
        h = h % DAY
        if h == 0 then return "midnight" elseif h == 12 then return "noon" end
        return HOURS[h % 12]
    end
    if part == 0 then return "around " .. name(hour) end
    if part == 1 then return "a quarter past " .. name(hour) end
    if part == 2 then return "half past " .. name(hour) end
    return "a quarter to " .. name(hour + 1)
end

function M.new() return { version = 1, moments = {}, told = {}, live = {} } end

local function finite(value) return type(value) == "number" and value == value and math.abs(value) < 1e9 end

-- A damaged save loses the damaged memories, never the whole story.
function M.clean(source)
    local doc = M.new()
    if type(source) ~= "table" or source.version ~= 1 then return doc end
    for n = 1, LIMIT do
        local row = type(source.moments) == "table" and source.moments[n]
        if type(row) == "table" and WEIGHT[row.kind] and finite(row.age) and finite(row.tod) then
            local kept = { kind = row.kind, age = row.age, tod = row.tod }
            for _, key in ipairs({ "place", "noun", "street", "name", "after" }) do
                if type(row[key]) == "string" then kept[key] = string.sub(row[key], 1, 80) end
            end
            if row.told == true then kept.told = true end
            doc.moments[#doc.moments + 1] = kept
        end
    end
    for n = 1, TOLD_LIMIT do
        local row = type(source.told) == "table" and source.told[n]
        if type(row) == "table" and finite(row.age) and type(row.kind) == "string" then
            doc.told[#doc.told + 1] = { age = row.age, kind = row.kind, place = type(row.place) == "string" and row.place or nil }
        end
    end
    if type(source.home) == "table" and type(source.home.place) == "string" and type(source.home.noun) == "string" then
        doc.home = { place = source.home.place, noun = source.home.noun,
            street = type(source.home.street) == "string" and source.home.street or nil }
    end
    return doc
end

-- kind and facts of something that did happen. Callers outside this file use it for
-- people: met and died with a name, left only when the player knew and could have helped.
function M.note(doc, kind, facts)
    if not WEIGHT[kind] or type(facts) ~= "table" or not finite(facts.age) or not finite(facts.tod) then return nil end
    local place = facts.place or {}
    local row = { kind = kind, age = facts.age, tod = facts.tod, place = place.id, noun = place.noun,
        street = place.street, name = facts.name, after = facts.after }
    doc.moments[#doc.moments + 1] = row
    while #doc.moments > LIMIT do table.remove(doc.moments, 1) end
    return row
end

-- One look at the player. seen = { age, tod, x, y, place = { id, noun, street } or nil,
-- chasers, wounds, asleep }.
function M.observe(doc, seen)
    local live = doc.live
    local place = seen.place
    local id = place and place.id or nil
    local moved = live.seen ~= nil and live.id ~= id
    live.seen = true
    if live.id ~= id then
        if live.id and live.inside then live.exits = live.exits or {} live.exits[live.id] = seen.age end
        live.id, live.since, live.inside, live.waited = id, seen.age, nil, nil
        live.x, live.y = seen.x, seen.y
    end
    if id and not live.inside and seen.age - live.since >= INSIDE then
        live.inside = true
        local left = live.exits and live.exits[id]
        local fled = live.fled == id
        if left and fled and seen.age - left >= AWAY and seen.age - left < DAY then
            M.note(doc, "returned", { age = live.since, tod = seen.tod - (seen.age - live.since), place = place })
            live.fled = nil
        elseif not left or seen.age - left >= DAY then
            M.note(doc, "entered", { age = live.since, tod = seen.tod - (seen.age - live.since), place = place })
        end
    end
    -- Still at the spot where they came in.
    if id and not live.waited then
        if math.abs(seen.x - live.x) > 2 or math.abs(seen.y - live.y) > 2 or (seen.chasers or 0) > 0 then live.waited = "no"
        elseif seen.age - live.since >= DOORWAY then
            live.waited = "yes"
            if not doc.home or doc.home.place ~= id then
                M.note(doc, "waited", { age = live.since, tod = seen.tod - (seen.age - live.since), place = place })
            end
        end
    end
    if (seen.chasers or 0) >= CHASED then
        if not live.chase then live.chase = { age = seen.age, tod = seen.tod, place = place or live.last, from = id } end
        live.chase.seen = seen.age
    elseif live.chase and (seen.chasers or 0) == 0 and seen.age - live.chase.seen >= SAFE then
        local chase = live.chase live.chase = nil
        -- Running means they got away from it, not that they stood and fought.
        if chase.from and chase.from ~= id then
            M.note(doc, "ran", { age = chase.age, tod = chase.tod, place = chase.place })
            live.fled = chase.from
        end
    end
    if finite(seen.wounds) then
        if live.wounds and seen.wounds > live.wounds then
            -- One fight is one memory, whatever else happened in between.
            local last
            for _, row in ipairs(doc.moments) do if row.kind == "hurt" then last = row.age end end
            if not last or seen.age - last >= 2 then
                -- Looks are seconds apart. Someone who changed place since the last one was hurt
                -- in either, so the place isn't told.
                M.note(doc, "hurt", { age = seen.age, tod = seen.tod, place = not moved and place or nil,
                    after = not moved and not place and "outside" or nil })
            end
        end
        live.wounds = seen.wounds
    end
    if seen.asleep and place then
        live.sleep = live.sleep or seen.age
        if seen.age - live.sleep >= ASLEEP and (not doc.home or doc.home.place ~= id) then
            M.note(doc, "slept", { age = live.sleep, tod = seen.tod - (seen.age - live.sleep), place = place })
            doc.home = { place = id, noun = place.noun, street = place.street }
        end
    else live.sleep = nil end
    if place then live.last = place end
end

local function where(row)
    local noun = row.noun or "a place"
    return row.street and noun .. " near " .. row.street or noun
end
local function capital(text) return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2) end

-- Facts only. What it means, and whose fault it is, is never said.
local LINES = {
    entered = function(row) return { "Somebody went into " .. where(row) .. ".", capital(M.time(row.tod)) .. "." } end,
    waited = function(row) return { "Somebody went into " .. where(row) .. ", " .. M.time(row.tod) .. ".", "They stood in the doorway a long time." } end,
    ran = function(row) return { "They ran from " .. where(row) .. ".", capital(M.time(row.tod)) .. ".", "They got away." } end,
    returned = function(row) return { "Somebody had to run from " .. where(row) .. ".", "Then they went back.", capital(M.time(row.tod)) .. "." } end,
    slept = function(row) return { "Somebody slept in " .. where(row) .. ".", "It wasn't their bed.", "They lay down " .. M.time(row.tod) .. "." } end,
    hurt = function(row) return { "Somebody got hurt " .. M.time(row.tod) .. ".", row.noun and "It was in " .. where(row) .. "."
        or row.after == "outside" and "They were out in the open." or nil } end,
    met = function(row) return { capital(M.time(row.tod)) .. ".", "Two people told each other their names.", row.name and "One of them was " .. row.name .. "." or nil } end,
    died = function(row) return { row.name .. ".", capital(M.time(row.tod)) .. (row.noun and ", in " .. where(row) or "") .. ".", "Has anyone said the name today?" } end,
    left = function(row) return { "They walked on.", row.name .. " waited" .. (row.noun and " in " .. where(row) or "") .. ".", "That was " .. M.time(row.tod) .. "." } end,
}

-- Marla hears the beginning and the end of a word, and guesses the middle.
local HEARD = {
    { "pharmacy", "farm" }, { "gas station", "bus station" }, { "fire station", "tire station" },
    { "police station", "peace station" }, { "grocery store", "storm" }, { "warehouse", "poorhouse" },
    { "doorway", "driveway" }, { "church", "porch" }, { "school", "pool" }, { "library", "dairy" }, { "clinic", "picnic" },
    { "diner", "mine" }, { "motel", "hotel" }, { "bank", "tank" }, { "bar", "car" }, { "shop", "ship" }, { "store", "storm" },
    { "house", "lighthouse" }, { "building", "wedding" },
}
local HEARD_TIME = { { "nine", "five" }, { "five", "nine" }, { "eleven", "seven" }, { "seven", "eleven" }, { "noon", "June" },
    { "ten", "two" }, { "two", "ten" }, { "three", "thirteen" }, { "eight", "eighteen" }, { "one", "nine" },
    { "four", "fourteen" }, { "six", "sixteen" }, { "midnight", "moonlight" } }
local HEARD_STREET = { Oak = "Coal", Main = "Rain", First = "Birch", Second = "Beacon", Third = "Bird", Fourth = "Forest",
    Fifth = "Smith", Sixth = "Sticks", Seventh = "Heaven", Eighth = "Hate", Ninth = "Knife", Tenth = "Tent" }

local function swap(text, from, to)
    local a, b = string.find(text, "%f[%w]" .. from .. "%f[%W]")
    if not a then return text, false end
    return string.sub(text, 1, a - 1) .. to .. string.sub(text, b + 1), true
end
local function first(text, pairsList)
    for _, pair in ipairs(pairsList) do
        local changed, done = swap(text, pair[1], pair[2])
        if done then return changed, true end
    end
    return text, false
end

-- clarity 1: place and street are wrong. 2: one small thing. 3: she hears every word.
function M.mishear(text, row, clarity)
    if clarity >= 3 then return text end
    local out, changed = text, false
    if row.street and string.find(out, row.street, 1, true) then
        local a, b = string.find(out, row.street, 1, true)
        local word, rest = string.match(row.street, "^(%S+)(.*)$")
        out = string.sub(out, 1, a - 1) .. (HEARD_STREET[word] and HEARD_STREET[word] .. rest or "a street I couldn't catch")
            .. string.sub(out, b + 1)
        changed = true
    end
    if clarity == 2 and changed then return out end
    local placed
    -- A funny mistake about the dead, or someone left behind, isn't funny. Only street and time go wrong.
    if row.noun and row.kind ~= "died" and row.kind ~= "left" then out, placed = first(out, HEARD) end
    if placed and clarity == 2 then return out end
    if not placed or not changed then out = first(out, HEARD_TIME) end
    return out
end

-- The evening's message, or nil for an evening of static. Marks what it tells.
function M.compose(doc, age, clarity)
    local best, score
    local lastPlace, lastDeath = doc.told[#doc.told] and doc.told[#doc.told].place, nil
    for _, row in ipairs(doc.told) do if row.kind == "died" or row.kind == "left" then lastDeath = row.age end end
    for _, row in ipairs(doc.moments) do
        local fresh = not row.told and age >= row.age and age - row.age <= 36
        local quiet = (row.kind == "died" or row.kind == "left") and (not row.name or lastDeath and age - lastDeath < DEATH_PAUSE)
        if fresh and not quiet and not (row.place and row.place == lastPlace) then
            -- Later in the day wins between equals: it is the one they still think about.
            local value = WEIGHT[row.kind] * 100 + row.age / 1e6
            if not score or value > score then best, score = row, value end
        end
    end
    if not best then return nil, "static" end
    local said = LINES[best.kind](best)
    local lines = {}
    for n = 1, 3 do if said[n] then lines[#lines + 1] = said[n] end end
    best.told = true
    -- The other memories of the same place and day are spent with it.
    for _, row in ipairs(doc.moments) do
        if row.place and row.place == best.place and math.abs(row.age - best.age) < 12 then row.told = true end
    end
    doc.told[#doc.told + 1] = { age = age, kind = best.kind, place = best.place }
    while #doc.told > TOLD_LIMIT do table.remove(doc.told, 1) end
    local voice = table.concat(lines, " ")
    return { kind = best.kind, voice = voice, written = M.mishear(voice, best, clarity), lines = lines }
end

-- The one message that never happened. Only for someone who has slept somewhere.
function M.neverHappened(doc)
    if not doc.home then return nil end
    return { kind = "never", voice = "Somebody never left " .. where(doc.home) .. ". The lamp is still on. They're listening to this.",
        happened = false }
end

return M
