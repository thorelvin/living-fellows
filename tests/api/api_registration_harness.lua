-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local logs, bound = {}, {}
local now = 1000
print = function(line) logs[#logs + 1] = line end
getTimestampMs = function() return now end
isClient = function() return false end
isServer = function() return false end

local function definition(id, api)
    return { id = id, name = "Fixture", version = "0.3.1", api = api or "1.0" }
end

assert(API.version == SC.ApiDescriptor.properties["API.version"].value)
for _ in pairs(API.deprecated) do error("A1 declares no deprecated methods") end
assert(API.version == "1.2" and API.supports("1.0") and API.supports("1.1") and API.supports("1.2") and not API.supports("1.00")
    and not API.supports(nil), "the release advertises 1.0, 1.1 and 1.2 only")
local function refusedVersion(required, expected)
    local request = definition("incompatible.fixture")
    request.api = required
    local value, reason, path = API.addon(request)
    assert(value == nil and reason == expected and path == "api", "unexpected refusal for " .. tostring(required))
    assert(not API.supports(required), "unsupported API advertised")
end
for _, required in ipairs({ "1.2", "1.3", "1.4", "1.5", "2.0" }) do
    refusedVersion(required, "api_version_unsupported")
end
refusedVersion(nil, "addon_api_invalid")
for _, malformed in ipairs({ false, 1, "", "1", "1.00", "1.0.0", "1.x" }) do
    refusedVersion(malformed, "addon_api_invalid")
end
logs = {}
for key, values in pairs({
    jobKinds = SC.ApiDescriptor.records.JobKind.values,
    activityIds = SC.ApiDescriptor.snapshot.ActivityId.values,
    outcomes = SC.ApiDescriptor.records.WorkOutcome.values,
}) do
    local lookup = Host.eventValues[key]
    local count = 0
    for _ in pairs(lookup) do count = count + 1 end
    assert(count == #values, "unexpected entry in event values " .. key)
    for _, value in ipairs(values) do
        assert(lookup[value] == true, "public event value missing " .. value)
    end
end
assert(not Host.hasAddons() and #API.addons() == 0)
assert(API.addon(setmetatable({}, {})) == nil, "registration does not use foreign metamethods")
for _, id in ipairs({ "ab", "Example.addon", "example_addon", "example:addon", string.rep("x", 49) }) do
    local handle, reason, field = API.addon(definition(id))
    assert(not handle and reason == "addon_id_invalid" and field == "id", "accepted a bad add-on id " .. id)
end

local descriptor = definition("zeta.addon")
local zeta = assert(API.addon(descriptor))
descriptor.version = "edited"
local alpha = assert(API.addon(definition("alpha-addon")))
local duplicate, duplicateReason = API.addon(definition("alpha-addon"))
assert(not duplicate and duplicateReason == "addon_id_taken", "accepted a taken add-on id")
assert(type(zeta.isActive) == "function" and zeta.isActive() == false and #Host.ordered() == 0)

assert(logs[1] == "[LivingFellows/api] add-on: definition must be a plain table"
    and logs[#logs] == "[LivingFellows/api] alpha-addon: id is already registered",
    "field diagnostics use the owner and validation rule")
logs = {}
local saved, saveReason, saveField = alpha.save.section {
    entries = 8, depth = 1, capture = function() end, restore = false,
}
assert(saved == false and saveReason == "save_section_invalid" and saveField == "restore"
    and logs[1] == "[LivingFellows/api] alpha-addon: restore must be a function",
    "save validation reports the exact malformed field")
logs = {}
local incompatible, higher, field = API.addon(definition("future.addon", "1.5"))
assert(incompatible == nil and higher == "api_version_unsupported" and field == "api",
    "unsupported API versions return a stable code and the api field")
API.addon(definition("future.addon", "1.5"))
assert(#logs == 1 and string.find(logs[1], "future.addon", 1, true)
    and string.find(logs[1], "needs API 1.5; this Living Fellows provides 1.2", 1, true),
    "the version refusal preserves the detailed message and logs once")
local scan = API.addons()
assert(#scan == 2 and scan[1].id == "alpha-addon" and scan[2].id == "zeta.addon"
    and scan[2].version == "0.3.1", "registration stores only a copy of validated metadata")
scan[1].id = "edited"
assert(API.addons()[1].id == "alpha-addon")

Host.bindAtSeal("fixture", function(record, summary)
    bound[#bound + 1] = record.id
    summary.lines, summary.listeners = 12, 1
end)
assert(Host.seal() and #bound == 2 and bound[1] == "alpha-addon" and bound[2] == "zeta.addon",
    "seal binds registered add-ons in id order")
assert(logs[2] == "[LivingFellows/api] alpha-addon 0.3.1: 12 lines, 1 listener, 0 of 0 definitions ready"
    and logs[3] == "[LivingFellows/api] zeta.addon 0.3.1: 12 lines, 1 listener, 0 of 0 definitions ready")
assert(not alpha.isActive(), "an add-on stays inactive while the runtime starts")
SC.State = { active = true }
assert(alpha.isActive() and zeta.isActive(), "a bound handle follows the running mod")
SC.State.active = false
assert(not alpha.isActive())
SC.State.active = true

local late, lateReason = API.addon(definition("late-addon"))
assert(not late and lateReason == "api_sealed", "accepted an add-on after the seal")
assert(not Host.seal() and #logs == 3, "repeat seal does not bind a second time")
assert(Host.registrationAllowed() == false)

local record = Host.ordered()[1]
local calls, disabled = 0, 0
Host.onDisable("events", function(subject, reason)
    assert(subject == record and reason == "callback_errors")
    disabled = disabled + 1
end)
local function fail()
    calls = calls + 1
    error("fixture callback failed")
end
local called, first, second, third = Host.guard(record, "events", "empty", function()
    return "first", nil, "third"
end)
assert(called and first == "first" and second == nil and third == "third")
for index = 1, 5 do
    local okay, ran, why = pcall(Host.guard, record, "events", "notice", fail)
    assert(okay and not ran and why == "addon_callback_failed", "callback error escaped the guard")
    if index < 5 then
        assert(Host.guard(record, "events", "healthy", function() end),
            "success between failures cannot reset the session counter")
    end
    now = now + 20000
end
local sixth, reason = Host.guard(record, "events", "notice", fail)
assert(not sixth and reason == "callback_errors" and calls == 5 and disabled == 1,
    "a sixth failing callback was delivered")
assert(#logs == 6 and string.find(logs[4], "notice failed", 1, true)
    and string.find(logs[5], "notice failed", 1, true)
    and string.find(logs[6], "events disabled", 1, true),
    "callback errors log at most once a minute and disable once")
now = now + 600000
assert(not Host.guard(record, "events", "notice", fail) and calls == 5)
assert(Host.guard(record, "tasks", "work", function() end)
    and Host.guard(Host.ordered()[2], "events", "notice", function() end)
    and alpha.isActive(), "disable is isolated by add-on and surface")

local original = { text = "hello", child = { false, 0, "data" } }
local copied = assert(Host.copyData(original))
assert(copied ~= original and copied.child ~= original.child)
original.child[2] = 7
assert(copied.child[1] == false and copied.child[2] == 0)
local tests = {
    { { function() end }, nil, "api_data_invalid" },
    { { math.huge }, nil, "api_data_invalid" },
    { { "a", "b" }, { entries = 2 }, "api_data_entries" },
    { { nested = {} }, { depth = 0 }, "api_data_depth" },
    { { ["too long"] = true }, { stringBytes = 6 }, "api_data_string" },
    { { text = "too long" }, { stringBytes = 6 }, "api_data_string" },
}
local cycle = {}
cycle[1] = cycle
tests[#tests + 1] = { cycle, nil, "api_data_invalid" }
for _, test in ipairs(tests) do
    local value, why = Host.copyData(test[1], test[2])
    assert(value == nil and why == test[3], why or "accepted non-plain data")
end
SC_TEST_REPORT = "API_REGISTRATION_PASS sorted=2 guard_failures=5 copy_controls=7"
