-- SPDX-License-Identifier: MIT
-- The API test bench (tests/addons/api-test-bench) in the add-on kit's stock
-- Kahlua boot (0.27.465): it opens API 1.4, registers its two add-ons,
-- every definition binds at the seal and every applicable load row passes.
-- The two save sections and the notebook entry survive removal and return.
local SC, kit = LivingFellows, SC_ADDON_KIT
local phase = SC_ADDON_KIT_PHASE
local checkpoint = "SC_TEST_T1B_BENCH_TOKEN"
local checks = 0

-- The kit forwards only the API's own log prefix, so a failure prints its
-- message there before it stops the boot.
local function check(value, message)
    if not value then print("[LivingFellows/api] BENCH_FAIL " .. tostring(message)) end
    assert(value, message)
    checks = checks + 1
end

local function save()
    local accepted, why = SC.Persistence.save()
    check(accepted, "save failed: " .. tostring(why))
end

if phase == "removed" then
    check(LFApiTestBench == nil or LFApiTestBench.lf == nil, "the bench is still loaded after removal")
    save()
    check(ModData.get("LF_AddonsV1").scenario.id == "lf-test.bench:bench_alone",
        "removing the add-on changed the chosen story")
    local rows = ModData.get("LF_AddonsV1").quests
    check(rows and #rows == 1 and rows[1].name == "bench-entry" and rows[1].state == "done",
        "removing the bench lost its notebook entry")
    check(not SC.Quests.hasVisible(), "a removed bench entry is still visible")
    SC_ADDON_HARNESS_REPORT = "API_BENCH_REMOVED_PASS checks=" .. checks
    return
end

local B = LFApiTestBench
check(B ~= nil and B.unavailable == nil, "the bench did not load: " .. tostring(B and B.unavailable))
check(B.api14, "the bench did not register for API 1.4")
check(#B.rows == 123 and B.cases["lf.definitions.list"].loadRow and B.cases["lf.definitions.get"].loadRow,
    "expected 123 bench rows including both definition status checks")
for _, id in ipairs({ "lf.people.say", "lf.people.playScene", "lf.people.sceneStatus",
    "lf.people.stopScene", "lf.companions.remember", "event scene.finished" }) do
    check(B.cases[id] ~= nil, "story bench row missing: " .. id)
end
check(B.lf.isActive() and B.lf2.isActive(), "a bench handle is not active")
check(type(SC_ADDON_KIT_EVENTS) == "function", "the event scheduler is missing")
SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)

if phase == "restored" then
    local token = ModData.get(checkpoint)
    check(type(token) == "table" and type(token.token) == "string", "the installed phase saved no token")
    check(B.saved.token == token.token and B.saved.runs == token.runs,
        "save.data restored " .. tostring(B.saved.token) .. ", expected " .. token.token)
    check(type(B.restored2) == "table" and B.restored2.token == token.token,
        "save.section restored " .. tostring(B.restored2 and B.restored2.token) .. ", expected " .. token.token)
    check(type(B.saved.seen) == "table", "save.data lost its seen table")
    local story, state = B.lf.scenarios.current()
    check(SC_ADDON_KIT_STORY[1] == "lf-test.bench:bench_alone" and story == "bench_alone" and state == "chosen" and B.storyRan == nil and SC.Scenarios.offer() == nil,
        "the story chosen before the add-on was removed reads " .. tostring(story) .. ", " .. tostring(state))
    local entry = B.questAtReady
    local atPublish = SC_ADDON_KIT_QUEST and SC_ADDON_KIT_QUEST[1]
    check(entry and entry.state == "done" and entry.steps[1].done and SC.Quests.hasVisible()
        and atPublish and atPublish.state == "done",
        "returning to the same world did not restore the bench entry")
    SC_ADDON_HARNESS_REPORT = "API_BENCH_REINSTALL_PASS checks=" .. checks
    return
end

check(B.questAtReady == nil and B.questAtReadyReason == "quest_not_found",
    "the empty notebook was unavailable to the first game.ready callback: " .. tostring(B.questAtReadyReason))
check(SC_ADDON_KIT_QUEST and SC_ADDON_KIT_QUEST[2] == "quest_not_found",
    "the empty notebook was unavailable when game.ready was published")

-- Installed. Each refusal the kit saw must be one the bench asked for:
-- the deliberate bad calls are addon:* and the names ending in these.
local BAD = { bad = true, ["bad-priority"] = true, unknown = true, callback = true, ["function"] = true, again = true, ["after-data"] = true }
local deliberate = 0
for name, result in pairs(B.load) do
    local suffix = string.match(name, ":([%w%-]+)$")
    if string.sub(name, 1, 6) == "addon:" or BAD[suffix] then
        check(not result.ok, name .. " should have been refused")
        deliberate = deliberate + 1
    else
        check(result.ok, name .. " was refused: " .. tostring(result.reason) .. " at " .. tostring(result.path))
    end
end
for _, refusal in ipairs(kit.refused) do
    local known = false
    for name, result in pairs(B.load) do
        if not result.ok and result.reason and string.find(refusal, result.reason, 1, true) then known = true end
    end
    check(known, "an unexpected refusal: " .. refusal)
end

-- Bound at the seal: the Folk reads back, and the definitions are live.
local quinn, why = B.lf.folk.get("quinn")
check(quinn and quinn.state == "waiting", "Quinn Bench did not bind: " .. tostring(why))

-- The real startup read this world as new and asked before game.ready.
local rows = SC.Scenarios.offer()
check(SC_ADDON_KIT_STORY and SC_ADDON_KIT_STORY[2] == "waiting", "the question was not open at game.ready")
check(select(2, B.lf.scenarios.current()) == "waiting" and rows and #rows == 2
    and rows[1].label == "Bench: with Robin" and rows[1].people == 1, "a new world did not wait for a story")

-- The rows that need no game world, through the bench's own runner.
B.runLoadRows()
for _ = 1, 400 do
    if not B.busy() then break end
    B.onTick()
end
check(not B.busy(), "the bench runner did not finish its load rows")
local passed, skipped = 0, 0
for _, id in ipairs(B.rows) do
    local case, result = B.cases[id], B.results[id]
    if case.plan == "all" and case.loadRow then
        print("[LivingFellows/api] BENCH_ROW " .. string.upper(result.status) .. " " .. id .. " - " .. result.detail)
        if result.status == "skip" then
            check(string.find(result.detail, "planned, not built yet", 1, true) ~= nil,
                id .. " skipped without being a planned step: " .. result.detail)
            skipped = skipped + 1
        else
            check(result.status == "pass", id .. " " .. result.status .. ": " .. result.detail)
            passed = passed + 1
        end
    end
end
check(passed >= 27, "only " .. passed .. " load rows passed")
local benchEntry = B.lf.quests.get("bench-entry")
check(benchEntry and benchEntry.state == "done" and benchEntry.steps[1].done,
    "the finished load rows did not leave their notebook entry")

-- The report lists every row.
local report = B.reportText()
check(string.find(report, "API.addon", 1, true) and string.find(report, "event dialogue.closed", 1, true),
    "the report is missing rows")

-- The runtime's one-second task asks for the window; the kit has no screen
-- to draw it on (tests/ui/scenario_ui_harness.lua draws it).
local openWindow, asked = SC.ScenarioUI.update, 0
local pulseNotebook, pulses = SC.Quests.pulse, 0
SC.ScenarioUI.update = function() asked = asked + 1 end
SC.Quests.pulse = function() pulses = pulses + 1 end
SC_ADDON_KIT_SERVICES(getTimestampMs(), 100)
SC.ScenarioUI.update, SC.Quests.pulse = openWindow, pulseNotebook
check(asked == 1, "the runtime never asked for the story window")
check(pulses == 1, "the runtime never pulsed notebook notices")

-- A story without people, answered as the window does.
check(SC.Scenarios.choose(B.id .. ":bench_alone") == true and B.storyRan and B.storyRan.name == "bench_alone"
    and B.lf.scenarios.current() == "bench_alone", "the bench story was not chosen")

-- The bench's own row for the window, which only a running game reaches.
local function windowRow(state)
    local read, outcome = B.lf.scenarios.current, "pass"
    B.lf.scenarios.current = function() return state == "chosen" and "bench_alone" or nil, state end
    local ran, stopped = pcall(B.cases["the story window"].run, {
        check = function(value) if not value then outcome = "fail" end end,
        note = function() end, skip = function() outcome = "skip" error("skipped", 0) end })
    B.lf.scenarios.current = read
    check(ran or outcome == "skip", "the story window row broke: " .. tostring(stopped))
    return outcome
end
check(windowRow("chosen") == "pass" and windowRow("none") == "pass" and windowRow("waiting") == "fail"
    and windowRow("not_offered") == "skip", "the story window row misreads the answer")

-- The author tools (not calls, so no bench rows): the bench's own entries in
-- the debug menu, its line in the support report and its place in the list.
local stockDebug = isDebugEnabled
isDebugEnabled = function() return false end
check(SC.AddonDebug.enabled() == false, "the add-on debug menu is open in a normal game")
isDebugEnabled = function() return true end
check(SC.AddonDebug.enabled() == true, "the add-on debug menu is closed in debug mode")
isDebugEnabled = stockDebug
local own, people, listed
for _, record in ipairs(SC.ApiHost.ordered()) do if record.id == B.id then own = record end end
for _, row in ipairs(SC.ApiHealth.people()) do if row.id == B.id then people = row end end
local names = {}
for _, entry in ipairs(SC.AddonDebug.entries(people)) do names[#names + 1] = entry.name end
names = table.concat(names, ", ")
check(string.find(names, "Quinn Bench", 1, true) ~= nil, "the bench's people are missing from the debug menu: " .. names)
local lines = {}
SC.ApiHost.appendSupportSummary(lines)
check(string.find(table.concat(lines, "\n"), "API health " .. B.id .. ": ", 1, true) ~= nil, "no health line for the bench")
for _, row in ipairs(SC.ApiHealth.addons()) do if row.id == B.id then listed = row end end
check(listed and listed.state == "working" and listed.api == "1.4", "the bench isn't listed as working")
print("[LivingFellows/api] BENCH_TOOLS " .. names .. " | " .. SC.ApiHealth.line(own))

B.rotateToken()
check(B.saved.runs == 1 and B.saved2.token == B.saved.token, "Run all did not write both tokens")
ModData.add(checkpoint, { runs = B.saved.runs, token = B.saved.token })
save()
SC_ADDON_HARNESS_REPORT = "API_BENCH_PASS checks=" .. checks .. " rows=" .. passed .. " planned=" .. skipped
    .. " refusals=" .. deliberate

-- The runtime's own one-second task moves the story on: nobody to wait for,
-- so the add-on has been told.
SC_ADDON_KIT_SERVICES(getTimestampMs(), 100)
check(ModData.get("LF_AddonsV1").scenario.told == true, "the runtime never moved the chosen story on")
