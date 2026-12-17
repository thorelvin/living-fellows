-- SPDX-License-Identifier: MIT
-- Instrument the real registry only in this fixture's Lua environment.
local registry = {}
SC_TEST_FOLK_REGISTRY = registry
local module, file = "SCOddballs", "SCOddballs.lua"
local activeOverrides = {}
SC_TEST_LOCAL_CAPTURES = {}
SC_TEST_LOCAL_WRAPPERS = {}

local function register(target, names)
    local ordered, seen = {}, {}
    for name in string.gmatch((target[file] or "") .. " " .. names, "%S+") do
        if not seen[name] then
            ordered[#ordered + 1] = name
            seen[name] = true
        end
    end
    target[file] = table.concat(ordered, " ")
end

function registry.capture(names)
    register(SC_TEST_LOCAL_CAPTURES, names)
end

function registry.wrap(names)
    register(SC_TEST_LOCAL_WRAPPERS, names)
end

function registry.setLocalOverrides(overrides)
    local previous = activeOverrides
    activeOverrides = overrides
    return previous
end

function SC_TEST_WRAP_LOCAL(owner, name, original)
    assert(owner == module and type(original) == "function", "unexpected registry helper " .. name)
    return function(...)
        local replacement = activeOverrides[name]
        if replacement then return replacement(...) end
        return original(...)
    end
end

registry.capture("definitions")
