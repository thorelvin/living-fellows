-- SPDX-License-Identifier: MIT
-- API 1.4 author tools (0.27.477): what SCApiHealth counts for each add-on
-- callback (runs, errors, slow ones, the worst), the place it names for an
-- error, the copied support report and the add-on list on the Support page
-- (SCUIAddonList). The API host, its guards, the save sections and the
-- report are the real modules; the clock and the page are substituted.
local SC = LivingFellows
local API, Host, Health, List = SC.API, SC.ApiHost, SC.ApiHealth, SC.UIAddonList
local checks = 0
local logs, realPrint = {}, print
print = function(line) logs[#logs + 1] = tostring(line) end
local function check(value, message)
    checks = checks + 1
    assert(value, "api health check " .. tostring(checks) .. ": " .. message)
end
local function lines(fragment)
    local count, found = 0, nil
    for _, line in ipairs(logs) do
        if line:find(fragment, 1, true) then count, found = count + 1, line end
    end
    return count, found
end

local now, precise = 1000, 0
getTimestampMs = function() return now end
SC.Performance = { preciseNowMs = function() return precise end,
    systemMinuteRate = function() return 0 end }
local store = {}
ModData = {
    exists = function(key) return store[key] ~= nil end,
    get = function(key) return store[key] end,
    add = function(key, value) store[key] = value return true end,
    getOrCreate = function(key) store[key] = store[key] or {} return store[key] end,
}
store.LF_AddonsV1 = { schema = 1, addons = { ["old.friends"] = { version = "0.9", data = {} },
    ["next.addon"] = { version = "1.9", data = {} } } }
-- The game's own translations: Beta's name is translated, Delta's key is gone.
local locale = "Beta en fran\195\167ais"
local bridge = {
    addonEnglishText = function(key) if key == "UI_Beta" then return "Beta" end end,
    addonLocaleText = function(key) if key == "UI_Beta" then return locale end end,
    addonTextLanguage = function() return "FR" end,
}

local function addon(id, name, api)
    return assert(API.addon({ id = id, name = name, version = "1.0", api = api or "1.3" }))
end
check(#Health.addons() == 2 and Health.addons()[2].id == "old.friends" and Health.addons()[2].state == "missing",
    "saved data is listed without any add-on")
addon("alpha.addon", "Alpha")
addon("beta.addon", { translate = "UI_Beta" })
addon("delta.addon", { translate = "UI_Gone" })
check(API.addon({ id = "next.addon", name = "Next", version = "2.0", api = "1.9" }) == nil
    and API.addon({ id = "retry.addon", name = "Retry", version = "2.0", api = "1.9" }) == nil,
    "an API this Living Fellows doesn't have")
addon("retry.addon", "Retry")
addon("gamma.addon", "Gamma", "1.0")
SCBridge = bridge -- the game's texts are ready by the time the world loads
-- An internal part that can't start for one add-on reads as other parts.
Host.bindAtSeal("fixture", function(record) return record.id ~= "gamma.addon" end)
assert(Host.seal())
SC.State = { active = true }
local alpha, beta = Host.ordered()[1], Host.ordered()[2]
assert(alpha.id == "alpha.addon" and beta.id == "beta.addon")
check(Health.line(alpha) == "API health alpha.addon: no callbacks yet", "nothing ran yet")

-- Runs and times. Exactly 2 ms isn't slow.
local function takes(ms, ...)
    local values = { ... }
    return function() precise = precise + ms return unpack(values) end
end
local ran, first, second = Host.guard(alpha, "events", "events.day", takes(0.5, "one", "two"))
check(ran and first == "one" and second == "two", "a measured callback's own results pass through")
Host.guard(alpha, "events", "events.day", takes(2))
check(alpha.health.calls == 2 and alpha.health.slow == 0 and alpha.health.worstMs == 2, "2 ms is allowed")
check(lines(" slow ") == 0, "and says nothing")
-- The game's own hiccups slow a callback now and then: two slow runs, or slow
-- runs of three different callbacks, say nothing.
Host.guard(alpha, "tasks", "tasks.refill", takes(3))
Host.guard(alpha, "tasks", "tasks.refill", takes(5))
Host.guard(alpha, "voice", "voice.provider", takes(9))
check(lines(" slow ") == 0 and alpha.health.slow == 3, "slow now and then is only counted")
Host.guard(alpha, "tasks", "tasks.refill", takes(7.3))
local count, line = lines(" slow ")
check(count == 1 and line == "[LivingFellows/api] alpha.addon 1.0: tasks.refill was slow 3 times, now 7.3 ms. "
    .. "Over 2 ms can make the game stutter. Later slow callbacks are only counted in the support report.",
    "the third slow run: " .. tostring(line))
now = now + 600000
for _ = 1, 3 do Host.guard(alpha, "voice", "voice.provider", takes(4)) end
check(lines(" slow ") == 1 and alpha.health.slow == 7, "later slow ones are only counted")
check(Health.line(alpha) == "API health alpha.addon: 9 callbacks, 0 errors, 7 over 2 ms, worst 9.00 ms (voice.provider)",
    "the report line: " .. Health.line(alpha))
check(beta.health == nil, "each add-on has its own numbers")

-- Saving and loading aren't timed: the game stands still then anyway.
Host.guard(beta, "save", "restore", takes(40))
Host.guardOnce(beta, "save", "capture", takes(40))
check(beta.health.calls == 2 and beta.health.slow == 0 and beta.health.worstMs == 0
    and lines("beta.addon") == 1, "a slow save callback is counted, not timed: " .. lines("beta.addon"))

-- Errors, with the place. The function's name and line come from the trace.
local function brokenListener() precise = precise + 5 error("no such shelf") end
Host.guard(beta, "events", "events.day", brokenListener)
count, line = lines("no such shelf")
check(count == 1 and line:find("beta.addon 1.0: events.day failed (", 1, true)
    and line:match("%) at brokenListener, line %d+$"), "the failing function and line: " .. tostring(line))
check(beta.health.errors == 1 and beta.health.calls == 3 and beta.health.slow == 0
    and beta.health.worstName == nil, "a failing callback is counted and an error, not timed")
getFilenameOfClosure = function(callback)
    assert(type(callback) == "function")
    return "C:/Users/Somebody/Zomboid/mods/Beta/42/media/lua/client/BetaShelf.lua"
end
now = now + 600000
Host.guard(beta, "events", "events.day", function() local shelf = nil return shelf.name end)
line = logs[#logs]
check(line:match("%) at line %d+; callback in BetaShelf%.lua$") and not line:find("Somebody", 1, true),
    "a function without a name: its line and file, never the whole path: " .. line)
getFilenameOfClosure = function() error("not a closure") end
now = now + 600000
Host.guard(beta, "events", "events.day", brokenListener)
check(logs[#logs]:match("at brokenListener, line %d+$"), "the game's lookup may fail: " .. logs[#logs])
getFilenameOfClosure = nil
check(Health.place(nil, nil) == "" and Health.place("stack", nil) == ""
    and Health.place("at error\nat Shelf.lua:12\n", nil) == " at Shelf.lua, line 12", "a trace without a place adds nothing")
-- What a callback returned was refused: an error, but the run is already counted.
local before = beta.health.calls
now = now + 600000
Host.rejectCallback(beta, "voice", "voice.provider", "must be text")
check(beta.health.errors == 4 and beta.health.calls == before
    and logs[#logs] == "[LivingFellows/api] beta.addon 1.0: voice.provider failed (must be text)",
    "a refused result: " .. logs[#logs])
-- A switched-off surface doesn't run and doesn't count.
Host.guard(beta, "events", "events.day", brokenListener)
Host.guard(beta, "events", "events.day", brokenListener)
check(beta.disabled.events == "callback_errors", "five errors switch the surface off")
before = beta.health.calls
Host.guard(beta, "events", "events.day", takes(9))
check(beta.health.calls == before, "a switched-off callback isn't counted")

-- The copied report.
local report = {}
Host.appendSupportSummary(report)
local text = table.concat(report, "\n")
check(text:find(Health.line(alpha), 1, true) and text:find("API health beta.addon: 7 callbacks, 6 errors", 1, true)
    and text:find("API health gamma.addon: no callbacks yet", 1, true), "every add-on's numbers: " .. text)

-- The debug menu's add-ons.
Host.ordered()[4].folkDefinitions = { { id = "retry.addon:roy" }, { id = "retry.addon:may" } }
Host.ordered()[4].groupDefinitions = { { id = "retry.addon:kin" } }
local people = Health.people()
check(#people == 4 and people[2].id == "beta.addon" and people[2].name == locale and #people[2].folk == 0
    and people[4].folk[2] == "retry.addon:may" and people[4].groups[1] == "retry.addon:kin" and #people[4].folk == 2,
    "each bound add-on with its Folk and groups, by name")

-- The Support page.
Host.disable(beta, "voice", "callback_errors")
local rows = Health.addons()
check(#rows == 7 and rows[1].state == "working" and rows[2].state == "partly"
    and rows[2].parts[1] == "events" and rows[2].parts[2] == "voice" and #rows[2].parts == 2
    and rows[2].name == locale and rows[4].id == "retry.addon" and rows[4].state == "working"
    and rows[5].id == "delta.addon" and rows[5].state == "off" and rows[5].name == "delta.addon"
    and rows[6].id == "next.addon" and rows[6].state == "newer" and rows[6].version == "2.0"
    and rows[7].id == "old.friends" and rows[7].state == "missing" and rows[7].version == "0.9",
    "working, partly off, refused as a whole, made for a later API, and saved data without its add-on")
locale = "Beta"
SC.UI = { text = function(key, ...)
    -- The game's getText fails on a missing value, so none may be passed.
    local values = { ... }
    for index = 1, select("#", ...) do assert(values[index] ~= nil, "nil passed to " .. key) end
    return key .. "<" .. table.concat(values, "|") .. ">"
end }
local page = {}
local detail = {
    addSection = function(_, _, y, key) page[#page + 1] = key return y + 10 end,
    addInformationLine = function(_, _, y, key, value)
        assert(key == "UI_SC_Info_Message")
        page[#page + 1] = value
        return y + 5
    end,
}
check(List.build(detail, {}, 100) == 149, "the page grows by a heading and seven lines")
check(page[1] == "UI_SC_Addons_Heading" and page[2] == "UI_SC_Addons_Working<Alpha 1.0|1.3>"
    and page[3] == "UI_SC_Addons_Partly<Beta 1.0|1.3|UI_SC_Addons_Part_events<>, UI_SC_Addons_Part_voice<>>"
    and page[4] == "UI_SC_Addons_Partly<Gamma 1.0|1.0|UI_SC_Addons_Part_other<>>" and page[6] == "UI_SC_Addons_Off<delta.addon 1.0|1.3>"
    and page[7] == "UI_SC_Addons_Newer<Next 2.0|1.9>" and page[8] == "UI_SC_Addons_Missing<old.friends 0.9>",
    "the player's words: " .. table.concat(page, " / "))
Host.disable(beta, "all", "callback_errors")
check(Health.addons()[2].state == "off" and Health.addons()[1].state == "working", "everything off reads off")
page = {}
List.build(detail, {}, 0)
check(page[3] == "UI_SC_Addons_Off<Beta 1.0|1.3>", "in the player's words: " .. page[3])
List.bindRows(function() return {} end)
page = {}
check(List.build(detail, {}, 100) == 100 and #page == 0, "without add-ons there is no section")
print = realPrint
SC_TEST_REPORT = "API_HEALTH_PASS checks=" .. checks
