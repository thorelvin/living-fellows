-- SPDX-License-Identifier: MIT
-- Run drafts through the public handle, including when the immediate refusal
-- list is full. Observe the real ledger without extending the public status.
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local checks, calls, messages, lookups = 0, 0, 0, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "draft " .. tostring(checks) .. " " .. message)
end
local function invoked() calls = calls + 1 end
print = function() messages = messages + 1 end
function require() return true end

local captured
local install = SC.ApiNpcDefinitions.install
SC.ApiNpcDefinitions.install = function(handle, record)
    captured = record
    return install(handle, record)
end
local function owner(id)
    return API.addon { id = id, name = "Studio", version = "1", api = "1.0" }
end
local lf = assert(owner("draft.price"))
local record = captured
SC.ApiNpcDefinitions.install = install
local duplicate, conflict = owner("draft.price")
check(duplicate == nil and conflict == "addon_id_taken", "two copies cannot occupy the same ID")
local validate, limits = lf.definitions.validate, lf.definitions.limits

local function person(key)
    return { key = key, identity = { gender = "female" } }
end
local function family(name)
    return { name = name, kind = "household", members = { person() } }
end
local function talk(name)
    return { name = name, start = "a", nodes = {
        a = { text = "Can you help?", choices = {
            { label = "Yes", next = "b", available = invoked, run = invoked },
        } },
        b = { text = "Thank you.", choices = { { label = "Bye", close = true } } },
    } }
end
local function visitor(name)
    return { name = name, identity = { forename = "June", surname = "Price", gender = "female" },
        appearance = { outfit = "Tourist" }, where = { rooms = { "GARAGE" } }, moves = "post" }
end

local cases = {
    { "groups", family, function(d) d.members = {} end, "group_definition_invalid", "members", 4, "group_limit_reached" },
    { "dialogue", talk, function(d) d.nodes.a.choices[1].close = true end,
        "dialogue_invalid", "nodes.a.choices[1]", 16, "dialogue_limit_reached" },
    { "npcs", function(name) return { name = name, modDataKey = "npc" .. name } end,
        function(d) d.modDataKey = " " end, "npc_invalid", "modDataKey", 2, "npc_limit_reached" },
    { "scenarios", function(name)
        return { name = name, label = "Arrival", description = "Two people outside.",
            people = { person("one"), person("two") }, run = invoked } end,
        function(d) d.people[2].key = "one" end, "scenario_invalid", "people[2].key", 2, "scenario_limit_reached" },
    { "note", function(name) return { name = name, title = "Home", text = "On the shelf." } end,
        function(d) d.item = "bad" end, "note_invalid", "item", 64, "note_limit_reached" },
    { "folk", visitor, function(d) d.identity.forename = "" end,
        "folk_definition_invalid", "identity.forename", 32, "folk_limit_reached" },
}
local function bad(kind, row, expected, field)
    local ok, reason, path = validate(kind, row)
    check(ok == false and reason == expected and path == field,
        kind .. " expected " .. expected .. " " .. field .. ", got " .. tostring(reason) .. " " .. tostring(path))
end
local function same(a, b)
    if type(a) ~= "table" then return a == b end
    if type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function snapshot(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = snapshot(v) end
    return copy
end
local function repeatChecks()
    local before, lines, callbacks = snapshot(record.definitionLedger), messages, calls
    for _, case in ipairs(cases) do
        local kind, make = case[1], case[2]
        local yes, no = make("pair"), make("pair")
        case[3](no)
        local original, broken = snapshot(yes), snapshot(no)
        for i = 1, 100 do
            local ok, reason, path = validate(kind, yes)
            check(ok == true and reason == nil and path == nil, "valid " .. kind)
            bad(kind, no, case[4], case[5])
        end
        check(same(yes, original) and same(no, broken), kind .. " left input alone")
    end
    check(same(record.definitionLedger, before), "entire ledger unchanged")
    check(messages == lines and calls == callbacks, "no diagnostics or author callbacks")
end

repeatChecks()
check(#lf.definitions.list() == 0, "no definitions queued")
for _, name in ipairs({ "jobs", "notes", "none" }) do
    bad(name, {}, "definition_kind_unsupported", "kind")
    local value, reason = limits(name)
    check(value == nil and reason == "definition_kind_unsupported", "unsupported limit " .. name)
end
for _, name in ipairs({ "folk", "npcs", "note", "scenarios" }) do
    check(select(2, limits(name)) == "definition_kind_unsupported", "only two public limit sets")
end

local before = messages
SCBridge = { addonEnglishText = function() lookups = lookups + 1 end }
local ref = family("story")
ref.label, ref.members[1].kit = { translate = "UI_Draft_Label" }, { "Base.Hammer", { note = "later" } }
check(validate("groups", ref), "translation and note may appear later")
ref.members[1].kit[2].note = "other:foreign"
bad("groups", ref, "group_definition_invalid", "members[1].kit[2]")
ref.label = { translate = "" }
bad("groups", ref, "group_definition_invalid", "label")
local localized = talk("story")
localized.nodes.a.text = { translate = "UI_Draft_Line" }
check(validate("dialogue", localized), "translation checks do not read the bridge")
localized.nodes.a.choices[1].next = "missing"
bad("dialogue", localized, "dialogue_invalid", "nodes.a.choices[1].next")
check(lookups == 0 and messages == before and calls == 0, "no bridge reads, callbacks or logs")
SCBridge = nil
local hostile = setmetatable({}, { __tostring = function() invoked(); return "bad" end })
local malformed = family("bad")
malformed.members[hostile] = person()
bad("groups", malformed, "group_definition_invalid", "members")
malformed = family("bad")
malformed.members[1].relationship = { [hostile] = 4 }
bad("groups", malformed, "group_definition_invalid", "members[1].relationship")
local nodes = talk("bad")
nodes.nodes[hostile] = nodes.nodes.b
bad("dialogue", nodes, "dialogue_invalid", "nodes")
check(calls == 0, "malformed keys cannot execute callbacks")

local gl = limits("groups")
check(same(gl, { maxPerAddon = 4, maxGlobal = 16, members = { min = 1, max = 4 },
    radius = { min = 1, max = 30 }, defaultRadius = { household = 20, bandits = 24 },
    kinds = { "household", "bandits" }, maxKitItems = 20,
    visitors = { "warn", "welcome", "ignore", "attack" } }), "group limits")
local initial = snapshot(gl)
gl.members.max, gl.defaultRadius.household, gl.kinds[1], gl.radius.min = 0, 0, "", 22
gl = limits("groups")
check(same(gl, initial), "fresh nested group limits")
local cap = family("cap")
cap.where = { at = { x = 100, y = 200, z = 0 }, radius = gl.radius.min }
for i = 2, gl.members.max do cap.members[i] = person() end
cap.members[1].kit = {}
for i = 1, gl.maxKitItems do cap.members[1].kit[i] = "Base.Nails" end
check(validate("groups", cap), "minimum radius and maximum kit and members")
cap.where.radius = gl.radius.max
check(validate("groups", cap), "maximum radius")
cap.where.radius = gl.radius.max + 1
bad("groups", cap, "group_definition_invalid", "where.radius")
cap.where.radius = gl.radius.min - 1
bad("groups", cap, "group_definition_invalid", "where.radius")
cap.where.radius = nil
cap.members[gl.members.max + 1] = person()
bad("groups", cap, "group_definition_invalid", "members")
cap.members[gl.members.max + 1] = nil
cap.members[1].kit[gl.maxKitItems + 1] = "Base.Nails"
bad("groups", cap, "group_definition_invalid", "members[1].kit")
cap.members[1].kit[gl.maxKitItems + 1] = nil

local dl = limits("dialogue")
check(same(dl, { maxNodes = 32, maxChoices = 8, maxLines = 4, maxTopicLabelBytes = 48,
    maxTextBytes = 189, maxValues = 32 }), "dialogue limits")
dl.maxNodes, dl.maxValues = 1, 1
dl = limits("dialogue")
check(dl.maxNodes == 32 and dl.maxValues == 32, "fresh dialogue limits")
local d = talk("cap")
local function bytes(n) return string.rep("a", n - 2) .. string.char(229) end
d.topic = { label = bytes(dl.maxTopicLabelBytes), under = "support" }
local line = d.nodes.a
line.text = {}
for i = 1, dl.maxLines do line.text[i] = bytes(dl.maxTextBytes) end
for i = 1, dl.maxChoices do line.choices[i] = { label = bytes(dl.maxTextBytes), close = true } end
for i = 3, dl.maxNodes do d.nodes["n" .. i] = d.nodes.b end
local full, failure, failedField = validate("dialogue", d)
check(full, "all dialogue ceilings, including multibyte labels and text " .. tostring(failure) .. " " .. tostring(failedField))
d.topic.label = d.topic.label .. "a"
bad("dialogue", d, "dialogue_invalid", "topic.label")
d.topic.label = "Topic"
line.text[1] = line.text[1] .. "a"
bad("dialogue", d, "dialogue_invalid", "nodes.a.text[1]")
line.text[1] = "Hello"
line.choices[1].label = line.choices[1].label .. "a"
bad("dialogue", d, "dialogue_invalid", "nodes.a.choices[1].label")
line.choices[1].label = "Answer"
line.text[dl.maxLines + 1] = "Extra"
bad("dialogue", d, "dialogue_invalid", "nodes.a.text")
line.text[dl.maxLines + 1] = nil
line.choices[dl.maxChoices + 1] = line.choices[1]
bad("dialogue", d, "dialogue_invalid", "nodes.a.choices")
line.choices[dl.maxChoices + 1] = nil
d.nodes.extra = d.nodes.b
bad("dialogue", d, "dialogue_invalid", "nodes")
d.nodes.extra = nil

for _, case in ipairs(cases) do
    local kind, make = case[1], case[2]
    local define = lf[kind == "note" and "notes" or kind].define
    local invalid = make("pair")
    case[3](invalid)
    local ok, why, path = define(invalid)
    check(ok == false and why == case[4] and path == case[5], "fresh registration agrees for " .. kind)
    check(define(make("pair")), "corrected name registered in " .. kind)
    check(validate(kind, make("pair")), "a taken name is structurally valid")
    for i = 2, case[6] do
        local entry = make("more" .. i)
        if i == 2 and kind == "dialogue" then entry = d end
        if i == 2 and kind == "groups" then entry = cap end
        check(define(entry), "all registration slots available for " .. kind)
    end
    local extra = make("extra")
    check(select(2, define(extra)) == case[7] and validate(kind, extra), "quota only at registration for " .. kind)
end

-- Exercise the shared quota as well. This catches leaks that did not consume
-- any slots on the original handle.
for n = 2, gl.maxGlobal / gl.maxPerAddon do
    local another = assert(owner("draft.more" .. n))
    for i = 1, gl.maxPerAddon do check(another.groups.define(family("m" .. i)), "global quota") end
end
local last = assert(owner("draft.last"))
check(select(2, last.groups.define(family("one"))) == "group_limit_reached", "global registration limit")
for i = 1, 65 do lf.groups.define(false) end
check(record.definitionLedger.immediateRefusals == 64, "refusal list at capacity")
repeatChecks()
check(Host.seal(), "seal")
repeatChecks()
check(same(gl, limits("groups")) and same(dl, limits("dialogue")), "limits remain available")
for _, case in ipairs(cases) do
    local define = lf[case[1] == "note" and "notes" or case[1]].define
    check(select(2, define(case[2]("late"))) == "api_sealed", "sealed " .. case[1])
end
SC_TEST_REPORT = "API_DRAFT_PASS kinds=6 pairs=100 rounds=3 checks=" .. tostring(checks)
