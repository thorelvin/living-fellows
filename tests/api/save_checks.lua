-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local P, host, state = SC.Persistence, SC.ApiHost, assert(SC_ADDON_SAVE_FIXTURE)
local key, worldKey = "LF_AddonsV1", SC.Identity.worldSaveKey
local function section(id) return ModData.get(key).addons["fixture.save-" .. id] end
local function validStore()
    return { document = { schema = SC.Identity.saveSchema, companions = {}, factionActors = {} } }
end

local saveNotice, restoreNotice = 0, 0
local observedDocument, observedStatus
SC.Lifecycle.on("persistence-after-save", "test-save-notice", function()
    saveNotice = saveNotice + 1
    observedDocument = ModData.get(worldKey).document
end)
SC.Lifecycle.on("persistence-after-restore", "test-restore-notice", function()
    restoreNotice = restoreNotice + 1
    observedStatus = P.restoreStatus()
end)
assert(state.normal.restores == 1 and state.normal.restored == nil
    and state.normal.captures == 0 and ModData.get(key) == nil,
    "a pre-API world restores each section as new and does not write while loading")
local late, lateReason = state.normal.registerAgain()
assert(late == false and lateReason == "api_sealed", "section registration closes at the world seal")

SC_TEST_SET_WORLD_STORE({})
assert(P.restore({}) and restoreNotice == 1 and observedStatus and state.normal.restores == 2,
    "no-document restore must publish one notice after commit")
local committed = SC_TEST_SET_WORLD_STORE(validStore())
assert(P.restore({}) and restoreNotice == 2 and observedStatus and state.normal.restores == 3,
    "full restore must publish one notice after commit")

state.normal.data = { daily = { trips = 4 } }
state.fragile.data = true
state.fails.data = { stable = 17 }
state.bounded.data = false
local saved, document = P.save({})
assert(saved and saveNotice == 1 and committed.document == document and observedDocument == document,
    "ordinary save notice must occur exactly once after world publication")
assert(document.LF_AddonsV1 == nil and document.addons == nil and ModData.get(key).schema == 1,
    "add-on data must be written under a separate global key")
assert(section("normal").version == "1.1" and section("normal").limits.entries == 8
    and section("normal").limits.depth == 2 and section("normal").data.daily.trips == 4
    and section("fragile").data == true and section("bounded").data == false,
    "capture must keep approved plain data, including booleans")
state.normal.data.daily.trips = 8
assert(section("normal").data.daily.trips == 4, "capture must not keep a callback-owned reference")

local store = ModData.get(key)
local preserved = { version = "2.19", limits = { depth = 3, entries = 16 },
    data = { name = "Outside owner", nested = { [10] = false, [1] = "kept" } } }
store.addons["fixture.removed-save"] = preserved
assert(P.restore({}) and state.normal.restored.daily.trips == 4 and state.bounded.restored == false)
state.normal.restored.daily.trips = 99
assert(section("normal").data.daily.trips == 4, "restore must give the callback a detached copy")
state.normal.data = { revised = "yes" }
assert(P.save({}) and ModData.get(key).addons["fixture.removed-save"] == preserved
    and section("normal").data.revised == "yes", "a new capture must not drop a missing add-on")

-- Both a blocked restore and its follow-up save must leave the previous store
-- byte-for-byte intact, including every missing add-on.
local before, beforeSaves, beforeRestores = ModData.get(key), saveNotice, restoreNotice
local captures, restores = state.normal.captures, state.normal.restores
SC_TEST_SET_WORLD_STORE({ document = { schema = -1, companions = {} } })
assert(not P.restore({}) and not P.save({})
    and ModData.get(key) == before and saveNotice == beforeSaves and restoreNotice == beforeRestores
    and captures == state.normal.captures and restores == state.normal.restores,
    "blocked LF save and restore must not touch the add-on store or run callbacks")
SC_TEST_SET_WORLD_STORE(validStore())
assert(P.restore({}))
local held = ModData.get(key)
local assignment = SC_TEST_SET_WORLD_STORE(setmetatable({}, {
    __index = function(_, field) if field == "document" then return committed.document end end,
    __newindex = function() error("injected world assignment refusal") end,
}))
assert(not P.save({}) and ModData.get(key) == held and saveNotice == beforeSaves,
    "world publication refusal must not capture add-on sections")
SC_TEST_SET_WORLD_STORE({ document = assignment.document })
assert(P.restore({}))

local priorFragile = section("fragile")
local priorNormal = section("normal")
state.fragile.mode = "capture_error"
state.normal.data = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8 }
local warningCount = { capture = 0, entries = 0 }
local originalPrint = print
print = function(line)
    if string.find(line, "fixture.save-fragile", 1, true) and string.find(line, "capture failed", 1, true) then
        warningCount.capture = warningCount.capture + 1
    end
    if string.find(line, "api_data_entries", 1, true) then warningCount.entries = warningCount.entries + 1 end
end
local firstReturned, firstSaved = pcall(P.save, {})
local secondReturned, secondSaved = pcall(P.save, {})
assert(firstReturned and firstSaved and secondReturned and secondSaved,
    "callback exceptions cannot fail the base game's save")
print = originalPrint
assert(section("fragile") == priorFragile and section("normal") == priorNormal
    and warningCount.capture == 1 and warningCount.entries == 1,
    "repeated thrown or oversized captures keep previous sections and log once ("
        .. tostring(section("fragile") == priorFragile) .. "," .. tostring(section("normal") == priorNormal)
        .. "," .. warningCount.capture .. "," .. warningCount.entries .. ")")

state.normal.data = { beyond = { depth = { allowed = { nested = 3 } } } }
assert(P.save({}) and section("normal") == priorNormal, "excess nested depth must retain the previous data")
state.normal.data = { revised = "after invalid captures" }
state.fragile.mode = "valid"

local corrupt = { version = "bad", limits = { depth = 0, entries = 1 }, data = { overflow = 1 } }
ModData.get(key).addons["fixture.save-fragile"] = corrupt
local fragileRestores = state.fragile.restores
state.fails.mode = "restore_error"
local knownFailure = section("fails")
assert(P.restore({}) and state.fragile.restores == fragileRestores and P.restoreStatus(),
    "corrupt section or failing callbacks must never block LF restore")
local failedRestoreCount = state.fails.restores
assert(P.restore({}) and state.fails.restores == failedRestoreCount
    and P.save({}) and section("fragile") == corrupt and section("fails") == knownFailure,
    "corrupt sections remain untouched and failed restore disables that add-on for the session")
local failedRecord
for _, record in ipairs(host.ordered()) do
    if record.id == "fixture.save-fails" then failedRecord = record end
end
assert(host.disabledReason(failedRecord, "all") == "save_restore_failed")

local sectionRows = {}
for _, row in ipairs(host.save.sections()) do sectionRows[row.id] = row end
assert(sectionRows["fixture.removed-save"].entries == 5
    and sectionRows["fixture.save-fragile"].quarantined
    and sectionRows["fixture.save-fragile"].entries == nil,
    "support data must report kept sizes and quarantine unknown section counts")

local malformed = { schema = 99, addons = {} }
ModData.add(key, malformed)
local beforeInvalid = state.normal.restores
assert(P.restore({}) and P.save({}) and ModData.get(key) == malformed and state.normal.restores == beforeInvalid,
    "an unsupported whole store must be quarantined with no callbacks or rewrite")

local filled = { schema = 1, addons = {} }
for index = 1, 4 do
    local packed = {}
    for entry = 1, 8191 do packed[entry] = entry end
    filled.addons["fixture.missing-" .. index] = { version = "1", limits = { entries = 8192, depth = 0 }, data = packed }
end
ModData.add(key, filled)
assert(P.save({}) and ModData.get(key) == filled
    and ModData.get(key).addons["fixture.save-normal"] == nil,
    "kept sections fill the total capacity and cannot be dropped to accommodate a new capture")

SC_ADDON_HARNESS_REPORT = "A4_SAVE_PASS separate store, isolated copies, commit/restore gates, retention, quarantine, callback and capacity limits"
