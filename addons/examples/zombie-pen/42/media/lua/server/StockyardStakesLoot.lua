-- SPDX-License-Identifier: MIT
-- Puts the stakes among the tools in garden stores, before the game builds its
-- loot tables. Later than this has no effect.
Events.OnPreDistributionMerge.Add(function()
    local lists = ProceduralDistributions and ProceduralDistributions.list
    local distribution = lists and lists.GardenStoreTools
    local items = distribution and distribution.items
    if not items then return end
    local item = "LFExampleZombiePen.StockyardStakes"
    -- The list goes item, chance, item, chance. Stop if it is there already.
    for index = 1, #items, 2 do
        if items[index] == item then return end
    end
    items[#items + 1] = item
    items[#items + 1] = 4
end)
