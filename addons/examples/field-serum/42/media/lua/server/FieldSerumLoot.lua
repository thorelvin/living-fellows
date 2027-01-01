-- SPDX-License-Identifier: MIT
-- Puts the serum among the drugs in medical clinics, before the game builds
-- its loot tables. Later than this has no effect.
Events.OnPreDistributionMerge.Add(function()
    local lists = ProceduralDistributions and ProceduralDistributions.list
    local distribution = lists and lists.MedicalClinicDrugs
    local items = distribution and distribution.items
    -- Another mod may have changed or removed this list.
    if not items then return end
    local item = "LFExampleFieldSerum.FieldSerum"
    -- The list goes item, chance, item, chance. Stop if the serum is there already,
    -- or it would become twice as common.
    for index = 1, #items, 2 do
        if items[index] == item then return end
    end
    items[#items + 1] = item
    -- The chance. Higher means more common. Compare with the other numbers.
    items[#items + 1] = 2
end)
