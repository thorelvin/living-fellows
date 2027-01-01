-- SPDX-License-Identifier: MIT
-- The Last Broadcast: every message is true, and says nothing about blame.

local M = LivingFellows.BroadcastMemory
local checks = 0
local function check(value, message) checks = checks + 1 assert(value, "broadcast check " .. checks .. ": " .. message) end
local function same(a, b, message) check(a == b, message .. ": " .. tostring(a) .. " / " .. tostring(b)) end

same(M.street("4th St"), "Fourth Street", "map street") same(M.street("Oak St"), "Oak Street", "plain street")
same(M.street("St Mary Rd"), "St Mary Road", "saint is not a street") same(M.street(""), nil, "no street")
same(M.time(12.3), "a quarter past noon", "noon") same(M.time(23.95), "around midnight", "midnight")
same(M.time(3.77), "a quarter to four", "quarter to") same(M.time(0.5), "half past midnight", "half")
same(M.noun({ "barn", "bedroom" }), "a house", "a barn is no bar") same(M.noun({ "bar" }), "a bar", "bar")
same(M.noun({ "zzz" }), "a building", "unknown")

local PHARMACY = { id = "p", noun = "a pharmacy", street = "Oak Street" }
local HOUSE = { id = "h", noun = "a house", street = "Fourth Street" }
local doc, clock = M.new(), 36
local function look(hours, place, x, more)
    local till = clock + hours
    while clock < till - 1e-9 do
        clock = clock + 0.01
        local seen = { age = clock, tod = clock % 24, x = x or 0, y = 0, place = place, chasers = 0, wounds = 0 }
        for key, value in pairs(more or {}) do seen[key] = value end
        M.observe(doc, seen)
    end
end
local function kinds() local out = {} for _, row in ipairs(doc.moments) do out[#out + 1] = row.kind end return table.concat(out, " ") end

-- In, run from it, back again: the real first day of a real save.
look(0.1, nil, 0) look(0.02, PHARMACY, 10) same(kinds(), "", "a step inside is not a visit")
look(0.1, PHARMACY, 20) same(kinds(), "entered", "visit")
look(0.05, PHARMACY, 20, { chasers = 5 }) look(0.1, nil, 60, { chasers = 5 }) same(kinds(), "entered", "still running")
look(0.15, nil, 90) same(kinds(), "entered ran", "got away")
look(0.1, PHARMACY, 20) same(kinds(), "entered ran returned", "went back")
local message = M.compose(doc, clock + 6, 1)
same(message.voice, "Somebody had to run from a pharmacy near Oak Street. Then they went back. Half past noon.", "voice")
same(message.written, "Somebody had to run from a farm near Coal Street. Then they went back. Half past noon.", "what Marla writes")
same(M.compose(doc, clock + 6, 1), nil, "the same place isn't told twice")

-- Fighting in place is not running. A chase that starts outdoors names no building.
doc, clock = M.new(), 60
look(0.08, HOUSE, 20) look(0.1, HOUSE, 20, { chasers = 6 }) look(0.2, HOUSE, 20) same(kinds(), "entered", "stood and fought")

-- The doorway.
doc = M.new() look(0.05, nil, 0) look(0.2, HOUSE, 5) same(kinds(), "entered waited", "stood in the doorway")
same(M.compose(doc, clock, 3).written, M.compose({ moments = { { kind = "waited", age = doc.moments[2].age, tod = doc.moments[2].tod, noun = "a house", street = "Fourth Street" } }, told = {} }, clock, 3).voice, "she hears every word in the end")

-- A new bed is told once, and becomes home.
doc, clock = M.new(), 70
look(0.1, HOUSE, 5, { x = 5 }) look(3, HOUSE, 9, { asleep = true }) same(select(2, string.gsub(kinds(), "slept", "")), 1, "slept once")
local count = #doc.moments look(20, nil, 50) look(0.1, HOUSE, 9) look(3, HOUSE, 9, { asleep = true }) same(#doc.moments, count, "own bed is no news")
local never = M.neverHappened(doc) same(never.voice, "Somebody never left a house near Fourth Street. The lamp is still on. They're listening to this.", "never happened")
same(never.happened, false, "marked as untrue") same(M.neverHappened(M.new()), nil, "no home, no lie")

-- Wounds: one memory, not one for each scratch. Old wounds at load are not news.
doc = M.new() look(0.1, nil, 0, { wounds = 2 }) same(kinds(), "", "old wounds") look(0.02, nil, 0, { wounds = 3 }) look(0.05, nil, 0, { wounds = 5 }) same(kinds(), "hurt", "hurt once") look(0.1, HOUSE, 9, { wounds = 5 }) look(0.02, HOUSE, 9, { wounds = 6 }) same(kinds(), "hurt entered", "one fight, one memory")

-- Hurt indoors, outdoors, or on the way: only what is certain is said.
local function wounded(before, after)
    doc, clock = M.new(), 80 look(0.02, before, 0) look(0.01, after, 0, { wounds = 1 })
    for _, row in ipairs(doc.moments) do if row.kind == "hurt" then return M.compose({ moments = { row }, told = {} }, clock, 3).voice end end
end
same(wounded(HOUSE, HOUSE), "Somebody got hurt around eight. It was in a house near Fourth Street.", "hurt indoors")
same(wounded(nil, nil), "Somebody got hurt around eight. They were out in the open.", "hurt outdoors")
same(wounded(HOUSE, PHARMACY), "Somebody got hurt around eight.", "hurt on the way")

-- One memory is one message, also when another place was told in between.
doc = M.new() M.note(doc, "ran", { age = 10, tod = 10, place = PHARMACY }) M.note(doc, "waited", { age = 11, tod = 11, place = HOUSE })
same(M.compose(doc, 12, 3).kind, "waited", "strongest first") same(M.compose(doc, 13, 3).kind, "ran", "then the other") same(M.compose(doc, 14, 3), nil, "then static")

-- The dead are few. Without a name nothing is said.
doc = M.new() local facts = { age = 100, tod = 4, place = HOUSE, name = "Bill Belinski" }
M.note(doc, "died", facts) same(M.compose(doc, 110, 3).voice, "Bill Belinski. Around four, in a house near Fourth Street. Has anyone said the name today?", "the dead")
M.note(doc, "left", { age = 120, tod = 0, name = "Eli" }) same(M.compose(doc, 125, 3), nil, "not so soon after") check(M.compose(doc, 155, 3) == nil, "and old news is never told late")
M.note(doc, "left", { age = 200, tod = 8, name = "Eli" }) same(M.compose(doc, 205, 3).voice, "They walked on. Eli waited. That was around eight.", "left behind")
M.note(doc, "died", { age = 300, tod = 4 }) same(M.compose(doc, 301, 3), nil, "no name, no message")

-- Every kind, every clarity: short enough to speak, no blame, never "you".
for _, kind in ipairs({ "entered", "waited", "ran", "returned", "slept", "hurt", "met", "died", "left" }) do
    for clarity = 1, 3 do for hour = 0, 23 do
        local d = M.new() M.note(d, kind, { age = 500, tod = hour, place = PHARMACY, name = "Ann Lee" })
        local m = M.compose(d, 505, clarity)
        check(#m.voice <= 189 and #m.written <= 189, kind .. " is too long")
        check(not string.find(string.lower(m.voice), "%f[%w]you"), kind .. " says you")
        if kind == "died" or kind == "left" then check(string.find(m.written, "pharmacy", 1, true), "no jokes about the dead") end
        if clarity == 3 then same(m.written, m.voice, "clear") else check(m.written ~= m.voice, kind .. " " .. hour .. " " .. clarity .. " was heard right too early: " .. m.written) end
    end end
end

-- Limits and damaged saves.
doc = M.new() for n = 1, 90 do M.note(doc, "entered", { age = n, tod = 1, place = { id = "b" .. n, noun = "a shop" } }) end same(#doc.moments, 40, "bounded")
local back = M.clean({ version = 1, moments = { { kind = "ran", age = 1, tod = 2, noun = 7 }, { kind = "nonsense", age = 1, tod = 1 }, 5, { kind = "met", age = 0 / 0, tod = 1 } }, told = "x", home = {} })
same(#back.moments, 1, "one good row") same(back.moments[1].noun, nil, "bad field dropped") same(#back.told, 0, "told") same(back.home, nil, "home") same(#M.clean(nil).moments, 0, "nothing saved")
same(M.note(M.new(), "nonsense", facts), nil, "unknown kind")
print("BROADCAST_MEMORY_PASS checks=" .. checks)
