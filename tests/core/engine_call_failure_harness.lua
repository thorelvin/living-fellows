-- SPDX-License-Identifier: MIT

local Call = assert(LivingFellows.Call)
local output = {}
local originalPrint = print
print = function(line) output[#output + 1] = line end

local actor = {}
function actor:read(...)
    assert(self == actor)
    return nil, select("#", ...), nil, false, "tail", nil
end

function actor.staticRead(...)
    return nil, select("#", ...), nil, false, "tail", nil
end

local input = Call.pack(false, nil, 3, nil, 5)
for n = 0, input.n do
    local a = Call.pack(Call.method(actor, "read", Call.unpack(input, 1, n)))
    local b = Call.pack(Call.static(actor, "staticRead", Call.unpack(input, 1, n)))
    local v = Call.pack(Call.value(actor, "read", Call.unpack(input, 1, n)))
    for _, row in ipairs({a, b}) do
        assert(row.n == 7 and row[1] == true and row[2] == nil and row[3] == n
            and row[4] == nil and row[5] == false and row[6] == "tail" and row[7] == nil,
            "protected return tuple changed for arity " .. n)
    end
    assert(v.n == 5 and v[1] == nil and v[2] == true and v[3] == n
        and v[4] == nil and v[5] == false, "fixed value tail changed for arity " .. n)
end

local missingValue = Call.pack(Call.value(actor, "notHere"))
local missingMethod = Call.pack(Call.method(actor, "notHere"))
local missingStatic = Call.pack(Call.static(actor, "notHere"))
assert(missingValue.n == 2 and missingValue[1] == nil and missingValue[2] == false)
assert(missingMethod.n == 2 and missingMethod[1] == false and type(missingMethod[2]) == "string")
assert(missingStatic.n == 2 and missingStatic[1] == false and type(missingStatic[2]) == "string")
assert(#output == 0, "successful and unresolved calls must be silent")

function actor.failure() error("first exception\nsecond line", 0) end
local direct = Call.pack(pcall(actor.failure, actor))
local method = Call.pack(Call.method(actor, "failure"))
local static = Call.pack(Call.static(actor, "failure"))
local value = Call.pack(Call.value(actor, "failure"))
for _, row in ipairs({method, static}) do
    assert(row.n == direct.n and row[1] == false and row[2] == direct[2],
        "protected exception tuple changed")
    for index = 3, direct.n do
        assert(type(row[index]) == type(direct[index]), "protected exception tuple tail changed")
    end
end
assert(value.n == 3 and value[1] == nil and value[2] == false and value[3] == tostring(direct[2]),
    "value exception tuple changed")
if SC_TEST_ENGINE_RETURNS_ONLY ~= true then
    Call.resetMethodCache()
    actor.failure = function() error("another exception", 0) end
    Call.value(actor, "failure")
    assert(#output == 1 and output[1] == "[LivingFellows][engine] failure threw: first exception",
        "same name must emit only the first message, without extra lines")

    function actor.valueFailure() error("value exception\nsecond line", 0) end
    Call.value(actor, "valueFailure")
    Call.value(actor, "valueFailure")
    assert(#output == 2 and output[2] == "[LivingFellows][engine] valueFailure threw: value exception",
        "Call.value must log its own first exception exactly once")

    for index = 1, 257 do
        local name = "fixtureFailure" .. index
        actor[name] = actor.failure
        local called = Call.method(actor, name)
        assert(called == false)
    end
    assert(#output == 256 and output[256] == "[LivingFellows][engine] fixtureFailure254 threw: another exception",
        "engine exception logger did not stop at 256 distinct names")
end

print = originalPrint
print("ENGINE_CALL_FAILURE_TEST_PASS returns=exact limit=256")
