-- SPDX-License-Identifier: MIT
-- Use the stock Java test runner's exact-anchor probes on existing fixture entry points.
local rows = {}
function C0Trace(stage, ...)
    local cells = { stage }
    for index = 1, select("#", ...) do
        local value = select(index, ...)
        assert(value == nil or type(value) == "string" or type(value) == "number"
            or type(value) == "boolean", stage .. " has a non-stable observation")
        cells[index + 1] = value == nil and "-" or tostring(value)
        assert(not cells[index + 1]:find("[\r\n\t]"), stage .. " has an invalid TSV field")
    end
    rows[#rows + 1] = table.concat(cells, "\t")
    SC_TEST_GOLDEN = table.concat(rows, "\n") .. "\n"
end

function C0Fields(value)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys)
    return table.concat(keys, ",")
end

local probes
SC_TEST_LOCAL_PROBES = {}
local function watch(fixture)
    probes = {}
    SC_TEST_LOCAL_PROBES[fixture] = probes
end
local function replace(needle, replacement)
    probes[#probes + 1] = {needle, replacement}
end
local function before(needle, addition)
    replace(needle, addition .. "\n" .. needle)
end
local function after(needle, addition)
    replace(needle, needle .. "\n" .. addition)
end

watch("radio_work_harness.lua")
before([[    begins=begins+1;check(profile.id==R.snapshot(pc).contact.id,]], [[
    local contact = R.snapshot(pc).contact
    C0Trace("native_request", begins + 1, contact.status, profile.id == contactId,
        profile.recruited, type(profile.initialize) == "function")
]])
before([[    radioRecruitment[#radioRecruitment + 1] = event]], [[
    C0Trace("companion.recruited", event.companion == contactId, C0Fields(event),
        resident.role, R.snapshot(pc).contact.status)
]])
replace([[    if event.companion == contactId then arrivalEvents[#arrivalEvents + 1] = event.order end]], [[
    if event.companion == contactId then
        arrivalEvents[#arrivalEvents + 1] = event.order
        C0Trace("order.changed", event.order, C0Fields(event), #radioRecruitment)
    end
]])
replace([[check(R.invite(pc,f.player),"player can invite the waiting contact")]], [[
C0Trace("contact_before_invite", R.snapshot(pc).contact.id == contactId, R.snapshot(pc).contact.status)
local invite, inviteReason = R.invite(pc,f.player)
check(invite,"player can invite the waiting contact")
C0Trace("invite_result", invite, inviteReason, R.snapshot(pc).contact.status, begins)
]])
replace([[check(not R.invite(pc,f.player) and begins==1,"repeat invitation cannot duplicate a native spawn")]], [[
local duplicate, duplicateReason = R.invite(pc,f.player)
check(not duplicate and begins==1,"repeat invitation cannot duplicate a native spawn")
C0Trace("duplicate_invitation", duplicate, duplicateReason, begins)
SC.Actor.pollSpawn=function()
    C0Trace("native_poll_pending", R.snapshot(pc).contact.status)
    return nil,"spawn_pending"
end
R.pulse()
C0Trace("uncommitted", R.snapshot(pc).contact.status, #radioRecruitment)
]])
replace([[SC.Actor.pollSpawn=function() return nil,"failed" end]], [[
SC.Actor.pollSpawn=function()
    C0Trace("native_poll_failed", R.snapshot(pc).contact.status)
    return nil,"failed"
end
]])
before([[local retryContact = pc.modData.movableData[R.KEY].contact]], [[
C0Trace("uncertain", R.snapshot(pc).contact.status, begins, #radioRecruitment)
]])
after([[    nativePolls = nativePolls + 1]], [[
    C0Trace("native_poll_exact_actor", retryContact.id == contactId, nativePolls)
]])
before([[f.registry[retryContact.id] = nil]], [[
C0Trace("settled_once", R.snapshot(pc).contact.status, nativePolls, #radioRecruitment, #arrivalEvents)
]])

watch("production_spawn_harness.lua")
after([[        attempts = attempts + 1]], [[
        C0Trace("native_ordinary_profile", attempts, profile.recruited, type(profile.identity) == "table")
]])
before([[local initial = SC.Spawn.productionPulse]], [[
local originalPulse = SC.Spawn.productionPulse
SC.Spawn.productionPulse = function(viewer, state, current)
    local result, detail = originalPulse(viewer, state, current)
    C0Trace("production_pulse", current, result, type(detail) == "table" and "actor" or detail,
        attempts, state.active)
    return result, detail
end
]])
after([[        "indoor encounters remain valid only when a real exit route can be found")]], [[
    C0Trace("reachable_indoors", sealed ~= nil, reachable == square)
]])
before([[print("PRODUCTION_SPAWN_KAHLUA_PASS]], [[
recruitedRecords[#recruitedRecords + 1] = {recruited = false, actor = {}}
local blocked, reason = SC.Spawn.productionPulse(player, {active = true}, 4000000)
check(not blocked and reason == "neutral encounter already active", "active ordinary neutral keeps its slot")
]])

watch("first_meeting_harness.lua")
before([[print("FIRST_MEETING_KAHLUA_PASS]], [[
SC.Config.refreshSandbox({LivingFellows={EncountersEnabled=true,FirstMeetingEnabled=false}})
SC.Spawn.reset()
F.reset()
zombies, rows, spawned = {}, {}, 0
clock = 0
SC.Spawn.productionPulse(player,{active=true},0)
clock = 60000
local requested, pendingReason = SC.Spawn.productionPulse(player,{active=true},clock)
C0Trace("ordinary_async_dispatch",requested,pendingReason,spawned,F.wants())
check(not requested and pendingReason=="spawn_pending" and spawned==0 and not F.wants(),
    "ordinary production keeps asynchronous square qualification separate from First Meeting")
for i=1,80 do
    clock=60000+i*100
    status,detail=SC.Spawn.pollPending()
    if status=="spawned" or status=="failed" then break end
end
C0Trace("ordinary_async_complete",status,spawned,#rows,rows[1] and rows[1].id,rows[1] and rows[1].recruited)
check(status=="spawned" and spawned==1 and #rows==1 and rows[1].recruited==false,
    "ordinary qualified request registers one neutral actor")
]])

watch("folk_farewells_harness.lua")
after([[    check(R.context(rows[1].actor, row).evidence.direct, "real witness has direct loss proof")]], [[
    C0Trace("grief_history",cases,row.kind,row.targetId,row.subjectFolk,
        R.context(rows[1].actor,row).evidence.direct)
]])
after([[check(#captured == 4 and C.historyRow(row.id).aftermathDone, "normal aftermath cadence and completion preserved")]], [[
C0Trace("memorial_settled",row.targetId,#captured,C.historyRow(row.id).aftermathDone)
]])
before([[row = deathFixture()
withinCamp = false]], [[
C0Trace("memorial_repeat",row.targetId,F.memorialPool(row,R.context(captured[1].actor,row),captured[1].actor)~=nil)
]])

watch("diary_harness.lua")
after([[check(Diary.noteCompanionDeath({ id = "sc-ruth" }), "a mourned death is admitted")]], [[
C0Trace("mourned_death_admitted","sc-ruth",writer.status,#writer.candidates)
]])
after([[local lossDraft = writeNow("loss")]], [[
C0Trace("loss_entry",lossDraft.scene,lossDraft.packetId,contains(lossDraft.text,"Ruth"))
]])
before([[Diary.noteAuthorDeath({ id = "sc-mara" })]], [[
C0Trace("author_before_death","sc-mara",writer.status,#writer.candidates)
]])
after([[check(writer.status == "dead" and #writer.candidates == 0, "author death freezes the diary controller")]], [[
C0Trace("author_after_death","sc-mara",writer.status,#writer.candidates)
]])

watch("decision_scheduler_harness.lua")
after([[        deaths[#deaths + 1] = event]], [[
        C0Trace("companion.died",event.companion,event.at,C0Fields(event),#deaths)
]])
after([[        rosterRemovals = rosterRemovals + 1]], [[
        C0Trace("resident_removed",id,registrySizeAtRemoval,rosterRemovals)
]])
before([[            return false, "death_pending"]], [[
            C0Trace("native_retirement_pending",corpse.id,retireCalls,#deaths,#records)
]])
before([[        return true, { permadead = true }]], [[
        C0Trace("native_retirement_completed",corpse.id,retireCalls,#deaths,#records)
]])
after([[        "an unrelated inactive record was retried as a permanent death")]], [[
    C0Trace("once_after_retry",corpse.id,#deaths,rosterRemovals,factionDeaths,retireCalls)
]])

watch("actor_ownership_harness.lua")
after([[    left[#left + 1] = { payload = event, registered = SC.Registry.byId(event.companion) ~= nil }]], [[
    C0Trace("companion.left",event.companion,event.reason,C0Fields(event),event.at,left[#left].registered)
]])
after([[    check(#left == before, "pending retirement emitted a departure")]], [[
    C0Trace("departure_deferred",mode,id,retired,provider.retireCalls,SC.Registry.byId(id)~=nil,#left-before)
]])
after([[        "only a committed native retirement departs after unregistering")]], [[
    C0Trace("departure_committed",mode,id,retired,provider.retireCalls,SC.Registry.byId(id)~=nil,#left-before)
]])
