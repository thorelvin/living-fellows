-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
local F = {}
LFDefinitionStatusFixture = F

local function addon(id, name, version)
    return assert(API.addon { id = "fixture." .. id, name = name or "Definition status",
        version = "1", api = version or "1.0" })
end

local function nothing() end
local function yes() return true end
local missing = { translate = "UI_LFDefinitionStatusMissing" }

local function behavior(name)
    return { name = name, tier = "idle", intervalMs = 1000, propose = nothing }
end
local function timed(name)
    return { name = name, start = nothing }
end
local function order(name, label)
    return { name = name, label = label or "Check the doorway", menu = "person", available = yes, apply = nothing }
end
local function npc(name)
    return { name = name, modDataKey = "DefinitionStatusNpc" }
end
local function target(name)
    return { name = name, modDataKey = "DefinitionStatusTarget", rule = "ignore" }
end
local function job(name, label)
    return { name = name, label = label or "Check the yard", affinity = { generalist = 5 },
        intervalMs = 30000, retryMs = 30000, limit = 1, plan = nothing }
end
local function activity(name, label)
    return { name = name, label = label or "Stretch", family = "habits", place = "point", pose = "work_hands",
        durationMs = 3000, cooldownMs = 60000, candidate = nothing }
end
local function conversation(name, text, topic)
    return { name = name, start = "meet", topic = topic,
        nodes = { meet = { text = text, choices = { { label = "Thanks.", close = true } } } } }
end
local function supply(name, label)
    return { name = name, label = label or "Stationery", items = { "Base.Pencil" } }
end
local function folk(name, forename)
    return { name = name, identity = { forename = forename, surname = "Vale", gender = "female" },
        appearance = { outfit = "Farmer" }, where = { roomContains = { "kitchen" } }, moves = "post" }
end
local function group(name, label)
    return { name = name, label = label, kind = "household", members = { { identity = { gender = "female" } } } }
end
local function interaction(name, label)
    return { name = name, label = label, available = yes, run = nothing }
end
local function scenario(name, label)
    return { name = name, label = label, description = "A short walk out.",
        people = { { key = "guide", identity = { gender = "female" } } } }
end

-- Earlier add-ons fill all but one slot for kinds whose checks are capacity-based.
for index = 1, 4 do
    local pad = addon("a-definition-pad" .. index)
    for item = 1, (index == 4 and 2 or 4) do
        assert(pad.behaviors.define(behavior("walk" .. item)))
        assert(pad.timedActions.define(timed("wait" .. item)))
    end
    for item = 1, (index == 4 and 1 or 2) do
        assert(pad.npcs.define(npc("npc" .. item)))
        assert(pad.targets.define(target("target" .. item)))
    end
end

local lf = addon("b-definitions")
F.main = lf
local expected = {}
F.expected = expected

-- A bad definition never takes a good one of its kind with it.
local function pair(kind, good, bad, reason, path)
    local handle = kind == "note" and lf.notes or lf[kind]
    assert(handle.define(good))
    assert(handle.define(bad))
    expected[#expected + 1] = { kind, good.name, "ready" }
    expected[#expected + 1] = { kind, bad.name, "refused", reason, path }
end

pair("behaviors", behavior("good"), behavior("bad"), "definition_limit_reached", "name")
pair("dialogue", conversation("good", "The lane is quiet."), conversation("bad", missing),
    "text_key_not_found", "nodes.meet.text[1]")
pair("downtime", activity("good"), activity("bad", missing), "text_key_not_found", "label")
pair("folk", folk("good", "Rowan"), folk("bad", missing), "text_key_not_found", "identity.forename")
pair("groups", group("good", "Household"), group("bad", missing), "text_key_not_found", "label")
pair("interactions", interaction("good", "Check in"), interaction("bad", missing), "text_key_not_found", "label")
pair("jobs", job("good"), job("bad", missing), "text_key_not_found", "label")
pair("note", { name = "good", title = "Letter from Tom", text = "I waited two days." },
    { name = "bad", title = "Letter from Tom", text = missing }, "text_key_not_found", "text")
pair("npcs", npc("good"), npc("bad"), "npc_limit_reached", "name")
pair("orders", order("good"), order("bad", missing), "text_key_not_found", "label")
pair("scenarios", scenario("good", "A fresh start"), scenario("bad", missing), "text_key_not_found", "label")
pair("supplies", supply("good"), supply("bad", missing), "text_key_not_found", "label")
pair("targets", target("good"), target("bad"), "target_rule_limit_reached", "name")
pair("timedActions", timed("good"), timed("bad"), "definition_limit_reached", "name")
assert(lf.voice.define("good", { common = { "Good to see you." } }))
assert(lf.voice.extend("ambient.fog", { common = { missing } }))
expected[#expected + 1] = { "voice", "good", "ready" }
expected[#expected + 1] = { "voice", "ambient.fog", "refused", "text_key_not_found", "lines.common[1]" }

for index, row in ipairs(lf.definitions.list()) do
    assert(row.kind == expected[index][1] and row.name == expected[index][2] and row.state == "queued"
        and not row.reason and not row.fieldPath, "accepted definition queued in call order: " .. index)
end
assert(#lf.definitions.list() == #expected, "file-load count")
assert(lf.definitions.get("voice", "ambient.fog").state == "queued", "extension topic is its local name")
assert(lf.events.on("game.ready", function() F.atReady = lf.definitions.list() end))

local edge = addon("c-definition-edge")
F.edge = edge
-- A missing item list makes the first attempt fail without holding the name.
local refused, reason, path = edge.supplies.define { name = "again", label = "Stationery", items = {} }
assert(refused == false and reason == "supply_items_invalid", "immediate refusal")
assert(edge.supplies.define(supply("again")))
local duplicate, duplicateReason, duplicatePath = edge.supplies.define(supply("again"))
assert(duplicate == false and duplicateReason == "supply_name_taken" and duplicatePath == "name",
    "define retains original return values")
assert(edge.definitions.get("supplies", "again").state == "queued", "name holder replaces earlier refusal in get")
assert(edge.dialogue.define(conversation("topic", "Take the back road.",
    { label = missing, under = "get_to_know" })))
for _ = 1, 63 do assert(not edge.supplies.define(7)) end
local queued = edge.definitions.list()
assert(#queued == 66 and queued[66].name == nil and queued[66].state == "refused", "refused row cap and omitted name")

F.missingName = addon("d-definition-no-name", missing)
assert(F.missingName.voice.define("greeting", { common = { "Hello there." } }))
F.failedSave = addon("e-definition-failed-save")
assert(F.failedSave.voice.define("greeting", { common = { "All right, then." } }))
assert(F.failedSave.save.section { depth = 1, entries = 8, capture = function() return {} end,
    restore = function() return false end })

F.legacy = addon("f-definition-legacy", nil, "1.0")
assert(type(F.legacy.definitions.list) == "function")
assert(F.legacy.events.on("game.ready", function(payload) F.legacyReady = payload end))
assert(F.legacy.jobs.define(job("good")))
assert(F.legacy.jobs.define(job("bad", missing)))

F.fault = addon("aa-definition-work-fault")
assert(F.fault.orders.define(order("one")))
assert(F.fault.orders.define(order("two")))
assert(F.fault.behaviors.define(behavior("one")))
assert(F.fault.timedActions.define(timed("one")))

F.atomic = addon("g-definition-atomic")
assert(F.atomic.jobs.define(job("good")))
assert(F.atomic.jobs.define(job("bad")))
assert(F.atomic.jobs.define(job("later")))
assert(F.atomic.downtime.define(activity("good")))
assert(F.atomic.downtime.define(activity("bad")))
assert(F.atomic.downtime.define(activity("later")))
assert(F.atomic.voice.extend("ambient.fog", { common = { "The fog hides the fence." } }))
assert(F.atomic.voice.extend("ambient.fog", { common = { "The fog hides the fence." } }))
assert(F.atomic.voice.define("later", { common = { "See you at home." } }))
