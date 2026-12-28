-- SPDX-License-Identifier: MIT
-- Public validation leaves the existing native and saved Folk shape private.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end

local Definition = { maxAdded = 32 }
local Stable = SC.StableValue
SC.FolkDefinition = Definition

local fields = {
    name = true, identity = true, appearance = true, where = true, firstDay = true,
    moves = true, kit = true, lines = true, menu = true, canRecruit = true,
    skills = true, relationship = true, protect = true, clear = true, route = true,
}
-- skills, relationship, protect, clear, route, identity.background, where.at
-- and moves = "route" need API 1.4.
local api14Fields = { skills = true, relationship = true, protect = true, clear = true, route = true }
local identityFields = { forename = true, surname = true, gender = true, personality = true, background = true }
local relationshipFields = { trust = true, bond = true }
local appearanceFields = { outfit = true, clothes = true }
local clothingFields = { type = true, tint = true, texture = true, baseTexture = true }
local placementFields = { rooms = true, roomContains = true, roadside = true, landmark = true, at = true, radius = true }
local homeFields = { x = true, y = true, z = true }
local routeFields = { points = true, hours = true }
local routePointFields = { x = true, y = true, z = true, wait = true, emote = true, say = true }
local hoursFields = { from = true, to = true }
local choiceFields = { name = true, label = true, available = true, run = true, dialogue = true }
local resultFields = { say = true, stage = true, ask = true, give = true }
local personalities = { brave = true, caring = true, cautious = true, practical = true }

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function reject(path, rule)
    return nil, "folk_definition_invalid", path, rule
end

local function fieldsFit(value, allowed, path)
    if not plain(value) then return reject(path or "definition", "must be a plain table") end
    local invalid
    for key in pairs(value) do
        if type(key) ~= "string" then return reject(path or "definition", "must use string fields") end
        if not allowed[key] and (invalid == nil or key < invalid) then invalid = key end
    end
    if invalid then return reject(path and path .. "." .. invalid or invalid, "is not a supported field") end
    return true
end

-- Historical native lookup tokens and stored story stages keep their old
-- contract. Authored names, lines and labels use one optional text copier.
local function fitsLegacyText(value, limit, printable)
    if type(value) ~= "string" or #value > limit or value:find("%S") == nil then return false end
    local remaining, highSurrogate = limit, false
    for index = 1, #value do
        local unit = string.byte(value, index)
        if highSurrogate then
            if unit < 0xDC00 or unit > 0xDFFF then return false end
            highSurrogate = false
        elseif printable and (unit < 32 or unit >= 127 and unit <= 159
            or unit == 0x2028 or unit == 0x2029) then
            return false
        elseif unit < 0x80 then
            remaining = remaining - 1
        elseif unit < 0x800 then
            remaining = remaining - 2
        elseif unit < 0xD800 or unit > 0xDFFF then
            remaining = remaining - 3
        elseif unit < 0xDC00 then
            remaining, highSurrogate = remaining - 4, true
        else
            return false
        end
        if remaining < 0 then return false end
    end
    return not highSurrogate
end

local function copyList(value, path, limit, minimum, convert)
    if not plain(value) then return reject(path, "must be a dense array") end
    local okay, count, field, rule = Stable.denseArray(value, path, reject, limit, minimum)
    if not okay then return nil, count, field, rule end
    local copy = {}
    for index = 1, count do
        local entry, reason, entryPath, entryRule = convert(value[index], path .. "[" .. index .. "]")
        if entry == nil then return nil, reason, entryPath, entryRule end
        copy[index] = entry
    end
    return copy
end

local function itemType(value, path)
    if type(value) == "string" and #value <= 160 and value:match("^[%w_%-]+%.[%w_%-]+$") then return value end
    return reject(path, "must be an exact item type")
end

local function whole(value, maximum)
    return Stable.isFinite(value) and value >= 0 and value <= maximum and value == math.floor(value)
end

local function copyTint(value, path)
    return copyList(value, path, 3, 3, function(component, componentPath)
        if Stable.isFinite(component) and component >= 0 and component <= 1 then return component end
        return reject(componentPath, "must be a color component from 0 to 1")
    end)
end

local function copyClothing(value, path)
    if type(value) == "string" then return itemType(value, path) end
    local okay, reason, field, rule = fieldsFit(value, clothingFields, path)
    if not okay then return nil, reason, field, rule end
    local kind, itemReason, itemPath, itemRule = itemType(value.type, path .. ".type")
    if not kind then return nil, itemReason, itemPath, itemRule end
    for _, key in ipairs({ "texture", "baseTexture" }) do
        if value[key] ~= nil and not whole(value[key], 2147483647) then
            return reject(path .. "." .. key, "must be a nonnegative whole texture index")
        end
    end
    local tint
    if value.tint ~= nil then
        local color, colorReason, colorPath, colorRule = copyTint(value.tint, path .. ".tint")
        if not color then return nil, colorReason, colorPath, colorRule end
        tint = color
    end
    if tint == nil and value.texture == nil and value.baseTexture == nil then return kind end
    return { type = kind, tint = tint, texture = value.texture, baseTexture = value.baseTexture }
end

Definition.copyClothing = copyClothing
Definition.copyTint = copyTint
Definition.copyItemType = itemType

function Definition.isPersonality(value)
    return personalities[value] == true
end

-- Spawn requests and Folk share these two checks. Each returns the copy, or
-- nil and the path of the first field that fails.

-- Exact native perk IDs mapped to whole levels 0-5, at most 64, sorted by ID.
function Definition.copySkills(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "skills" end
    if not SC.Call and type(require) == "function" then require "SCCall" end
    local perks = type(_G) == "table" and rawget(_G, "Perks") or nil
    local result = {}
    for name, level in pairs(value) do
        if type(name) ~= "string" or #name > 96 or #result >= 64 then return nil, "skills" end
        if not Stable.isFinite(level) or level < 0 or level > 5 or level ~= math.floor(level) then
            return nil, "skills." .. name
        end
        -- The game's lookup is an exact match on the perk ID; anything else
        -- gives MAX.
        local found, perk = SC.Call.static(perks, "FromString", name)
        if not found or not perk or perk == perks.MAX or perk == perks.None then
            return nil, "skills." .. name
        end
        result[#result + 1] = { id = name, level = level }
    end
    table.sort(result, function(a, b) return a.id < b.id end)
    return result
end

-- A starting relationship: trust, bond or both, whole numbers 0-50, set
-- once when the person first appears. Values above 50 stay for the player
-- to earn.
function Definition.copyRelationship(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return nil, "relationship" end
    for name in pairs(value) do
        if not relationshipFields[name] then return nil, "relationship." .. tostring(name) end
    end
    if value.trust == nil and value.bond == nil then return nil, "relationship" end
    for _, field in ipairs({ "trust", "bond" }) do
        local amount = value[field]
        if amount ~= nil and not (Stable.isFinite(amount) and amount >= 0 and amount <= 50
            and amount == math.floor(amount)) then
            return nil, "relationship." .. field
        end
    end
    return { trust = value.trust, bond = value.bond }
end

local function copyAppearance(value)
    local okay, reason, field, rule = fieldsFit(value, appearanceFields, "appearance")
    if not okay then return nil, reason, field, rule end
    if not fitsLegacyText(value.outfit, 160, true) then
        return reject("appearance.outfit", "must be a nonblank native outfit ID up to 160 bytes")
    end
    local result = { outfit = value.outfit, extras = {} }
    if value.clothes == nil then return result end
    local clothing, clothingReason, clothingPath, clothingRule = copyList(value.clothes,
        "appearance.clothes", 8, 0, copyClothing)
    if not clothing then return nil, clothingReason, clothingPath, clothingRule end
    local seen = {}
    for index, entry in ipairs(clothing) do
        local styled = type(entry) == "table"
        local kind = styled and entry.type or entry
        if seen[kind] ~= nil and (seen[kind] or styled) then
            return reject("appearance.clothes[" .. index .. "]", "must not repeat a styled clothing type")
        end
        seen[kind] = styled
        result.extras[index] = kind
        if styled then
            result.styles = result.styles or {}
            result.styles[kind] = entry
        end
    end
    return result
end

local function copyAuthoredText(value, path, maximumBytes, copyText)
    if copyText then
        local text, reason, rule = copyText(value, maximumBytes, path)
        if text ~= nil then return text end
        return nil, reason or "folk_definition_invalid", path, rule
    end
    if Stable.isAddonText(value, maximumBytes) then return value end
    return reject(path, "must be nonblank printable text up to " .. maximumBytes .. " UTF-8 bytes")
end

local function copyIdentity(value, copyText)
    local okay, reason, path, rule = fieldsFit(value, identityFields, "identity")
    if not okay then return nil, reason, path, rule end
    local identity = {}
    local canonicalNames = { forename = "Fellow", surname = "Survivor" }
    for _, key in ipairs({ "forename", "surname" }) do
        local name, nameReason, namePath, nameRule =
            copyAuthoredText(value[key], "identity." .. key, 48, copyText)
        if name == nil then return nil, nameReason, namePath, nameRule end
        if type(name) == "table" then
            identity.nameText = identity.nameText or {}
            identity.nameText[key] = name
            identity[key] = canonicalNames[key]
        else
            identity[key] = name
        end
    end
    if value.gender ~= "female" and value.gender ~= "male" then
        return reject("identity.gender", "must be female or male")
    end
    if value.personality ~= nil and not personalities[value.personality] then
        return reject("identity.personality", "must be brave, caring, cautious or practical")
    end
    -- The ID itself is checked when the Folk binds (SCAddonFolk), where
    -- Living Fellows' backgrounds are loaded. It stays off the saved identity.
    if value.background ~= nil and not fitsLegacyText(value.background, 64, true) then
        return reject("identity.background", "must be a Living Fellows background ID")
    end
    identity.gender = value.gender
    return identity
end

local function wholeBetween(value, lower, upper)
    return Stable.isFinite(value) and value >= lower and value <= upper and value == math.floor(value)
end

-- API 1.4 placed Folk: a fixed home square and how far the Folk's home
-- reaches (where they may appear, and how far they chase).
local function copyHome(where, moves, api14)
    if not api14 then return reject("where.at", "needs API 1.4") end
    if moves ~= "post" and moves ~= "pace" and moves ~= "route" then
        return reject("where.at", "takes the post, pace or route movement style")
    end
    local at = where.at
    local okay, reason, path, rule = fieldsFit(at, homeFields, "where.at")
    if not okay then return nil, reason, path, rule end
    for _, key in ipairs({ "x", "y" }) do
        if not wholeBetween(at[key], -1000000, 1000000) then
            return reject("where.at." .. key, "must be a whole map coordinate")
        end
    end
    if not wholeBetween(at.z, -32, 31) then return reject("where.at.z", "must be a whole map level from -32 to 31") end
    local radius = where.radius
    if radius == nil then radius = 20 end
    if not wholeBetween(radius, 1, 30) then
        return reject("where.radius", "must be a whole number of squares from 1 to 30")
    end
    return { at = { x = at.x, y = at.y, z = at.z }, radius = radius }
end

local function copyPlacement(where, moves, api14)
    local okay, reason, path, rule = fieldsFit(where, placementFields, "where")
    if not okay then return nil, reason, path, rule end
    local shape, detail
    for key, entry in pairs(where) do
        if key ~= "radius" then
            if shape then return reject("where", "must specify exactly one placement selector") end
            shape, detail = key, entry
        end
    end
    if not shape then return reject("where", "must specify exactly one placement selector") end
    if shape == "at" then return copyHome(where, moves, api14) end
    if moves == "route" then return reject("moves", "route needs where.at") end
    if where.radius ~= nil then return reject("where.radius", "needs where.at") end
    if moves == "landmark" or moves == "roadside" then
        if shape == moves and detail == true then return { [shape] = true } end
        return reject("where." .. shape, "must match the movement style and be true")
    end
    if shape ~= "rooms" and shape ~= "roomContains" then
        return reject("where." .. shape, "post and pace require rooms or roomContains")
    end
    local rooms, roomReason, roomPath, roomRule = copyList(detail, "where." .. shape, 16, 1, function(value, field)
        if fitsLegacyText(value, 160, true) then return value:lower() end
        return reject(field, "must be nonblank room text up to 160 UTF-8 bytes")
    end)
    if not rooms then return nil, roomReason, roomPath, roomRule end
    return { [shape] = rooms }
end

local function copyHours(value)
    local okay, reason, path, rule = fieldsFit(value, hoursFields, "route.hours")
    if not okay then return nil, reason, path, rule end
    for _, key in ipairs({ "from", "to" }) do
        if not wholeBetween(value[key], 0, 23) then
            return reject("route.hours." .. key, "must be a whole game hour from 0 to 23")
        end
    end
    if value.from == value.to then return reject("route.hours", "from and to must differ") end
    return { from = value.from, to = value.to }
end

-- API 1.4 route style: a fixed round of 2 to 16 points inside the home's
-- radius, each with an optional wait, emote and line (user, 2026-12-24). The
-- emote name is checked against the game's emotes when the add-on binds.
local function copyRoute(value, home, copyText)
    local okay, reason, path, rule = fieldsFit(value, routeFields, "route")
    if not okay then return nil, reason, path, rule end
    local points, pointsReason, pointsPath, pointsRule = copyList(value.points, "route.points", 16, 2,
        function(point, field)
            local fits, why, at, what = fieldsFit(point, routePointFields, field)
            if not fits then return nil, why, at, what end
            for _, key in ipairs({ "x", "y" }) do
                if not wholeBetween(point[key], -1000000, 1000000) then
                    return reject(field .. "." .. key, "must be a whole map coordinate")
                end
            end
            if not wholeBetween(point.z, -32, 31) then
                return reject(field .. ".z", "must be a whole map level from -32 to 31")
            end
            local dx, dy = point.x - home.x, point.y - home.y
            if dx * dx + dy * dy > home.radius * home.radius then
                return reject(field, "must be within where.radius of where.at")
            end
            if point.wait ~= nil and not (Stable.isFinite(point.wait) and point.wait >= 0 and point.wait <= 600) then
                return reject(field .. ".wait", "must be a number of seconds from 0 to 600")
            end
            if point.emote ~= nil and not (type(point.emote) == "string" and point.emote:match("^%a+$")
                and #point.emote <= 32) then
                return reject(field .. ".emote", "must be one of the game's emote names")
            end
            local say
            if point.say ~= nil then
                local sayReason, sayPath, sayRule
                say, sayReason, sayPath, sayRule = copyAuthoredText(point.say, field .. ".say", 189, copyText)
                if not say then return nil, sayReason, sayPath, sayRule end
            end
            return { x = point.x, y = point.y, z = point.z, wait = point.wait or 0, emote = point.emote, say = say }
        end)
    if not points then return nil, pointsReason, pointsPath, pointsRule end
    local hours
    if value.hours ~= nil then
        local hoursReason, hoursPath, hoursRule
        hours, hoursReason, hoursPath, hoursRule = copyHours(value.hours)
        if not hours then return nil, hoursReason, hoursPath, hoursRule end
    end
    return { points = points, hours = hours }
end

function Definition.noteName(value)
    if not plain(value) or not Stable.isAddonName(value.note) then return nil end
    for key in pairs(value) do
        if key ~= "note" then return nil end
    end
    return value.note
end

local function copyKit(value, api14)
    if value == nil then return {} end
    local seen = {}
    return copyList(value, "kit", 8, 0, function(entry, path)
        local note = api14 and Definition.noteName(entry)
        if note then
            local key = ":" .. note
            if seen[key] then return reject(path, "must not repeat a note") end
            seen[key] = true
            return { note = note }
        end
        local kind, reason, itemPath, rule = itemType(entry, path)
        if not kind then return nil, reason, itemPath, rule end
        if seen[kind] then return reject(path, "must not repeat an item type") end
        seen[kind] = true
        return kind
    end)
end

local function copyLines(value, copyText)
    if value == nil then return {} end
    if not plain(value) then return reject("lines", "must be a plain beat table") end
    local copy, beats = {}, {}
    for beat in pairs(value) do
        if not Stable.isAddonName(beat) then return reject("lines", "must use valid beat names") end
        beats[#beats + 1] = beat
    end
    if #beats > 16 then return reject("lines", "cannot exceed 16 beats") end
    table.sort(beats)
    for _, beat in ipairs(beats) do
        local lines, reason, path, rule = copyList(value[beat], "lines." .. beat, 4, 1, function(line, field)
            return copyAuthoredText(line, field, 189, copyText)
        end)
        if not lines then return nil, reason, path, rule end
        copy[beat] = lines
    end
    return copy
end

-- options.dialogue: the add-on is on API 1.4, so a choice may open one of
-- its conversations instead of running code.
local function copyMenu(value, copyText, options)
    if value == nil then return {} end
    local seen = {}
    return copyList(value, "menu", 8, 0, function(choice, path)
        local okay, reason, field, rule = fieldsFit(choice, choiceFields, path)
        if not okay then return nil, reason, field, rule end
        if not Stable.isAddonName(choice.name) then return reject(path .. ".name", "must be a valid name") end
        if seen[choice.name] then return reject(path .. ".name", "must be unique in the menu") end
        local label, labelReason, labelPath, labelRule =
            copyAuthoredText(choice.label, path .. ".label", 48, copyText)
        if not label then return nil, labelReason, labelPath, labelRule end
        if choice.available ~= nil and type(choice.available) ~= "function" then
            return reject(path .. ".available", "must be a function")
        end
        if choice.dialogue ~= nil then
            if not (options and options.dialogue) then return reject(path .. ".dialogue", "needs API 1.4") end
            if not Stable.isAddonName(choice.dialogue) then
                return reject(path .. ".dialogue", "must name one of the add-on's conversations")
            end
            if choice.run ~= nil then return reject(path, "must have either run or dialogue") end
        elseif type(choice.run) ~= "function" then
            return reject(path .. ".run", "must be a function")
        end
        seen[choice.name] = true
        return { id = choice.name, label = label, enabled = choice.available, choose = choice.run,
            dialogue = choice.dialogue }
    end)
end

function Definition.copy(value, owner, copyText, options)
    local okay, reason, path, rule = fieldsFit(value, fields)
    if not okay then return nil, reason, path, rule end
    if not Stable.isAddonName(value.name) then return reject("name", "must be a valid name") end
    if value.firstDay ~= nil and not whole(value.firstDay, math.huge) then
        return reject("firstDay", "must be a nonnegative whole world day")
    end
    local api14 = options and options.api14 == true
    local moves = value.moves
    if not (moves == "route" and api14)
        and moves ~= "post" and moves ~= "pace" and moves ~= "roadside" and moves ~= "landmark" then
        return reject("moves", api14 and "must be post, pace, route, roadside or landmark"
            or "must be post, pace, roadside or landmark")
    end
    if value.canRecruit ~= nil and type(value.canRecruit) ~= "function" then
        return reject("canRecruit", "must be a function")
    end
    for field in pairs(api14Fields) do
        if value[field] ~= nil and not api14 then return reject(field, "needs API 1.4") end
    end
    if plain(value.identity) and value.identity.background ~= nil and not api14 then
        return reject("identity.background", "needs API 1.4")
    end
    local identity, identityReason, identityPath, identityRule = copyIdentity(value.identity, copyText)
    if not identity then return nil, identityReason, identityPath, identityRule end
    local skills, relationship, failedPath
    if value.skills ~= nil then
        skills, failedPath = Definition.copySkills(value.skills)
        if not skills then
            return reject(failedPath, "must map exact native perk IDs to whole levels from 0 to 5, at most 64")
        end
    end
    if value.relationship ~= nil then
        relationship, failedPath = Definition.copyRelationship(value.relationship)
        if not relationship then
            return reject(failedPath, "must give trust, bond or both as whole numbers from 0 to 50")
        end
    end
    local appearance, appearanceReason, appearancePath, appearanceRule = copyAppearance(value.appearance)
    if not appearance then return nil, appearanceReason, appearancePath, appearanceRule end
    local where, whereReason, wherePath, whereRule = copyPlacement(value.where, moves, api14)
    if not where then return nil, whereReason, wherePath, whereRule end
    local placed
    if where.at then
        placed = { x = where.at.x, y = where.at.y, z = where.at.z, radius = where.radius }
    end
    if value.protect ~= nil then
        if not placed then return reject("protect", "needs where.at") end
        if value.protect ~= "room" and value.protect ~= "building" then
            return reject("protect", "must be room or building")
        end
        placed.protect = value.protect
    end
    if value.clear ~= nil then
        if not placed then return reject("clear", "needs where.at") end
        if not Stable.isFinite(value.clear) or value.clear < 1 or value.clear > 30 then
            return reject("clear", "must be a number of meters from 1 to 30")
        end
        placed.clear = value.clear
    end
    local route
    if value.route ~= nil and moves ~= "route" then return reject("route", "needs moves = \"route\"") end
    if moves == "route" then
        if value.route == nil then return reject("route", "is needed with moves = \"route\"") end
        local routeReason, routePath, routeRule
        route, routeReason, routePath, routeRule = copyRoute(value.route, placed, copyText)
        if not route then return nil, routeReason, routePath, routeRule end
    end
    local kit, kitReason, kitPath, kitRule = copyKit(value.kit, api14)
    if not kit then return nil, kitReason, kitPath, kitRule end
    local lines, linesReason, linesPath, linesRule = copyLines(value.lines, copyText)
    if not lines then return nil, linesReason, linesPath, linesRule end
    local menu, menuReason, menuPath, menuRule = copyMenu(value.menu, copyText, options)
    if not menu then return nil, menuReason, menuPath, menuRule end

    identity.outfit, identity.extras = appearance.outfit, appearance.extras
    return {
        id = owner .. ":" .. value.name,
        name = value.name, identity = identity, clothingStyles = appearance.styles,
        where = where, firstDay = value.firstDay, moves = moves, kit = kit,
        voice = value.identity.personality or "practical", lines = lines, menu = menu,
        canRecruit = value.canRecruit,
        background = value.identity.background, skills = skills, relationship = relationship,
        placed = placed, route = route,
    }
end

function Definition.choiceResult(value, lines, resolveNote)
    if value == nil then return nil end
    if not fieldsFit(value, resultFields) then return nil, "folk_choice_invalid" end
    local say, stage = value.say, value.stage
    if say ~= nil and (not Stable.isAddonName(say) or not lines or not lines[say]) then return nil, "folk_choice_invalid" end
    if stage ~= nil and not fitsLegacyText(stage, 64, false) then return nil, "folk_choice_invalid" end
    local ask, give
    if value.ask ~= nil then
        local _, path
        ask, _, path = copyList(value.ask, "ask", 8, 0, itemType)
        if not ask then return nil, "folk_choice_invalid", resolveNote and path or nil end
    end
    if value.give ~= nil then
        local function outgoing(entry, at)
            local name = resolveNote and Definition.noteName(entry)
            if not name then return itemType(entry, at) end
            local key = resolveNote(name)
            if key then return key end
            return reject(at, "must name a ready note from this add-on")
        end
        local _, path
        give, _, path = copyList(value.give, "give", 8, 0, outgoing)
        if not give then return nil, "folk_choice_invalid", resolveNote and path or nil end
    end
    return { say = say, stage = stage, ask = ask, give = give }
end

return Definition
