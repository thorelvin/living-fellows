-- SPDX-License-Identifier: MIT
-- The add-ons on LF's Support page: each one's version, the API it uses and
-- whether it works. Numbers for add-on authors are in the copied report.
local SC = LivingFellows
local List = {}
SC.UIAddonList = List

-- The surfaces an add-on can lose, as a player would name them.
local PARTS = {
    behaviors = true, companions = true, dialogue = true, downtime = true, events = true, folk = true,
    groups = true, interactions = true, jobs = true, npcs = true, orders = true, people = true,
    places = true, player = true, quests = true, save = true, scenarios = true, targets = true, tasks = true,
    timedActions = true, trips = true, voice = true,
}
local STATES = { working = "UI_SC_Addons_Working", off = "UI_SC_Addons_Off", newer = "UI_SC_Addons_Newer",
    missing = "UI_SC_Addons_Missing" }

local function line(row)
    local text, name = SC.UI.text, row.name .. (row.version and " " .. row.version or "")
    if row.state == "missing" then return text(STATES.missing, name) end
    if row.state ~= "partly" then return text(STATES[row.state], name, row.api) end
    local parts = {}
    for index, part in ipairs(row.parts) do
        parts[index] = text("UI_SC_Addons_Part_" .. (PARTS[part] and part or "other"))
    end
    return text("UI_SC_Addons_Partly", name, row.api, table.concat(parts, ", "))
end

local readRows

-- SCApiHealth hands over the list: rows of id, name, version, api, state, parts.
function List.bindRows(callback)
    readRows = callback
end

-- Adds nothing without add-ons. Returns the next free y.
function List.build(detail, panel, y)
    local rows = readRows and readRows() or {}
    if #rows == 0 then return y end
    y = detail:addSection(panel, y + 4, "UI_SC_Addons_Heading")
    for _, row in ipairs(rows) do
        y = detail:addInformationLine(panel, y, "UI_SC_Info_Message", line(row))
    end
    return y
end

return List
