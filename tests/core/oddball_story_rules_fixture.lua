-- SPDX-License-Identifier: MIT
-- Keep the hooks needed by tests that drive the faction layer and resident
-- placement. Leave other encounter behavior out of these fixtures.
local SC = LivingFellows
local kept = {}
for name, module in pairs(SC) do
    if type(name) == "string" and name ~= "Oddballs" and string.sub(name, 1, 7) == "Oddball"
        and type(module) == "table" and type(module.storyRules) == "table" then
        kept[#kept + 1] = name
    end
end
assert(#kept > 0, "story rules fixture: no encounter module with storyRules is loaded")
for _, name in ipairs(kept) do
    local module = SC[name]
    SC[name] = { storyRules = module.storyRules, configureResident = module.configureResident,
        onWildAnimalHurt = module.onWildAnimalHurt }
end
