-- SPDX-License-Identifier: MIT

require "SCUIProfile"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Layout = {}
SC.UIPanelLayout = Layout

local pixels = { "expandedY", "width", "height", "edgeY" }

local function pixel(value, minimum)
    local number = tonumber(value)
    if number and number >= minimum and number <= 1000000 then
        return math.floor(number + 0.5)
    end
end

function Layout.tab(value)
    local tab = SC.UI.normalizeTab(value)
    if tab and tab ~= "debug" then return tab end
    return "status"
end

local function copy(settings, revision)
    local source = settings or {}
    local result = {
        dockSide = SC.UIBounds.normalizeDock(source.dockSide),
        collapsed = source.collapsed == true and tonumber(source.visibilityRevision) == revision,
        selectedTab = Layout.tab(source.selectedTab),
        visibilityRevision = revision,
    }
    for index, key in ipairs(pixels) do
        result[key] = pixel(source[key], (index == 2 or index == 3) and 1 or 0)
    end
    return result
end

local function encode(settings)
    local fields = { settings.dockSide, settings.collapsed and "1" or "0", settings.selectedTab }
    for _, key in ipairs(pixels) do fields[#fields + 1] = tostring(settings[key] or "") end
    return { table.concat(fields, "\t") }
end

local function decode(lines)
    if #lines ~= 1 then return nil end
    local fields = SC.UIProfile.fields(lines[1])
    if #fields ~= 7 or (fields[1] ~= "left" and fields[1] ~= "right")
        or (fields[2] ~= "0" and fields[2] ~= "1")
        or not fields[3]:match("^[a-z_]+$") then return nil end
    local result = {
        dockSide = fields[1], collapsed = fields[2] == "1", selectedTab = fields[3],
        visibilityRevision = SC.UI.SETTINGS_VISIBILITY_REVISION,
    }
    for index, key in ipairs(pixels) do
        local field = fields[index + 3]
        if field ~= "" then
            local value = pixel(field, (index == 2 or index == 3) and 1 or 0)
            if not value or not field:match("^%d+$") then return nil end
            result[key] = value
        end
    end
    return result
end

local store = SC.UIProfile.dataset("panel-layout", encode, decode)

function Layout.load(primaryModData, key, revision)
    local saved, state = store:get()
    if state == "unavailable" then return nil, state end
    if saved then return copy(saved, revision), state end
    local legacy
    if state == "missing" and primaryModData then
        legacy = primaryModData[key]
    end
    local settings = copy(type(legacy) == "table" and legacy or nil, revision)
    if state == "missing" and primaryModData then
        local ok = Layout.save(settings)
        state = ok and "ok" or "failed"
    end
    return settings, state
end

function Layout.save(settings)
    return store:save(copy(settings, SC.UI.SETTINGS_VISIBILITY_REVISION))
end

function Layout.notice(state)
    if state == "recovered" then return "UI_SC_LayoutStorageRecovered" end
    if state == "damaged" or state == "future" then return "UI_SC_LayoutStorageReadOnly" end
    if state == "failed" then return "UI_SC_LayoutStorageSaveFailed" end
end

return Layout
