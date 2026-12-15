-- SPDX-License-Identifier: MIT

local Custody = LivingFellows.Custody

local messages = {}
local originalPrint = print
print = function(message)
    messages[#messages + 1] = message
end

local first = {
    name = "first", owner = "First", marks = { "first-test-mark" },
    check = function() return true end,
    clearOnHolderGone = true, deathOrder = 2,
}
assert(Custody.claim(first))
assert(Custody.claim(first) == false)
assert(Custody.claim(first) == false)

local conflict = {
    name = "conflict", owner = "Other", marks = { "other-test-mark", "first-test-mark" },
    check = function() return true end,
}
assert(Custody.claim(conflict) == false)
assert(Custody.claim(conflict) == false)
assert(not Custody.registered("conflict", "Other"))
print = originalPrint
assert(#messages == 2, "each duplicate should be logged once")
assert(string.find(messages[1], "duplicate claim first", 1, true))
assert(string.find(messages[2], "duplicate mark first-test-mark", 1, true))

-- A failed registration should leave all of its other marks available.
assert(Custody.claim {
    name = "other", owner = "Other", marks = { "other-test-mark" },
    check = function() return false end,
    clearOnHolderGone = true, deathOrder = 1,
})
assert(Custody.holderGoneMarks()[1] == "other-test-mark")
assert(Custody.holderGoneMarks()[2] == "first-test-mark")

Custody.define("late", { { steps = {
    { name = "late-owner", fallback = function() return true, "owner_absent" end },
} } })
local held, reason = Custody.check("late", {})
assert(held and reason == "owner_absent")

local ownerFailures = 0
local function failOwner()
    ownerFailures = ownerFailures + 1
    error("fixture owner failed", 0)
end

local function checkLate(_, _, ctx)
    if ctx.actor == "error" then failOwner() end
    return ctx.actor == "inner", "inner_result"
end

assert(Custody.claim {
    name = "late-owner", owner = "Late", marks = {},
    check = checkLate,
})
held, reason = Custody.check("late", {}, "inner")
assert(held and reason == "inner_result")

local nestedOkay, nestedFailure
Custody.define("outer", { { steps = {
    { check = function(item, _, ctx)
        nestedOkay, nestedFailure = pcall(Custody.check, "late", item, "error")
        assert(Custody.check("late", item, "inner"))
        assert(ctx.actor == "outer" and ctx.exceptWashJobId == "wash")
        return true
    end },
} } })
assert(Custody.check("outer", {}, "outer", nil, "wash"))
assert(nestedOkay == false and nestedFailure ~= nil and ownerFailures == 1)
SC_TEST_REPORT = "CUSTODY_REGISTRY_PASS duplicate_logs=2 rejected_mark_atomic=true late_owner=true nested_error=true"
