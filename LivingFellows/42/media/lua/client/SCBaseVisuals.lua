-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.BaseVisuals = SC.BaseVisuals or {}

local Visuals = SC.BaseVisuals
local installed = false
local enabled = false
local focusKind = nil
local focusId = nil
local flashGroupId = nil
local flashUntil = 0
local refreshDue = 0
local cachedZ = nil
local cachedZones = {}
local cachedStorages = {}
local cachedConstruction = {}
local constructionRefreshDue = 0
local externalReconcileDue = 0
local highlightedObjects = {}
local lastReportAt = {}
local nameOverlayClass
local nameOverlays = {}
local overlayCheckDue = 0

local REFRESH_MILLIS = 400
local VIEW_DISTANCE = 48
local COMPANION_NAME_COLOR = { r = 0.84, g = 0.92, b = 1.00 }

local ZONE_COLORS = {
    area = { r = 0.92, g = 0.92, b = 0.86 },
    work = { r = 0.96, g = 0.48, b = 0.08 },
    rest = { r = 0.20, g = 0.52, b = 1.00 },
    social = { r = 0.18, g = 0.82, b = 0.32 },
    guard = { r = 0.94, g = 0.12, b = 0.10 },
    rally = { r = 1.00, g = 0.82, b = 0.08 },
    quarantine = { r = 0.70, g = 0.22, b = 0.92 },
    lumber = { r = 0.36, g = 0.72, b = 0.20 },
    log_yard = { r = 0.58, g = 0.39, b = 0.16 },
    sorting_floor = { r = 0.98, g = 0.68, b = 0.18 },
    trash_pile = { r = 0.60, g = 0.58, b = 0.52 },
    farm = { r = 0.48, g = 0.88, b = 0.16 },
    fishing = { r = 0.12, g = 0.70, b = 0.92 },
    trap_site = { r = 0.75, g = 0.54, b = 0.32 },
    burial = { r = 0.62, g = 0.66, b = 0.78 },
    pyre = { r = 1.00, g = 0.42, b = 0.10 },
    parking = { r = 0.48, g = 0.66, b = 0.75 },
}

local STORAGE_COLORS = {
    milk = { r = 0.92, g = 0.95, b = 0.80 },
    manure = { r = 0.58, g = 0.40, b = 0.21 },
    food = { r = 0.25, g = 0.86, b = 0.25 },
    fresh_food = { r = 0.12, g = 0.80, b = 0.62 },
    preservation_supplies = { r = 0.78, g = 0.63, b = 0.40 },
    preserved_reserve = { r = 0.96, g = 0.48, b = 0.53 },
    water = { r = 0.12, g = 0.72, b = 1.00 },
    medical = { r = 1.00, g = 0.20, b = 0.20 },
    tools = { r = 0.96, g = 0.78, b = 0.15 },
    construction = { r = 1.00, g = 0.48, b = 0.08 },
    crafting = { r = 0.76, g = 0.56, b = 0.28 },
    literature = { r = 0.42, g = 0.62, b = 1.00 },
    weapons = { r = 0.92, g = 0.08, b = 0.08 },
    ammunition = { r = 0.80, g = 0.32, b = 0.10 },
    clothing = { r = 0.70, g = 0.48, b = 0.90 },
    valuables = { r = 0.98, g = 0.75, b = 0.18 },
    general = { r = 0.90, g = 0.90, b = 0.84 },
    output = { r = 0.96, g = 0.30, b = 0.78 },
    memorial = { r = 0.62, g = 0.66, b = 0.78 },
    farming = { r = 0.44, g = 0.82, b = 0.18 },
}

local function now()
    local utility = SC.GameplayUtil
    if utility and type(utility.nowMs) == "function" then return utility.nowMs() end
    return math.floor(os.clock() * 1000)
end

local function player()
    if type(getSpecificPlayer) == "function" then
        local ok, value = pcall(getSpecificPlayer, 0)
        if ok and value then return value end
    end
    if type(getPlayer) == "function" then
        local ok, value = pcall(getPlayer)
        if ok then return value end
    end
    return nil
end

local function splitScreenActive()
    if type(getSpecificPlayer) ~= "function" then return false end
    local ok, secondPlayer = pcall(getSpecificPlayer, 1)
    return ok and secondPlayer ~= nil
end

local function numberMethod(object, methodName)
    local method = object and object[methodName] or nil
    if type(method) ~= "function" then return nil end
    local ok, result = pcall(method, object)
    local value = ok and tonumber(result) or nil
    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        if not ok and SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(methodName, result)
        end
        return nil
    end
    return value
end

local function safeMethod(object, methodName, ...)
    local method = object and object[methodName] or nil
    if type(method) ~= "function" then return nil, false end
    local ok, value = pcall(method, object, ...)
    if not ok then
        if SC.Call and type(SC.Call.logEngineFailure) == "function" then
            SC.Call.logEngineFailure(methodName, value)
        end
        return nil, false
    end
    return value, true
end

local function playerPosition(subject)
    local x = numberMethod(subject, "getX")
    local y = numberMethod(subject, "getY")
    local z = numberMethod(subject, "getZ")
    if x == nil or y == nil or z == nil then return nil, nil, nil end
    return x, y, math.floor(z), z
end

local function colorFor(colors, key)
    return colors[key] or { r = 0.92, g = 0.92, b = 0.86 }
end

local function humanize(value)
    local text = tostring(value or "")
    text = string.gsub(text, "_", " ")
    text = string.gsub(text, "^%l", string.upper)
    return text
end

local function translated(key, fallback)
    if type(getTextOrNull) == "function" then
        local ok, value = pcall(getTextOrNull, key)
        if ok and type(value) == "string" and value ~= "" then return value end
    end
    if type(getText) == "function" then
        local ok, value = pcall(getText, key)
        if ok and type(value) == "string" and value ~= "" and value ~= key then return value end
    end
    return fallback or key
end

local function nearPlayer(row, px, py, pz)
    if type(row) ~= "table" or tonumber(row.z) ~= pz then return false end
    local x1 = tonumber(row.x1) or tonumber(row.x)
    local y1 = tonumber(row.y1) or tonumber(row.y)
    local x2 = tonumber(row.x2) or x1
    local y2 = tonumber(row.y2) or y1
    if x1 == nil or y1 == nil then return false end
    local nearestX = math.max(math.min(px, math.max(x1, x2)), math.min(x1, x2))
    local nearestY = math.max(math.min(py, math.max(y1, y2)), math.min(y1, y2))
    local dx, dy = nearestX - px, nearestY - py
    return dx * dx + dy * dy <= VIEW_DISTANCE * VIEW_DISTANCE
end

local function clearObject(object)
    if not object then return end
    local method = object.setOutlineHighlight
    if type(method) == "function" then pcall(method, object, 0, false) end
end

local function clearHighlights()
    for _, object in ipairs(highlightedObjects) do clearObject(object) end
    highlightedObjects = {}
end

local function resolveStorage(record)
    if not SC.BaseLife or type(SC.BaseLife.resolveObject) ~= "function" then return nil end
    local ok, object = pcall(SC.BaseLife.resolveObject, record)
    return ok and object or nil
end

local function refreshCache(force)
    local subject = player()
    local px, py, pz = playerPosition(subject)
    if not subject or px == nil then
        clearHighlights()
        cachedZones, cachedStorages, cachedZ = {}, {}, nil
        return false
    end
    local current = now()
    if force ~= true and current < refreshDue and cachedZ == pz then return true end
    refreshDue, cachedZ = current + REFRESH_MILLIS, pz
    cachedZones, cachedStorages = {}, {}
    if not SC.BaseLife then clearHighlights() return false end
    local source = type(SC.BaseLife.visualRows) == "function"
        and SC.BaseLife.visualRows or SC.BaseLife.summary
    if type(source) ~= "function" then clearHighlights() return false end
    local ok, summary = pcall(source)
    if not ok or type(summary) ~= "table" or summary.configured ~= true then
        clearHighlights()
        return false
    end
    for _, zone in ipairs(type(summary.zoneRows) == "table" and summary.zoneRows or {}) do
        if nearPlayer(zone, px, py, pz) then
            cachedZones[#cachedZones + 1] = zone
        end
    end
    for _, site in ipairs(summary.trapSiteRows or {}) do
        if nearPlayer(site, px, py, pz) then cachedZones[#cachedZones + 1] = site end
    end
    local nextHighlights = {}
    local retained = {}
    for _, storage in ipairs(type(summary.storageRows) == "table" and summary.storageRows or {}) do
        if nearPlayer(storage, px, py, pz) then
            local object = resolveStorage(storage)
            if object then
                cachedStorages[#cachedStorages + 1] = { record = storage, object = object }
                if not retained[object] then
                    nextHighlights[#nextHighlights + 1] = object
                    retained[object] = true
                end
            end
        end
    end
    -- Clearing and immediately re-enabling the same outline every cache
    -- refresh makes storage flash, especially when UI and world ticks interleave.
    for _, object in ipairs(highlightedObjects) do
        if not retained[object] then clearObject(object) end
    end
    highlightedObjects = nextHighlights
    return true
end

local function refreshConstruction(force)
    local subject = player()
    local px, py, pz = playerPosition(subject)
    if px == nil or not SC.BaseLife
        or type(SC.BaseLife.visualRows) ~= "function" then
        cachedConstruction = {}
        return false
    end
    local current = now()
    if force ~= true and current < constructionRefreshDue then return true end
    constructionRefreshDue = current + REFRESH_MILLIS
    cachedConstruction = {}
    local okay, summary = pcall(SC.BaseLife.visualRows)
    if not okay or type(summary) ~= "table" or summary.configured ~= true
        or summary.blueprints == false then return false end
    local cell = type(getCell) == "function" and getCell() or nil
    for _, row in ipairs(type(summary.constructionRows) == "table"
        and summary.constructionRows or {}) do
        if nearPlayer(row, px, py, pz) and cell
            and safeMethod(cell, "getGridSquare", row.x, row.y, row.z) then
            cachedConstruction[#cachedConstruction + 1] = row
        end
    end
    return true
end

local function bounds(row)
    local x1, y1 = tonumber(row.x1), tonumber(row.y1)
    local x2, y2 = tonumber(row.x2), tonumber(row.y2)
    if x1 == nil or y1 == nil or x2 == nil or y2 == nil then return nil end
    local minimumX, maximumX = math.min(x1, x2), math.max(x1, x2) + 1
    local minimumY, maximumY = math.min(y1, y2), math.max(y1, y2) + 1
    return minimumX, minimumY, maximumX, maximumY
end

-- Build 42 declares renderIsoLine's thickness as an int.
local function renderRectangle(row, color, thickness, alpha, split)
    -- renderIsoLine uses the current camera, not an explicit player index.
    -- OnRenderTick can run after the second viewport became current.
    if split then return true end
    if type(renderIsoLine) ~= "function" then return false end
    local x1, y1, x2, y2 = bounds(row)
    local z = tonumber(row.z)
    if not x1 or z == nil then return false end
    thickness = math.max(1, math.floor((tonumber(thickness) or 1) + 0.5))
    renderIsoLine(x1, y1, z, x2, y1, z, thickness, color.r, color.g, color.b, alpha)
    renderIsoLine(x2, y1, z, x2, y2, z, thickness, color.r, color.g, color.b, alpha)
    renderIsoLine(x2, y2, z, x1, y2, z, thickness, color.r, color.g, color.b, alpha)
    renderIsoLine(x1, y2, z, x1, y1, z, thickness, color.r, color.g, color.b, alpha)
    return true
end

-- The camp area covers every other zone, so it gets only a faint tint.
local AREA_FILL_ALPHA = 0.07
local ZONE_FILL_ALPHA = 0.20
local FOCUS_FILL_ALPHA = 0.36
local STORAGE_FILL_ALPHA = 0.45
local DRAFT_FILL_ALPHA = 0.16

-- Build 42 retains area highlights until UIManager's next UI redraw timestamp.
-- Submit them only from OnPreUIDraw: adding them on each world render stacks
-- duplicate tints when the UI redraws less often than the world.
local function fillArea(row, color, alpha)
    local x1, y1, x2, y2 = bounds(row)
    local z = tonumber(row.z)
    if not x1 or z == nil then return false end
    x1, y1 = math.floor(x1), math.floor(y1)
    x2, y2, z = math.floor(x2), math.floor(y2), math.floor(z)
    if type(addAreaHighlightForPlayer) == "function" then
        addAreaHighlightForPlayer(0, x1, y1, x2, y2, z, color.r, color.g, color.b, alpha)
        return true
    end
    if not splitScreenActive() and type(addAreaHighlight) == "function" then
        addAreaHighlight(x1, y1, x2, y2, z, color.r, color.g, color.b, alpha)
        return true
    end
    return false
end

local function areaHighlightsAvailable(split)
    return type(addAreaHighlightForPlayer) == "function"
        or (not split and type(addAreaHighlight) == "function")
end

local function constructionColor(row)
    return row.state == "blocked" and { r = 1.00, g = 0.68, b = 0.12 }
        or (row.state == "active" or row.state == "manual")
            and { r = 0.10, g = 0.94, b = 0.95 }
        or { r = 0.24, g = 0.70, b = 1.00 }
end

local function fillConstructionGuide(row, color, alpha, split)
    local x, y, z = tonumber(row.x), tonumber(row.y), tonumber(row.z)
    if not x or not y or not z then return false end
    local tile = { x1 = x, y1 = y, x2 = x, y2 = y, z = z }
    if row.kind == "floor" then
        return fillArea(tile, color, math.max(0.28, alpha * 0.7))
    elseif split or type(renderIsoLine) ~= "function" then
        return fillArea(tile, color, math.max(0.24, alpha * 0.5))
    end
    return true
end

-- Build recipe ghost sprites do not always survive outside the placement
-- cursor. Keep a world-space guide for each queued segment so the plan stays
-- visible until the job is built or cancelled, even if its sprite is absent.
local function renderConstructionGuide(row, color, alpha, split)
    local x, y, z = tonumber(row.x), tonumber(row.y), tonumber(row.z)
    if not x or not y or not z then return false end
    local tile = { x1 = x, y1 = y, x2 = x, y2 = y, z = z }
    if row.kind == "floor" then
        return renderRectangle(tile, color, 3, math.max(0.85, alpha), split)
            or areaHighlightsAvailable(split)
    end
    if split or type(renderIsoLine) ~= "function" then
        return areaHighlightsAvailable(split)
    end
    local face = tonumber(row.face) or 1
    local x1, y1, x2, y2 = x, y, x, y + 1
    if face == 2 then
        x2, y2 = x + 1, y
    elseif face == 3 then
        x1, x2, y2 = x + 1, x + 1, y + 1
    elseif face == 4 then
        y1, x2, y2 = y + 1, x + 1, y + 1
    end
    local strength = math.max(0.85, alpha)
    renderIsoLine(x1, y1, z, x2, y2, z, 4,
        color.r, color.g, color.b, strength)
    -- The upright outline identifies a wall rather than another floor tile.
    pcall(renderIsoLine, x1, y1, z + 1, x2, y2, z + 1, 2,
        color.r, color.g, color.b, strength)
    pcall(renderIsoLine, x1, y1, z, x1, y1, z + 1, 2,
        color.r, color.g, color.b, strength)
    pcall(renderIsoLine, x2, y2, z, x2, y2, z + 1, 2,
        color.r, color.g, color.b, strength)
    return true
end

local function storageTile(record)
    local x, y, z = tonumber(record.x), tonumber(record.y), tonumber(record.z)
    if x == nil or y == nil or z == nil then return nil end
    return { x1 = x, y1 = y, x2 = x, y2 = y, z = z }
end

local function applyStorageHighlight(entry)
    local record, object = entry.record, entry.object
    local color = colorFor(STORAGE_COLORS, record.category)
    if focusKind == "storage" and focusId == record.id then
        color = { r = 1.00, g = 1.00, b = 1.00 }
    end
    local method = object.setOutlineHighlight
    if type(method) == "function" then method(object, 0, true) end
    method = object.setOutlineHighlightCol
    if type(method) == "function" then method(object, 0, color.r, color.g, color.b, 1.00) end
end

local function screenToWorld(x, y, z)
    if type(ISCoordConversion) == "table"
        and type(ISCoordConversion.ToWorld) == "function" then
        return ISCoordConversion.ToWorld(x, y, z)
    end
    if type(IsoUtils) == "table" and type(IsoUtils.XToIso) == "function"
        and type(IsoUtils.YToIso) == "function" then
        return IsoUtils.XToIso(x, y, z), IsoUtils.YToIso(x, y, z)
    end
    return nil, nil
end

local function draftEndpoint(draft)
    if type(draft) ~= "table" or type(draft.first) ~= "table" then
        return nil
    end
    if type(draft.lockedEndpoint) == "table"
        and tonumber(draft.lockedEndpoint.x) ~= nil
        and tonumber(draft.lockedEndpoint.y) ~= nil
        and tonumber(draft.lockedEndpoint.z) == tonumber(draft.first.z) then
        return {
            x = math.floor(tonumber(draft.lockedEndpoint.x)),
            y = math.floor(tonumber(draft.lockedEndpoint.y)),
            z = math.floor(tonumber(draft.lockedEndpoint.z)),
        }
    end
    if (type(getMouseXScaled) ~= "function" and type(getMouseX) ~= "function")
        or (type(getMouseYScaled) ~= "function" and type(getMouseY) ~= "function") then
        return nil
    end
    local mouseX = type(getMouseXScaled) == "function" and getMouseXScaled() or getMouseX()
    local mouseY = type(getMouseYScaled) == "function" and getMouseYScaled() or getMouseY()
    local ok, x, y = pcall(screenToWorld, mouseX, mouseY, draft.first.z)
    if not ok or tonumber(x) == nil or tonumber(y) == nil then return nil end
    return { x = math.floor(x), y = math.floor(y), z = draft.first.z }
end

local function draftIsValid(draft, endpoint)
    if draft.kind == "area" then return true end
    if not SC.BaseLife or type(SC.BaseLife.zoneInsideAreaUnion) ~= "function" then return false end
    local x1, x2 = math.min(draft.first.x, endpoint.x), math.max(draft.first.x, endpoint.x)
    local y1, y2 = math.min(draft.first.y, endpoint.y), math.max(draft.first.y, endpoint.y)
    if draft.kind == "parking" then
        if type(SC.BaseLife.parkingZoneValid) ~= "function" then return false end
        local ok, valid = pcall(SC.BaseLife.parkingZoneValid, {
            x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = endpoint.z,
        })
        return ok and valid == true
    end
    local ok, inside = pcall(SC.BaseLife.zoneInsideAreaUnion, {
        x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = endpoint.z,
    })
    return ok and inside == true
end

local function currentDraft()
    if not SC.BaseLife or type(SC.BaseLife.zoneDraft) ~= "function" then return nil end
    local ok, draft = pcall(SC.BaseLife.zoneDraft)
    return ok and draft or nil
end

local reportFailure

local function draftPreview(draft)
    if type(draft) ~= "table" or type(draft.first) ~= "table" then return nil end
    local _, _, pz = playerPosition(player())
    if pz ~= tonumber(draft.first.z) then return nil end
    local endpoint = draftEndpoint(draft)
    if not endpoint then return nil end
    local preview = { x1 = draft.first.x, y1 = draft.first.y,
        x2 = endpoint.x, y2 = endpoint.y, z = endpoint.z }
    local color = draftIsValid(draft, endpoint) and colorFor(ZONE_COLORS, draft.kind)
        or { r = 1.00, g = 0.08, b = 0.04 }
    return preview, color, endpoint
end

local function zoneFocused(zone)
    return (focusKind == "zone" and focusId == zone.id)
        or (flashGroupId == zone.roomGroupId and now() < flashUntil)
end

function Visuals.renderWorld()
    local split = splitScreenActive()
    local draft = currentDraft()
    refreshConstruction(false)
    if SC.ConstructionPlanner then
        for _, row in ipairs(cachedConstruction) do
            local color = constructionColor(row)
            local alpha = enabled and 0.58 or 0.35
            if split then
                -- Ghost sprites render in both world views. During split screen,
                -- keep each plan visible as a player-zero tile guide instead.
                local guideOkay, guideRendered = pcall(
                    renderConstructionGuide, row, color, alpha, true)
                if not guideOkay or guideRendered ~= true then
                    reportFailure("base-visuals-build-guide",
                        guideOkay and tostring(row.id) .. ": guide unavailable"
                            or guideRendered)
                end
            elseif SC.CampJobs.definition(row.type).constructionKind == "barricade" then
                local okay, rendered = pcall(
                    SC.ConstructionPlanner.renderBarricadeGhost, row, color, alpha)
                if not okay or rendered ~= true then
                    reportFailure("base-visuals-barricade",
                        okay and tostring(row.id) .. ": sprite unavailable" or rendered)
                end
            else
                local stages = type(row.stages) == "table" and row.stages or {}
                local recipe = stages[#stages] or row.recipeId
                local okay, rendered = pcall(
                    SC.ConstructionPlanner.renderBuildGhost, recipe, row.face,
                    row.x, row.y, row.z, color, alpha)
                local guideOkay, guideRendered = pcall(
                    renderConstructionGuide, row, color, alpha, split)
                if not okay then
                    reportFailure("base-visuals-build", rendered)
                end
                if not guideOkay or guideRendered ~= true then
                    reportFailure("base-visuals-build-guide",
                        guideOkay and tostring(row.id) .. ": guide unavailable"
                            or guideRendered)
                end
            end
        end
    end
    if enabled then
        refreshCache(false)
        for _, zone in ipairs(cachedZones) do
            local focused = zoneFocused(zone)
            local color = colorFor(ZONE_COLORS, zone.kind)
            renderRectangle(zone, color, focused and 4 or 2,
                focused and 0.98 or 0.80, split)
        end
        for _, entry in ipairs(cachedStorages) do
            pcall(applyStorageHighlight, entry)
        end
    end
    if not enabled and flashGroupId and now() < flashUntil then
        refreshCache(false)
        for _, zone in ipairs(cachedZones) do
            if zone.roomGroupId == flashGroupId then
                local color = colorFor(ZONE_COLORS, zone.kind)
                renderRectangle(zone, color, 4, 0.98, split)
            end
        end
    elseif flashGroupId and now() >= flashUntil then
        flashGroupId = nil
    end
    local preview, color, endpoint = draftPreview(draft)
    if preview then
        renderRectangle(preview, color, 3, 0.92, split)
        if not split and type(renderIsoCircle) == "function" then
            renderIsoCircle(draft.first.x + 0.5, draft.first.y + 0.5,
                draft.first.z, 0.24, 12, 2, color.r, color.g, color.b, 0.95)
            renderIsoCircle(endpoint.x + 0.5, endpoint.y + 0.5,
                endpoint.z, 0.24, 12, 2, color.r, color.g, color.b, 0.95)
        end
    end
    return true
end

function Visuals.renderAreaHighlights()
    local split = splitScreenActive()
    refreshConstruction(false)
    if SC.ConstructionPlanner then
        for _, row in ipairs(cachedConstruction) do
            if split or SC.CampJobs.definition(row.type).constructionKind ~= "barricade" then
                local okay, rendered = pcall(fillConstructionGuide,
                    row, constructionColor(row), enabled and 0.58 or 0.35, split)
                if not okay or rendered ~= true then
                    reportFailure("base-visuals-build-guide",
                        okay and tostring(row.id) .. ": tint unavailable" or rendered)
                end
            end
        end
    end
    if enabled then
        refreshCache(false)
        for _, zone in ipairs(cachedZones) do
            fillArea(zone, colorFor(ZONE_COLORS, zone.kind),
                zoneFocused(zone) and FOCUS_FILL_ALPHA
                    or (zone.kind == "area" and AREA_FILL_ALPHA or ZONE_FILL_ALPHA))
        end
        for _, entry in ipairs(cachedStorages) do
            local tile = storageTile(entry.record)
            if tile then
                local focused = focusKind == "storage" and focusId == entry.record.id
                fillArea(tile, focused and { r = 1.00, g = 1.00, b = 1.00 }
                    or colorFor(STORAGE_COLORS, entry.record.category), STORAGE_FILL_ALPHA)
            end
        end
    elseif flashGroupId and now() < flashUntil then
        refreshCache(false)
        for _, zone in ipairs(cachedZones) do
            if zone.roomGroupId == flashGroupId then
                fillArea(zone, colorFor(ZONE_COLORS, zone.kind), FOCUS_FILL_ALPHA)
            end
        end
    end
    local preview, color = draftPreview(currentDraft())
    if preview then fillArea(preview, color, DRAFT_FILL_ALPHA) end
end

local function zoomFor(playerIndex)
    local core = type(getCore) == "function" and getCore() or nil
    local value, ok = safeMethod(core, "getZoom", tonumber(playerIndex) or 0)
    value = ok and tonumber(value) or nil
    if value == nil or value <= 0 or value ~= value or value == math.huge then return 1 end
    return value
end

local playerViewport

local function screenPosition(x, y, z, playerIndex)
    local index = tonumber(playerIndex) or 0
    local zoom = zoomFor(index)
    if type(isoToScreenX) == "function" and type(isoToScreenY) == "function" then
        local xOk, sx = pcall(isoToScreenX, index, x, y, z)
        local yOk, sy = pcall(isoToScreenY, index, x, y, z)
        sx, sy = xOk and tonumber(sx) or nil, yOk and tonumber(sy) or nil
        if sx == nil or sy == nil then return nil, nil end
        return sx, sy, zoom
    end
    -- The legacy conversion uses whichever camera rendered last. It cannot
    -- place a base label reliably in split screen.
    if splitScreenActive() then return nil, nil end
    local ok, sx, sy
    if type(ISCoordConversion) == "table"
        and type(ISCoordConversion.ToScreen) == "function" then
        ok, sx, sy = pcall(ISCoordConversion.ToScreen, x, y, z)
    elseif type(IsoUtils) == "table" and type(IsoUtils.XToScreen) == "function"
        and type(IsoUtils.YToScreen) == "function"
        and type(getCameraOffX) == "function" and type(getCameraOffY) == "function" then
        ok, sx, sy = pcall(function()
            return IsoUtils.XToScreen(x, y, z, 0) - getCameraOffX(),
                IsoUtils.YToScreen(x, y, z, 0) - getCameraOffY()
        end)
    else
        return nil, nil
    end
    sx, sy = ok and tonumber(sx) or nil, ok and tonumber(sy) or nil
    if sx == nil or sy == nil then return nil, nil end
    return sx / zoom, sy / zoom, zoom
end

local function drawScreenLabel(value, sx, sy, color, occupied, alpha, viewport)
    local core = type(getCore) == "function" and getCore() or nil
    local width = core and numberMethod(core, "getScreenWidth") or 0
    local height = core and numberMethod(core, "getScreenHeight") or 0
    alpha = math.max(0, math.min(1, tonumber(alpha) or 1))
    if sx < 0 or sy < 0 or (width > 0 and sx > width) or (height > 0 and sy > height) then
        return false
    end
    local lane = occupied and (math.floor(sx / 96) .. ":" .. math.floor(sy / 14))
    local collision = occupied and tonumber(occupied[lane]) or 0
    sy = sy + collision * 13
    local manager = type(getTextManager) == "function" and getTextManager() or nil
    if not manager or type(manager.DrawStringCentre) ~= "function" then return false end
    if viewport then
        local measured = safeMethod(manager, "MeasureStringX", UIFont.Small, value)
        local halfWidth = math.max(0, (tonumber(measured) or 0) / 2)
        local fontHeight = safeMethod(manager, "getFontHeight", UIFont.Small)
        if sx - halfWidth < viewport.left or sx + halfWidth + 1 > viewport.right
            or sy < viewport.top or sy + (tonumber(fontHeight) or 14) + 1 > viewport.bottom then
            return false
        end
    end
    if occupied then occupied[lane] = collision + 1 end
    manager:DrawStringCentre(UIFont.Small, sx + 1, sy + 1, value,
        0.02, 0.02, 0.02, math.min(0.94, alpha))
    manager:DrawStringCentre(UIFont.Small, sx, sy, value,
        color.r, color.g, color.b, alpha)
    return true
end

local function drawCompanionScreenLabel(value, sx, sy, color, rectangles, alpha, viewport, manager, height)
    local width = safeMethod(manager, "MeasureStringX", UIFont.Small, value)
    local halfWidth = math.max(0, tonumber(width) or #value * 8) / 2
    local left, right = sx - halfWidth, sx + halfWidth + 1
    if left < viewport.left or right > viewport.right then return false end
    -- Equal-height name rectangles are kept bottom-to-top. Resolve overlap
    -- in absolute screen coordinates before drawing into the current viewport.
    for _, other in ipairs(rectangles) do
        if left < other.right + 2 and right + 2 > other.left
            and sy < other.bottom + 2 and sy + height + 1 > other.top - 2 then
            sy = other.top - height - 3
        end
    end
    local bottom = sy + height + 1
    if sy < viewport.top or bottom > viewport.bottom then return false end

    local drawX, drawY = sx - viewport.left, sy - viewport.top
    manager:DrawStringCentre(UIFont.Small, drawX + 1, drawY + 1, value,
        0.02, 0.02, 0.02, alpha)
    manager:DrawStringCentre(UIFont.Small, drawX, drawY, value,
        color.r, color.g, color.b, alpha)

    local index = #rectangles + 1
    while index > 1 and rectangles[index - 1].top < sy do
        rectangles[index] = rectangles[index - 1]
        index = index - 1
    end
    rectangles[index] = { left = left, right = right, top = sy, bottom = bottom }
    return true
end

local function drawLabel(value, x, y, z, color, occupied, alpha, verticalOffset, playerIndex)
    local index = tonumber(playerIndex) or 0
    local sx, sy, zoom = screenPosition(x, y, z, index)
    if not sx then return false end
    sy = sy - (tonumber(verticalOffset) or 48) / zoom
    return drawScreenLabel(value, sx, sy, color, occupied, alpha,
        playerViewport and playerViewport(index))
end

local function companionNamePosition(actor, x, y, z, index, zoom, labelRise)
    local offsetX = numberMethod(actor, "getOffsetX") or 0
    local offsetY = numberMethod(actor, "getOffsetY") or 0
    -- isoToScreenX/Y use the selected player's camera and return absolute
    -- screen coordinates. The world-text draw converts these to viewport space.
    local xOk, projectedX = pcall(isoToScreenX, index, x, y, z)
    local yOk, projectedY = pcall(isoToScreenY, index, x, y, z)
    local sx = xOk and tonumber(projectedX) or nil
    local sy = yOk and tonumber(projectedY) or nil
    if sx == nil or sy == nil then return nil, nil end
    -- Match the native speech anchor without changing floor or visibility.
    local rise = numberMethod(actor, "getCompanionInjuryBedRise") or 0
    local extra = rise > 0 and math.floor(rise / zoom + 0.5) or 0
    return sx - offsetX / zoom, sy - offsetY / zoom - labelRise - extra
end

playerViewport = function(index)
    if type(getPlayerScreenLeft) ~= "function"
        or type(getPlayerScreenTop) ~= "function"
        or type(getPlayerScreenWidth) ~= "function"
        or type(getPlayerScreenHeight) ~= "function" then return nil end
    local required = { getPlayerScreenLeft, getPlayerScreenTop,
        getPlayerScreenWidth, getPlayerScreenHeight }
    local values = {}
    for slot, method in ipairs(required) do
        local ok, value = pcall(method, index)
        values[slot] = ok and tonumber(value) or nil
        if values[slot] == nil then return nil end
    end
    if values[3] <= 0 or values[4] <= 0 then return nil end
    return { left = values[1], top = values[2],
        right = values[1] + values[3], bottom = values[2] + values[4] }
end

local function firstName(record, locale)
    local identity = type(record) == "table" and type(record.identity) == "table"
        and record.identity or nil
    local value = identity and identity.forename or nil
    if identity and identity.nameText and SC.FolkIdentity then
        value = SC.FolkIdentity.nameParts(identity, locale)
    end
    if type(value) ~= "string" then return nil end
    value = string.gsub(value, "^%s+", "")
    value = string.gsub(value, "%s+$", "")
    if value == "" then return nil end
    return string.sub(value, 1, 48)
end

local function visibleCompanionLabel(record, subject, px, py, pz, playerIndex, maximum, locale)
    if type(record) ~= "table" or record.recruited ~= true then return nil end
    if type(record.runtime) == "table" and record.runtime.inactive == true then return nil end
    local actor = record.actor
    if actor == nil or actor == subject then return nil end
    if type(SC.Registry) == "table" and type(SC.Registry.isActive) == "function" then
        local ok, active = pcall(SC.Registry.isActive, actor, record.id)
        if not ok or active ~= true then return nil end
    end
    local dead, deadOk = safeMethod(actor, "isDead")
    if deadOk and dead == true then return nil end
    local vehicle, vehicleOk = safeMethod(actor, "getVehicle")
    if vehicleOk and vehicle ~= nil then return nil end
    local x, y, floor, z = playerPosition(actor)
    if x == nil or floor ~= pz then return nil end
    local dx, dy = x - px, y - py
    local distanceSq = dx * dx + dy * dy
    if distanceSq > maximum * maximum then return nil end
    -- The player's own companions are drawn behind walls and outside the view
    -- cone. Their names stay with them. Only a person nobody draws has none.
    local square, squareOk = safeMethod(actor, "getCurrentSquare")
    if not squareOk or square == nil then return nil end
    local renderedAlpha, renderedAlphaOk = safeMethod(actor, "getAlpha", playerIndex)
    renderedAlpha = renderedAlphaOk and tonumber(renderedAlpha) or nil
    local targetAlpha, targetAlphaOk = safeMethod(actor, "getTargetAlpha", playerIndex)
    if renderedAlpha and renderedAlpha <= 0.05
        and targetAlphaOk and tonumber(targetAlpha) and tonumber(targetAlpha) <= 0.05 then
        return nil
    end
    -- SCNativeCompanion lifts its chat bubble above this name anchor. Keep the
    -- name visible during speech so a busy camp still identifies its speakers.
    local name = firstName(record, locale)
    if name == nil then return nil end
    local distance = math.sqrt(distanceSq)
    local alpha = 0.92 - (distance / maximum) * 0.30
    return name, actor, x, y, z, math.max(0.55, alpha)
end

-- The colour of the companion's voice lines, following the player's option.
local function nameColor(record)
    local speech = type(SC.role) == "function" and SC.role("speechIdentity") or nil
    if not speech then return COMPANION_NAME_COLOR end
    local r, g, b = speech.forRecord(record)
    return { r = r, g = g, b = b }
end

local function viewPlayer(index)
    if index == 0 then return player() end
    if type(getSpecificPlayer) ~= "function" then return nil end
    local found, subject = pcall(getSpecificPlayer, index)
    if found then return subject end
end

local function renderCompanionLabels(index)
    if SC.Config.get("companionNameLabels") ~= true
        or type(isoToScreenX) ~= "function" or type(isoToScreenY) ~= "function" then
        return
    end
    -- Isometric anchors cannot follow Viewpoint's 3D camera.
    if SCBridge ~= nil then
        local found, query = pcall(function() return SCBridge.isViewpoint3DActive end)
        if found and type(query) == "function" then
            local checked, active = pcall(query)
            if checked and active == true then return end
        end
    end

    local subject = viewPlayer(index)
    local px, py, pz = playerPosition(subject)
    local viewport = playerViewport(index)
    local manager = type(getTextManager) == "function" and getTextManager() or nil
    local registry = SC.Registry
    local readRoster = registry and (registry.snapshot or registry.records)
    if px == nil or not viewport or not manager or type(manager.DrawStringCentre) ~= "function"
        or type(readRoster) ~= "function" then return end
    local ok, records = pcall(readRoster)
    if not ok or type(records) ~= "table" then return end

    local selectedId = SC.UI and SC.UI.instance and SC.UI.instance.selectedId or nil
    local rectangles = {}
    local zoom = zoomFor(index)
    local measuredHeight = safeMethod(manager, "getFontHeight", UIFont.Small)
    local fontHeight = math.max(1, tonumber(measuredHeight) or 14)
    local headClearance = math.max(0, SC.Config.get("companionNameLabelHeadClearance"))
    local bottomGap = math.max(0, SC.Config.get("companionNameLabelOffsetY"))
    local labelRise = headClearance / zoom + fontHeight + bottomGap
    local maximum = math.max(1, SC.Config.get("companionNameLabelDistance"))
    local locale = SC.AddonText and SC.AddonText.localeToken()
    for _, record in ipairs(records) do
        local name, actor, x, y, z, alpha = visibleCompanionLabel(
            record, subject, px, py, pz, index, maximum, locale)
        if name then
            local sx, sy = companionNamePosition(actor, x, y, z, index, zoom, labelRise)
            if sx then
                if record.id == selectedId then alpha = 1 end
                drawCompanionScreenLabel(name, sx, sy, nameColor(record), rectangles, alpha, viewport, manager, fontHeight)
            end
        end
    end
end

-- Entering a world clears the engine's element list. An overlay made while the
-- world still loads would then stay lost for the whole session.
local function droppedByEngine(overlay)
    if not UIManager or type(UIManager.getUI) ~= "function" or not overlay.javaObject then return false end
    local ok, listed = pcall(function() return UIManager.getUI():contains(overlay.javaObject) end)
    return ok and listed == false
end

local function ensureNameOverlays()
    if nameOverlayClass == nil then
        require "ISUI/ISUIElement"
        nameOverlayClass = ISUIElement:derive("SCCompanionNameOverlay")
        function nameOverlayClass:render()
            if nameOverlays[self.playerIndex] ~= self then return end
            local ok, reason = pcall(renderCompanionLabels, self.playerIndex)
            if not ok then reportFailure("companion-name-labels", reason) end
        end
    end
    local current = now()
    local check = current >= overlayCheckDue
    if check then overlayCheckDue = current + 1000 end
    for index = 0, 3 do
        local overlay = nameOverlays[index]
        local active = viewPlayer(index) ~= nil
        if active and not overlay then
            -- Stock world-text elements render for every world frame, even
            -- when the cached UI texture is reused. Keep world clicks clear.
            overlay = nameOverlayClass:new(0, 0, 1, 1)
            overlay:initialise()
            overlay.playerIndex = index
            overlay:setWantMouseEvents(false)
            overlay:setFollowGameWorld(true)
            overlay:setRenderThisPlayerOnly(index)
            overlay:addToUIManager()
            nameOverlays[index] = overlay
        elseif active and check and droppedByEngine(overlay) then
            overlay:addToUIManager()
        elseif overlay and not active then
            overlay:removeFromUIManager()
            nameOverlays[index] = nil
        end
    end
end

local function removeNameOverlays()
    for index, overlay in pairs(nameOverlays) do
        overlay:removeFromUIManager()
        nameOverlays[index] = nil
    end
end

local LEGEND_ZONES = { "area", "parking", "work", "sorting_floor", "trash_pile", "lumber", "log_yard", "farm", "fishing", "burial", "pyre", "rest", "social",
    "guard", "rally", "quarantine" }
local LEGEND_STORAGE = { "food", "fresh_food", "preservation_supplies", "preserved_reserve",
    "water", "medical", "tools", "construction", "crafting",
    "literature", "weapons", "ammunition", "clothing", "valuables", "general", "output", "memorial", "farming" }

local function layoutKeyName()
    local action = SC.UI and SC.UI.LAYOUT_HOTKEY_ACTION or nil
    local core = type(getCore) == "function" and getCore() or nil
    if not action or not core or type(getKeyName) ~= "function" then return nil end
    local key, called = safeMethod(core, "getKey", action)
    key = called and tonumber(key) or nil
    if key == nil or key <= 0 then key = tonumber(SC.UI.DEFAULT_LAYOUT_HOTKEY) end
    if key == nil or key <= 0 then return nil end
    local ok, name = pcall(getKeyName, key)
    return ok and type(name) == "string" and name ~= "" and name or nil
end

-- The colours only mean something next to their names, so the overlay carries a
-- compact legend of the zone kinds and storage categories currently on screen.
local function drawLegend()
    local manager = type(getTextManager) == "function" and getTextManager() or nil
    if not manager or type(manager.DrawString) ~= "function" then return 0 end
    local x = SC.Config.get("baseLayoutLegendX")
    local y = SC.Config.get("baseLayoutLegendY")
    local viewport = playerViewport(0)
    if viewport then
        local reserved = math.min(220, viewport.right - viewport.left - 16)
        x = math.max(viewport.left + 8,
            math.min(x, viewport.right - 8 - reserved))
        y = math.max(viewport.top + 8, math.min(y, viewport.bottom - 23))
    end
    local lines = 0
    local function line(value, color)
        if viewport then
            local width = safeMethod(manager, "MeasureStringX", UIFont.Small, value)
            if (tonumber(width) or 0) > viewport.right - x - 8
                or y + (lines + 1) * 15 > viewport.bottom - 8 then
                return
            end
        end
        manager:DrawString(UIFont.Small, x, y + lines * 15, value,
            color.r, color.g, color.b, 0.95)
        lines = lines + 1
    end
    local title = translated("UI_SC_Base_Visual_Legend", "Base layout")
    local keyName = layoutKeyName()
    if keyName then title = title .. " (" .. keyName .. ")" end
    line(title, { r = 1.00, g = 1.00, b = 1.00 })
    local zones, storages = {}, {}
    for _, zone in ipairs(cachedZones) do zones[tostring(zone.kind)] = true end
    for _, entry in ipairs(cachedStorages) do
        storages[tostring(entry.record.category)] = true
    end
    for _, kind in ipairs(LEGEND_ZONES) do
        if zones[kind] then
            line("  " .. translated("UI_SC_Base_Zone_" .. kind, humanize(kind)),
                colorFor(ZONE_COLORS, kind))
        end
    end
    for _, category in ipairs(LEGEND_STORAGE) do
        if storages[category] then
            line("  " .. translated("UI_SC_Base_Storage_" .. category, humanize(category))
                .. " storage", colorFor(STORAGE_COLORS, category))
        end
    end
    if lines == 1 then
        line(translated("UI_SC_Base_Visual_Empty",
            "No base zones or storage nearby on this floor."),
            { r = 1.00, g = 0.70, b = 0.60 })
    end
    return lines
end

function Visuals.renderLabels()
    local occupied = {}
    if enabled then
        refreshCache(false)
        local representatives = {}
        for _, zone in ipairs(cachedZones) do
            if zone.roomGroupId then
                local previous = representatives[zone.roomGroupId]
                local area = (math.abs((zone.x2 or 0) - (zone.x1 or 0)) + 1)
                    * (math.abs((zone.y2 or 0) - (zone.y1 or 0)) + 1)
                if not previous or area > previous.area then
                    representatives[zone.roomGroupId] = { zone = zone, area = area }
                end
            end
        end
        local labeled = {}
        for _, zone in ipairs(cachedZones) do
            local x1, y1, x2, y2 = bounds(zone)
            local group = zone.roomGroupId
            if x1 and (not group or (not labeled[group]
                and representatives[group] and representatives[group].zone == zone)) then
                if group then labeled[group] = true end
                local label = tostring(zone.name or translated(
                    "UI_SC_Base_Zone_" .. tostring(zone.kind), humanize(zone.kind)))
                if focusKind == "zone" and focusId == zone.id then label = "> " .. label .. " <" end
                drawLabel(label, (x1 + x2) / 2, (y1 + y2) / 2, zone.z,
                    colorFor(ZONE_COLORS, zone.kind), occupied)
            end
        end
        for _, entry in ipairs(cachedStorages) do
            local row = entry.record
            local label = translated("UI_SC_Base_Storage_" .. tostring(row.category),
                humanize(row.category))
            if focusKind == "storage" and focusId == row.id then label = "> " .. label .. " <" end
            drawLabel(label, row.x + 0.5, row.y + 0.5, row.z,
                colorFor(STORAGE_COLORS, row.category), occupied)
        end
        drawLegend()
    end
    return true
end

reportFailure = function(system, detail)
    local current = now()
    if current - (lastReportAt[system] or -10000) < 5000 then return end
    lastReportAt[system] = current
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report(system, nil, "base visualization render failed", detail)
    end
end

function Visuals.onRenderTick()
    local current = now()
    if current >= externalReconcileDue then
        externalReconcileDue = current + 1000
        if SC.BaseWork and type(SC.BaseWork.reconcileExternalBuilds) == "function" then
            local okay, reason = pcall(SC.BaseWork.reconcileExternalBuilds)
            if not okay then reportFailure("base-build-reconcile", reason) end
        end
    end
    local ok, reason = pcall(Visuals.renderWorld)
    if not ok then reportFailure("base-visuals-world", reason) end
    local namesOk, namesReason = pcall(ensureNameOverlays)
    if not namesOk then reportFailure("companion-name-overlay", namesReason) end
    if SC.HygieneEffects and type(SC.HygieneEffects.ensureOverlay) == "function" then
        local effectOk, ready, effectReason =
            pcall(SC.HygieneEffects.ensureOverlay)
        if not effectOk or ready == false then
            reportFailure("hygiene-effects", effectOk and effectReason or ready)
        end
    end
end

function Visuals.onPreUIDraw()
    local areaOk, areaReason = pcall(Visuals.renderAreaHighlights)
    if not areaOk then reportFailure("base-visuals-areas", areaReason) end
    local ok, reason = pcall(Visuals.renderLabels)
    if not ok then reportFailure("base-visuals-labels", reason) end
end

function Visuals.setEnabled(value)
    enabled = value == true
    refreshDue = 0
    if not enabled then
        focusKind, focusId = nil, nil
        clearHighlights()
        cachedZones, cachedStorages, cachedZ = {}, {}, nil
    end
    return true, enabled
end

function Visuals.toggle()
    return Visuals.setEnabled(not enabled)
end

function Visuals.focus(kind, id)
    if kind ~= "zone" and kind ~= "storage" then return false, "invalid_focus_kind" end
    if type(id) ~= "string" or id == "" then return false, "invalid_focus_id" end
    focusKind, focusId = kind, id
    enabled, refreshDue = true, 0
    return true, id
end

function Visuals.flashRoom(groupId)
    if type(groupId) ~= "string" or groupId == "" then return false end
    flashGroupId, flashUntil, refreshDue = groupId, now() + 2800, 0
    return true
end

function Visuals.refresh()
    refreshDue = 0
    constructionRefreshDue = 0
    return true
end

function Visuals.status()
    return {
        enabled = enabled, focusKind = focusKind, focusId = focusId,
        visibleZones = #cachedZones, visibleStorages = #cachedStorages,
        visibleBlueprints = #cachedConstruction,
    }
end

function Visuals.reset()
    removeNameOverlays()
    overlayCheckDue = 0
    Visuals.setEnabled(false)
    refreshDue = 0
    constructionRefreshDue, externalReconcileDue = 0, 0
    cachedConstruction = {}
    lastReportAt = {}
    return true
end

function Visuals.install()
    if installed then return true, "already_installed" end
    if type(Events) ~= "table" or type(Events.OnRenderTick) ~= "table"
        or type(Events.OnPreUIDraw) ~= "table"
        or type(Events.OnRenderTick.Add) ~= "function"
        or type(Events.OnRenderTick.Remove) ~= "function"
        or type(Events.OnPreUIDraw.Add) ~= "function"
        or type(Events.OnPreUIDraw.Remove) ~= "function" then
        return false, "render_events_unavailable"
    end
    local worldOk, worldReason = pcall(Events.OnRenderTick.Add, Visuals.onRenderTick)
    if not worldOk then return false, tostring(worldReason) end
    local labelsOk, labelsReason = pcall(Events.OnPreUIDraw.Add, Visuals.onPreUIDraw)
    if not labelsOk then
        pcall(Events.OnRenderTick.Remove, Visuals.onRenderTick)
        return false, tostring(labelsReason)
    end
    installed = true
    return true, "installed"
end

function Visuals.remove()
    if not installed then
        Visuals.reset()
        return true, "not_installed"
    end
    local labelsOk, labelsReason = pcall(Events.OnPreUIDraw.Remove, Visuals.onPreUIDraw)
    local worldOk, worldReason = pcall(Events.OnRenderTick.Remove, Visuals.onRenderTick)
    if not labelsOk or not worldOk then
        if labelsOk and not worldOk then
            pcall(Events.OnPreUIDraw.Add, Visuals.onPreUIDraw)
        elseif worldOk and not labelsOk then
            pcall(Events.OnRenderTick.Add, Visuals.onRenderTick)
        end
        return false, tostring(not labelsOk and labelsReason or worldReason)
    end
    installed = false
    if SC.HygieneEffects and type(SC.HygieneEffects.remove) == "function" then
        pcall(SC.HygieneEffects.remove)
    end
    Visuals.reset()
    return true, "removed"
end

function Visuals.isInstalled()
    return installed
end

return Visuals
