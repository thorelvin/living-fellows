-- SPDX-License-Identifier: MIT
-- API 1.4 step Q1: lf.save.data, the seen-add-on list behind game.ready's
-- firstLoad, and the 1.4-only game.ready fields. Runs before 1.4 is public,
-- through the internal preview hook.
local SC = LivingFellows
local API, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local checks = 0
local function check(value, label)
    assert(value, label)
    checks = checks + 1
end

-- The group loads every module up front; registration's requires are no-ops.
function require() return true end
local storage = {}
ModData = {
    get = function(key) return storage[key] end,
    add = function(key, value) storage[key] = value; return true end,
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

-- The preview hook is closed to everything but the next minor version, and
-- a refused 1.4 registration leaves no record behind.
check(API.version == "1.3" and API.supports("1.4") == false, "1.4 is not public yet")
local refused, refusal = API.addon({ id = "early.one", name = "Early", version = "1", api = "1.4" })
check(refused == nil and refusal == "api_version_unsupported", "1.4 needs the preview hook before publication")
check(host.preview("1.5") == false and host.preview("2.0") == false and host.preview("1.3") == false,
    "the hook opens only the next minor version")
check(host.preview("1.4") == true and API.supports("1.4") == false, "the hook never changes API.supports")

local one = assert(API.addon({ id = "data.one", name = "Data one", version = "1", api = "1.4" }))
check(host.preview("1.4") == false, "the hook closes once an add-on registered")
local two = assert(API.addon({ id = "data.two", name = "Data two", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "old.three", name = "Old three", version = "1", api = "1.3" }))
local mixed = assert(API.addon({ id = "data.mixed", name = "Mixed", version = "1", api = "1.4" }))
local manual = assert(API.addon({ id = "data.manual", name = "Manual", version = "1", api = "1.4" }))
check(old.save.data == nil and type(one.save.data) == "function", "save.data is a 1.4 handle field")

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
check(mixed.save.section({ entries = 4, depth = 1, capture = function() return { kept = 1 } end,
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
    "a 1.4 listener gets firstLoad and worldAgeHours")
local oldFields = 0
for _ in pairs(seenReady.old or {}) do oldFields = oldFields + 1 end
check(seenReady.old and oldFields == 0, "a 1.3 listener still gets an empty payload")
check(seenReady.manual and seenReady.manual.firstLoad == true and seenReady.one ~= seenReady.manual,
    "a second 1.4 listener gets its own copy after a throwing listener")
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

SC_TEST_REPORT = "API_SAVE_DATA_PASS checks=" .. checks
