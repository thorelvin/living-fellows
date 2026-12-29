-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Access = {}
SC.EmmaAccess = Access

local function sandboxEnabled()
    local options = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    return type(options) ~= "table" or options.EmmaEnabled ~= false
end

local function storyBlocks()
    local scenarios = SC.Scenarios
    return scenarios and type(scenarios.blocks) == "function" and scenarios.blocks("emma")
end

function Access.enabled()
    return sandboxEnabled() and not storyBlocks()
end

function Access.disabledText()
    if sandboxEnabled() and storyBlocks() then
        return SC.GameplayUtil.text("UI_SC_Terminal_StoryDisabled", "This story has turned off EMMA.")
    end
    return SC.GameplayUtil.text("UI_SC_Terminal_Disabled", "EMMA is disabled in Sandbox Options.")
end

return Access
