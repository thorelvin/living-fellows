-- SPDX-License-Identifier: MIT
-- LF API Test Bench: a test add-on for Living Fellows modders. It calls
-- every function and event of Living Fellows API 1.4 (which keeps every
-- 1.0 to 1.3 call) on its own test people, a companion and a stranger it
-- spawns, and shows PASS, FAIL, SKIP or WAIT with the reason for each.
-- 1.4 calls that are planned but not built yet have rows that say so.
--
-- This file registers the bench, keeps the results and runs the tests one
-- at a time from its own tick. LFApiTestBenchDefine.lua makes every
-- definition at file load; LFApiTestBenchCases.lua holds the tests;
-- LFApiTestBenchPanel.lua is the window. Not shipped to players.
require "LFApiTestBenchPreview"
local API = require "LivingFellowsAPI"
if not API then return end

local B = {
    id = "lf-test.bench", id2 = "lf-test.bench-two", version = "1.0.0",
    load = {},        -- load-time call results, by name
    results = {},     -- row id -> { status, detail }
    rows = {},        -- row ids in display order
    cases = {},       -- row id -> case
    events = {},      -- event name -> { count, bad, recent, last }
    queue = {},
    people = {},      -- hand and stranger: { request, id, reason }
    armed = {},       -- hands-on and camp tests waiting for the player or the world
    options = { hurt = false, clear = false, protect = false, zombify = false },
    beats = 0,
    listeners = {},   -- event watchers set by this Run all's tests
    always = {},      -- event watchers kept for the whole session
}
LFApiTestBench = B
local STOP = {}

local function now()
    if type(getTimestampMs) == "function" then return getTimestampMs() end
    return 0
end
B.now = now

function B.player()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local player = getSpecificPlayer(0)
    if player and not player:isDead() then return player end
end

-- Registration as API 1.4: published, or the preview this file opened.
-- A second 1.4 add-on holds the save.section test, since an add-on has one
-- save section and the bench's own is save.data.
local preview = LFApiTestBenchPreview
B.published14 = API.supports("1.4") == true
B.previewOpen = preview ~= nil and preview.opened == true
B.api14 = B.published14 or B.previewOpen
B.apiAsked = "1.4"
if not B.api14 then
    B.unavailable = "API 1.4 is not open: another add-on registered before the bench. "
        .. "Load the bench before other Living Fellows add-ons."
    print("[LF API Bench] " .. B.unavailable)
    return
end
local lf, reason, path = API.addon {
    id = B.id, name = "LF API Test Bench", version = B.version, api = "1.4",
}
B.load["API.addon"] = { ok = lf ~= nil, reason = reason, path = path }
if not lf then
    B.unavailable = "registration refused: " .. tostring(reason) .. " at " .. tostring(path)
    print("[LF API Bench] " .. B.unavailable)
    return
end
B.lf = lf
local lf2, reason2 = API.addon {
    id = B.id2, name = "LF API Test Bench (second)", version = B.version, api = "1.4",
}
B.lf2 = lf2
B.load["API.addon second"] = { ok = lf2 ~= nil, reason = reason2 }

-- API.addon's refusals, checked at file load while registration is open.
local function addonRefusal(name, definition)
    local handle, why, field = API.addon(definition)
    B.load[name] = { ok = handle ~= nil, reason = why, path = field }
end
addonRefusal("addon:taken", { id = B.id, name = "Twice", version = "1.0.0", api = "1.4" })
addonRefusal("addon:id", { id = "Not An Id", name = "Bad id", version = "1.0.0", api = "1.4" })
addonRefusal("addon:definition", 5)
addonRefusal("addon:name", { id = "lf-test.bench-bad", name = "", version = "1.0.0", api = "1.4" })
addonRefusal("addon:version", { id = "lf-test.bench-bad", name = "Bad", version = "", api = "1.4" })
addonRefusal("addon:api", { id = "lf-test.bench-bad", name = "Bad", version = "1.0.0", api = "one" })
addonRefusal("addon:unsupported", { id = "lf-test.bench-bad", name = "Bad", version = "1.0.0", api = "9.0" })

-- Rows ---------------------------------------------------------------

local function shortText(value, limit)
    local text = tostring(value)
    limit = limit or 220
    if #text > limit then text = string.sub(text, 1, limit - 3) .. "..." end
    return text
end
B.shortText = shortText

-- A table as one line: sorted keys, nested tables shortened.
function B.describe(value, depth)
    if type(value) ~= "table" then return tostring(value) end
    depth = depth or 0
    if depth > 1 then return "{...}" end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(left, right) return tostring(left) < tostring(right) end)
    local parts = {}
    for _, key in ipairs(keys) do
        parts[#parts + 1] = tostring(key) .. "=" .. B.describe(value[key], depth + 1)
        if #parts >= 12 then parts[#parts + 1] = "..."; break end
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

function B.addRow(case)
    assert(case.id and not B.cases[case.id], "bench row id missing or taken: " .. tostring(case.id))
    B.cases[case.id] = case
    B.rows[#B.rows + 1] = case.id
    B.results[case.id] = { status = "", detail = case.hint or "" }
end

function B.set(id, status, detail)
    local row = B.results[id]
    if not row then return end
    row.status, row.detail, row.at = status, shortText(detail or "", 400), now()
    if status == "pass" or status == "fail" or status == "skip" then
        print("[LF API Bench] " .. string.upper(status) .. " " .. id .. " - " .. row.detail)
    end
    B.changed = true
end

function B.status(id)
    local row = B.results[id]
    return row and row.status or nil
end

function B.summary()
    local counts = { pass = 0, fail = 0, skip = 0, wait = 0, idle = 0 }
    for _, id in ipairs(B.rows) do
        local status = B.results[id].status
        if counts[status] then counts[status] = counts[status] + 1
        elseif status == "running" or status == "queued" then counts.wait = counts.wait + 1
        else counts.idle = counts.idle + 1 end
    end
    return counts
end

-- Events --------------------------------------------------------------

-- Required and optional fields of each public payload (docs/api/reference.md
-- and the 1.4 preview). A payload missing a required field, or with a field
-- of the wrong type, fails that event's row.
local S, N, T, F = "string", "number", "table", "boolean"
B.eventOrder = {
    "game.ready", "companion.recruited", "companion.died", "companion.left", "order.changed",
    "spawn.finished", "person.left", "person.died", "trip.departed", "trip.returned",
    "job.started", "job.finished", "activity.started", "activity.finished", "folk.met", "folk.recruited",
    "relationship.changed", "inventory.transferred", "move.reached", "move.finished", "escort.finished",
    "place.entered", "clear.finished", "dialogue.closed", "standoff.finished",
    "scenario.started", "quest.dropped",
}
B.eventSpec = {
    ["game.ready"] = { since = "1.0", need = { firstLoad = F, worldAgeHours = N },
        hint = "Comes once each time a game loads." },
    ["companion.recruited"] = { since = "1.0", need = { companion = S, at = N }, may = { source = S, key = S },
        hint = "Run all spawns the bench companion." },
    ["companion.died"] = { since = "1.0", need = { companion = S, at = N }, may = { cause = S },
        hint = "Tick 'Turn the bench companion' and press Finish, or let any companion die." },
    ["companion.left"] = { since = "1.0", need = { companion = S, reason = S, at = N }, may = { source = S },
        hint = "Finish sends the bench companion away; the event comes when they are gone." },
    ["order.changed"] = { since = "1.0", need = { companion = S, order = S, serial = N }, may = { previous = S },
        hint = "Run all gives the bench companion orders." },
    ["spawn.finished"] = { since = "1.3",
        need = { request = N, source = S, how = S, recruited = F, outcome = S },
        may = { key = S, id = S, reason = S }, hint = "Run all spawns the bench people." },
    ["person.left"] = { since = "1.3", need = { id = S, source = S, reason = S, at = N }, may = { key = S },
        hint = "Finish sends the bench stranger off; the event comes when they are gone." },
    ["person.died"] = { since = "1.3", need = { id = S, source = S, at = N }, may = { key = S },
        hint = "Comes when an add-on's stranger dies. The bench does not kill its stranger." },
    ["trip.departed"] = { since = "1.0", need = { trip = S, kind = S, members = T }, may = { category = S },
        hint = "Send companions on any trip. Search for supplies lists Bench supplies." },
    ["trip.returned"] = { since = "1.0", need = { trip = S, kind = S, members = T, outcome = S },
        may = { category = S }, hint = "Comes when a trip comes home." },
    ["job.started"] = { since = "1.1", need = { companion = S, kind = S, job = S },
        hint = "Needs an active camp with a resident on duty. Run all offers the bench job." },
    ["job.finished"] = { since = "1.1", need = { companion = S, kind = S, job = S, outcome = S },
        hint = "Comes when a camp job ends." },
    ["activity.started"] = { since = "1.1", need = { companion = S, kind = S },
        hint = "Needs camp downtime. Run all offers the bench activity." },
    ["activity.finished"] = { since = "1.1", need = { companion = S, kind = S, outcome = S },
        hint = "Comes when a downtime activity ends." },
    ["folk.met"] = { since = "1.2", need = { folk = S }, may = { person = S },
        hint = "Meet any Strange Folk, such as Quinn Bench, the bench's own." },
    ["folk.recruited"] = { since = "1.2", need = { folk = S, companion = S },
        hint = "Recruit any Strange Folk." },
    ["relationship.changed"] = { since = "1.4", need = { id = S, trust = N, bond = N, tier = S },
        hint = "Run all changes the bench companion's trust." },
    ["inventory.transferred"] = { since = "1.4", need = { id = S, receipt = S, toPerson = T, toPlayer = T },
        hint = "Run all swaps a pencil with the bench companion." },
    ["move.reached"] = { since = "1.4", need = { id = S, handle = S, point = N, round = N },
        may = { talk = S, talkReason = S }, hint = "Run all walks the bench companion along a route." },
    ["move.finished"] = { since = "1.4", need = { id = S, handle = S, outcome = S }, may = { reason = S },
        hint = "Run all moves the bench companion." },
    ["escort.finished"] = { since = "1.4", need = { id = S, handle = S, outcome = S },
        may = { reason = S, talk = S, talkReason = S }, hint = "Run all escorts the bench stranger." },
    ["place.entered"] = { since = "1.4", need = { handle = S, x = N, y = N, z = N },
        hint = "After Run all, walk out of the marked circle and back in." },
    ["clear.finished"] = { since = "1.4", need = { handle = S, outcome = S, removed = N, left = N },
        may = { reason = S }, hint = "Tick 'Clear zombies' before Run all." },
    ["dialogue.closed"] = { since = "1.4", need = { id = S, name = S, reason = S },
        hint = "After Run all, close the bench conversation." },
    ["standoff.finished"] = { since = "1.4", need = { handle = S, outcome = S, people = T, items = T },
        may = { reason = S }, hint = "Run all starts a standoff with the bench stranger and stops it." },
    ["scenario.started"] = { since = "1.4", need = { name = S, people = T },
        hint = "Comes once in a new world, after you pick a bench story and its people have come." },
    ["quest.dropped"] = { since = "1.4", need = { name = S },
        hint = "In More > Notebook, let the spare bench note go." },
}

local function payloadProblem(spec, payload)
    if type(payload) ~= "table" then return "payload is " .. type(payload) end
    for field, kind in pairs(spec.need) do
        if type(payload[field]) ~= kind then
            return field .. " is " .. type(payload[field]) .. ", expected " .. kind
        end
    end
    for field, value in pairs(payload) do
        local kind = spec.need[field] or spec.may and spec.may[field]
        if not kind then return "unexpected field " .. tostring(field) end
        if type(value) ~= kind then return field .. " is " .. type(value) .. ", expected " .. kind end
    end
end

function B.noteEvent(name, payload)
    local spec = B.eventSpec[name]
    local event = B.events[name]
    if not event then
        event = { count = 0, recent = {} }
        B.events[name] = event
    end
    event.count = event.count + 1
    local problem = payloadProblem(spec, payload)
    local copy = {}
    if type(payload) == "table" then
        for key, value in pairs(payload) do copy[key] = value end
    end
    event.last = copy
    event.recent[#event.recent + 1] = copy
    if #event.recent > 16 then table.remove(event.recent, 1) end
    local row = "event " .. name
    if problem then
        event.bad = problem
        B.set(row, "fail", "bad payload: " .. problem .. " " .. B.describe(copy))
    elseif not event.bad then
        B.set(row, "pass", "seen " .. event.count .. "x; last " .. B.describe(copy))
        if B.saved and type(B.saved.seen) == "table" and B.saved.seen[name] == nil then
            B.saved.seen[name] = shortText(B.describe(copy), 300)
        end
    end
    for _, list in ipairs({ B.always, B.listeners }) do
        for _, watcher in ipairs(list) do
            if watcher.event == name then watcher.fn(copy) end
        end
    end
end

-- The newest event payload of this name matching every field in fields.
function B.findEvent(name, fields)
    local event = B.events[name]
    if not event then return nil end
    for index = #event.recent, 1, -1 do
        local payload = event.recent[index]
        local matches = true
        for key, value in pairs(fields) do
            if payload[key] ~= value then matches = false end
        end
        if matches then return payload end
    end
end

function B.eventAllowed(name)
    local since = B.eventSpec[name].since
    return since ~= "1.4" or B.api14
end

-- Runner ---------------------------------------------------------------

local function context(case)
    local t = { case = case }
    function t.note(text)
        t.detail = text
        B.set(case.id, "running", text)
    end
    function t.stop(status, message)
        t.closed = true
        B.set(case.id, status, message)
        coroutine.yield(STOP)
    end
    function t.check(value, message)
        if not value then t.stop("fail", message) end
        return value
    end
    function t.skip(message) t.stop("skip", message) end
    function t.wait(ms) coroutine.yield(ms or 0) end
    function t.waitFor(test, ms, what)
        local deadline = now() + ms
        while true do
            local value = test()
            if value then return value end
            if now() > deadline then
                t.stop("fail", "timed out after " .. tostring(math.floor(ms / 1000)) .. " s waiting for " .. what)
            end
            coroutine.yield(250)
        end
    end
    -- A hands-on test: the row waits for the player; a callback ends it.
    function t.arm(text)
        t.closed = true
        B.set(case.id, "wait", text)
    end
    return t
end

local function begin(id)
    local case = B.cases[id]
    if not case then return nil end
    if case.since == "1.4" and not B.api14 then
        B.set(id, "skip", "needs API 1.4; the preview was closed when the bench loaded")
        return nil
    end
    if case.risky and not B.options[case.risky] then
        B.set(id, "skip", "not ticked: " .. case.riskyLabel)
        return nil
    end
    if case.needs then
        local missing = B.missing(case.needs)
        if missing then
            B.set(id, "skip", missing)
            return nil
        end
    end
    local t = context(case)
    B.set(id, "running", "running")
    return { id = id, t = t, co = coroutine.create(case.run), wakeAt = 0,
        deadline = now() + (case.timeoutMs or 60000) }
end

local function step()
    local current = B.current
    if not current then
        local id = table.remove(B.queue, 1)
        if not id then
            if B.running then
                B.running = false
                B.writeReport()
            end
            return
        end
        current = begin(id)
        if not current then return end
        B.current = current
    end
    local time = now()
    if time > current.deadline then
        B.current = nil
        B.set(current.id, "fail", "timed out after " .. tostring(math.floor((B.cases[current.id].timeoutMs or 60000) / 1000))
            .. " s" .. (current.t.detail and (" (" .. current.t.detail .. ")") or ""))
        return
    end
    if time < current.wakeAt then return end
    local okay, value = coroutine.resume(current.co, current.t)
    if not okay then
        B.current = nil
        B.set(current.id, "fail", "error: " .. tostring(value))
        return
    end
    if coroutine.status(current.co) == "dead" then
        B.current = nil
        if not current.t.closed then B.set(current.id, "pass", current.t.detail or "ok") end
        return
    end
    if value == STOP then
        B.current = nil
        return
    end
    current.wakeAt = time + (tonumber(value) or 0)
end

function B.onTick()
    if not B.lf then return end
    if not B.loadedSnapshot and B.lf.isActive() then B.snapshotLoad() end
    if not B.current and #B.queue == 0 then return end
    local okay, failure = pcall(step)
    if not okay then
        local id = B.current and B.current.id
        B.current, B.queue, B.running = nil, {}, false
        if id then B.set(id, "fail", "bench runner error: " .. tostring(failure)) end
        print("[LF API Bench] runner stopped: " .. tostring(failure))
    end
end

function B.busy() return B.current ~= nil or #B.queue > 0 end

-- Queues cases by plan, in row order.
local function queuePlan(plan)
    for _, id in ipairs(B.rows) do
        local case = B.cases[id]
        if case.plan == plan then
            B.queue[#B.queue + 1] = id
            B.set(id, "queued", "queued")
        end
    end
end

function B.runAll()
    if B.busy() then return false, "already running" end
    B.armed = {}
    B.listeners = {}
    B.rotateToken()
    queuePlan("all")
    B.running = true
    return true
end

function B.finish()
    if B.busy() then return false, "already running" end
    queuePlan("finish")
    B.running = true
    return true
end

-- One row, with the bench people first if it needs them.
function B.runOne(id)
    local case = B.cases[id]
    if not case or not case.run or B.busy() then return false end
    if case.needs and B.missing(case.needs) and B.cases["lf.people.spawn"] then
        B.queue[#B.queue + 1] = "lf.people.spawn"
    end
    B.queue[#B.queue + 1] = id
    B.set(id, "queued", "queued")
    B.running = true
    return true
end

-- Only rows that need no game world, for the author kit's stock VM.
function B.runLoadRows()
    for _, id in ipairs(B.rows) do
        if B.cases[id].plan == "all" and B.cases[id].loadRow then B.queue[#B.queue + 1] = id end
    end
    B.running = true
end

-- Bench people --------------------------------------------------------

function B.personId(role)
    local person = B.people[role]
    local id = person and person.id
    if id and B.lf.people.get(id) then return id end
end

function B.missing(needs)
    if needs == "player" then
        if not B.player() then return "needs a living player" end
        return nil
    end
    if B.personId(needs) then return nil end
    local person = B.people[needs]
    local why = person and person.reason or "not spawned yet"
    return "needs the bench " .. (needs == "hand" and "companion" or "stranger") .. " (" .. why .. ")"
end

-- Save round trip -----------------------------------------------------

-- One token file per save, named after the save's folder, so a Run all in
-- another save never stands in for this one.
local function tokenFile()
    local name = "game"
    pcall(function() name = tostring(getWorld():getWorld()) end)
    name = string.sub((string.gsub(name, "[^%w%-_]", "_")), 1, 60)
    return "saved-token-" .. name .. ".txt"
end

local function writeFile(name, text)
    if type(getFileWriter) ~= "function" then return false, "no file access here" end
    local okay, failure = pcall(function()
        local writer = getFileWriter(name, true, false)
        writer:write(text)
        writer:close()
    end)
    return okay, failure
end
B.writeFile = writeFile

local function readTokenFile()
    if type(getFileReader) ~= "function" then return nil end
    local okay, result = pcall(function()
        local reader = getFileReader(tokenFile(), false)
        if not reader then return nil end
        local found = {}
        local line = reader:readLine()
        while line do
            local key, value = string.match(line, "^(%a+)=(.*)$")
            if key then found[key] = value end
            line = reader:readLine()
        end
        reader:close()
        return found
    end)
    if okay then return result end
end

-- What the save held when this game loaded, and what the bench last wrote
-- to its file. Taken once, on the first tick with the add-on active.
function B.snapshotLoad()
    B.loadedSnapshot = true
    local saved = B.saved or {}
    B.loaded = { runs = saved.runs, token = saved.token }
    local section = B.saved2 or {}
    B.loaded2 = { runs = section.runs, token = section.token }
    B.fileRecord = readTokenFile()
end

-- Each Run all writes a fresh token to both save sections and to the file.
function B.rotateToken()
    if not B.loadedSnapshot then B.snapshotLoad() end
    local saved = B.saved
    if type(saved) ~= "table" then return end
    local runs = (tonumber(saved.runs) or 0) + 1
    local token = "t" .. tostring(runs) .. "-" .. tostring(math.floor(now() % 100000000))
    saved.runs, saved.token = runs, token
    if B.saved2 then B.saved2.runs, B.saved2.token = runs, token end
    writeFile(tokenFile(), "runs=" .. tostring(runs) .. "\ntoken=" .. token .. "\n")
end

-- Report -------------------------------------------------------------

function B.reportText()
    local counts = B.summary()
    local lines = {
        "LF API Test Bench report",
        "Living Fellows API " .. tostring(API.version) .. "; the bench runs API 1.4"
            .. (B.published14 and "" or " (preview)"),
        "PASS " .. counts.pass .. ", FAIL " .. counts.fail .. ", SKIP " .. counts.skip
            .. ", WAIT " .. counts.wait .. ", NOT RUN " .. counts.idle,
        "",
    }
    for _, id in ipairs(B.rows) do
        local case, row = B.cases[id], B.results[id]
        local status = row.status ~= "" and string.upper(row.status) or "NOT RUN"
        lines[#lines + 1] = status .. "  [" .. (case.since or "?") .. "] " .. id .. " - " .. row.detail
    end
    return table.concat(lines, "\n") .. "\n"
end

function B.writeReport()
    local text = B.reportText()
    B.lastReport = text
    return writeFile("report.txt", text)
end

-- The rest of the bench, then the tick.
require "LFApiTestBenchDefine"
require "LFApiTestBenchCases"

if Events and Events.OnTick and type(Events.OnTick.Add) == "function" then
    Events.OnTick.Add(B.onTick)
end
return B
