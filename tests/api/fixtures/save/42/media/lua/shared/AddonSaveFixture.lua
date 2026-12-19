-- SPDX-License-Identifier: MIT
local function register(id, entries, depth)
    local state = { captures = 0, restores = 0, mode = "valid" }
    local lf = assert(LivingFellows.API.addon { id = id, name = id, version = "1.1", api = "1.0" })
    local definition = {
        entries = entries, depth = depth,
        capture = function()
            state.captures = state.captures + 1
            if state.mode == "capture_error" then error("fixture capture failure") end
            return state.data
        end,
        restore = function(data)
            state.restores = state.restores + 1
            state.restored = data
            if state.mode == "restore_error" then error("fixture restore failure") end
            if state.mode == "restore_false" then return false end
        end,
    }
    local invalid, invalidReason = lf.save.section({ entries = 8193, depth = 0,
        capture = definition.capture, restore = definition.restore })
    assert(invalid == false and invalidReason == "save_section_invalid")
    assert(lf.save.section(definition))
    local duplicate, duplicateReason = lf.save.section(definition)
    assert(duplicate == false and duplicateReason == "save_section_taken")
    state.registerAgain = function() return lf.save.section(definition) end
    return state
end

SC_ADDON_SAVE_FIXTURE = {
    normal = register("fixture.save-normal", 8, 2),
    fragile = register("fixture.save-fragile", 5, 0),
    fails = register("fixture.save-fails", 5, 0),
    bounded = register("fixture.save-bounded", 8192, 8),
}
