-- SPDX-License-Identifier: MIT
-- The public API, world save and owner event in stock Kahlua.
local SC = LivingFellows
local Q, H = SC.Quests, SC.ApiHost
local multiplayer = SC_TEST_GROUP == "api-quests-multiplayer"
local store, writes, clock, asleep, shown, logs = {}, 0, 1000, false, {}, {}
function isClient() return multiplayer end
function ModData.get(key) return store[key] end
function ModData.add(key, value)
    if SC_TEST_REFUSE then return false end
    store[key], writes = value, writes + 1
end
function print(line) logs[#logs + 1] = line end
function getText(key) return key end
function getSpecificPlayer() return {} end
SC.GameplayUtil.nowMs = function() return clock end
SC.GameplayUtil.isDead = function() return false end
SC.GameplayUtil.isSleeping = function() return asleep end
HaloTextHelper = { addText = function(_, line, _, r, g, b)
    assert(r == 255 and g == 255 and b == 255)
    shown[#shown + 1] = line
end }
SCBridge = { addonEnglishText = function(key)
    local n = tonumber(key:match("^Q_(%d+)$"))
    if n then return string.rep("s", n) end
end }

local function denied(expected, field, actual, reason, path)
    assert(not actual and reason == expected and path == field, "expected " .. expected .. "/" .. tostring(field)
        .. " got " .. tostring(reason) .. "/" .. tostring(path))
end
local function addon(name, api)
    return assert(SC.API.addon({ id = "quest." .. name, name = name, api = api or "1.4", version = "1" }))
end
local first, other, old = addon("first"), addon("other"), addon("old", "1.3")
assert(first.quests and not old.quests, "preview surface")
local ownerEvents, otherEvents = {}, {}
assert(first.events.on("quest.dropped", function(event) ownerEvents[#ownerEvents + 1] = event end)
    and other.events.on("quest.dropped", function(event) otherEvents[#otherEvents + 1] = event end)
    and not old.events.on("quest.dropped", function() end), "preview event")
local handles = {}
for i = 1, 30 do handles[i] = addon("bulk" .. i).quests end
local one, two = first.quests, other.quests
denied("api_unavailable", nil, one.list())
assert(H.seal())
SC.State.active = true
SC.ApiQuests.bindHost()
denied("api_unavailable", nil, one.list())
Q.start()
if multiplayer then
    denied("api_unavailable", nil, one.set("q", { title = "Quest" }))
    denied("api_unavailable", nil, one.get("q"))
    denied("api_unavailable", nil, one.finish("q"))
    denied("api_unavailable", nil, one.remove("q"))
    denied("api_unavailable", nil, one.list())
    return
end

local function rich()
    local steps = {}
    for i = 1, 8 do steps[i] = { text = { translate = "Q_120" }, done = false } end
    return { title = { translate = "Q_64" }, text = { translate = "Q_400" }, giver = { translate = "Q_96" },
        place = { translate = "Q_96" }, steps = steps, at = { x = -1000000, y = 1000000, z = 31 },
        canDrop = true, quiet = true }
end

local bad = {
    { false, "entry" }, { setmetatable({}, {}), "entry" }, { {}, "entry.title" },
    { { title = " " }, "entry.title" }, { { title = string.rep("x", 65) }, "entry.title" },
    { { title = { translate = "Q_65" } }, "entry.title" },
    { { title = { translate = "Q_bad" } }, "entry.title" },
}
local variants = {
    { "text", 401 }, { "giver", 97 }, { "place", 97 },
}
for _, t in ipairs(variants) do
    local value = { title = "Quest" }
    value[t[1]] = string.rep("a", t[2])
    bad[#bad + 1] = { value, "entry." .. t[1] }
end
for _, t in ipairs({
    { "quiet", 0, "quiet" }, { "canDrop", "true", "canDrop" }, { "extra", true, "extra" },
    { "at", false, "at" }, { "at", { x = 1, y = 1, extra = 2 }, "at.extra" },
    { "at", { x = 1.1, y = 1 }, "at.x" }, { "at", { x = 1, y = 1000001 }, "at.y" },
    { "at", { x = 1, y = 1, z = -33 }, "at.z" }, { "steps", true, "steps" },
    { "steps", { [2] = { text = "Sparse" } }, "steps" }, { "steps", { false }, "steps[1]" },
    { "steps", { { text = "Step", extra = true } }, "steps[1].extra" },
    { "steps", { { text = string.rep("a", 121) } }, "steps[1].text" },
    { "steps", { { text = "Step", done = 1 } }, "steps[1].done" },
}) do
    local value = { title = "Quest" }
    value[t[1]] = t[2]
    bad[#bad + 1] = { value, "entry." .. t[3] }
end
local steps = rich().steps
steps[9] = { text = "Step nine" }
bad[#bad + 1] = { { title = "Quest", steps = steps }, "entry.steps" }
for _, t in ipairs(bad) do denied("quest_invalid", t[2], one.set("q", t[1])) end
denied("quest_invalid", "name", one.set("Wrong", rich()))
denied("quest_invalid", "name", one.get(false))
denied("quest_invalid", "name", one.remove(""))
denied("quest_invalid", "name", one.finish({}))
denied("quest_invalid", "outcome", one.finish("q", "dropped"))
denied("quest_not_found", nil, one.get("q"))
denied("quest_not_found", nil, one.remove("q"))
denied("quest_not_found", nil, one.finish("q"))
assert(writes == 0)
local data = rich()
assert(one.set("q", data) and writes == 1 and #shown == 0, "creation once and quiet")
local rev = Q.revision()
assert(one.set("q", rich()) and writes == 1 and Q.revision() == rev, "idempotent set")
data.at.x, data.steps[1].text.translate = 0, "Q_1"
local row = one.get("q")
assert(row.at.x == -1000000 and row.steps[1].text.translate == "Q_120", "set copy")
row.at.x, row.steps[1].text.translate = 0, "Q_1"
row = one.get("q")
assert(row.at.x == -1000000 and row.steps[1].text.translate == "Q_120", "get copy")
assert(one.set("r", rich()) and one.set("q", { title = "Renewed", quiet = true }))
assert(one.list()[1] == "q" and one.list()[2] == "r", "stable creation order")
local twoOpen = Q.visible()
assert(twoOpen[1].name == "r" and twoOpen[2].name == "q", "page open rows are newest first")
twoOpen[1].title.translate = "Q_1"
assert(one.get("r").title.translate == "Q_64", "page rows are detached")
assert(not one.get("q").at and not one.get("q").steps and not one.get("q").giver, "whole replacement")
assert(not two.get("q"), "owner get")
assert(one.finish("q") and one.get("q").state == "done")
local done = writes
assert(one.finish("q", "done") and writes == done, "idempotent finish")
denied("quest_finished", nil, one.finish("q", "failed"))
denied("quest_finished", nil, one.set("q", rich()))
assert(one.remove("q") and one.set("q", rich()), "remove and reuse name")
assert(one.finish("r", "failed") and one.get("r").state == "failed")

local eventTask
H.events.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) eventTask = callback end,
    unregister = function() eventTask = nil end,
}, function() return 0 end)
assert(eventTask, "quest listener attaches the public event task")
local open = Q.visible()
local dropped
SC.Lifecycle.on("quest.dropped", "fixture", function(event, route)
    dropped = { name = event.name, owner = route.owner, state = one.get("q").state, writes = writes }
end)
assert(one.set("kept", { title = "Not for the player to drop", quiet = true }))
local kept = Q.visible()[1]
assert(kept.name == "kept" and not Q.drop(kept.owner, kept.name, kept.created) and one.get("kept").state == "open",
    "the player can only let go of what the add-on allows")
assert(one.remove("kept"))
assert(not Q.drop(open[1].owner, open[1].name, open[1].created - 1) and one.get("q").state == "open",
    "a button from an older page cannot drop a new entry of the same name")
SC_TEST_REFUSE = true
assert(not Q.drop(open[1].owner, open[1].name, open[1].created) and one.get("q").state == "open" and not dropped,
    "failed write is atomic")
SC_TEST_REFUSE = false
assert(Q.drop(open[1].owner, open[1].name, open[1].created) and dropped and dropped.name == "q"
    and dropped.owner == "quest.first" and dropped.state == "dropped" and dropped.writes == writes,
    "drop routes after saving and committing")
assert(not Q.drop(open[1].owner, open[1].name, open[1].created) and #shown == 0, "no repeat or drop thought")
local payload = { name = "copy_check", private = true }
SC.Lifecycle.notify("quest.dropped", payload, { owner = "quest.first" })
payload.name = "changed"
SC.Lifecycle.publishQuestDropped("quest.first", "INVALID!")
eventTask(0, 100)
assert(#ownerEvents == 2 and #otherEvents == 0, "only the owner receives valid drops")
assert(ownerEvents[1].name == "q" and ownerEvents[2].name == "copy_check" and ownerEvents[2].private == nil,
    "public payload copies only the name before queueing")
SC_TEST_GOLDEN = "quest.first\tquest.dropped\t" .. ownerEvents[1].name .. "\n"
    .. "quest.first\tquest.dropped\t" .. ownerEvents[2].name .. "\n"
    .. "quest.other\tno-events"
SC.Lifecycle.off("quest.dropped", "fixture")
assert(first.events.off("quest.dropped") and other.events.off("quest.dropped")
    and not SC.Lifecycle.has("quest.dropped") and not eventTask, "last public unsubscribe detaches its lifecycle listener")
assert(one.remove("q") and one.remove("r"))

-- The highest number belongs to an ending here. A new entry that reused it
-- after a load would be thrown away as damaged on the load after that.
assert(one.set("before", rich()) and one.finish("before"))
Q.reset()
Q.start()
assert(one.set("after", rich()))
Q.reset()
Q.start()
assert(one.get("before").state == "done" and one.get("after").state == "open", "numbers stay unique across loads")
assert(one.remove("before") and one.remove("after"))

for i = 1, 10 do assert(one.set("open" .. i, rich())) end
denied("quest_limit_reached", nil, one.set("overflow", rich()))
assert(one.set("open1", { title = "Edit at limit", quiet = true }))
for _, name in ipairs(one.list()) do assert(one.remove(name)) end
for i = 1, 21 do assert(one.set("e" .. i, rich()) and one.finish("e" .. i)) end
assert(#one.list() == 20 and one.list()[1] == "e2", "owner endings cap")
for _, name in ipairs(one.list()) do assert(one.remove(name)) end

for _, handle in ipairs(handles) do
    for i = 1, 10 do assert(handle.set("full" .. i, rich()) and handle.finish("full" .. i), "full book saves") end
end
assert(#store.LF_AddonsV1.quests == 300, "the world stores all 300 entries")
Q.reset()
Q.start()
for _, handle in ipairs(handles) do
    local names, last = handle.list(), handle.get("full10")
    assert(names and #names == 10 and last and last.steps[8].text.translate == "Q_120", "full book reloads")
end
assert(#shown == 0)
local ordered, absent = H.ordered(), nil
for i, record in ipairs(ordered) do if record.id == "quest.bulk2" then absent = table.remove(ordered, i) break end end
local _, endings = Q.visible()
assert(#endings == 290, "removed owner hidden")
assert(one.set("space", rich()))
ordered[#ordered + 1] = absent
local _, returned = Q.visible()
assert(#returned == 299 and not handles[2].get("full1") and handles[2].get("full2") and handles[1].get("full1"),
    "removed first, then oldest ending; rest return")
assert(two.set("space", rich()) and not handles[1].get("full1"), "oldest loaded ending evicted")

for _, handle in ipairs(handles) do for _, name in ipairs(handle.list()) do assert(handle.remove(name)) end end
assert(one.remove("space") and two.remove("space"))
for _, handle in ipairs(handles) do for i = 1, 10 do assert(handle.set("full" .. i, rich())) end end
denied("quest_limit_reached", nil, one.set("overflow", rich()))
local count = #logs
Q.reset()
local damaged = store.LF_AddonsV1.quests
damaged[1].data.title = false
damaged[2].data.title = function() end
Q.start()
assert(#logs == count + 2 and string.find(logs[count + 1], "skipped damaged entry 1", 1, true)
    and string.find(logs[count + 2], "skipped damaged entry 2", 1, true), "each damaged row logged once")
assert(#handles[1].list() == 8 and #handles[2].list() == 10, "an uncopyable row does not quarantine its neighbors")
store.LF_AddonsV1.scenario = { broken = function() end }
local story, why = H.save.field("scenario", { depth = 4, entries = 64 }).read()
assert(story == nil and why == "api_data_invalid", "ordinary save fields still reject uncopyable values")
rev = Q.revision()
H.disable(absent, "all", "test")
assert(Q.revision() ~= rev, "an open page notices that an add-on was turned off")
denied("api_unavailable", nil, handles[2].list())
assert(#Q.visible() == 288 and #store.LF_AddonsV1.quests == 300, "disabled owner kept, hidden")
Q.reset()
local unknown = function() end
store.LF_AddonsV1.quests = unknown
count = #logs
Q.start()
Q.start()
denied("api_unavailable", nil, one.set("overflow", rich()))
assert(store.LF_AddonsV1.quests == unknown and #logs == count + 1, "unreadable field untouched and logged once")

Q.reset()
store.LF_AddonsV1.quests = {}
Q.start()
assert(SC.AddonPlayer.think("quest.other", "Another thought") and one.set("hear", { title = "Hear" }))
assert(#shown == 1, "never overlap another add-on's halo")
clock = 6000
Q.pulse()
assert(shown[2] == "UI_SC_Notebook_New", "deferred creation")
assert(not SC.AddonPlayer.think("quest.other", "Another thought"))
assert(one.set("hear", { title = "Update", steps = { { text = "Try", done = true } } }))
assert(one.finish("hear"))
clock = 15999
Q.pulse()
assert(#shown == 2, "ten-second spacing")
clock = 16000
Q.pulse()
assert(shown[3] == "UI_SC_Notebook_DoneThought")
asleep = true
assert(one.set("late", { title = "Late" }) and one.set("later", { title = "Later" }))
assert(one.finish("late", "failed") and one.finish("later", "failed"))
clock = 26000
Q.pulse()
assert(#shown == 3, "asleep")
asleep = false
Q.pulse()
assert(shown[4] == "UI_SC_Notebook_New")
clock = 36000
Q.pulse()
assert(shown[5] == "UI_SC_Notebook_FailedThought")
clock = 46000
Q.pulse()
assert(#shown == 5, "one pending per kind")
asleep = true
assert(one.set("expired", { title = "Expired" }))
clock, asleep = 106000, false
Q.pulse()
assert(#shown == 5, "60s expiry")
