-- SPDX-License-Identifier: MIT
-- The bench's rows in the order Run all takes them.
--   plan "all"     Run all queues it (hands-on rows arm and wait for you)
--   plan "finish"  Finish queues it
--   no plan        it fills in from events or from your own play
-- A row's run(t) uses t.check, t.skip, t.wait and t.waitFor; a failed check
-- ends the row with the message.
local B = LFApiTestBench
local API = require "LivingFellowsAPI"
local lf, lf2 = B.lf, B.lf2
local C = {}

local function row(case) B.addRow(case) end

-- Helpers -------------------------------------------------------------------

function C.loaded(t, name)
    local result = B.load[name]
    t.check(result ~= nil, name .. " was never called at file load")
    t.check(result.ok, name .. " was refused at file load: " .. tostring(result.reason)
        .. (result.path and (" at " .. tostring(result.path)) or ""))
    return result.value
end

-- A load-time call that had to be refused with this reason (and path).
function C.refusedAtLoad(t, name, reason, path)
    local result = B.load[name]
    t.check(result ~= nil, name .. " was never called at file load")
    t.check(not result.ok and result.reason == reason and (path == nil or result.path == path),
        name .. ": got " .. tostring(result.ok) .. "/" .. tostring(result.reason) .. " at "
            .. tostring(result.path) .. ", expected " .. reason .. (path and (" at " .. path) or ""))
end

-- A call made now that must be refused with this reason (and path).
function C.refused(t, label, reason, path, ...)
    local value, why, field = ...
    t.check((value == nil or value == false) and why == reason and (path == nil or field == path),
        label .. ": got " .. tostring(value) .. "/" .. tostring(why) .. " at " .. tostring(field)
            .. ", expected " .. reason .. (path and (" at " .. path) or ""))
end

function C.position(object)
    return math.floor(object:getX()), math.floor(object:getY()), math.floor(object:getZ())
end

function C.square(x, y, z)
    local cell = getCell and getCell()
    return cell and cell:getGridSquare(x, y, z)
end

-- A walkable square with nobody standing on it.
function C.freeSquare(square)
    if square == nil or not square:TreatAsSolidFloor() or not square:isFree(false) then return false end
    local movers = square:getMovingObjects()
    return movers == nil or movers:size() == 0
end

-- A free floor square on rings from inner to outer meters around (x, y),
-- not in avoid (a set of "x:y" keys).
function C.freeNear(x, y, z, inner, outer, avoid)
    for radius = inner, outer do
        for dx = -radius, radius do
            for _, dy in ipairs({ -radius, radius }) do
                for _, offset in ipairs({ { dx, dy }, { dy, dx } }) do
                    local px, py = x + offset[1], y + offset[2]
                    if not (avoid and avoid[px .. ":" .. py]) and C.freeSquare(C.square(px, py, z)) then
                        return { x = px, y = py, z = z }
                    end
                end
            end
        end
    end
end

-- The farthest free square, inner to outer meters out, along a straight line
-- from x, y with no wall, window or door between any two steps. A spot picked
-- by distance alone can sit behind a wall, and the walk there becomes a climb.
local DIRECTIONS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 } }
function C.clearLine(x, y, z, inner, outer, avoid)
    for _, direction in ipairs(DIRECTIONS) do
        local dx, dy = direction[1], direction[2]
        local previous, best = C.square(x, y, z), nil
        for step = 1, outer do
            local square = C.square(x + dx * step, y + dy * step, z)
            if not C.freeSquare(square) or previous:isBlockedTo(square) then break end
            if dx ~= 0 and dy ~= 0 then
                local side1, side2 = C.square(x + dx * step, y + dy * (step - 1), z), C.square(x + dx * (step - 1), y + dy * step, z)
                if not side1 or not side2 or previous:isBlockedTo(side1) or previous:isBlockedTo(side2) then break end
            end
            local px, py = x + dx * step, y + dy * step
            if step >= inner and not (avoid and avoid[px .. ":" .. py]) then best = { x = px, y = py, z = z } end
            previous = square
        end
        if best then return best end
    end
end

function C.actorOf(id)
    local person = lf.people.get(id)
    return person
end

-- Calls fn until it succeeds or gives a reason outside retry, for up to ms.
function C.retry(t, ms, retry, fn)
    local deadline = B.now() + ms
    while true do
        local value, why, field = fn()
        if value ~= nil and value ~= false then return value, why, field end
        if not retry[why] or B.now() > deadline then return value, why, field end
        t.wait(1000)
    end
end

function C.watch(event, fn)
    B.listeners[#B.listeners + 1] = { event = event, fn = fn }
end

function C.assist(name, ...)
    local helper = B.assist and B.assist[name]
    if type(helper) == "function" then pcall(helper, ...) end
end

local BUSY = { companion_busy = true, danger_nearby = true, person_busy = true }
local SPEECH = { speech_cooldown = true, speech_limit_reached = true, speech_unavailable = true }

-- File load and plain calls ------------------------------------------------

row { id = "API.version", plan = "all", loadRow = true, run = function(t)
    t.check(type(API.version) == "string" and string.match(API.version, "^%d+%.%d+$") ~= nil,
        "API.version is " .. tostring(API.version))
    t.check(type(API.deprecated) == "table", "API.deprecated is " .. type(API.deprecated))
    t.note("API " .. API.version .. "; API.deprecated is a table")
end }

row { id = "lf.definitions.list", plan = "all", loadRow = true, run = function(t)
    local queued = B.definitionsAtLoad
    t.check(queued and queued[1] and queued[1].state == "queued" and queued[1].reason == nil,
        "the greeting must be queued during file load")
    local rows = lf.definitions.list()
    t.check(rows[1] and rows[1].kind == "voice" and rows[1].name == "hello" and rows[1].state == "ready",
        "the first definition must be the ready greeting")
    t.check(rows[2] and rows[2].kind == "voice" and rows[2].name == nil and rows[2].state == "refused"
        and rows[2].reason == "voice_name_invalid" and rows[2].fieldPath == "name",
        "the bad voice name must appear as an immediate refusal")
    rows[1].state = "refused"
    t.check(lf.definitions.list()[1].state == "ready", "definition rows must be copies")
end }

row { id = "lf.definitions.get", plan = "all", loadRow = true, run = function(t)
    local queued = B.jobAtLoad
    t.check(queued and queued.state == "queued" and queued.name == "look_around",
        "the bench job must be readable before binding")
    local job = lf.definitions.get("jobs", "look_around")
    t.check(job and job.kind == "jobs" and job.name == "look_around" and job.state == "ready"
        and job.reason == nil, "the bench job must be ready")
    C.refused(t, "unknown definition", "definition_not_found", nil, lf.definitions.get("jobs", "missing"))
end }

row { id = "API.supports", plan = "all", loadRow = true, run = function(t)
    t.check(API.supports("1.0") == true and API.supports("1.1") == true and API.supports("1.2") == true,
        "API 1.0, 1.1 and 1.2 must be supported")
    for _, version in ipairs({ "1.2", "1.3", "1.4", "1.5", "2.0" }) do
        t.check(API.supports(version) == false, "unexpected support for API " .. version)
    end
    t.check(API.supports("one") == false and API.supports(5) == false, "a malformed version must not be supported")
    t.note("API 1.0, 1.1 and 1.2 supported, newer versions and bad input refused")
end }

row { id = "API.addon", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "API.addon")
    C.loaded(t, "API.addon second")
    C.refusedAtLoad(t, "addon:taken", "addon_id_taken", "id")
    C.refusedAtLoad(t, "addon:id", "addon_id_invalid", "id")
    C.refusedAtLoad(t, "addon:definition", "addon_definition_invalid", "definition")
    C.refusedAtLoad(t, "addon:name", "addon_name_invalid", "name")
    C.refusedAtLoad(t, "addon:version", "addon_version_invalid", "version")
    C.refusedAtLoad(t, "addon:api", "addon_api_invalid", "api")
    C.refusedAtLoad(t, "addon:missing", "addon_api_invalid", "api")
    C.refusedAtLoad(t, "addon:unsupported", "api_version_unsupported", "api")
    C.refused(t, "a registration after the seal", "api_sealed", nil,
        API.addon { id = "lf-test.bench-late", name = "Late", version = "1.0.0", api = "1.0" })
    for _, handle in ipairs({ lf, lf2 }) do
        t.check(type(handle.notes.define) == "function" and type(handle.notes.create) == "function"
            and type(handle.notes.readAt) == "function", "missing note calls")
        t.check(type(handle.places.find) == "function" and type(handle.places.prepare) == "function"
            and type(handle.places.prepareStatus) == "function" and type(handle.groups.place) == "function",
            "missing building or group calls")
        t.check(type(handle.people.moveTo) == "function" and type(handle.people.moveStatus) == "function"
            and type(handle.people.stopMove) == "function" and type(handle.folk.setStage) == "function"
            and type(handle.folk.leave) == "function", "missing stranger or Folk calls")
        t.check(type(handle.content.get) == "function" and type(handle.content.set) == "function",
            "missing story settings calls")
    end
    t.note("two add-ons registered, eight bad definitions and a late one refused")
end }

row { id = "API.addons", plan = "all", loadRow = true, run = function(t)
    local list = API.addons()
    t.check(type(list) == "table", "API.addons returned " .. type(list))
    local found, previous = {}, nil
    for _, entry in ipairs(list) do
        t.check(previous == nil or previous < entry.id, "API.addons is not sorted by ID at " .. tostring(entry.id))
        previous = entry.id
        found[entry.id] = entry
    end
    local main, second = found[B.id], found[B.id2]
    t.check(main and main.name == "LF API Test Bench" and main.version == B.version,
        "the bench is missing or wrong: " .. B.describe(main))
    t.check(second and second.version == B.version, "the second bench add-on is missing: " .. B.describe(second))
    local count = #list
    list[count + 1] = { id = "changed" }
    t.check(#API.addons() == count, "API.addons did not return a fresh list")
    t.note(count .. " add-ons listed, sorted; both bench entries correct")
end }

row { id = "lf.isActive", plan = "all", loadRow = true, run = function(t)
    t.check(lf.isActive() == true, "the bench handle is not active")
    t.check(lf2 ~= nil and lf2.isActive() == true, "the second handle is not active")
    t.note("both handles active")
end }

row { id = "lf.voice.define", plan = "all", loadRow = true, run = function(t)
    local topic = C.loaded(t, "voice.define")
    t.check(topic == B.id .. ":hello", "the topic is " .. tostring(topic) .. ", expected " .. B.id .. ":hello")
    C.refusedAtLoad(t, "voice.define:bad", "voice_name_invalid")
    t.note("defined " .. topic .. "; a bad name refused")
end }

row { id = "lf.voice.extend", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "voice.extend")
    C.refusedAtLoad(t, "voice.extend:bad", "voice_topic_not_public")
    t.note("extended ambient.fog; an unknown topic refused")
end }

row { id = "lf.events.on", plan = "all", loadRow = true, run = function(t)
    for _, name in ipairs(B.eventOrder) do
        C.loaded(t, "events.on:" .. name)
    end
    C.refusedAtLoad(t, "events.on:unknown", "event_not_public")
    C.refusedAtLoad(t, "events.on:callback", "event_callback_invalid")
    C.loaded(t, "events.on2:order.changed")
    C.loaded(t, "events.on2:place.entered")
    C.loaded(t, "events.on2:place.left")
    t.note(#B.eventOrder .. " events subscribed, an unknown event and a bad callback refused")
end }

row { id = "lf.events.off", plan = "all", loadRow = true, run = function(t)
    t.check(lf2 ~= nil, "the second bench add-on did not register")
    t.check(lf2.events.off("order.changed") == true, "off did not accept order.changed")
    C.refused(t, "off for an unknown event", "event_not_public", nil, lf2.events.off("no.such.event"))
    t.check(lf2.events.on("order.changed", function() B.heard2 = true end) == true,
        "on after off was refused")
    t.note("off and on again on the second add-on; an unknown event refused")
end }

row { id = "lf.timers.start", plan = "all", run = function(t)
    local prior = B.events["timer.finished"]
    t.check(not prior or not prior.bad, "earlier timer delivery failed")
    C.refused(t, "zero hours", "timer_hours_invalid", nil, lf.timers.start("bench-alarm", 0))
    local now = getGameTime():getWorldAgeHours()
    local started, why = lf.timers.start("bench-alarm", 1 / 60)
    t.check(started == true, "could not start the alarm: " .. tostring(why))
    B.saved.alarmDue = now + 1 / 60
    C.refused(t, "a second alarm", "timer_name_taken", nil, lf.timers.start("bench-alarm", 1))
    B.set("event timer.finished", "wait", "Waiting for the new alarm.")
    t.arm("Waiting one game minute for the alarm.")
end }

row { id = "lf.timers.get", plan = "all", run = function(t)
    t.check(lf.timers.start("bench-read", 2) == true, "could not start the read check")
    local left = lf.timers.get("bench-read")
    local foreign, why = lf2.timers.get("bench-read")
    t.check(lf.timers.stop("bench-read") == true, "could not clear the read check")
    t.check(type(left) == "number" and math.abs(left - 2) < 0.000001, "expected two game hours, got " .. tostring(left))
    t.check(foreign == nil and why == "timer_not_found", "the second add-on could read this timer")
    t.note("Two hours remaining, visible only to the owner.")
end }

row { id = "lf.timers.stop", plan = "all", run = function(t)
    t.check(lf.timers.start("bench-cancel", 1 / 60) == true, "could not start the cancellation check")
    C.refused(t, "a foreign stop", "timer_not_found", nil, lf2.timers.stop("bench-cancel"))
    t.check(lf.timers.stop("bench-cancel") == true, "could not cancel the timer")
    local left, why = lf.timers.get("bench-cancel")
    t.check(left == nil and why == "timer_not_found", "the cancelled timer is still present")
    C.refused(t, "a second stop", "timer_not_found", nil, lf.timers.stop("bench-cancel"))
    t.note("Only the owner could stop the timer, and only once.")
end }

row { id = "lf.save.data", plan = "all", loadRow = true, run = function(t)
    C.refusedAtLoad(t, "save.data:bad", "save_data_invalid", "defaults")
    C.refusedAtLoad(t, "save.data:function", "save_data_invalid", "defaults")
    local root = C.loaded(t, "save.data")
    t.check(type(root) == "table" and root == B.saved, "save.data did not return the bench's root table")
    C.refusedAtLoad(t, "save.data:again", "save_section_taken")
    C.refusedAtLoad(t, "save.section:after-data", "save_section_taken")
    t.check(type(root.runs) == "number" and type(root.token) == "string" and type(root.seen) == "table",
        "the root lost a default field: " .. B.describe(root))
    t.note("root table kept, defaults present; bad defaults and a second section refused")
end }

row { id = "lf.save.section", plan = "all", loadRow = true, run = function(t)
    t.check(lf2 ~= nil, "the second bench add-on did not register")
    C.refusedAtLoad(t, "save.section:bad", "save_section_invalid")
    C.loaded(t, "save.section")
    C.refusedAtLoad(t, "save.section:again", "save_section_taken")
    t.note("one section on the second add-on; a bad and a second section refused")
end }

row { id = "save round trip", plan = "all", run = function(t)
    local file, loaded, old = B.fileRecord, B.loaded or {}, B.loaded2 or {}
    if type(file) ~= "table" or not tonumber(file.runs) then
        t.skip("first run in this game: press Run all, save, quit, load the game, then Run all again")
    end
    local fileRuns, savedRuns = tonumber(file.runs), tonumber(loaded.runs) or 0
    if savedRuns < fileRuns then
        t.skip("the last Run all (" .. fileRuns .. ") was not saved; this save holds run " .. savedRuns
            .. ". Save after a Run all to test the round trip")
    end
    t.check(savedRuns == fileRuns and loaded.token == file.token, "save.data restored run " .. savedRuns
        .. " (" .. tostring(loaded.token) .. "); the last run written was " .. fileRuns .. " (" .. tostring(file.token) .. ")")
    t.check(old.token == file.token, "save.section restored " .. tostring(old.token) .. ", expected "
        .. tostring(file.token))
    t.note("both sections restored run " .. fileRuns .. " (" .. file.token .. ") from the save")
end }

row { id = "lf.jobs.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "jobs.define")
    C.refusedAtLoad(t, "jobs.define:bad", "job_affinity_invalid", "affinity")
    t.note("queued " .. B.id .. ":look_around; empty affinity refused")
end }

row { id = "lf.downtime.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "downtime.define")
    C.refusedAtLoad(t, "downtime.define:bad", "downtime_family_invalid", "family")
    t.note("queued " .. B.id .. ":stretch; an unknown family refused")
end }

row { id = "lf.supplies.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "supplies.define")
    C.refusedAtLoad(t, "supplies.define:bad", "supply_items_invalid", "items")
    t.note("queued Bench supplies; an empty item list refused")
end }

row { id = "lf.folk.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "folk.define")
    C.refusedAtLoad(t, "folk.define:bad", "folk_definition_invalid", "skills.Carpentry")
    t.note("queued Quinn Bench with a background, skills and starting trust; a shown skill name refused")
end }

row { id = "lf.folk.get", plan = "all", loadRow = true, run = function(t)
    local status, why = lf.folk.get("quinn")
    t.check(type(status) == "table", "folk.get(quinn) refused: " .. tostring(why))
    local states = { waiting = true, active = true, recruited = true, left = true, dead = true, retired = true }
    t.check(status.folk == B.id .. ":quinn" and states[status.state] and type(status.stage) == "string"
        and type(status.met) == "boolean", "unexpected status " .. B.describe(status))
    C.refused(t, "folk.get(nobody)", "folk_not_found", nil, lf.folk.get("nobody"))
    C.refused(t, "folk.get with a full ID", "folk_not_found", nil, lf.folk.get(B.id .. ":quinn"))
    t.note("Quinn Bench is " .. status.state .. " (stage " .. status.stage .. "); unknown names refused")
end }

-- Keep both named Folk available for the player's own tests. A refusal must
-- leave the person's story exactly where it was.
row { id = "lf.folk.setStage", plan = "all", loadRow = true, run = function(t)
    local before = lf.folk.get("quinn")
    C.refused(t, "another add-on's Quinn", "folk_not_found", nil, lf2.folk.setStage("quinn", "bench"))
    C.refused(t, "a missing character", "folk_not_found", nil, lf.folk.setStage("nobody", "bench"))
    local changed, why = lf.folk.setStage("quinn", string.rep("x", 65))
    t.check(changed == false and (before.state == "active" and (why == "folk_stage_invalid"
        or why == "folk_busy" or why == "folk_unavailable") or before.state ~= "active" and why == "folk_unavailable"),
        "an overlong stage for " .. before.state .. " Quinn returned " .. tostring(why))
    local after = lf.folk.get("quinn")
    t.check(after.stage == before.stage and after.state == before.state, "a refusal changed Quinn")
    t.note("foreign and missing names refused. Overlong stage for " .. before.state .. " Quinn: " .. why)
end }

row { id = "lf.folk.leave", plan = "all", loadRow = true, run = function(t)
    local before = lf.folk.get("quinn")
    C.refused(t, "another add-on's Quinn", "folk_not_found", nil, lf2.folk.leave("quinn"))
    C.refused(t, "a missing character", "folk_not_found", nil, lf.folk.leave("nobody"))
    if before.state == "waiting" then
        C.refused(t, "waiting Quinn", "folk_unavailable", nil, lf.folk.leave("quinn"))
    end
    local after = lf.folk.get("quinn")
    t.check(after.stage == before.stage and after.state == before.state, "a refusal sent Quinn away")
    t.note("foreign and missing names refused. Quinn remains " .. after.state)
end }

row { id = "lf.folk.define where.at", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "folk.define:placed")
    C.refusedAtLoad(t, "folk.define:placed:bad", "folk_definition_invalid", "where.radius")
    local status, why = lf.folk.get("ward")
    t.check(type(status) == "table", "folk.get(ward) refused: " .. tostring(why))
    local home = status.home
    t.check(type(home) == "table" and home.x == 8125 and home.y == 11640 and home.z == 0,
        "folk.get(ward).home is " .. B.describe(home))
    t.check(home ~= lf.folk.get("ward").home, "folk.get hands out the same home table twice")
    local quinn = lf.folk.get("quinn")
    t.check(quinn and quinn.home == nil, "a room Folk has no home: " .. B.describe(quinn and quinn.home))
    t.note("Ward Bench lives at 8125,11640,0 (" .. status.state .. "); a radius of 31 refused")
end }

row { id = "lf.folk.define moves route", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "folk.define:route")
    C.refusedAtLoad(t, "folk.define:route:bad", "folk_definition_invalid", "route.points[2]")
    local status, why = lf.folk.get("rhoda")
    t.check(type(status) == "table", "folk.get(rhoda) refused: " .. tostring(why))
    local home = status.home
    t.check(type(home) == "table" and home.x == 8125 and home.y == 11650 and home.z == 0,
        "folk.get(rhoda).home is " .. B.describe(home))
    t.note("Rhoda Bench walks three points at 8125,11650 from 7 to 19 (" .. status.state
        .. "); a point past the radius refused")
end }

row { id = "lf.groups.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "groups.define")
    C.loaded(t, "groups.define:random")
    C.refusedAtLoad(t, "groups.define:bad", "group_definition_invalid", "members")
    t.note("queued the Bench family (placed, three) and the drifters (random); five people refused")
end }

row { id = "lf.groups.get", plan = "all", loadRow = true, run = function(t)
    local status, why = lf.groups.get("benchers")
    t.check(type(status) == "table", "groups.get(benchers) refused: " .. tostring(why))
    local states = { waiting = true, active = true, retired = true, dispersed = true, destroyed = true }
    t.check(status.group == B.id .. ":benchers" and status.kind == "household" and states[status.state]
        and type(status.discovered) == "boolean" and type(status.standing) == "string",
        "unexpected status " .. B.describe(status))
    t.check(type(status.members) == "table" and #status.members == 3 and type(status.members[1].state) == "string",
        "the Bench family should list three members: " .. B.describe(status.members))
    local home = status.home
    t.check(type(home) == "table" and home.x == 8100 and home.y == 11600 and home.z == 0,
        "groups.get(benchers).home is " .. B.describe(home))
    t.check(home ~= lf.groups.get("benchers").home, "groups.get hands out the same home table twice")
    local drifters = lf.groups.get("drifters")
    t.check(drifters and drifters.state == "waiting" and drifters.home == nil and #drifters.members == 2,
        "the drifters should wait with no home: " .. B.describe(drifters))
    C.refused(t, "groups.get(nobody)", "group_not_found", nil, lf.groups.get("nobody"))
    C.refused(t, "groups.get(crowd)", "group_not_found", nil, lf.groups.get("crowd"))
    C.refused(t, "groups.get with a full ID", "group_not_found", nil, lf.groups.get(B.id .. ":benchers"))
    t.note("the Bench family is " .. status.state .. " at 8100,11600; the drifters wait; unknown names refused")
end }

row { id = "lf.groups.setStanding", plan = "all", loadRow = true, run = function(t)
    C.refused(t, "unknown family", "group_not_found", nil, lf.groups.setStanding("nobody", "wary"))
    C.refused(t, "unknown word", "standing_invalid", nil, lf.groups.setStanding("benchers", "angry"))
    C.refused(t, "unknown option", "standing_invalid", nil, lf.groups.setStanding("benchers", "wary", { maybe = true }))
    C.refused(t, "camp", "household_standing_unavailable", nil, lf.groups.setStanding("bench_gang", "trusted"))
end }

row { id = "lf.groups.invite", plan = "all", loadRow = true, run = function(t)
    C.refused(t, "unknown family", "group_not_found", nil, lf.groups.invite("nobody", 1))
    C.refused(t, "zero visit", "invite_hours_invalid", nil, lf.groups.invite("benchers", 0))
    C.refused(t, "camp", "household_invite_unavailable", nil, lf.groups.invite("bench_gang", 1 / 60))
    t.note("refused an unknown family, a zero-length visit and an invitation from bandits")
end }

row { id = "lf.groups.define kind bandits", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "groups.define:camp")
    local camp, why = lf.groups.get("bench_gang")
    t.check(type(camp) == "table", "groups.get(bench_gang) refused: " .. tostring(why))
    t.check(camp.group == B.id .. ":bench_gang" and camp.kind == "bandits" and camp.standing == "hostile"
        and camp.state == "waiting" and camp.discovered == false, "unexpected camp status " .. B.describe(camp))
    t.check(type(camp.members) == "table" and #camp.members == 2 and camp.members[1].state == "waiting",
        "the Bench Gang should list two waiting members: " .. B.describe(camp.members))
    local home = camp.home
    t.check(type(home) == "table" and home.x == 8050 and home.y == 11700 and home.z == 0,
        "groups.get(bench_gang).home is " .. B.describe(home))
    t.note("the Bench Gang waits, hostile, at 8050,11700 (first day 1000000)")
end }

row { id = "lf.behaviors.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "behaviors.define")
    C.refusedAtLoad(t, "behaviors.define:bad", "behavior_invalid", "tier")
    t.note("queued " .. B.id .. ":pause; a bad tier refused. The behavior row below runs it")
end }

row { id = "lf.interactions.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "interactions.define")
    C.refusedAtLoad(t, "interactions.define:bad", "interaction_invalid")
    t.note("queued Bench check; a definition without callbacks refused. The menu row below runs it")
end }

row { id = "lf.orders.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "orders.define")
    C.refusedAtLoad(t, "orders.define:bad", "order_invalid", "menu")
    t.note("queued Bench: hold here; an unknown menu refused. The menu row below runs it")
end }

row { id = "lf.targets.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "targets.define")
    C.refusedAtLoad(t, "targets.define:bad", "target_rule_invalid", "rule")
    t.note("queued an ignore rule; a bad rule refused. Not tested in a fight: the bench never marks zombies")
end }

row { id = "lf.npcs.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "npcs.define")
    C.loaded(t, "npcs.define:second")
    C.refusedAtLoad(t, "npcs.define:bad", "npc_invalid", "modDataKey")
    C.refusedAtLoad(t, "npcs.define:again", "npc_limit_reached", "name")
    t.note("queued the watchers (with a hostile key) and the traders; a blank key and a third refused."
        .. " Not tested in a fight: the bench never marks zombies")
end }

row { id = "lf.npcs.status", plan = "all", loadRow = true, run = function(t)
    local counts, why = lf.npcs.status("watchers")
    t.check(type(counts) == "table" and type(counts.neutral) == "number" and type(counts.hostile) == "number",
        "npcs.status(watchers) refused: " .. tostring(why))
    t.check(counts.neutral == 0 and counts.hostile == 0, "the bench marks no zombies, yet status reads "
        .. B.describe(counts))
    C.refused(t, "npcs.status(nobody)", "npc_not_found", nil, lf.npcs.status("nobody"))
    C.refused(t, "npcs.status(third)", "npc_not_found", nil, lf.npcs.status("third"))
    t.note("the watchers read none neutral and none hostile; unknown and refused names not found")
end }

row { id = "lf.scenarios.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "scenarios.define")
    C.loaded(t, "scenarios.define:alone")
    C.refusedAtLoad(t, "scenarios.define:bad", "scenario_invalid", "description")
    C.refusedAtLoad(t, "scenarios.define:field:bad", "scenario_invalid", "content.unknown")
    C.refusedAtLoad(t, "scenarios.define:value:bad", "scenario_invalid", "content.diaries")
    C.refusedAtLoad(t, "scenarios.define:again", "scenario_limit_reached", "name")
    t.note("two stories queued, missing description, unknown setting, wrong type and third story refused")
end }

row { id = "lf.scenarios.current", plan = "all", loadRow = true, run = function(t)
    local name, state = lf.scenarios.current()
    local other, sameState = lf2.scenarios.current()
    if state == "chosen" then
        t.check(type(name) == "string" and sameState == "chosen", "a chosen story has no name: " .. tostring(name))
        t.check(other == name or other == B.id .. ":" .. name, "another add-on should read the full ID, got "
            .. tostring(other))
        t.note("this world's story: " .. other)
        return
    end
    t.check(name == nil and other == nil and state == sameState
        and (state == "waiting" or state == "none" or state == "not_offered"),
        "scenarios.current read " .. tostring(name) .. ", " .. tostring(state))
    t.note(state == "waiting" and "this new world is waiting for the player's answer"
        or state == "none" and "the player started this world without a story"
        or "this world was never asked: only a brand-new one is")
end }

-- Old saves, an unanswered question and another add-on's story all deny
-- access. A disabled feature reads false. A refused read returns nil.
function C.ownStory()
    local name, state = lf.scenarios.current()
    return state == "chosen" and (name == "bench_alone" or name == "bench_story")
end

row { id = "lf.content.get", plan = "all", loadRow = true, run = function(t)
    local foreign, refusal = lf2.content.get("diaries")
    t.check(foreign == nil and refusal == "scenario_not_chosen", "second add-on read the story's settings")
    local value, why = lf.content.get("diaries")
    if not C.ownStory() then
        t.check(value == nil and why == "scenario_not_chosen", "read without the chosen story")
        return t.note("neither add-on owns this world's story, both reads refused")
    end
    t.check(type(value) == "boolean" and why == nil, "could not read diaries: " .. tostring(why))
    local bad, reason = lf.content.get("unknown")
    t.check(bad == nil and reason == "content_name_invalid", "unknown setting was readable")
    t.note("diaries = " .. tostring(value) .. ", second add-on and unknown setting refused")
end }

row { id = "lf.content.set", plan = "all", loadRow = true, run = function(t)
    local foreign, refusal = lf2.content.set("nicknames", false)
    t.check(foreign == false and refusal == "scenario_not_chosen", "second add-on could change nicknames")
    if not C.ownStory() then
        local changed, reason = lf.content.set("nicknames", false)
        t.check(changed == false and reason == "scenario_not_chosen", "write without the chosen story")
        return t.note("neither add-on owns this world's story, both writes refused")
    end
    C.refused(t, "unknown switch", "content_name_invalid", nil, lf.content.set("unknown", false))
    C.refused(t, "non-boolean switch", "content_value_invalid", nil, lf.content.set("nicknames", "off"))
    local before = lf.content.get("nicknames")
    t.check(type(before) == "boolean", "could not read nicknames")
    -- Never release an existing restriction just to run a check.
    if not before then return t.note("nicknames already off, checked the refusals and left them off") end
    local off = lf.content.set("nicknames", false)
    local during = lf.content.get("nicknames")
    local released = lf.content.set("nicknames", true)
    t.check(off == true and during == false and released == true and lf.content.get("nicknames") == before,
        "could not suspend nicknames and restore the player's choice")
    t.note("nicknames suspended and restored, second add-on and invalid changes refused")
end }

-- The world stands still while LF's window asks, so a bench running in the
-- game must find an answer.
row { id = "the story window", plan = "all",
    hint = "Make a new world with the bench on: LF asks how the story starts", run = function(t)
    local name, state = lf.scenarios.current()
    if state == "not_offered" then
        t.skip("this world was made before the bench was added; a new world asks the question")
    end
    t.check(state == "chosen" or state == "none", "the world runs with the question still " .. tostring(state))
    t.note(state == "none" and "answered: on your own" or "answered: " .. tostring(name or "another add-on's story"))
end }

row { id = "lf.timedActions.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "timedActions.define")
    C.refusedAtLoad(t, "timedActions.define:bad", "timed_action_invalid")
    t.note("queued " .. B.id .. ":pause; a definition without start refused")
end }

row { id = "lf.dialogue.define", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "dialogue.define")
    C.loaded(t, "dialogue.define:topic")
    C.refusedAtLoad(t, "dialogue.define:bad", "dialogue_invalid")
    t.note("queued a conversation and a topic; a missing start node refused")
end }

row { id = "lf.tasks.every", plan = "all", timeoutMs = 20000, run = function(t)
    C.loaded(t, "tasks.every")
    C.refusedAtLoad(t, "tasks.every:bad", "task_interval_invalid", "intervalMs")
    local start = B.beats
    t.waitFor(function() return B.beats >= start + 2 end, 10000, "the 1 s task to run twice")
    t.note("ran " .. (B.beats - start) .. " times in the wait; 10 ms interval refused")
end }

row { id = "lf.camp.get", plan = "all", run = function(t)
    local camp = lf.camp.get()
    if camp == nil then t.skip("no active camp in this game. Claim a camp to test the snapshot") end
    t.check(type(camp.id) == "string" and type(camp.active) == "boolean"
        and type(camp.outdoorWorkAllowed) == "boolean", "bad camp fields: " .. B.describe(camp))
    t.check(type(camp.center) == "table" and type(camp.center.x) == "number", "bad camp center")
    t.check(type(camp.residents) == "table" and type(camp.areas) == "table", "residents or areas missing")
    local previous
    for _, resident in ipairs(camp.residents) do
        t.check(previous == nil or previous < resident.id, "residents are not sorted by ID")
        previous = resident.id
    end
    camp.residents[#camp.residents + 1] = { id = "changed" }
    local again = lf.camp.get()
    t.check(again and #again.residents == #camp.residents - 1, "camp.get did not return a fresh copy")
    t.note("camp " .. camp.id .. ": " .. #again.residents .. " residents, " .. #again.areas .. " areas")
end }

row { id = "lf.places.describe", plan = "all", needs = "player", run = function(t)
    local x, y, z = C.position(B.player())
    local place, why = lf.places.describe({ x = x, y = y, z = z })
    t.check(type(place) == "table", "describe refused: " .. tostring(why))
    t.check(type(place.kind) == "string" and type(place.text) == "string" and place.text ~= "",
        "bad description " .. B.describe(place))
    C.refused(t, "a point with a fraction", "place_invalid", "point.x", lf.places.describe({ x = x + 0.5, y = y }))
    t.note("here: " .. place.text .. " (" .. place.kind .. ")")
end }

row { id = "lf.player.think", plan = "all", needs = "player", timeoutMs = 30000, run = function(t)
    C.refused(t, "an empty thought", "think_invalid", "text", lf.player.think(""))
    local shown, why = C.retry(t, 20000, { think_cooldown = true }, function()
        return lf.player.think("Just a quick test. Nothing to see here.")
    end)
    t.check(shown == true, "think refused: " .. tostring(why))
    t.note("a thought showed above you; an empty one refused")
end }

-- The bench people ------------------------------------------------------------

-- Environmental refusals skip the people rows instead of failing them.
C.PLACE = { companion_limit_reached = true, square_unsafe = true, square_unavailable = true,
    spawn_limit_reached = true }

function C.settled(person)
    if person.id or person.reason then return true end
    local state, detail = lf.people.spawnStatus(person.request)
    if state == "spawned" then person.id = detail; return true end
    if state == "failed" then person.reason, person.why = tostring(detail), detail; return true end
end

-- Spawns one bench person on a free square 2 to 6 m from the player: an
-- appearing person needs an empty square with no zombie within 3 m, so a
-- refused square moves on to the next one (up to six). Keeps a person left
-- from an earlier run.
function C.spawn(t, role, request)
    local existing = lf.people.find(request.key)
    if existing and lf.people.get(existing) then
        B.people[role] = { id = existing, reused = true }
        return
    end
    local x, y, z = C.position(B.player())
    local tried, person = {}, nil
    for attempt = 1, 6 do
        local spot = C.clearLine(x, y, z, 2, 6, tried)
        if not spot then break end
        tried[spot.x .. ":" .. spot.y] = true
        request.at = spot
        local handle, why, field = lf.people.spawn(request)
        if handle then
            person = { request = handle, attempts = attempt }
            B.people[role] = person
            t.waitFor(function() return C.settled(person) end, 45000, "the " .. role .. " spawn to finish")
            if person.id or person.why ~= "square_unsafe" then return end
        else
            person = { reason = tostring(why) .. (field and (" at " .. field) or ""), why = why, attempts = attempt }
            B.people[role] = person
            if why ~= "square_unsafe" then return end
        end
        person.failed = (person.failed or 0) + 1
    end
    if not person then
        B.people[role] = { reason = "no free square 2 to 6 m from you in a straight line", why = "square_unavailable" }
    end
end

row { id = "lf.people.spawn", plan = "all", needs = "player", timeoutMs = 300000, run = function(t)
    C.refused(t, "an empty request", "spawn_invalid", nil, lf.people.spawn({}))
    B.people = {}
    C.spawn(t, "hand", { key = "hand", how = "appear", recruited = true,
        identity = { forename = "Avery", surname = "Bench", gender = "female", background = "carpenter",
            personality = "practical" },
        kit = { "Base.Comb" }, skills = { Doctor = 3 }, relationship = { trust = 30, bond = 10 } })
    local stranger = { key = "stranger", how = "appear", recruited = false,
        identity = { forename = "Morgan", surname = "Bench", gender = "male" }, stayGameHours = 4,
        -- A recruit check makes the stranger guarded; lf.people.setCanRecruit
        -- replaces the check of a guarded stranger only.
        canRecruit = function(context) B.recruitAsked = context; return false end }
    -- With Clear zombies ticked, the stranger's arrival clears 5 m first.
    if B.options.clear then stranger.clear = 5 end
    C.spawn(t, "stranger", stranger)
    local hand, stranger = B.people.hand, B.people.stranger
    for role, person in pairs(B.people) do
        if not person.id and not C.PLACE[person.why] then
            t.check(false, role .. " spawn failed: " .. tostring(person.reason))
        end
    end
    if not hand.id and not stranger.id then
        t.skip("no room or no safe square: companion " .. tostring(hand.reason) .. ", stranger " .. tostring(stranger.reason))
    end
    -- Only the last request of each person is still owned by a live row.
    for role, person in pairs(B.people) do
        if person.request and not person.id then person.request = nil end
    end
    for role, person in pairs(B.people) do
        if person.request then
            local finished = t.waitFor(function() return B.findEvent("spawn.finished", { request = person.request }) end,
                10000, "spawn.finished for the " .. role)
            t.check(finished.source == B.id and finished.key == role and finished.how == "appear",
                "spawn.finished for the " .. role .. " is wrong: " .. B.describe(finished))
        end
    end
    if hand.request and hand.id then
        t.waitFor(function() return B.findEvent("companion.recruited", { companion = hand.id }) end, 10000,
            "companion.recruited for the bench companion")
    end
    t.note("companion " .. tostring(hand.id or hand.reason) .. (hand.reused and " (kept from last run)" or "")
        .. ", stranger " .. tostring(stranger.id or stranger.reason) .. (stranger.reused and " (kept)" or "")
        .. (B.options.clear and "; the stranger's arrival cleared 5 m" or ""))
end }

row { id = "lf.people.spawnStatus", plan = "all", run = function(t)
    local checked = 0
    for role, person in pairs(B.people) do
        if person.request then
            local state, detail = lf.people.spawnStatus(person.request)
            t.check(state == "spawned" and detail == person.id or state == "failed" and person.reason ~= nil,
                role .. " status " .. tostring(state) .. "/" .. tostring(detail))
            checked = checked + 1
        end
    end
    if checked == 0 then t.skip("both bench people were kept from the last run; no new request to read") end
    local unknown, unknownWhy = lf.people.spawnStatus(987654)
    t.check(unknown == "failed" and unknownWhy == "spawn_not_found",
        "an unknown handle reads " .. tostring(unknown) .. "/" .. tostring(unknownWhy))
    t.note(checked .. " requests read back; an unknown handle refused")
end }

row { id = "lf.people.find", plan = "all", needs = "hand", run = function(t)
    t.check(lf.people.find("hand") == B.personId("hand"), "find(hand) is " .. tostring(lf.people.find("hand")))
    local stranger = B.personId("stranger")
    if stranger then t.check(lf.people.find("stranger") == stranger, "find(stranger) is wrong") end
    t.check(lf.people.find("nobody") == nil, "find(nobody) found someone")
    t.note("both keys found; an unused key is nil")
end }

row { id = "lf.people.get", plan = "all", needs = "hand", run = function(t)
    local hand = lf.people.get(B.personId("hand"))
    t.check(hand and hand.recruited == true and hand.source == B.id and hand.key == "hand" and hand.alive == true,
        "the companion's snapshot is wrong: " .. B.describe(hand))
    local strangerId = B.personId("stranger")
    if strangerId then
        local stranger = lf.people.get(strangerId)
        t.check(stranger and stranger.recruited == false and stranger.key == "stranger" and stranger.order == nil,
            "the stranger's snapshot is wrong: " .. B.describe(stranger))
    end
    t.check(lf.people.get("sc-nobody") == nil, "get(sc-nobody) returned someone")
    t.note("companion recruited, stranger neutral with no order; an unknown ID is nil")
end }

row { id = "lf.people.setCanRecruit", plan = "all", needs = "stranger", run = function(t)
    C.refused(t, "a non-function check", "can_recruit_invalid", nil, lf.people.setCanRecruit("stranger", 5))
    C.refused(t, "an unknown key", "person_not_found", "key", lf.people.setCanRecruit("nobody", function() return false end))
    local accepted, why = lf.people.setCanRecruit("stranger", function(context)
        B.recruitAsked = context
        return false
    end)
    t.check(accepted == true, "setCanRecruit refused: " .. tostring(why))
    if B.people.hand and B.people.hand.id then
        C.refused(t, "a companion's key (not a guarded stranger)", "person_not_found", "key",
            lf.people.setCanRecruit("hand", function() return false end))
    end
    t.note("the guarded stranger's recruit check replaced (it says no); bad calls and a companion's key refused")
end }

-- The bench companion ---------------------------------------------------------

row { id = "lf.companions.list", plan = "all", needs = "hand", run = function(t)
    local id, list = B.personId("hand"), lf.companions.list()
    local found, previous = false, nil
    for _, entry in ipairs(list) do
        t.check(previous == nil or previous < entry, "the list is not sorted at " .. tostring(entry))
        previous = entry
        if entry == id then found = true end
    end
    t.check(found, "the bench companion " .. tostring(id) .. " is not listed")
    list[#list + 1] = "changed"
    t.check(#lf.companions.list() == #list - 1, "list did not return a fresh copy")
    t.note(#list - 1 .. " companions, sorted, bench companion included")
end }

row { id = "lf.companions.get", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    local companion = lf.companions.get(id)
    t.check(type(companion) == "table" and companion.id == id, "get returned " .. B.describe(companion))
    t.check(type(companion.name) == "string" and string.find(companion.name, "Avery", 1, true) ~= nil,
        "the name is " .. tostring(companion.name))
    t.check(companion.alive == true and type(companion.order) == "string" and type(companion.onTrip) == "boolean",
        "alive, order or onTrip is wrong: " .. B.describe(companion))
    t.check(companion.source == B.id and companion.key == "hand", "source or key is wrong: " .. B.describe(companion))
    t.check(type(companion.skills) == "table" and companion.skills.Doctor == 3,
        "the spawned skill Doctor 3 reads " .. tostring(companion.skills and companion.skills.Doctor))
    local bond = companion.relationship
    t.check(type(bond) == "table" and type(bond.trust) == "number" and type(bond.bond) == "number"
        and type(bond.score) == "number" and type(bond.tier) == "string",
        "the relationship block is wrong: " .. B.describe(bond))
    if not B.people.hand.reused then
        t.check(bond.trust == 30 and bond.bond == 10, "the spawn's starting relationship 30/10 reads "
            .. tostring(bond.trust) .. "/" .. tostring(bond.bond))
    end
    t.check(lf.companions.get("sc-nobody") == nil, "get(sc-nobody) returned someone")
    t.note(companion.name .. ", order " .. companion.order .. ", Doctor 3 and trust " .. bond.trust
        .. "/bond " .. bond.bond .. " (" .. bond.tier .. ") as spawned")
end }

row { id = "lf.companions.adjust", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "health 500", "adjustment_invalid", "health", lf.companions.adjust(id, { health = 500 }))
    C.refused(t, "an unknown companion", "companion_not_found", nil, lf.companions.adjust("sc-nobody", { health = 1 }))
    local measured, why = lf.companions.adjust(id, { needs = { fatigue = 0.1 }, skills = { Doctor = 1 } })
    t.check(type(measured) == "table", "adjust refused: " .. tostring(why))
    t.check(measured.skills and measured.skills.Doctor == 1, "Doctor did not rise by one: " .. B.describe(measured))
    t.check(measured.needs and type(measured.needs.fatigue) == "number" and measured.needs.fatigue > 0,
        "fatigue did not rise: " .. B.describe(measured))
    local text = "fatigue +" .. string.sub(tostring(measured.needs.fatigue), 1, 5) .. ", Doctor +1"
    local trust, trustWhy, trustField = lf.companions.adjust(id, { trust = 3 })
    if trustWhy == "relationship_limit_reached" and B.people.hand.reused then
        t.note(text .. "; trust skipped: earlier runs spent this companion's budget for today")
        return
    end
    t.check(type(trust) == "table" and trust.trust == 3, "trust +3 measured " .. B.describe(trust)
        .. " (" .. tostring(trustWhy) .. " at " .. tostring(trustField) .. ")")
    local event = t.waitFor(function() return B.findEvent("relationship.changed", { id = id }) end, 8000,
        "relationship.changed")
    -- The day's budget is 10 trust per companion across add-ons; 3 is spent.
    C.refused(t, "trust +10 over the daily budget", "relationship_limit_reached", "trust",
        lf.companions.adjust(id, { trust = 10 }))
    t.note(text .. ", trust +3 (now " .. event.trust .. ", " .. event.tier .. "); +10 more refused by the daily budget")
end }

row { id = "lf.inventory.list", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "an unknown companion", "companion_not_found", nil, lf.inventory.list("sc-nobody"))
    local items, why = lf.inventory.list(id)
    t.check(type(items) == "table", "list refused: " .. tostring(why))
    local combs = 0
    for _, item in ipairs(items) do
        if item.type == "Base.Comb" then combs = item.count end
    end
    t.check(combs >= 1, "the spawned comb is not listed: " .. B.describe(items))
    t.note(#items .. " item types, " .. combs .. " comb(s)")
end }

function C.combs(id)
    for _, item in ipairs(lf.inventory.list(id) or {}) do
        if item.type == "Base.Comb" then return item.count end
    end
    return 0
end

row { id = "lf.inventory.exchange", plan = "all", needs = "hand", timeoutMs = 60000, run = function(t)
    local id = B.personId("hand")
    local run = tostring(B.saved and B.saved.runs or 0)
    local take, give = "bench-take-" .. run, "bench-give-" .. run
    C.refused(t, "a bad receipt", "exchange_invalid", "receipt",
        lf.inventory.exchange(id, { receipt = "Bad Receipt", toPlayer = { "Base.Comb" } }))
    local before = C.combs(id)
    t.check(before >= 1, "the companion has no comb to hand over")
    local receipt, why = C.retry(t, 30000, { exchange_busy = true, danger_nearby = true, companion_too_far = true,
        pending = true }, function()
        return lf.inventory.exchange(id, { receipt = take, toPlayer = { "Base.Comb" } })
    end)
    if why == "receipt_limit_reached" then t.skip("this save holds 64 bench receipts; use a new game") end
    t.check(why ~= "inventory_full", "you carry too much to take a comb: drop something and run it again")
    t.check(receipt == take, "taking the comb failed: " .. tostring(why))
    t.check(C.combs(id) == before - 1, "the companion still has " .. C.combs(id) .. " combs")
    t.check(lf.inventory.exchange(id, { receipt = take, toPlayer = { "Base.Comb" } }) == take
        and C.combs(id) == before - 1, "repeating the receipt moved the comb again")
    C.refused(t, "the same receipt for other items", "receipt_conflict", "receipt",
        lf.inventory.exchange(id, { receipt = take, toPlayer = { "Base.Nails" } }))
    local event = t.waitFor(function() return B.findEvent("inventory.transferred", { receipt = take }) end, 8000,
        "inventory.transferred")
    t.check(event.id == id and event.toPlayer[1] == "Base.Comb" and #event.toPerson == 0,
        "inventory.transferred is wrong: " .. B.describe(event))
    local back, backWhy = C.retry(t, 20000, { exchange_busy = true, danger_nearby = true, companion_too_far = true,
        pending = true }, function()
        return lf.inventory.exchange(id, { receipt = give, toPerson = { "Base.Comb" } })
    end)
    t.check(back == give, "giving the comb back failed: " .. tostring(backWhy))
    t.check(C.combs(id) == before, "the companion ended with " .. C.combs(id) .. " combs, expected " .. before)
    B.receipt = take
    t.note("took a comb and gave it back; a repeat moved nothing; a conflicting receipt refused")
end }

row { id = "lf.inventory.status", plan = "all", needs = "hand", run = function(t)
    if not B.receipt then t.skip("needs the exchange row first") end
    t.check(lf.inventory.status(B.receipt) == "committed", "status is " .. tostring(lf.inventory.status(B.receipt)))
    t.check(lf.inventory.status("bench-never-used") == "unknown", "an unused receipt is not unknown")
    t.note(B.receipt .. " committed; an unused receipt unknown")
end }

row { id = "lf.voice.say", plan = "all", needs = "hand", timeoutMs = 60000, run = function(t)
    local id = B.personId("hand")
    C.refused(t, "an unknown topic", "voice_topic_not_public", nil, lf.voice.say(id, "no.such.topic"))
    C.refused(t, "an unknown companion", "companion_not_found", nil, lf.voice.say("sc-nobody", B.topic))
    local spoken, why = C.retry(t, 45000, SPEECH, function() return lf.voice.say(id, B.topic) end)
    t.check(spoken == true, "say refused: " .. tostring(why))
    t.note("the bench companion said a bench line")
end }

row { id = "lf.companions.emote", plan = "all", needs = "hand", timeoutMs = 100000, run = function(t)
    local id = B.personId("hand")
    C.refused(t, "an unknown emote", "emote_invalid", nil, lf.companions.emote(id, "moonwalk"))
    local played, why = C.retry(t, 20000, BUSY, function() return lf.companions.emote(id, "wavehi") end)
    t.check(played == true, "emote refused: " .. tostring(why))
    local text = "the companion waved"
    local stranger = B.personId("stranger")
    if stranger then
        t.wait(3000)
        -- A visitor who finds a body may take and put on its clothes, one by one.
        local waved, strangerWhy = C.retry(t, 60000, BUSY, function() return lf.companions.emote(stranger, "wavehi") end)
        t.check(waved == true, "the stranger's emote refused: " .. tostring(strangerWhy))
        text = text .. " and so did the stranger"
    end
    t.note(text .. "; an unknown emote refused")
end }

row { id = "lf.companions.order", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "an unknown order", "order_invalid", nil, lf.companions.order(id, "dance"))
    C.refused(t, "an unknown companion", "companion_not_found", nil, lf.companions.order("sc-nobody", "stay"))
    local accepted, why = C.retry(t, 15000, { order_refused = true }, function() return lf.companions.order(id, "stay") end)
    t.check(accepted == true, "stay refused: " .. tostring(why))
    -- Inside a camp, stay is camp duty: the order reads base_duty.
    local event = t.waitFor(function()
        return B.findEvent("order.changed", { companion = id, order = "stay" })
            or B.findEvent("order.changed", { companion = id, order = "base_duty" })
    end, 8000, "order.changed to stay")
    local state = lf.companions.get(id)
    t.check(state and state.order == event.order, "the companion reads " .. tostring(state and state.order)
        .. " but order.changed said " .. event.order)
    t.note("ordered to stay" .. (event.order == "base_duty" and " (inside the camp: camp duty)" or "")
        .. "; order.changed seen; an unknown order refused")
end }

function C.moveCall(t, id, target, label)
    local result = {}
    local handle, why, field = C.retry(t, 20000, BUSY, function()
        return lf.companions.moveTo(id, target, function(payload) result.finished = payload end)
    end)
    t.check(handle ~= nil, label .. " refused: " .. tostring(why) .. (field and (" at " .. field) or ""))
    result.handle = handle
    return result
end

row { id = "lf.companions.moveTo", plan = "all", needs = "hand", timeoutMs = 90000, run = function(t)
    local id = B.personId("hand")
    C.refused(t, "a fractional point", "move_invalid", "target.x",
        lf.companions.moveTo(id, { x = 1.5, y = 1, z = 0 }))
    local person = lf.people.get(id)
    local x, y, z = math.floor(person.x), math.floor(person.y), math.floor(person.z)
    local spot = C.clearLine(x, y, z, 3, 6)
    t.check(spot ~= nil, "no free square 3 to 6 m from the companion in a straight line")
    local move = C.moveCall(t, id, spot, "moveTo")
    local state = lf.companions.moveStatus(move.handle)
    B.movePending = state
    t.waitFor(function() return move.finished end, 60000, "the move to finish")
    t.check(move.finished.outcome == "arrived", "the move ended " .. B.describe(move.finished))
    local event = t.waitFor(function() return B.findEvent("move.finished", { handle = move.handle }) end, 8000,
        "move.finished")
    t.check(event.outcome == "arrived" and event.id == id, "move.finished is wrong: " .. B.describe(event))
    B.lastMove = move.handle
    t.note("walked " .. math.floor(math.sqrt((spot.x - x) ^ 2 + (spot.y - y) ^ 2)) .. " m and arrived; callback and event agree")
end }

row { id = "lf.companions.moveStatus", plan = "all", needs = "hand", run = function(t)
    if not B.lastMove then t.skip("needs the moveTo row first") end
    t.check(B.movePending == "pending", "status right after moveTo was " .. tostring(B.movePending))
    t.check(lf.companions.moveStatus(B.lastMove) == "arrived", "status after arriving is "
        .. tostring(lf.companions.moveStatus(B.lastMove)))
    C.refused(t, "an unknown handle", "move_not_found", nil, lf.companions.moveStatus("lf-move:0:0"))
    t.note("pending, then arrived; an unknown handle refused")
end }

row { id = "lf.companions.moveTo route", plan = "all", needs = "hand", timeoutMs = 120000, run = function(t)
    local id = B.personId("hand")
    local person = lf.people.get(id)
    local x, y, z = math.floor(person.x), math.floor(person.y), math.floor(person.z)
    local first = C.freeNear(x, y, z, 2, 5)
    t.check(first ~= nil, "no free square near the companion")
    first.say = "First stop. Moving on."

    local second = C.freeNear(first.x, first.y, z, 2, 5, { [x .. ":" .. y] = true, [first.x .. ":" .. first.y] = true })
    t.check(second ~= nil, "no second free square")
    second.wait, second.emote = 1, "wavehi"
    local move = C.moveCall(t, id, { points = { first, second } }, "a two-stop route")
    t.waitFor(function() return move.finished end, 90000, "the route to finish")
    t.check(move.finished.outcome == "arrived", "the route ended " .. B.describe(move.finished))
    local one = B.findEvent("move.reached", { handle = move.handle, point = 1 })
    local two = B.findEvent("move.reached", { handle = move.handle, point = 2 })
    t.check(one and two and one.round == 1, "move.reached missing: point 1 " .. B.describe(one) .. ", point 2 " .. B.describe(two))
    t.check(one.talk == "said", "the first stop's line: talk " .. tostring(one.talk) .. " (" .. tostring(one.talkReason) .. ")")
    t.note("two stops reached: a line at the first, a wait and a wave at the second; arrived")
end }

row { id = "lf.companions.stopMove", plan = "all", needs = "hand", timeoutMs = 60000, run = function(t)
    local id = B.personId("hand")
    local person = lf.people.get(id)
    local x, y, z = math.floor(person.x), math.floor(person.y), math.floor(person.z)
    local a = C.freeNear(x, y, z, 3, 6)
    local b = a and C.freeNear(x, y, z, 3, 6, { [a.x .. ":" .. a.y] = true })
    t.check(a and b, "no two free squares near the companion")
    local move = C.moveCall(t, id, { points = { a, b }, loop = true }, "a loop")
    t.wait(2500)
    t.check(lf.companions.moveStatus(move.handle) == "pending", "the loop is not running")
    local stopped, why = lf.companions.stopMove(move.handle)
    t.check(stopped == true, "stopMove refused: " .. tostring(why))
    local state, reason = lf.companions.moveStatus(move.handle)
    t.check(state == "interrupted" and reason == "move_stopped", "after stopping: " .. tostring(state) .. "/" .. tostring(reason))
    C.refused(t, "stopping twice", "move_not_found", nil, lf.companions.stopMove(move.handle))
    t.waitFor(function() return move.finished end, 5000, "the stopped move's callback")
    local follow, followWhy = C.retry(t, 10000, { order_refused = true }, function() return lf.companions.order(id, "follow") end)
    t.check(follow == true, "follow refused: " .. tostring(followWhy))
    t.note("a loop stopped: interrupted (move_stopped); a second stop refused; back to follow")
end }

-- The bench stranger -----------------------------------------------------------

function C.strangerMove(t)
    local id = B.personId("stranger")
    local move = { id = id, calls = 0 }
    local handle, why = C.retry(t, 20000, BUSY, function()
        local person = lf.people.get(id)
        t.check(person and person.x and person.y and person.z, "the stranger has no position")
        local x, y, z = math.floor(person.x), math.floor(person.y), math.floor(person.z)
        local spot = C.clearLine(x, y, z, 3, 5)
        t.check(spot ~= nil, "no free square 3 to 5 m from the stranger in a straight line")
        return lf.people.moveTo(id, spot, function(payload)
            move.calls = move.calls + 1
            move.finished = payload
        end)
    end)
    t.check(handle ~= nil, "the stranger's move refused: " .. tostring(why))
    move.handle = handle
    local state, reason, point, round = lf.people.moveStatus(handle)
    t.check(state == "pending" and not reason and point == 1 and round == 1, "no pending first point")
    return move
end

function C.strangerResult(t, move, outcome, reason)
    local event = t.waitFor(function() return B.findEvent("move.finished", { handle = move.handle }) end,
        8000, "the stranger's move.finished")
    t.check(move.calls == 1 and move.finished, "expected exactly one completion callback")
    for _, result in ipairs({ move.finished, event }) do
        t.check(result.id == move.id and result.handle == move.handle and result.outcome == outcome
            and result.reason == reason, "unexpected move result " .. B.describe(result))
    end
end

row { id = "lf.people.moveTo", plan = "all", needs = "stranger", timeoutMs = 90000, run = function(t)
    local id = B.personId("stranger")
    B.strangerMove = nil
    C.refused(t, "a fractional point", "move_invalid", "target.x",
        lf.people.moveTo(id, { x = 1.5, y = 1, z = 0 }))
    C.refused(t, "another add-on's stranger", "person_not_found", nil,
        lf2.people.moveTo(id, { x = 1, y = 1, z = 0 }))
    local move = C.strangerMove(t)
    C.refused(t, "foreign stop", "move_not_found", nil, lf2.people.stopMove(move.handle))
    C.refused(t, "companion stop", "move_not_found", nil, lf.companions.stopMove(move.handle))
    t.waitFor(function() return move.finished end, 60000, "the stranger to arrive")
    C.strangerResult(t, move, "arrived")
    B.strangerMove = move.handle
    t.note("Morgan arrived. The callback and event agree. Only the owning add-on could stop the walk.")
end }

row { id = "lf.people.moveStatus", plan = "all", needs = "stranger", run = function(t)
    local handle = B.strangerMove
    if not handle then t.skip("needs the stranger's moveTo row first") end
    local state, reason, point, round = lf.people.moveStatus(handle)
    t.check(state == "arrived" and not reason and point == 1 and round == 1, "no completed first point")
    C.refused(t, "another add-on's move", "move_not_found", nil, lf2.people.moveStatus(handle))
    C.refused(t, "the companion journal", "move_not_found", nil, lf.companions.moveStatus(handle))
    t.note("pending, then arrived at the first point. Only the stranger's own journal remembers the move.")
end }

row { id = "lf.people.stopMove", plan = "all", needs = "stranger", timeoutMs = 35000, run = function(t)
    local move = C.strangerMove(t)
    local stopped, why = lf.people.stopMove(move.handle)
    t.check(stopped == true and move.calls == 1, "stopMove failed or missed the callback: " .. tostring(why))
    local state, reason = lf.people.moveStatus(move.handle)
    t.check(state == "interrupted" and reason == "move_stopped", "the stranger's move was not interrupted")
    C.refused(t, "stopping twice", "move_not_found", nil, lf.people.stopMove(move.handle))
    C.strangerResult(t, move, "interrupted", "move_stopped")
    t.note("Morgan stopped. The callback, event and journal agree. A second stop was refused.")
end }

row { id = "lf.people.escort", plan = "all", needs = "stranger", timeoutMs = 120000, run = function(t)
    local id = B.personId("stranger")
    local x, y, z = C.position(B.player())
    C.refused(t, "a fractional spot", "escort_invalid", "target.at.x",
        lf.people.escort(id, { at = { x = x + 0.5, y = y }, radius = 3 }))
    local result = {}
    local handle, why = C.retry(t, 20000, BUSY, function()
        return lf.people.escort(id, { at = { x = x, y = y, z = z }, radius = 8, say = "Thanks. I'll manage from here." },
            function(payload) result.finished = payload end)
    end)
    t.check(handle ~= nil, "escort refused: " .. tostring(why))
    B.escortPending = lf.people.escortStatus(handle)
    t.note("escorting the stranger to where you stand (8 m)")
    t.waitFor(function() return result.finished end, 100000, "the escort to finish (stay within 8 m)")
    t.check(result.finished.outcome == "arrived", "the escort ended " .. B.describe(result.finished))
    local event = t.waitFor(function() return B.findEvent("escort.finished", { handle = handle }) end, 8000,
        "escort.finished")
    t.check(event.outcome == "arrived" and event.id == id, "escort.finished is wrong: " .. B.describe(event))
    t.check(event.talk == "said", "the escort's end line: talk " .. tostring(event.talk) .. " (" .. tostring(event.talkReason) .. ")")
    B.escort = handle
    t.note("escorted and arrived with a closing line; callback and event agree")
end }

row { id = "lf.people.escortStatus", plan = "all", needs = "stranger", run = function(t)
    if not B.escort then t.skip("needs the escort row first") end
    t.check(B.escortPending == "pending", "status right after escort was " .. tostring(B.escortPending))
    t.check(lf.people.escortStatus(B.escort) == "arrived", "status after arriving is " .. tostring(lf.people.escortStatus(B.escort)))
    C.refused(t, "an unknown handle", "escort_not_found", nil, lf.people.escortStatus("lf-escort:0:0"))
    t.note("pending, then arrived; an unknown handle refused")
end }

row { id = "lf.people.stopEscort", plan = "all", needs = "stranger", timeoutMs = 40000, run = function(t)
    local id = B.personId("stranger")
    local x, y, z = C.position(B.player())
    local handle, why = C.retry(t, 20000, BUSY, function()
        return lf.people.escort(id, { at = { x = x + 40, y = y, z = z }, radius = 3 })
    end)
    t.check(handle ~= nil, "the second escort refused: " .. tostring(why))
    t.wait(1500)
    local stopped, stopWhy = lf.people.stopEscort(handle)
    t.check(stopped == true, "stopEscort refused: " .. tostring(stopWhy))
    local state, reason = lf.people.escortStatus(handle)
    t.check(state == "interrupted" and reason == "escort_stopped", "after stopping: " .. tostring(state) .. "/" .. tostring(reason))
    C.refused(t, "stopping twice", "escort_not_found", nil, lf.people.stopEscort(handle))
    t.note("an escort 40 m away stopped: interrupted (escort_stopped); a second stop refused")
end }

row { id = "lf.people.standoff", plan = "all", needs = "stranger", timeoutMs = 40000, run = function(t)
    local id = B.personId("stranger")
    C.refused(t, "nine seconds to pay", "standoff_invalid", "demand.seconds",
        lf.people.standoff({ id }, { take = "toll", seconds = 9 }))
    C.refused(t, "eight items", "standoff_invalid", "demand.take",
        lf.people.standoff({ id }, { take = { { type = "Base.Bandage", count = 4 }, { type = "Base.Pencil", count = 4 } } }))
    local result = {}
    local handle, why = C.retry(t, 20000, BUSY, function()
        return lf.people.standoff({ id }, { take = { { type = "Base.Pencil", count = 1 } }, seconds = 30 },
            function(payload) result.finished = payload end)
    end)
    t.check(handle ~= nil, "standoff refused: " .. tostring(why))
    -- A failed check ends the row, so stop the standoff first: a robber left
    -- running fights the party and spoils the rows after it.
    local function must(value, message)
        if not value then lf.people.stopStandoff(handle) end
        return t.check(value, message)
    end
    must(lf.people.standoffStatus(handle) == "pending", "status right after the call is "
        .. tostring(lf.people.standoffStatus(handle)))
    -- The bench has one stranger: asking it again is person_busy (a second
    -- standoff with other people, standoff_busy, is in the addon-standoff group).
    local again, againWhy = lf.people.standoff({ id }, { take = "toll" })
    must(again == nil and againWhy == "person_busy",
        "the same robber again: got " .. tostring(again) .. "/" .. tostring(againWhy) .. ", expected person_busy")
    local escorted, escortWhy = lf.people.escort(id, { at = { x = 0, y = 0 }, radius = 3 })
    must((escorted == nil or escorted == false) and escortWhy == "person_busy",
        "escorting a robber: got " .. tostring(escorted) .. "/" .. tostring(escortWhy) .. ", expected person_busy")
    t.wait(1500)
    local stopped, stopWhy = lf.people.stopStandoff(handle)
    t.check(stopped == true, "stopStandoff refused: " .. tostring(stopWhy))
    local state, reason = lf.people.standoffStatus(handle)
    t.check(state == "interrupted" and reason == "standoff_stopped",
        "after stopping: " .. tostring(state) .. "/" .. tostring(reason))
    C.refused(t, "stopping twice", "standoff_not_found", nil, lf.people.stopStandoff(handle))
    t.check(result.finished and result.finished.outcome == "interrupted"
        and result.finished.reason == "standoff_stopped", "the callback heard " .. B.describe(result.finished))
    local event = t.waitFor(function() return B.findEvent("standoff.finished", { handle = handle }) end, 8000,
        "standoff.finished")
    t.check(event.outcome == "interrupted" and event.people[1] == id and #event.items == 0,
        "standoff.finished is wrong: " .. B.describe(event))
    t.note("a standoff started with the bench stranger and stopped: interrupted (standoff_stopped)")
end }

-- An empty ID can never match any person's id, even in an existing world.
-- No confirmation card is opened and the bench never answers one.
function C.noPatient(t, expected, value, why)
    t.check(value == expected and why == "rescue_unavailable",
        "no patient returned " .. tostring(value) .. "/" .. tostring(why))
    t.check(not B.events["rescue.changed"], "unexpected rescue.changed without an offer")
    t.note("No patient. Received rescue_unavailable without opening a card.")
end

row { id = "lf.people.rescueStatus", plan = "all", loadRow = true, run = function(t)
    C.noPatient(t, nil, lf.people.rescueStatus(""))
end }
row { id = "lf.people.carry", plan = "all", loadRow = true, run = function(t)
    C.noPatient(t, false, lf.people.carry(""))
end }
row { id = "lf.people.assist", plan = "all", loadRow = true, run = function(t)
    C.noPatient(t, false, lf.people.assist(""))
end }
row { id = "lf.people.walkWith", plan = "all", loadRow = true, run = function(t)
    C.noPatient(t, false, lf.people.walkWith("", { x = 1, y = 1, z = 0 }))
end }
row { id = "lf.people.setDown", plan = "all", loadRow = true, run = function(t)
    C.noPatient(t, false, lf.people.setDown(""))
end }

row { id = "lf.people.say", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "empty text", "say_invalid", "text", lf.people.say(id, ""))
    local ok, why = C.retry(t, 20000, { speech_cooldown = true }, function()
        return lf.people.say(id, "Keep an eye on the gate.")
    end)
    t.check(ok == true, "say refused: " .. tostring(why))
end }

row { id = "lf.people.playScene", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "missing speaker", "scene_invalid", "beats[1].who",
        lf.people.playScene({ people = { friend = id }, beats = { { say = "Ready?" } } }))
    C.refused(t, "a beat that isn't there", "scene_invalid", "from",
        lf.people.playScene({ people = { friend = id }, beats = { { wait = 1 } }, from = 3 }))
    local result
    local handle, why = lf.people.playScene({ people = { friend = id }, from = 2,
        beats = { { think = "This one is skipped." }, { wait = 1 } } },
        function(payload) result = payload end)
    t.check(handle ~= nil, "playScene refused: " .. tostring(why))
    t.check(lf.people.sceneStatus(handle) == "pending" and result == nil, "scene completed inside playScene")
    t.waitFor(function() return result end, 8000, "scene callback")
    t.check(result.outcome == "finished" and result.beat == 2, "scene callback: " .. B.describe(result))
    local event = t.waitFor(function() return B.findEvent("scene.finished", { handle = handle }) end, 8000,
        "scene.finished")
    t.check(event.beat == result.beat and event.outcome == result.outcome, "scene event: " .. B.describe(event))
    B.storyScene = handle
end }

row { id = "lf.people.sceneStatus", plan = "all", run = function(t)
    if not B.storyScene then t.skip("needs the playScene row first") end
    local outcome, why, beat = lf.people.sceneStatus(B.storyScene)
    t.check(outcome == "finished" and why == nil and beat == 2, "scene status was " .. tostring(outcome))
    C.refused(t, "unknown scene", "scene_not_found", nil, lf.people.sceneStatus("missing"))
end }

row { id = "lf.people.stopScene", plan = "all", needs = "hand", run = function(t)
    local result
    local handle, why = lf.people.playScene({
        people = { friend = B.personId("hand") }, beats = { { wait = 60 } },
    }, function(payload) result = payload end)
    t.check(handle ~= nil, "playScene refused: " .. tostring(why))
    t.check(lf.people.stopScene(handle) == true, "stopScene refused")
    t.check(result and result.outcome == "interrupted" and result.reason == "scene_stopped" and result.beat == 0,
        "stop callback: " .. B.describe(result))
    C.refused(t, "already stopped", "scene_not_found", nil, lf.people.stopScene(handle))
end }

row { id = "lf.companions.remember", plan = "all", needs = "hand", run = function(t)
    local id = B.personId("hand")
    C.refused(t, "empty memory", "memory_invalid", "text", lf.companions.remember(id, ""))
    local ok, why = lf.companions.remember(id, "We checked the gate together.")
    t.check(ok == true, "remember refused: " .. tostring(why))
end }

-- Opt-in rows --------------------------------------------------------------

row { id = "lf.player.hurt", plan = "all", needs = "player", risky = "hurt",
    riskyLabel = "Hurt me", run = function(t)
    C.refused(t, "a cut neck", "hurt_invalid", "wounds[1].wound", lf.player.hurt({ { part = "Neck", wound = "laceration" } }))
    local hurt, why = lf.player.hurt({ { part = "Hand_L", wound = "scratch" }, { part = "Hand_R", wound = "pain" } })
    if why == "player_too_hurt" then t.skip("you are below half health; the call refuses rather than risk you") end
    t.check(hurt == true, "hurt refused: " .. tostring(why))
    t.note("a scratch on the left hand and pain in the right; a cut neck refused")
end }

row { id = "lf.places.clear", plan = "all", needs = "player", risky = "clear",
    riskyLabel = "Clear zombies", timeoutMs = 90000, run = function(t)
    local x, y, z = C.position(B.player())
    C.refused(t, "a 99 m clear", "clear_invalid", "area.radius", lf.places.clear({ x = x, y = y, z = z, radius = 99 }))
    local result = {}
    local handle, why = lf.places.clear({ x = x, y = y, z = z, radius = 10 }, function(payload) result.finished = payload end)
    if why == "clear_limit_reached" or why == "clear_busy" then t.skip("clearing is busy or used up for today: " .. why) end
    t.check(handle ~= nil, "clear refused: " .. tostring(why))
    B.clearPending = lf.places.clearStatus(handle)
    t.waitFor(function() return result.finished end, 80000, "the clear to finish")
    local event = t.waitFor(function() return B.findEvent("clear.finished", { handle = handle }) end, 8000, "clear.finished")
    t.check(event.outcome == result.finished.outcome, "callback and event disagree")
    B.clear = handle
    t.note("clear " .. event.outcome .. ": " .. event.removed .. " removed, " .. event.left .. " left (seen or chasing)")
end }

row { id = "lf.places.clearStatus", plan = "all", risky = "clear", riskyLabel = "Clear zombies",
    run = function(t)
    if not B.clear then t.skip("needs the clear row first") end
    t.check(B.clearPending == "pending", "status right after clear was " .. tostring(B.clearPending))
    local state = lf.places.clearStatus(B.clear)
    t.check(state == "cleared" or state == "failed", "status after the clear is " .. tostring(state))
    C.refused(t, "an unknown handle", "clear_not_found", nil, lf.places.clearStatus("lf-clear:0:0"))
    t.note("pending, then " .. state .. "; an unknown handle refused")
end }

row { id = "lf.places.protect (shapes)", plan = "all", loadRow = true, run = function(t)
    C.refused(t, "a point without z", "place_invalid", "point.z", lf.places.protect({ x = 1, y = 1 }))
    C.refused(t, "a scope of street", "place_invalid", "options.scope",
        lf.places.protect({ x = 1, y = 1, z = 0 }, { scope = "street" }))
    C.refused(t, "an unknown option", "place_invalid", "options", lf.places.protect({ x = 1, y = 1, z = 0 }, { radius = 3 }))
    C.refused(t, "releasing an unknown handle", "protection_not_found", nil, lf.places.release("lf-protect:0:0"))
    C.refused(t, "the status of an unknown handle", "protection_not_found", nil,
        lf.places.protectStatus("lf-protect:0:0"))
    t.note("bad points, scopes and options refused; unknown handles not found")
end }

-- The nearest building 14 to 40 m away that Living Fellows can protect.
local function protectNearby(x, y)
    local tried, why = {}, "no building in reach"
    for radius = 14, 40, 2 do
        for step = 0, 23 do
            local angle = step * math.pi / 12
            local sx, sy = math.floor(x + radius * math.cos(angle)), math.floor(y + radius * math.sin(angle))
            local square = C.square(sx, sy, 0)
            local building = square and square:getBuilding()
            if building and not tried[building] then
                tried[building] = true
                local handle
                handle, why = lf.places.protect({ x = sx, y = sy, z = 0 })
                if handle then return handle, sx, sy end
            end
        end
    end
    return nil, why
end

row { id = "lf.places.protect", plan = "all", needs = "player", risky = "protect",
    riskyLabel = "Protect a house", run = function(t)
    local x, y, z = C.position(B.player())
    local here = C.square(x, y, z)
    local expected = here and here:getBuilding() and "player_nearby" or "not_in_building"
    C.refused(t, "the spot you stand on", expected, nil, lf.places.protect({ x = x, y = y, z = z }))
    if B.protect then lf.places.release(B.protect) end
    local handle, sx, sy = protectNearby(x, y)
    t.check(handle ~= nil, "no building 14 to 40 m away could be protected: " .. tostring(sx))
    local status = lf.places.protectStatus(handle)
    t.check(status and status.state == "protected" and status.doors + status.windows > 0,
        "the protection holds nothing: " .. B.describe(status))
    B.protect = handle
    t.note("the building at " .. sx .. "," .. sy .. ": " .. status.doors .. " doors and " .. status.windows
        .. " windows locked and strengthened until you come within 12 m")
end }

row { id = "lf.places.protectStatus", plan = "all", risky = "protect", riskyLabel = "Protect a house",
    run = function(t)
    if not B.protect then t.skip("needs the protect row first") end
    local status = lf.places.protectStatus(B.protect)
    t.check(status.handle == B.protect and status.scope == "building" and status.reason == nil
        and type(status.bounds) == "table" and status.bounds.x2 >= status.bounds.x1, "status: " .. B.describe(status))
    t.note(status.state .. ", building scope, bounds " .. status.bounds.x1 .. "," .. status.bounds.y1 .. " to "
        .. status.bounds.x2 .. "," .. status.bounds.y2)
end }

row { id = "lf.places.release", plan = "all", risky = "protect", riskyLabel = "Protect a house",
    run = function(t)
    if not B.protect then t.skip("needs the protect row first") end
    t.check(lf.places.release(B.protect) == true, "release refused")
    local status = lf.places.protectStatus(B.protect)
    t.check(status.state == "ended" and status.reason == "released", "after release: " .. B.describe(status))
    t.check(lf.places.release(B.protect) == true, "releasing an ended protection refused")
    B.protect = nil
    t.note("released: every door and window has its own lock and health back")
end }

-- Hands-on rows: Run all arms them; they pass when you do your part ------------

row { id = "lf.places.watch", plan = "all", needs = "player", run = function(t)
    local x, y, z = C.position(B.player())
    local area = { x = x, y = y, z = z, radius = 3 }
    C.refused(t, "a 500 m circle", "place_invalid", "area.radius", lf.places.watch({ x = x, y = y, radius = 500 }))
    C.refused(t, "a singular person scope", "place_invalid", "area.who",
        lf.places.watch({ x = x, y = y, radius = 3, who = "person" }))
    C.refused(t, "a bad leave callback", "place_invalid", "onLeave", lf.places.watch(area, nil, true))
    t.check(not B.placeLeak, "the second add-on heard " .. tostring(B.placeLeak))
    if B.watch then lf.places.unwatch(B.watch) end
    local id, proof = t.case.id, {}
    B.watchProof = proof
    local function crossing(key, queued, payload)
        if proof ~= B.watchProof or proof.done or proof.failed then return end
        if queued and payload.handle ~= proof.handle then return end
        local problem = B.placeProblem("place." .. key, payload)
        local slot = queued and key .. "Event" or key
        local direct = proof[key]
        if problem or payload.who ~= "player" or payload.handle ~= proof.handle
            or proof[slot] or key == "entered" and not proof[queued and "leftEvent" or "left"]
            or queued and (not direct or payload.x ~= direct.x or payload.y ~= direct.y or payload.z ~= direct.z) then
            proof.failed = true
            B.set(id, "fail", problem or ("unexpected " .. slot .. " " .. B.describe(payload)))
            return
        end
        proof[slot] = payload
        if proof.enteredEvent and not B.placeLeak then
            proof.done = true
            B.set(id, "pass", "you stepped out and back in. Both callbacks and both owner events agree.")
        end
    end
    local handle, why = lf.places.watch(area,
        function(payload) crossing("entered", false, payload) end,
        function(payload) crossing("left", false, payload) end)
    t.check(handle ~= nil, "watch refused: " .. tostring(why))
    B.watch, proof.handle = handle, handle
    C.refused(t, "another add-on's watch", "watch_not_found", nil, lf2.places.unwatch(handle))
    C.watch("place.left", function(payload) crossing("left", true, payload) end)
    C.watch("place.entered", function(payload) crossing("entered", true, payload) end)
    t.arm("YOUR TURN: walk more than 3 m from where you stood (" .. x .. "," .. y .. ") and come back")
    C.assist("place", area)
end }

row { id = "lf.dialogue.open", plan = "all", needs = "hand", timeoutMs = 60000, run = function(t)
    local id = B.personId("hand")
    C.refused(t, "an unknown conversation", "dialogue_not_found", nil, lf.dialogue.open(id, "nope"))
    local rowId = t.case.id
    C.watch("dialogue.closed", function(payload)
        if payload.id == id and payload.name == "chat" then
            B.set(rowId, "pass", "closed (" .. payload.reason .. "); " .. tostring(B.dialogueRuns or 0) .. " choice run(s)")
        end
    end)
    -- A following companion may be looting a room away; give them time back.
    local opened, why = C.retry(t, 40000, { person_busy = true, person_unavailable = true, dialogue_busy = true,
        person_too_far = true, danger_nearby = true }, function() return lf.dialogue.open(id, "chat") end)
    t.check(opened == true, "open refused: " .. tostring(why))
    t.arm("YOUR TURN: pick Go on in the bench conversation, then Done")
    C.assist("dialogue", id)
end }

-- A topic shows in a companion's Talk tab under its heading, and in a
-- stranger's right-click menu, in the add-on's submenu.
row { id = "lf.dialogue topic", plan = "all", needs = "hand", run = function(t)
    local id, rowId, stranger = B.personId("hand"), t.case.id, B.personId("stranger")
    local seen = {}
    local function progress()
        if seen.talk and (seen.menu or not stranger) then
            B.set(rowId, "pass", "opened from Avery's Talk tab (" .. seen.talk .. ")"
                .. (stranger and (" and from Morgan's right-click menu (" .. seen.menu .. ")") or "; no stranger to try the menu"))
        elseif seen.talk then
            B.set(rowId, "wait", "Talk tab done. YOUR TURN: right-click Morgan Bench, open LF API Test Bench, "
                .. "pick Ask about the testing, then Leave")
        elseif seen.menu then
            B.set(rowId, "wait", "Menu done. YOUR TURN: open Avery Bench's Talk tab, pick Check in, "
                .. "then Ask about the testing, then Leave")
        end
    end
    C.watch("dialogue.closed", function(payload)
        if payload.name ~= "topic" then return end
        if payload.id == id then seen.talk = payload.reason end
        if stranger and payload.id == stranger then seen.menu = payload.reason end
        progress()
    end)
    t.arm("YOUR TURN (after the conversation above): open Avery Bench's Talk tab, pick Check in, then "
        .. "Ask about the testing, then Leave"
        .. (stranger and ". Then right-click Morgan Bench, open LF API Test Bench, pick Ask about the testing, then Leave" or ""))
    C.assist("topic", { companion = id, stranger = stranger })
end }

row { id = "lf.interactions (menu)", plan = "all", needs = "hand", run = function(t)
    local id, rowId = B.personId("hand"), t.case.id
    B.hooks.interaction = function(clicked)
        if clicked == id then B.set(rowId, "pass", "Bench check ran for " .. clicked) end
    end
    t.arm("YOUR TURN: right-click Avery Bench, open LF API Test Bench, pick Bench check")
    C.assist("interaction", id)
end }

row { id = "lf.orders (menu)", plan = "all", needs = "hand", run = function(t)
    local id, rowId = B.personId("hand"), t.case.id
    local order = B.id .. ":hold"
    B.held = { startCalls = 0 }
    B.hooks.order_apply = function(applied, payload)
        if applied == id then B.orderPayload = payload end
    end
    C.watch("order.changed", function(payload)
        if payload.companion == id and payload.order == order then
            B.set(rowId, "wait", "order " .. order .. " applied with payload " .. B.describe(B.orderPayload)
                .. "; waiting for its behavior's timed action")
        end
    end)
    -- The order's behavior queues the bench's timed action; it must finish.
    B.hooks.pause_done = function(report)
        if report ~= B.held or B.status(rowId) == "pass" then return end
        local ran = report.performed == true
        B.set(rowId, ran and "pass" or "fail", "order " .. order .. " applied with payload "
            .. B.describe(B.orderPayload) .. (ran and "; its behavior ran the bench timed action"
            or "; its timed action stopped before it finished"))
        local behavior = B.behaviorViaOrder
        if behavior and B.status(behavior) == "wait" then
            B.set(behavior, ran and "pass" or "fail", ran and "inside the camp: the hold order's behavior queued "
                .. "the bench timed action through queueTrackedWork and it finished"
                or "inside the camp: the timed action stopped before it finished")
        end
    end
    t.arm("YOUR TURN: right-click Avery Bench, open LF API Test Bench, pick Bench: hold here")
    C.assist("order", id)
end }

-- An idle behavior is offered on stay when the companion has nothing of its
-- own to do: Living Fellows' own looting and shelving come first, so this can
-- take a few minutes. Inside a camp, stay is camp duty and idle behaviors wait
-- behind all camp work; there the hold order's run (row above) counts.
row { id = "behavior runs a timed action", plan = "all", needs = "hand", timeoutMs = 330000,
    run = function(t)
    local id, rowId = B.personId("hand"), t.case.id
    -- The hold order (row above) replaces any order, stay included: let it
    -- finish first, or a late pick would end this test's stay.
    if B.status("lf.orders (menu)") == "wait" then
        t.note("waiting for you to pick Bench: hold here (row above) first")
        t.waitFor(function() return B.status("lf.orders (menu)") ~= "wait" end, 300000,
            "the Bench: hold here row above")
    end
    local accepted, why = C.retry(t, 15000, { order_refused = true }, function() return lf.companions.order(id, "stay") end)
    t.check(accepted == true, "stay refused: " .. tostring(why))
    local state = t.waitFor(function()
        local now = lf.companions.get(id)
        return now and (now.order == "stay" or now.order == "base_duty") and now or nil
    end, 8000, "the stay order")
    B.behaviorViaOrder = nil
    if state.order == "base_duty" then
        if B.held.performed then
            t.note("inside the camp: the hold order's behavior queued the bench timed action and it finished")
            return
        end
        B.behaviorViaOrder = rowId
        t.arm("inside your camp, stay is camp duty and idle behaviors wait behind camp work; "
            .. "pick Bench: hold here on Avery's right-click menu to run the bench behavior")
        return
    end
    B.timed = { startCalls = 0 }
    B.armed.behavior = true
    local previous = B.hooks.pause_done
    B.hooks.pause_done = function(report)
        if previous then previous(report) end
        if report ~= B.timed or B.status(rowId) ~= "wait" then return end
        -- Stopped by a command or something urgent: it is offered again.
        if report.queued == true and report.performed ~= true and report.startCalls < B.PAUSE_TRIES then return end
        B.armed.behavior = false
        if report.queued ~= true then
            B.set(rowId, "fail", "queueTrackedWork refused: " .. tostring(report.queueDetail or report.why))
        elseif type(report.data) ~= "table" or report.data.n ~= 1 then
            B.set(rowId, "fail", "the offer's data did not arrive: " .. B.describe(report.data))
        elseif report.performed ~= true then
            B.set(rowId, "fail", "the timed action ended " .. report.startCalls .. " times before it finished")
        else
            B.set(rowId, "pass", "idle behavior offered on stay; its timed action queued through "
                .. "queueTrackedWork and finished on try " .. report.startCalls)
        end
    end
    -- An add-on behavior scores just below Living Fellows' own chores, so a
    -- companion staying by a full house loots and puts loot away first, for
    -- as long as it lasts. With scavenging off, the free time comes.
    t.arm("YOUR TURN: on Avery Bench's panel (Orders tab, Autonomy) untick Scavenge when safe. An idle behavior "
        .. "gets a turn only when Avery has no looting or shelving of their own; then the bench behavior runs")
    C.assist("scavenge", id)
end }

row { id = "camp job", plan = "all", run = function(t)
    local camp = lf.camp.get()
    if not camp or not camp.active then t.skip("no active camp: the bench job needs a camp with a resident on duty") end
    local rowId, kind = t.case.id, B.id .. ":look_around"
    B.armed.job = true
    local tries = 0
    C.watch("job.finished", function(payload)
        if payload.kind ~= kind or not B.armed.job then return end
        tries = tries + 1
        local text = "job " .. payload.job .. " by " .. payload.companion .. ": " .. payload.outcome
        if payload.outcome == "completed" then
            B.armed.job = false
            B.set(rowId, "pass", text .. (tries > 1 and (" (try " .. tries .. ")") or ""))
        elseif tries >= 3 then
            B.armed.job = false
            B.set(rowId, "fail", text .. " (3 tries, none completed)")
        else
            -- Camp life can end a try (danger, a need, an order): offer it again.
            B.set(rowId, "wait", text .. "; offered again (try " .. tries .. " of 3)")
        end
    end)
    t.arm("waiting for a resident on duty to take the bench job (up to a few minutes)")
end }

row { id = "camp downtime", plan = "all", run = function(t)
    local camp = lf.camp.get()
    if not camp or not camp.active then t.skip("no active camp: the bench activity needs camp downtime") end
    local rowId, kind = t.case.id, B.id .. ":stretch"
    -- Offered once the bench job is done: camp work comes before free time,
    -- so a resident taking the job would end the activity.
    B.armed.downtime = true
    local tries = 0
    C.watch("activity.finished", function(payload)
        if payload.kind ~= kind or not B.armed.downtime then return end
        tries = tries + 1
        local text = payload.companion .. " stretched: " .. payload.outcome
        if payload.outcome == "completed" then
            B.armed.downtime = false
            B.set(rowId, "pass", text .. (tries > 1 and (" (try " .. tries .. ")") or ""))
        elseif tries >= 3 then
            B.armed.downtime = false
            B.set(rowId, "fail", text .. " (3 tries, none completed)")
        else
            B.set(rowId, "wait", text .. "; offered again (try " .. tries .. " of 3)")
        end
    end)
    t.arm("waiting for a resident with free time to take the bench activity (after the bench job)")
end }

-- Rows your own play fills in --------------------------------------------------

row { id = "Quinn Bench (Folk menu)",
    hint = "Find Quinn Bench (a Strange Folk in a kitchen) and pick Ask how the testing is going" }
B.hooks.folk_menu = function(story)
    B.set("Quinn Bench (Folk menu)", "pass", "her menu choice ran at stage " .. tostring(story and story.stage))
end

row { id = "Bench supplies (search trip)",
    hint = "Send a search trip for Bench supplies" }

-- Finish: the bench people go, the watch ends -----------------------------------

row { id = "lf.places.unwatch", plan = "finish", run = function(t)
    if not B.watch then t.skip("no watch set; Run all sets one") end
    local removed, why = lf.places.unwatch(B.watch)
    t.check(removed == true, "unwatch refused: " .. tostring(why))
    C.refused(t, "unwatching twice", "watch_not_found", nil, lf.places.unwatch(B.watch))
    B.watch = nil
    t.note("the circle removed; a second unwatch refused")
end }

row { id = "lf.people.leave", plan = "finish", needs = "stranger", timeoutMs = 30000, run = function(t)
    local id = B.personId("stranger")
    C.refused(t, "an unknown person", "person_not_found", nil, lf.people.leave("sc-nobody"))
    local accepted, why = C.retry(t, 20000, { person_busy = true }, function() return lf.people.leave(id) end)
    t.check(accepted == true, "leave refused: " .. tostring(why))
    t.note("the stranger is walking off; person.left comes when they are gone")
end }

row { id = "lf.companions.sendAway", plan = "finish", needs = "hand", timeoutMs = 30000, run = function(t)
    local id = B.personId("hand")
    C.refused(t, "a 200-byte reason", "send_away_invalid", "reason", lf.companions.sendAway(id, string.rep("x", 200)))
    C.refused(t, "an unknown companion", "companion_not_found", nil, lf.companions.sendAway("sc-nobody"))
    local accepted, why = lf.companions.sendAway(id, "Testing is done")
    t.check(accepted == true, "sendAway refused: " .. tostring(why))
    t.note("the bench companion was dismissed; companion.left comes when they are gone")
end }

-- Turns a companion spawned for it, so Avery is still sent away above.
row { id = "lf.companions.zombify", plan = "finish", needs = "player", risky = "zombify",
    riskyLabel = "Turn a bench companion into a zombie", timeoutMs = 180000, run = function(t)
    C.spawn(t, "turned", { key = "turned", how = "appear", recruited = true,
        identity = { forename = "Casey", surname = "Bench", gender = "female" } })
    local person = B.people.turned
    if not person.id then t.skip("could not spawn a companion to turn: " .. tostring(person.reason)) end
    local id = person.id
    t.waitFor(function() return lf.companions.get(id) ~= nil end, 10000, "the new companion to join")
    local accepted, why = C.retry(t, 20000, BUSY, function() return lf.companions.zombify(id) end)
    if why == "zombify_unavailable" then
        t.skip("zombify_unavailable: the sandbox has no reanimation, or a turning ran this game hour")
    end
    t.check(accepted == true, "zombify refused: " .. tostring(why))
    B.zombified = id
    local died = t.waitFor(function() return B.findEvent("companion.died", { companion = id }) end, 80000, "companion.died")
    t.check(died.cause == "zombified", "companion.died cause is " .. tostring(died.cause))
    t.note("Casey Bench joined, died and will rise; companion.died says zombified")
end }

row { id = "downtime priority", plan = "all", loadRow = true, run = function(t)
    C.loaded(t, "downtime.define")
    C.refusedAtLoad(t, "downtime.define:bad-priority", "downtime_definition_invalid", "priority")
    t.note("Bench: stretch is at high priority; a number is refused")
end }

-- The notebook -------------------------------------------------------

local function benchQuest()
    return { title = "Bench notebook entry", text = "A note for the test bench.",
        giver = "The bench", place = "The meeting point", at = { x = 8500, y = 11500, z = 0 },
        steps = { { text = "Read the notebook" }, { text = "Check the map", done = true } },
        canDrop = true, quiet = true }
end

row { id = "lf.quests.set", plan = "all", loadRow = true, run = function(t)
    lf.quests.remove("bench-entry")
    local accepted, why = lf.quests.set("bench-entry", benchQuest())
    t.check(accepted, "could not write the bench entry: " .. tostring(why))
    C.refused(t, "an entry without a title", "quest_invalid", "entry.title", lf.quests.set("bench-bad", {}))
end }

row { id = "lf.quests.get and list", plan = "all", loadRow = true, run = function(t)
    local entry = lf.quests.get("bench-entry")
    t.check(entry and entry.name == "bench-entry" and entry.state == "open" and entry.title == "Bench notebook entry"
        and entry.text == "A note for the test bench." and entry.giver == "The bench"
        and entry.place == "The meeting point" and entry.at.x == 8500 and entry.at.y == 11500 and entry.at.z == 0
        and entry.canDrop and entry.quiet and entry.steps[1].text == "Read the notebook"
        and entry.steps[2].done, "the entry did not read back with every field")
    local names = lf.quests.list()
    local found = false
    for _, name in ipairs(names) do if name == "bench-entry" then found = true end end
    t.check(found and not lf2.quests.get("bench-entry"), "the entry is missing or visible to the other add-on")
end }

row { id = "lf.quests.set (step)", plan = "all", loadRow = true, run = function(t)
    local updated = benchQuest()
    updated.steps[1].done = true
    t.check(lf.quests.set("bench-entry", updated), "could not tick the first step")
    local entry = lf.quests.get("bench-entry")
    t.check(entry and entry.steps[1].done, "the first step is still open")
end }

row { id = "lf.quests.finish", plan = "all", loadRow = true, run = function(t)
    lf.quests.remove("bench-failed")
    t.check(lf.quests.set("bench-failed", { title = "A missed meeting", quiet = true }), "could not write the second entry")
    t.check(lf.quests.finish("bench-entry") and lf.quests.finish("bench-failed", "failed"), "could not finish both entries")
    local done, failed = lf.quests.get("bench-entry"), lf.quests.get("bench-failed")
    t.check(done and done.state == "done" and failed and failed.state == "failed", "the endings did not read back")
end }

row { id = "lf.quests.remove", plan = "all", loadRow = true, run = function(t)
    t.check(lf.quests.remove("bench-failed"), "could not remove the failed entry")
    C.refused(t, "the removed entry", "quest_not_found", nil, lf.quests.get("bench-failed"))
end }

row { id = "let go of a notebook entry", plan = "all",
    hint = "Open More > Notebook and let go of the bench's spare note.", run = function(t)
    local name, rowId = "bench-drop", t.case.id
    lf.quests.remove(name)
    C.watch("quest.dropped", function(payload)
        if payload.name ~= name or B.status(rowId) ~= "wait" then return end
        local entry = lf.quests.get(name)
        if entry and entry.state == "dropped" then
            B.set(rowId, "pass", "let go in the notebook, and quest.dropped came")
        else
            B.set(rowId, "fail", "quest.dropped came, but the note reads " .. tostring(entry and entry.state))
        end
    end)
    t.check(lf.quests.set(name, { title = "Spare bench note", canDrop = true, quiet = true }), "could not add the spare note")
    t.arm("YOUR TURN: open More > Notebook, find Spare bench note, press Let it go and then Yes, let it go")
    C.assist("notebook", name)
end }

row { id = "API.supports(\"1.0\") published", plan = "all", loadRow = true, run = function(t)
    t.check(API.version == "1.2" and API.supports(API.version) == true,
        "expected API 1.2, got " .. tostring(API.version))
    t.note("API 1.2 is the newest")
end }

-- One row per event -----------------------------------------------------------

for _, name in ipairs(B.eventOrder) do
    local spec = B.eventSpec[name]
    row { id = "event " .. name, kind = "event", hint = spec.hint }
end
B.always[#B.always + 1] = { event = "trip.departed", fn = function(payload)
    if payload.category == B.id .. ":bench_supplies" then
        B.set("Bench supplies (search trip)", "pass", "trip " .. payload.trip .. " left for Bench supplies")
    end
end }
B.C = C
