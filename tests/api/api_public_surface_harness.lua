-- SPDX-License-Identifier: MIT
-- Compare handles in both directions, including all nested namespaces.
-- The group loads the definition modules in order before opening handles.
function require() return true end
local SC = LivingFellows
local api, descriptor = SC.API, SC.ApiDescriptor
local function expectedEntries(minor)
    local expected = {}
    for _, section in ipairs({ "properties", "functions" }) do
        for path, doc in pairs(descriptor[section]) do
            local since = doc.presentSince or doc.added
            if string.sub(path, 1, 3) == "lf." and tonumber(string.sub(since, 3)) <= minor then
                expected[path] = section == "properties" and "table" or "function"
            end
        end
    end
    return expected
end

local function checkHandle(handle, root, expected)
    for field, value in pairs(handle) do
        local path = root .. "." .. field
        local kind = type(value)
        assert(expected[path] == kind, "unexpected handle member " .. path .. " (" .. kind .. ")")
        expected[path] = nil
        if kind == "table" then checkHandle(value, path, expected) end
    end
end

for minor = 0, 4 do
    local handle = assert(api.addon { id = "surface.v" .. minor, name = "Surface Fixture",
        version = "1.0", api = "1." .. minor })
    local expected = expectedEntries(minor)
    checkHandle(handle, "lf", expected)
    for path in pairs(expected) do error("missing handle member " .. path .. " for 1." .. minor) end

    for name, contract in pairs(SC.Lifecycle.contracts) do
        local event = descriptor.events[name]
        local allowed = event ~= nil and (minor >= 4 or event.added ~= "1.4")
            and (minor >= 3 or event.added ~= "1.3")
        local accepted, reason = handle.events.on(name, function() end)
        assert(accepted == allowed, "event subscription differs for 1." .. minor .. ": " .. name)
        if allowed then
            assert(contract.public, "nonpublic lifecycle event described as public: " .. name)
            assert(handle.events.off(name))
        else
            assert(reason == "event_not_public")
        end
    end
    for name in pairs(descriptor.events) do
        assert(SC.Lifecycle.contracts[name], "missing event contract: " .. name)
    end
    assert(not handle.events.on("fixture.unknown", function() end))
end

local multiplayer = assert(api.addon { id = "surface.multiplayer", name = "Multiplayer",
    version = "1", api = "1.4" })
assert(multiplayer.voice.define("greeting", { common = { "Good morning." } }))
assert(multiplayer.definitions.get("voice", "greeting").state == "queued")
isClient = function() return true end
assert(SC.ApiHost.seal())
local row = multiplayer.definitions.get("voice", "greeting")
assert(not multiplayer.isActive() and row.state == "refused" and row.reason == "multiplayer_unsupported"
    and row.fieldPath == nil and multiplayer.definitions.list()[1].state == "refused",
    "multiplayer reports the queued definition as refused without binding")
