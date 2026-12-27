-- SPDX-License-Identifier: MIT
-- Local-profile expedition recipes. The wire fields are deliberately portable.
require "SCUIProfile"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Presets = { nameLimit = 48, limit = 24 }
SC.UIExpeditionPresets = Presets

local function normalizeName(value)
    if type(value) ~= "string" or value:find("%c") then return nil end
    local name = value:gsub("^%s+", ""):gsub("%s+$", "")
    if #name < 1 or #name > Presets.nameLimit then return nil end
    return name
end

local function includes(options, value)
    for _, option in ipairs(options) do
        if option.value == value then return true end
    end
    return false
end

local function find(rows, name)
    local key = name and name:lower()
    for index, row in ipairs(rows) do
        if row.name:lower() == key then return row, index end
    end
end

local function alphabetize(a, b)
    return a.name:lower() < b.name:lower()
end

function Presets.create(options)
    local model = {}
    local rules = {}
    for _, option in ipairs(options.tasks) do rules[option.value] = {} end
    for _, option in pairs(options.traps) do rules[option.value] = { trap = true } end
    rules.search.category = options.categories
    rules.search.quantity = options.quantities
    rules.fish.quantity = options.quantities
    if rules.forage then rules.forage.category = options.forageCategories end
    rules.wood.quantity = options.woodQuantities
    rules.fuel.quantity = options.fuelQuantities

    local function validSettings(row, missingAddon)
        local rule = rules[row.kind]
        if not rule or not includes(options.hours, row.hours)
            or not includes(options.styles, row.style)
            or type(row.restockBaseDuty) ~= "boolean" then return false end
        if row.fillPacks and (row.kind ~= "search" or missingAddon
            or SC.SupplyCategories and SC.SupplyCategories.added[row.category]) then return false end
        if row.kind == "fuel" then
            if row.travel ~= nil then return false end
        elseif not includes(rule.trap and options.trapTravel or options.travel, row.travel) then
            return false
        end
        if rule.category then
            if not missingAddon and not includes(rule.category, row.category) then return false end
        elseif row.category ~= nil then
            return false
        end
        if missingAddon then
            local quantity = row.quantity
            return type(quantity) == "number" and quantity >= 1 and quantity <= 16
                and quantity == math.floor(quantity)
        end
        local quantities = row.kind == "search" and options.searchQuantityOptions
            and options.searchQuantityOptions(row.category) or rule.quantity
        if quantities then return includes(quantities, row.quantity) end
        return row.quantity == nil
    end

    local function encode(rows)
        if #rows > Presets.limit then return nil end
        local lines = {}
        for index, row in ipairs(rows) do
            if normalizeName(row.name) ~= row.name or not row.name or not validSettings(row) then
                return nil
            end
            lines[index] = table.concat({ row.name, row.kind, row.travel or "", tostring(row.hours),
                row.style, row.restockBaseDuty and "1" or "0", row.category or "",
                row.quantity and tostring(row.quantity) or "" }, "\t")
            if row.fillPacks then lines[index] = lines[index] .. "\t1" end
        end
        return lines
    end

    local reported = {}
    local function decode(lines)
        if #lines > Presets.limit then return nil end
        local rows, names, missing = {}, {}, {}
        for _, line in ipairs(lines) do
            local fields = SC.UIProfile.fields(line)
            if (#fields ~= 8 and #fields ~= 9) or (fields[6] ~= "1" and fields[6] ~= "0")
                or (#fields == 9 and fields[9] ~= "1" and fields[9] ~= "0") then return nil end
            local name = normalizeName(fields[1])
            if name ~= fields[1] or names[name:lower()] then return nil end
            local row = { name = name, kind = fields[2], travel = fields[3] ~= "" and fields[3] or nil,
                hours = tonumber(fields[4]), style = fields[5], restockBaseDuty = fields[6] == "1",
                fillPacks = fields[9] == "1", category = fields[7] ~= "" and fields[7] or nil,
                quantity = fields[8] ~= "" and (tonumber(fields[8]) or fields[8]) or nil }
            local orphan = row.kind == "search" and options.isMissingSearchCategory
                and options.isMissingSearchCategory(row.category)
            if not validSettings(row, orphan) then return nil end
            names[name:lower()] = true
            if orphan then missing[row.category] = true
            else rows[#rows + 1] = row end
        end
        for category in pairs(missing) do
            if not reported[category] then
                reported[category] = true
                print("[LivingFellows/expedition] Dropped preset for missing Search category " .. category)
            end
        end
        table.sort(rows, alphabetize)
        return rows
    end

    local dataset = SC.UIProfile.dataset("expedition-presets", encode, decode)

    function model.list()
        local rows, state = dataset:get()
        return rows or {}, state
    end

    function model.find(name)
        if type(name) ~= "string" then return nil end
        return find(model.list(), name)
    end

    function model.nameValid(name)
        return normalizeName(name) ~= nil
    end

    function model.capture(draft)
        local rule = rules[draft.kind]
        if not rule then return nil end
        local travel
        if rule.trap then travel = draft.trapTravelMode or "straight"
        elseif draft.kind ~= "fuel" then travel = draft.travelMode end
        local row = { kind = draft.kind, travel = travel, hours = draft.hours,
            style = draft.style, restockBaseDuty = draft.restockBaseDuty == true }
        row.fillPacks = draft.kind == "search" and draft.fillPacks == true
            and not (SC.SupplyCategories and SC.SupplyCategories.added[draft.category])
        if draft.kind == "forage" then row.category = draft.forageFocus or "anything"
        elseif rule.category then row.category = draft.category end
        if draft.kind == "wood" then row.quantity = draft.woodQuantity or 12
        elseif draft.kind == "fuel" then row.quantity = draft.fuelQuantity or "full"
        elseif rule.quantity then row.quantity = draft.quantity end
        if not validSettings(row) then return nil end
        return row
    end

    function model.change(action, name, draft, selectedName)
        local current, state = model.list()
        if state ~= "ok" and state ~= "missing" and state ~= "recovered" then return nil, state end
        local selected, index = find(current, selectedName)
        if action ~= "save" and not selected then return nil, "missing-preset" end
        if action == "save" or action == "rename" then
            name = normalizeName(name)
            if not name then return nil, "invalid-name" end
            local duplicate = find(current, name)
            if duplicate and (action == "save" or duplicate ~= selected) then return nil, "duplicate-name" end
        end
        local nextRows = {}
        for i, row in ipairs(current) do nextRows[i] = row end
        if action == "delete" then
            table.remove(nextRows, index)
        elseif action == "rename" then
            local renamed = {}
            for key, value in pairs(selected) do renamed[key] = value end
            renamed.name = name
            nextRows[index] = renamed
        elseif action == "save" or action == "update" then
            if action == "save" and #current >= Presets.limit then return nil, "limit" end
            local captured = draft and model.capture(draft)
            if not captured then return nil, "invalid-settings" end
            captured.name = action == "save" and name or selected.name
            nextRows[action == "save" and (#nextRows + 1) or index] = captured
            name = captured.name
        else
            return nil, "invalid-settings"
        end
        table.sort(nextRows, alphabetize)
        local saved, failure = dataset:save(nextRows)
        if not saved then return nil, failure end
        return true, nil, action ~= "delete" and name or nil
    end

    return model
end

return Presets
