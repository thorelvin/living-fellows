-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.BanditMenu = SC.BanditMenu or {}
local Menu = SC.BanditMenu

local function text(key, fallback, ...)
    return SC.GameplayUtil.text("UI_SC_Bandit_" .. key, fallback, ...)
end

function Menu.choices(player)
    local factions = SC.Factions
    local rows = {}
    if not player or not factions or not factions.list then return rows end
    for _, group in ipairs(factions.list(true)) do
        if group.archetype == "bandit_camp" and factions.isActiveGroup(group) then
            local encounter = SC.BanditEncounter
            local demand = encounter and encounter.tollOffer(group, player)
            if demand then
                rows[#rows + 1] = { id = group.id, name = group.name, demand = demand.label,
                    serial = demand.serial }
            end
            local captivity = SC.BanditCaptivity
            for _, member in ipairs(group.members or {}) do
                if member.surrendered and captivity and captivity.canResolve(player, group, member) then
                    rows[#rows + 1] = { id = group.id, name = group.name, member = member.key }
                end
            end
        end
    end
    -- An add-on's standoff (API 1.4), under its leader's name.
    if SC.AddonStandoff then
        for _, row in ipairs(SC.AddonStandoff.menuRows(player)) do rows[#rows + 1] = row end
    end
    return rows
end

local function choose(_, player, groupId, action, serial, memberKey)
    local group = SC.Factions.group(groupId)
    local accepted, detail
    if not memberKey and SC.AddonStandoff and SC.AddonStandoff.isScene(groupId) then
        accepted, detail = SC.AddonStandoff.respond(groupId, player, action, serial)
    elseif SC.Factions.isActiveGroup(group) and group.archetype == "bandit_camp" then
        if memberKey then
            local member = SC.Factions.member(group, memberKey)
            accepted, detail = SC.BanditCaptivity.resolve(player, group, member, action)
        else
            accepted, detail = SC.BanditEncounter.respond(group, player, action, serial)
        end
    end
    local message
    if accepted then
        if action == "pay" then message = text("BackAway", "Now back away from the drop.") end
        if action == "prisoner" then message = text("PrisonerWait", "They'll stay here. Give them some time.") end
    elseif detail == "bandit_toll_items_changed" or detail == "bandit_toll_item_missing" then
        message = text("ItemsChanged", "The things they asked for are no longer ready to hand over.")
    else
        message = text("ChoiceChanged", "You can't do that right now.")
    end
    if message then SC.GameplayUtil.call(player, "setHaloNote", message) end
    if SC.UI and SC.UI.refresh then SC.UI.refresh() end
end

function Menu.add(menu, player, rows)
    local menus = SC.ContextMenu
    for _, row in ipairs(rows) do
        local key = "bandit:" .. row.id .. ":" .. tostring(row.member or "toll")
        local choices = menus.group(menu, key, row.name or text("Group", "Bandits"))
        if row.member then
            menus.action(choices, key .. ":release", text("Release", "Let them go"), nil,
                choose, player, row.id, "release", nil, row.member)
            menus.action(choices, key .. ":prisoner", text("Prisoner", "Take them prisoner"), nil,
                choose, player, row.id, "prisoner", nil, row.member)
        else
            local pay = text("Pay", "Hand over: " .. row.demand, row.demand)
            menus.action(choices, key .. ":pay", pay, nil, choose, player, row.id, "pay", row.serial)
            menus.action(choices, key .. ":refuse", text("Refuse", "Refuse"), nil,
                choose, player, row.id, "refuse", row.serial)
        end
    end
end

return Menu
