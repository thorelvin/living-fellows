-- SPDX-License-Identifier: MIT
Events.OnPreDistributionMerge.Add(function()
    local lists = ProceduralDistributions and ProceduralDistributions.list
    local distribution = lists and lists.MedicalClinicDrugs
    local items = distribution and distribution.items
    if not items then return end
    local item = "LFExampleFieldSerum.FieldSerum"
    for index = 1, #items, 2 do
        if items[index] == item then return end
    end
    items[#items + 1] = item
    items[#items + 1] = 2
end)
