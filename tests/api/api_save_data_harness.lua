-- SPDX-License-Identifier: MIT
-- API 1.0 step Q1: lf.save.data, the seen-add-on list behind game.ready's
-- firstLoad, and the game.ready fields.
local SC = LivingFellows
local API, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local checks = 0
local function check(value, label)
    assert(value, label)
    checks = checks + 1
end

-- The group loads every module up front; registration's requires are no-ops.
function require() return true end
local storage, rejectWrite = {}, false
ModData = {
    get = function(key) return storage[key] end,
    add = function(key, value)
        if rejectWrite then return false end
        storage[key] = value
        return true
    end,
}
local hours = 22
function getGameTime() return { getWorldAgeHours = function() return hours end } end

local delivered
local tasks = {
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end
local function restore() bus.notify("persistence-after-restore") end
local function save() bus.notify("persistence-after-save") end
-- Runtime starts the API, then publishes game.ready.
local clock = { preciseNowMs = function() return 0 end }
local function ready()
    host.startRuntime(tasks, clock)
    bus.notify("game.ready", {})
    drain()
end
local function stored() return storage.LF_AddonsV1 end
local function seenIndex(id)
    local list = stored() and stored().seen
    if type(list) ~= "table" then return nil end
    for index, value in ipairs(list) do if value == id then return index end end
end

-- The last add-on has been removed. There is no binder or game.ready
-- listener, but saving this visit must break continuity for a later return.
local readAreas = host.save.areas
local function away()
    return { x1 = -8, x2 = 192, y1 = 4, y2 = 5, z = -32, character = "old",
        inside = false, hours = 0.3, totalInsideHours = 2, totalOutsideHours = 0.5,
        lastInsideHours = 1, lastOutsideHours = 0.2 }
end
local function gap(row)
    return row.inside == nil and row.hours == nil and row.character == "old"
        and row.totalInsideHours == 2 and row.totalOutsideHours == 0.5
        and row.lastInsideHours == 1 and row.lastOutsideHours == 0.2
end
local captures, stops, committed, resetCount = {}, {}, {}, 0
SC.Places = {
    resetZones = function()
        captures, stops, committed = {}, {}, {}
        resetCount = resetCount + 1
    end,
    captureZones = function(owner)
        if captures[owner] == false then error("no sample") end
        return captures[owner] or {}, stops[owner]
    end,
    zonesSaved = function(owner)
        committed[owner] = (committed[owner] or 0) + 1
        stops[owner] = nil
    end,
}
do
    local oldTrip = away()
    storage.LF_AddonsV1 = { schema = 1, addons = {}, areas = { ["data.one"] = { home = oldTrip } } }
    host.save.bindAreas()
    host.save.bindAreas()
    check(readAreas("data.one") == nil, "zones unavailable before restore")
    restore()
    check(resetCount == 1 and readAreas("data.one").home.hours == 0.3, "one reset without installed add-ons")
    save()
    local first = stored()
    check(gap(first.areas["data.one"].home) and oldTrip.inside == false and oldTrip.hours == 0.3,
        "a save without any add-on breaks only the current trip and leaves the original intact")
    save()
    check(stored() == first, "already dormant zones need no second write")
    storage.LF_AddonsV1 = nil
end

check(API.version == "1.1" and API.supports("1.0") and API.supports("1.1") and not API.supports("1.2"),
    "only supported versions are published")
check(not host.preview(API.version), "the preview hook refuses the published version")
local refused, refusal = API.addon({ id = "early.one", name = "Early", version = "1", api = "1.2" })
check(refused == nil and refusal == "api_version_unsupported", "the next version is closed")

local one = assert(API.addon({ id = "data.one", name = "Data one", version = "1", api = "1.0" }))
check(not host.preview("1.2"), "the hook closes once an add-on registered")
local two = assert(API.addon({ id = "data.two", name = "Data two", version = "1", api = "1.0" }))
local old = assert(API.addon({ id = "old.three", name = "Old three", version = "1", api = "1.0" }))
local mixed = assert(API.addon({ id = "data.mixed", name = "Mixed", version = "1", api = "1.0" }))
local manual = assert(API.addon({ id = "data.manual", name = "Manual", version = "1", api = "1.0" }))
check(type(old.save.data) == "function" and type(one.save.data) == "function", "both handles expose save.data")

-- Defaults are checked plain data and copied, never shared.
local bad, badReason, badPath = one.save.data({ fn = function() end })
check(bad == nil and badReason == "save_data_invalid" and badPath == "defaults", "functions are refused")
bad, badReason, badPath = one.save.data("text")
check(bad == nil and badReason == "save_data_invalid" and badPath == "defaults", "defaults must be a table")
bad, badReason = one.save.data(setmetatable({}, {}))
check(bad == nil and badReason == "save_data_invalid", "a table with a metatable is refused")
local defaults = { count = 0, done = false, items = { "a" } }
local root = assert(one.save.data(defaults))
check(root ~= defaults and root.items ~= defaults.items and root.count == 0 and root.done == false
    and root.items[1] == "a", "the root table holds an independent copy of the defaults")
defaults.count, defaults.items[1] = 9, "changed"
check(root.count == 0 and root.items[1] == "a", "changing the defaults later changes nothing")
local again, againReason = one.save.data({})
check(again == nil and againReason == "save_section_taken", "a second save.data is refused")
local sectionAfter, sectionAfterReason = one.save.section({ entries = 1, depth = 0,
    capture = function() return 1 end, restore = function() return true end })
check(sectionAfter == false and sectionAfterReason == "save_section_taken", "save.section after save.data is refused")
local duringCapture
check(mixed.save.section({ entries = 4, depth = 1, capture = function()
        if duringCapture then duringCapture() end
        return { kept = 1 }
    end,
    restore = function() return true end }) == true, "a manual section still registers")
local dataAfter, dataAfterReason = mixed.save.data({})
check(dataAfter == nil and dataAfterReason == "save_section_taken", "save.data after save.section is refused")
local manualRoot = assert(manual.save.data({ visits = 0 }))

local seenReady = {}
local function listen(handle, name)
    assert(handle.events.on("game.ready", function(data)
        seenReady[name] = data
    end))
end
listen(one, "one")
listen(old, "old")
assert(mixed.events.on("game.ready", function() error("fixture listener failure") end))
assert(manual.events.on("game.ready", function(data) seenReady.manual = data end))

check(host.seal(), "seal")
SC.State = { active = true }

-- A brand-new world: every active add-on is first, with or without a section.
restore()
check(root.count == 0 and root.done == false and root.items[1] == "a", "a world without data starts from the defaults")
ready()
check(seenReady.one and seenReady.one.firstLoad == true and seenReady.one.worldAgeHours == 22,
    "a 1.0 listener gets firstLoad and worldAgeHours")
local oldFields = 0
for _ in pairs(seenReady.old or {}) do oldFields = oldFields + 1 end
check(oldFields == 2 and seenReady.old.firstLoad == true and seenReady.old.worldAgeHours == 22,
    "an independent listener gets both ready facts")
check(seenReady.manual and seenReady.manual.firstLoad == true and seenReady.one ~= seenReady.manual,
    "a second 1.0 listener gets its own copy after a throwing listener")
root.count, root.extra = 5, "x"
save()
check(stored().addons["data.one"].data.count == 5 and stored().addons["data.one"].data.extra == "x"
    and stored().addons["data.one"].limits.entries == 2048 and stored().addons["data.one"].limits.depth == 8,
    "save.data captures the root table under the documented limits")
check(seenIndex("data.one") and seenIndex("data.two") and seenIndex("old.three") and seenIndex("data.mixed"),
    "the seen list holds every active add-on, including those without a section or a listener")
save()
check(stored().addons["data.one"].data.count == 5 and seenIndex("data.two"), "two saves in a row")

-- Reload: the same table, saved values over fresh defaults, nothing kept from
-- the session, false and 0 kept.
root.count, root.temp, root.items = 99, true, { "z", "y" }
stored().addons["data.one"].data.done = false
stored().addons["data.one"].data.count = 0
restore()
check(root.count == 0 and root.temp == nil and root.extra == "x" and root.done == false
    and root.items[1] == "a" and root.items[2] == nil, "restore lays saved keys over fresh defaults")
seenReady = {}
ready()
check(seenReady.one.firstLoad == false and seenReady.manual.firstLoad == false, "a reload is not a first load")

-- An old save that lacks newer fields.
stored().addons["data.one"].data = { count = 7 }
restore()
check(root.count == 7 and root.done == false and root.items[1] == "a" and root.extra == nil,
    "missing fields come from the defaults")

-- An existing save gaining an add-on: only the new ID is first.
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = { "data.two", "old.three", "data.mixed", "data.manual" } }
restore()
seenReady = {}
ready()
check(seenReady.one.firstLoad == true and seenReady.manual.firstLoad == false,
    "an existing save gaining the add-on")

-- Removal keeps the ID; a later reinstall finds it.
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = { "gone.addon", "data.one" } }
restore()
seenReady = {}
ready()
save()
check(seenReady.one.firstLoad == false and seenIndex("gone.addon") == 1,
    "a removed add-on keeps its ID, and a reinstalled one is not first")

-- A save section from before the seen list counts as seen.
storage.LF_AddonsV1 = { schema = 1, addons = { ["data.one"] = { version = "1",
    limits = { entries = 2048, depth = 8 }, data = { count = 3 } } } }
restore()
seenReady = {}
ready()
save()
check(seenReady.one.firstLoad == false and root.count == 3 and seenIndex("data.one"),
    "an older save's section marks its add-on seen")

-- Bound at 256; a registered ID is never dropped.
local full = { "data.two" }
for index = 2, 256 do full[index] = "past.addon-" .. index end
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = full }
restore()
seenReady = {}
ready()
save()
local list = stored().seen
-- Four loaded add-ons are new, so the four oldest unloaded IDs go.
check(#list == 256 and list[1] == "data.two" and seenIndex("past.addon-2") == nil
    and seenIndex("past.addon-5") == nil and seenIndex("past.addon-6") == 2
    and seenIndex("data.one") and seenReady.one.firstLoad == true,
    "the oldest unregistered IDs make room and registered IDs stay")

-- An unreadable list claims no first load and is left as it was.
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = "unreadable" }
restore()
seenReady = {}
ready()
root.count = 11
save()
check(seenReady.one.firstLoad == false and stored().seen == "unreadable"
    and stored().addons["data.one"].data.count == 11, "an unreadable seen list is kept and claims nothing")
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = { "data.two", "data.two" } }
restore()
seenReady = {}
ready()
check(seenReady.one.firstLoad == false, "a duplicated ID makes the whole list unreadable")

-- A corrupt section does not leave the previous world's values in the table.
root.count, root.temp = 42, true
storage.LF_AddonsV1 = { schema = 1, addons = { ["data.one"] = { version = "1", limits = { entries = 0, depth = 0 },
    data = { count = 1 } } }, seen = {} }
restore()
check(root.count == 0 and root.temp == nil, "a corrupt section starts the table from the defaults")
manualRoot.visits = 2
save()
check(stored().addons["data.one"].limits.entries == 0 and stored().addons["data.manual"].data.visits == 2,
    "the corrupt section stays untouched while others save")

-- A disabled listener still counts as having reached the game.
local oneRecord
for _, record in ipairs(host.ordered()) do if record.id == "data.one" then oneRecord = record end end
host.disable(oneRecord, "events", "fixture")
storage.LF_AddonsV1 = { schema = 1, addons = {}, seen = {} }
restore()
seenReady = {}
ready()
save()
check(seenReady.one == nil and seenIndex("data.one"), "an add-on whose events are disabled is still marked seen")

local a, b = "data.one", "data.two"
local function circle()
    return { x = -1000000, y = 1000000, radius = 2.5, totalInsideHours = 0, totalOutsideHours = 0 }
end
local function loadZones(rows)
    storage.LF_AddonsV1 = { schema = 1, addons = {}, areas = rows, other = { future = true } }
    restore()
end
loadZones(nil)
check(readAreas(a) and readAreas(a).home == nil, "legacy world has no saved zones")
save()
check(not stored().areas, "no zones, no new field")
local active, spare = away(), circle()
local observed = circle()
observed.inside, observed.hours, observed.totalInsideHours, observed.character = true, 2, 2, string.rep("p", 96)
captures[a], captures[b] = { home = active, spare = spare }, { home = observed }
save()
check(committed[a] == 1 and committed[b] == 1 and not committed["old.three"],
    "only persisted owners receive acknowledgements")
active.hours, spare.radius = 0, 3
local seenAreas = readAreas(a)
check(seenAreas.home.inside == false and seenAreas.home.hours == 0.3 and seenAreas.spare.radius == 2.5
    and readAreas(b).home.inside == true and stored().other.future, "saved flat rows detached and isolated")
seenAreas.home.hours, seenAreas.spare = 0.1, nil
check(readAreas(a).home.hours == 0.3 and readAreas(a).spare, "a reader cannot edit saved durations")
hours = hours + 300
restore()
check(captures[a] == nil and readAreas(a).home.hours == 0.3, "restore resets runtime without ageing a trip")
captures[b] = { home = observed }
save()
check(gap(readAreas(a).home) and readAreas(a).spare and readAreas(b).home.hours == 2,
    "unarmed names keep totals and completed durations independently")
local before, priorA, priorB = stored().areas, committed[a], committed[b]
stops[a] = { home = true, spare = true }
rejectWrite = true
save()
check(stored().areas == before and stops[a] and stops[a].home and committed[a] == priorA and committed[b] == priorB,
    "a failed write retains the pending stop and prior totals")
rejectWrite = false
duringCapture = function() host.save.writeTimers(b, {}, { bell = 3 }) end
save()
duringCapture = nil
check(not stored().areas[a] and stored().areas[b].home and stored().timers and stored().timers[b]
    and stored().timers[b].bell == 3
    and committed[a] == priorA + 1 and not stops[a], "stop commits only its owner beside a timer write")

-- A damaged section is never partly trusted. A healthy peer still saves.
local function rejected(value, label)
    local original = { home = value }
    loadZones({ [a] = original })
    captures[a], captures[b] = { home = away() }, { home = observed }
    save()
    check(readAreas(a) == nil and stored().areas[a] == original and not committed[a]
        and readAreas(b).home.hours == 2 and committed[b] == 1, label)
end
for key, badValue in pairs({ radius = 2, x1 = -8.5, x2 = 193, y2 = 3, z = 32, who = "player",
        hours = 0.51, inside = 0, lastOutsideHours = -1, totalInsideHours = math.huge,
        character = string.rep("x", 97), sampleHour = 1 }) do
    local corrupt = away()
    corrupt[key] = badValue
    rejected(corrupt, "refuse invalid zone field " .. key)
end
local corrupt = away()
corrupt.character = nil
rejected(corrupt, "observed duration requires a character")
corrupt = away()
corrupt.inside = nil
rejected(corrupt, "a gap cannot have a current duration")
corrupt = circle()
corrupt.radius = 0 / 0
rejected(corrupt, "nonfinite circle radius")
rejected(setmetatable(away(), {}), "zone metatable")
loadZones(false)
captures[a] = { home = away() }
save()
check(readAreas(a) == nil and stored().areas == false and not committed[a], "bad areas root survives a save")
loadZones({ [a] = { ["Bad Key"] = away() } })
check(readAreas(a) == nil, "saved names follow the add-on name rules")
loadZones({ [a] = { home = away() } })
captures[a] = { home = circle(), extra = { runtime = true } }
save()
check(readAreas(a).home.hours == 0.3 and not committed[a], "a damaged sample cannot partially replace its owner")
local newer = { [a] = { changed = circle() } }
duringCapture = function()
    host.save.writeTimers(b, {}, { bell = 7 })
    stored().areas = newer
end
captures[a] = { home = circle() }
save()
duringCapture = nil
check(stored().areas == newer and not committed[a] and stored().timers[b].bell == 7,
    "a changed zone document wins when a timer write refreshes the store")
local many = {}
for index = 1, 16 do many["place" .. index] = away() end
loadZones({ [a] = many })
captures[a] = { extra = circle() }
save()
check(stored().areas[a] == many and readAreas(a) and readAreas(a).place16 and not committed[a],
    "sixteen dormant names leave no space for a seventeenth")
stops[a] = { place1 = true }
save()
check(readAreas(a).extra and not readAreas(a).place1 and gap(readAreas(a).place16),
    "stop makes room for a new name in the same save")
many.extra = away()
loadZones({ [a] = many })
check(readAreas(a) == nil, "seventeen stored names quarantine the owner")
loadZones({ [a] = { home = away(), spare = circle() }, [b] = { home = away() }, ["gone.addon"] = { home = away() } })
local later = away()
later.totalOutsideHours, later.hours = 0.7, 0.5
captures[a], captures[b], stops[a] = { home = later }, false, { spare = true }
host.disable(oneRecord, "places", "fixture")
save()
local paused = readAreas(a).home
check(not readAreas(a).spare and committed[a] == 1 and paused.totalOutsideHours == 0.7
    and paused.lastOutsideHours == 0.2 and paused.inside == nil and paused.hours == nil and later.hours == 0.5,
    "disable preserves confirmed gains and stops but breaks continuity")
check(gap(readAreas("gone.addon").home) and readAreas(b).home.hours == 0.3 and not committed[b],
    "an absent owner breaks continuity, a failed sample leaves the good save untouched")

SC_TEST_REPORT = "API_SAVE_DATA_PASS checks=" .. checks
