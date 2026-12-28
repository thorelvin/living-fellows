-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, LFDefinitionStatusFixture
SC_ADDON_KIT_EVENTS(getTimestampMs(), 100)
local rows = assert(F.atReady, "definition rows available to the first game.ready listener")
local kinds = {}
for name in pairs(SC.ApiDescriptor.functions) do
    local kind, method = string.match(name, "^lf%.(%w+)%.(%w+)$")
    if method == "define" or name == "lf.voice.extend" then
        kinds[kind == "notes" and "note" or kind] = 2
    end
end
assert(#rows == #F.expected, "one row per define or extend")
for index, want in ipairs(F.expected) do
    local row = rows[index]
    assert(row.kind == want[1] and row.name == want[2] and row.state == want[3]
        and row.reason == want[4] and row.fieldPath == want[5],
        "seal row " .. want[1] .. " " .. want[2] .. ": got " .. tostring(row.state) .. "/" .. tostring(row.reason)
            .. " at " .. tostring(row.fieldPath))
    kinds[row.kind] = kinds[row.kind] - 1
end
for kind, missing in pairs(kinds) do assert(missing == 0, "fixture is missing definition outcomes for " .. kind) end

local ledger = F.main.definitions
rows[1].state = "refused"
local good = ledger.get("behaviors", "good")
assert(good and good.state == "ready", "list rows are detached")
good.name = "other"
local reread = ledger.get("behaviors", "good")
assert(reread and reread.name == "good", "get rows are detached")
local absent, reason = ledger.get("unknown", "good")
assert(absent == nil and reason == "definition_not_found", "unknown kind is missing")
absent, reason = ledger.get("behaviors", "missing")
assert(absent == nil and reason == "definition_not_found", "unknown name is missing")

local edge = F.edge.definitions
local attempts = edge.list()
assert(attempts[1].state == "refused" and attempts[1].reason == "supply_items_invalid"
    and attempts[1].fieldPath == "items", "immediate refusal retains reason and path")
assert(attempts[3].state == "refused" and attempts[3].reason == "supply_name_taken"
    and attempts[3].fieldPath == "name", "duplicate refusal is listed")
assert(edge.get("supplies", "again").state == "ready", "get returns the name holder")
assert(#attempts == 66 and attempts[66].name == nil, "bounded immediate refusals")
local topic = edge.get("dialogue", "topic")
assert(topic.state == "ready" and topic.reason == "text_key_not_found" and topic.fieldPath == "topic.label",
    "topic refusal leaves a ready conversation with diagnostic")

local function disabled(lf, reason)
    for _, row in ipairs(lf.definitions.list()) do
        assert(row.state == "disabled" and row.reason == reason and row.fieldPath == nil,
            row.kind .. " " .. row.name .. " must be disabled with " .. reason)
    end
end
assert(not F.missingName.isActive(), "add-on name refusal")
disabled(F.missingName, "addon_disabled")
assert(not F.failedSave.isActive(), "actual restore disabled the add-on")
disabled(F.failedSave, "save_restore_failed")
assert(F.legacy.definitions and F.legacyReady
    and SC.CampJobs.isAddonKind("fixture.f-definition-legacy:good"), "second handle and binding")
assert(type(F.legacyReady.firstLoad) == "boolean" and type(F.legacyReady.worldAgeHours) == "number",
    "every add-on gets the game.ready facts")
assert(#F.guideIssues == 65 and F.guideIssues[1].kind == "supplies"
    and F.guideIssues[1].name == "again", "the guide reports definition problems from game.ready")

local owner
for _, record in ipairs(SC.ApiHost.ordered()) do
    if record.id == "fixture.b-definitions" then owner = record end
end
for attempt = 1, 5 do
    SC.ApiHost.guard(owner, "trips", "fixture", function() error("fixture callback error") end)
    local row = ledger.get("supplies", "good")
    assert(row.state == (attempt < 5 and "ready" or "disabled"), "fifth callback error disables the definition")
end
assert(ledger.get("supplies", "good").reason == "callback_errors"
    and ledger.get("supplies", "bad").state == "refused", "trips disablement preserves intrinsic refusal")

disabled(F.fault, "bind_failed")
assert(SC.ApiWork.resolveOrder("fixture.aa-definition-work-fault:one") == nil,
    "work binder failure disables an order already in the registry")

-- The good job, activity and voice topic really work, not only their rows.
assert(SC.CampJobs.isAddonKind("fixture.b-definitions:good") and SC.Dialogue.has("fixture.b-definitions:good"),
    "a missing translation leaves the add-on's other jobs and voice bound")

local atomic = F.atomic.definitions
for _, kind in ipairs({ "jobs", "downtime" }) do
    local goodRow, badRow, skipped = atomic.get(kind, "good"), atomic.get(kind, "bad"), atomic.get(kind, "later")
    local reason = kind == "jobs" and "duplicate_kind" or "downtime_kind_duplicate"
    assert(goodRow.state == "disabled" and goodRow.reason == "bind_failed"
        and badRow.state == "refused" and badRow.reason == reason and skipped.state == "disabled",
        "binder refusal is attributed and disables the entire " .. kind .. " surface")
end
local atomicRows = atomic.list()
assert(atomicRows[7].state == "disabled" and atomicRows[8].state == "refused"
    and atomicRows[8].reason == "voice_line_taken" and atomicRows[8].fieldPath == "lines"
    and atomicRows[9].state == "disabled", "duplicate voice extension tracked by call")
assert(atomic.get("voice", "ambient.fog").state == "disabled", "get picks the first accepted extension")

local console = table.concat(F.logs, "\n")
assert(console:find("fixture.b-definitions 1: 1 line, 1 listener, 15 of 30 definitions ready", 1, true)
    and console:find("refused: behaviors bad (definition_limit_reached at name)", 1, true)
    and console:find("jobs bad (text_key_not_found at label)", 1, true),
    "seal console summary counts author attempts and names refusals")
local support = {}
SC.ApiHost.appendSupportSummary(support)
local report = table.concat(support, "\n")
assert(report:find("API definitions fixture.b-definitions: 14 of 30 definitions ready", 1, true)
    and report:find("API definition refused: jobs bad (text_key_not_found at label)", 1, true)
    and report:find("API definition disabled: supplies good (callback_errors)", 1, true)
    and report:find("API definitions fixture.d-definition-no-name: 0 of 1 definitions ready", 1, true)
    and report:find("API definitions fixture.c-definition-edge: 2 of 67 definitions ready", 1, true),
    "copied support report uses the ledger after late disablement")
SC_ADDON_HARNESS_REPORT = "API_DEFINITION_STATUS_PASS kinds=15"
