-- SPDX-License-Identifier: MIT
-- The API test bench (tests/addons/api-test-bench) in the add-on kit's stock
-- Kahlua boot (0.27.465): it opens API 1.4, registers its two add-ons,
-- every definition binds at the seal, every row that needs no game world
-- passes (planned 1.4 steps skip), and both save sections (save.data and
-- save.section) come back after the add-on is removed and reinstalled.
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
    SC_ADDON_HARNESS_REPORT = "API_BENCH_REMOVED_PASS checks=" .. checks
    return
end

local B = LFApiTestBench
check(B ~= nil and B.unavailable == nil, "the bench did not load: " .. tostring(B and B.unavailable))
check(B.previewOpen and B.api14, "the bench did not open API 1.4")
check(B.lf.isActive() and B.lf2.isActive(), "a bench handle is not active")

if phase == "restored" then
    local token = ModData.get(checkpoint)
    check(type(token) == "table" and type(token.token) == "string", "the installed phase saved no token")
    check(B.saved.token == token.token and B.saved.runs == token.runs,
        "save.data restored " .. tostring(B.saved.token) .. ", expected " .. token.token)
    check(type(B.restored2) == "table" and B.restored2.token == token.token,
        "save.section restored " .. tostring(B.restored2 and B.restored2.token) .. ", expected " .. token.token)
    check(type(B.saved.seen) == "table", "save.data lost its seen table")
    SC_ADDON_HARNESS_REPORT = "API_BENCH_REINSTALL_PASS checks=" .. checks
    return
end

-- Installed. Each refusal the kit saw must be one the bench asked for:
-- the deliberate bad calls are addon:* and the names ending in these.
local BAD = { bad = true, unknown = true, callback = true, ["function"] = true, again = true, ["after-data"] = true }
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
            check(string.find(result.detail, "planned, not built yet", 1, true) ~= nil
                or string.find(result.detail, "still a preview", 1, true) ~= nil,
                id .. " skipped without being a planned step: " .. result.detail)
            skipped = skipped + 1
        else
            check(result.status == "pass", id .. " " .. result.status .. ": " .. result.detail)
            passed = passed + 1
        end
    end
end
check(passed >= 22, "only " .. passed .. " load rows passed")

-- The report lists every row.
local report = B.reportText()
check(string.find(report, "API.addon", 1, true) and string.find(report, "event dialogue.closed", 1, true),
    "the report is missing rows")

B.rotateToken()
check(B.saved.runs == 1 and B.saved2.token == B.saved.token, "Run all did not write both tokens")
ModData.add(checkpoint, { runs = B.saved.runs, token = B.saved.token })
save()
SC_ADDON_HARNESS_REPORT = "API_BENCH_PASS checks=" .. checks .. " rows=" .. passed .. " planned=" .. skipped
    .. " refusals=" .. deliberate
