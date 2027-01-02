-- SPDX-License-Identifier: MIT
-- The API test bench (tests/addons/api-test-bench) in the add-on kit's stock
-- Kahlua boot registers two API 1.0 add-ons. It checks definitions at the
-- seal, deliberate refusals and each load row through the bench runner.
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
    local kept = ModData.get("LF_AddonsV1").scenario.content
    check(kept and kept.diaries == false and kept.nicknames == false, "removing the story lost its saved switches")
    check(SC.Config.get("diaryEnabled") == true and SC.Config.get("nicknamesEnabled") == true,
        "the absent story still blocks the player's settings")
    local rows = ModData.get("LF_AddonsV1").quests
    check(rows and #rows == 1 and rows[1].name == "bench-entry" and rows[1].state == "done",
        "removing the bench lost its notebook entry")
    check(not SC.Quests.hasVisible(), "a removed bench entry is still visible")
    SC_ADDON_HARNESS_REPORT = "API_BENCH_REMOVED_PASS checks=" .. checks
    return
end

local B = LFApiTestBench
check(B ~= nil and B.unavailable == nil, "the bench did not load: " .. tostring(B and B.unavailable))
check(B.apiAsked == "1.0" and SC.API.version == "1.2" and SC.API.supports(B.apiAsked),
    "the bench did not register for API 1.0")
check(#B.rows == 148 and #B.eventOrder == 36 and B.cases["lf.groups.invite"].loadRow
    and B.cases["lf.content.get"].loadRow and B.cases["lf.content.set"].loadRow
    and B.cases["lf.definitions.list"].loadRow and B.cases["lf.definitions.get"].loadRow,
    "rows " .. #B.rows .. " events " .. #B.eventOrder .. ": expected 148 bench rows including all 36 events, invitations, settings and definition status checks")
for _, id in ipairs({ "lf.people.say", "lf.people.playScene", "lf.people.sceneStatus",
    "lf.people.stopScene", "lf.companions.remember", "event scene.finished", "lf.people.moveTo",
    "lf.people.moveStatus", "lf.people.stopMove", "lf.folk.setStage", "lf.folk.leave",
    "event place.entered", "event place.left", "event rescue.changed" }) do
    check(B.cases[id] ~= nil, "story bench row missing: " .. id)
end
check(B.lf.isActive() and B.lf2.isActive(), "a bench handle is not active")
check(type(SC_ADDON_KIT_EVENTS) == "function", "the event scheduler is missing")
SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)

local function contentRows()
    for _, id in ipairs({ "lf.content.get", "lf.content.set" }) do
        check(B.runOne(id), "could not queue " .. id)
        B.onTick()
        check(not B.busy() and B.status(id) == "pass", id .. " failed: " .. tostring(B.results[id].detail))
    end
end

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
    check(B.lf.content.get("diaries") == false and B.lf.content.get("nicknames") == false,
        "the returning story lost its initial or later switch")
    contentRows()
    check(B.lf.content.get("nicknames") == false, "the bench released an existing restriction on reload")
    check(B.lf.content.set("nicknames", true) == true and B.lf.content.get("nicknames") == true
        and B.lf.content.get("diaries") == false, "releasing one switch should leave the other in place")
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
check(table.concat(rows[1].content, ",") == "intrusiveThoughts" and table.concat(rows[2].content, ",") == "diaries",
    "each story should announce only its own disabled options")

-- The rows that need no game world, through the bench's own runner.
B.runLoadRows()
for _ = 1, 400 do
    if not B.busy() then break end
    B.onTick()
end
check(not B.busy(), "the bench runner did not finish its load rows")
local passed = 0
for _, id in ipairs(B.rows) do
    local case, result = B.cases[id], B.results[id]
    if case.plan == "all" and case.loadRow then
        print("[LivingFellows/api] BENCH_ROW " .. string.upper(result.status) .. " " .. id .. " - " .. result.detail)
        check(result.status == "pass", id .. " " .. result.status .. ": " .. result.detail)
        passed = passed + 1
    end
end
check(passed == 52, "expected all 52 load rows, got " .. passed)

-- A missing patient must never open a card or produce a completion.
for _, name in ipairs({ "rescueStatus", "carry", "assist", "walkWith", "setDown" }) do
    local id = "lf.people." .. name
    check(B.cases[id].loadRow and B.status(id) == "pass", "missing refusal for " .. id)
end
local rescue = B.eventSpec["rescue.changed"].need
check(rescue.id == "string" and rescue.action == "string" and rescue.state == "string"
    and SC.Lifecycle.has("rescue.changed"), "missing rescue event fields or listener")
SC.Lifecycle.publishRescueChanged(B.id2, "sc-other", "carry", "declined")
SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
check(not B.events["rescue.changed"] and B.status("event rescue.changed") == "",
    "the bench claimed an unrequested rescue or heard the other owner's result")

-- The kit runs no game clock. Drive the three world-time rows and the real
-- event scheduler across the deadline, then restore the kit clock.
do
    local gameTime, hours = getGameTime, 600
    getGameTime = function() return { getWorldAgeHours = function() return hours end } end
    for _, id in ipairs({ "lf.timers.start", "lf.timers.get", "lf.timers.stop" }) do
        check(B.runOne(id), "could not queue " .. id)
        B.onTick()
        check(not B.busy(), id .. " blocked the runner")
    end
    check(B.status("lf.timers.get") == "pass", "timer read failed")
    check(B.status("lf.timers.stop") == "pass", "timer cancellation failed")
    check(B.status("lf.timers.start") == "wait" and B.status("event timer.finished") == "wait",
        "the alarm passed without delivery")
    local due = hours + 1 / 60
    hours = due - 0.0001
    SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
    check(not B.events["timer.finished"], "the alarm rang early")
    hours = due + 0.5
    SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
    local alarm = B.events["timer.finished"]
    check(alarm and alarm.last.name == "bench-alarm" and alarm.last.hoursLate == 0.5
        and B.status("lf.timers.start") == "pass" and B.status("event timer.finished") == "pass",
        "missing or incorrect alarm delivery")
    SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
    check(alarm.count == 1 and not alarm.bad and B.saved.alarmDue == nil,
        "unexpected timer delivery after cancellation or completion")
    getGameTime = gameTime
end

-- Use the real bench row and queued events. The kit supplies only the player
-- position. It checks non-player shapes separately without reporting sightings.
do
    local original = getSpecificPlayer
    local player = { x = 11.5, y = 14.5, z = 0 }
    function player:isDead() return false end
    function player:getX() return self.x end
    function player:getY() return self.y end
    function player:getZ() return self.z end
    getSpecificPlayer = function() return player end
    local function pulse()
        SC.Places.pulse(getTimestampMs())
        SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
    end
    check(B.runOne("lf.places.watch"), "could not queue the player watch")
    B.onTick()
    local proof = B.watchProof
    pulse()
    check(proof and not proof.left and not proof.entered and not B.events["place.left"]
        and not B.events["place.entered"] and B.status("lf.places.watch") == "wait", "starting inside was not silent")
    player.x = 19.5
    pulse()
    check(proof.left and proof.leftEvent and proof.leftEvent.x == 19 and not proof.entered
        and B.status("lf.places.watch") == "wait", "the leave callback and event must precede entry")
    player.x = 11.5
    pulse()
    check(proof.done and proof.entered and proof.enteredEvent.x == 11 and not B.placeLeak
        and B.status("lf.places.watch") == "pass", "missing matched owner crossings")
    check(B.runOne("lf.places.unwatch"), "could not queue unwatch")
    B.onTick()
    player.x = 22.5
    pulse()
    check(B.status("lf.places.unwatch") == "pass" and B.events["place.left"].count == 1
        and B.events["place.entered"].count == 1, "cancelled watch reported another crossing")
    getSpecificPlayer = original

    for _, name in ipairs({ "place.entered", "place.left" }) do
        local payload = { handle = proof.handle, x = 20, y = 14, z = 0, id = "sc-123", who = "person" }
        check(not B.placeProblem(name, payload), name .. " rejected a person")
        payload.who = "companion"
        check(not B.placeProblem(name, payload), name .. " rejected a companion")
        payload.who = "player"
        check(B.placeProblem(name, payload), name .. " accepted a player with a person id")
        payload.who, payload.id = "companion", nil
        check(B.placeProblem(name, payload), name .. " accepted a companion without an id")
        payload.who = "person"
        check(B.placeProblem(name, payload), name .. " accepted a person without an id")
        payload.who = "people"
        check(B.placeProblem(name, payload), name .. " accepted a plural scope in the payload")
    end
    local move, reason = B.lf.people.moveTo("sc-missing", { x = 11, y = 14, z = 0 })
    check(not move and reason == "person_not_found", "missing stranger admitted")
    local status, absent = B.lf.people.moveStatus("lf-move:0:0")
    check(not status and absent == "move_not_found", "unknown stranger move found")
    local stopped, why = B.lf.people.stopMove("lf-move:0:0")
    check(stopped == false and why == "move_not_found", "unknown stranger move stopped")
end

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
check(B.lf.content.get("diaries") == false and B.lf.content.get("nicknames") == true,
    "the story's initial switches did not match its definition")
contentRows()
check(B.lf.content.get("nicknames") == true, "the bench did not restore the player's setting")
check(B.lf.content.set("nicknames", false) == true and B.lf.content.get("nicknames") == false,
    "could not save the story's later change")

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
check(listed and listed.state == "working" and listed.api == "1.0", "the bench isn't listed as working")
print("[LivingFellows/api] BENCH_TOOLS " .. names .. " | " .. SC.ApiHealth.line(own))

B.rotateToken()
check(B.saved.runs == 1 and B.saved2.token == B.saved.token, "Run all did not write both tokens")
ModData.add(checkpoint, { runs = B.saved.runs, token = B.saved.token })
save()
SC_ADDON_HARNESS_REPORT = "API_BENCH_PASS checks=" .. checks .. " rows=" .. passed
    .. " refusals=" .. deliberate

-- The runtime's own one-second task moves the story on: nobody to wait for,
-- so the add-on has been told.
SC_ADDON_KIT_SERVICES(getTimestampMs(), 100)
check(ModData.get("LF_AddonsV1").scenario.told == true, "the runtime never moved the chosen story on")
