-- SPDX-License-Identifier: MIT
-- Policy fixtures can still replace an action starter. Look it up on each
-- access so a later fixture phase can replace the module table as usual.
local function nativeActions(starter, create)
    assert(type(starter) == "string" and starter:match("^start[A-Z]%w*$"), "expected a native starter")
    local sc = LivingFellows
    if create and sc and not sc.NativeActions then sc.NativeActions = {} end
    return sc and sc.NativeActions
end

local function replace(actions)
    local sc = assert(LivingFellows, "fixture namespace must exist before replacing native actions")
    sc.NativeActions = actions
    return actions
end

SC_TEST_NATIVE_STARTERS = setmetatable({ replace = replace }, {
    __index = function(_, starter)
        local actions = nativeActions(starter)
        return actions and actions[starter]
    end,
    __newindex = function(_, starter, replacement)
        assert(replacement == nil or type(replacement) == "function", "expected a starter function")
        local actions = nativeActions(starter, replacement ~= nil)
        if actions then actions[starter] = replacement end
    end,
})
