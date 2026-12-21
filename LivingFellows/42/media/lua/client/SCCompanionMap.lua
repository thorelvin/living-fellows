-- SPDX-License-Identifier: MIT

require "ISUI/Maps/ISMiniMap"
require "ISUI/Maps/ISWorldMap"
require "SCExpeditionMap"
require "SCUIExpeditionNotes"
require "SCContextMenu"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.CompanionMap = SC.CompanionMap or {}

local CompanionMap = SC.CompanionMap
local installed = false
local originalMiniMapRender = nil
local miniMapRenderWrapper = nil
local originalWorldMapRender = nil
local worldMapRenderWrapper = nil
local observedWorldMap, renderTick
local originalWorldMapRightMouseUp = nil
local worldMapRightMouseUpWrapper = nil
local originalWorldMapMouseUp,worldMapMouseUpWrapper
local factionHouseTexture = nil

local function U()
    return SC.GameplayUtil
end

local function taxiText(key, ...)
    if SC.UI and type(SC.UI.text) == "function" then
        return SC.UI.text(key, ...)
    end
    return type(getText) == "function" and getText(key, ...) or key
end

local function firstName(record, locale)
    local identity = type(record) == "table" and type(record.identity) == "table"
        and record.identity or nil
    local name = identity and identity.forename
    if identity and identity.nameText and SC.FolkIdentity then
        name = SC.FolkIdentity.nameParts(identity, locale)
    end
    if type(name) == "string" and name ~= "" then return name end
    local full = record and record.actor and U().nameOf(record.actor) or "Survivor"
    return string.match(tostring(full), "^%s*([^%s]+)") or "Survivor"
end

function CompanionMap.rows()
    local rows = {}
    if not SC.Registry or type(SC.Registry.records) ~= "function" then return rows end
    local viewer = type(getSpecificPlayer) == "function"
        and getSpecificPlayer(0) or nil
    local locale = SC.AddonText and SC.AddonText.localeToken()
    for _, record in ipairs(SC.Registry.records() or {}) do
        local actor = type(record) == "table" and record.actor or nil
        local remote = actor and SC.Expedition
            and type(SC.Expedition.isMember) == "function"
            and SC.Expedition.isMember(actor)
            and (type(SC.Expedition.playerCanObserve) ~= "function"
                or not SC.Expedition.playerCanObserve(actor, viewer))
        if actor and record.recruited == true and not U().isDead(actor)
            and not remote then
            local x, y, z = U().position(actor)
            if x ~= nil and y ~= nil then
                rows[#rows + 1] = {
                    id = record.id, actor = actor, name = firstName(record, locale),
                    x = x, y = y, z = z or 0,
                }
            end
        end
    end
    table.sort(rows, function(left, right)
        if left.name == right.name then return tostring(left.id) < tostring(right.id) end
        return tostring(left.name) < tostring(right.name)
    end)
    return rows
end

function CompanionMap.pickupRow()
    local ctx=SC.PickupService and (SC.PickupService.current() or SC.PickupService.previewCurrent())
    if not ctx or not ctx.pickup then return nil end
    return {id="camp-pickup",name="Agreed pickup",x=ctx.pickup.x,y=ctx.pickup.y,z=0}
end

local function factionPosition(group)
    local location = type(group) == "table" and group.location or nil
    local coordinates = type(location) == "table" and location.coordinates or nil
    local house = type(group) == "table" and group.house or nil
    local anchor = type(house) == "table" and house.anchor or nil
    local source = type(coordinates) == "table" and coordinates or anchor
    if type(source) ~= "table" then return nil, nil, nil end
    local x, y, z = tonumber(source.x), tonumber(source.y), tonumber(source.z)
    if x == nil or y == nil then return nil, nil, nil end
    return x, y, z or 0
end

function CompanionMap.factionRows()
    local rows = {}
    if not SC.Factions or type(SC.Factions.list) ~= "function" then return rows end
    local locale = SC.AddonText and SC.AddonText.localeToken()
    for _, group in ipairs(SC.Factions.list(true) or {}) do
        if type(group) == "table" and group.discovered == true
            and group.lifecycle ~= "destroyed" then
            local x, y, z = factionPosition(group)
            if x ~= nil and y ~= nil then
                local name = SC.Factions.displayName and SC.Factions.displayName(group, locale) or group.name
                rows[#rows + 1] = {
                    id = group.id,
                    name = tostring(name or "Faction"),
                    archetype = group.archetype,
                    standing = group.standing,
                    x = x, y = y, z = z,
                }
            end
        end
    end
    table.sort(rows, function(left, right)
        if left.name == right.name then return tostring(left.id) < tostring(right.id) end
        return tostring(left.name) < tostring(right.name)
    end)
    return rows
end

local function worldToUI(map, row)
    local api = map and map.mapAPI or nil
    if not api then return nil, nil end
    local uiX, xOk = U().call(api, "worldToUIX", row.x, row.y)
    local uiY, yOk = U().call(api, "worldToUIY", row.x, row.y)
    uiX, uiY = tonumber(uiX), tonumber(uiY)
    if not xOk or not yOk or not uiX or not uiY then return nil, nil end
    return uiX, uiY
end

local function textWidth(value)
    local width = math.max(24, #tostring(value or "") * 6)
    if type(getTextManager) == "function" then
        local manager = getTextManager()
        local measured, measuredOk = U().call(manager, "MeasureStringX", UIFont.Small, value)
        if measuredOk and tonumber(measured) then width = tonumber(measured) end
    end
    return width
end

local function drawMarker(map, row, occupied)
    local uiX, uiY = worldToUI(map, row)
    if not uiX or not uiY then return false end
    local width, height = tonumber(map.width) or 0, tonumber(map.height) or 0
    if uiX < 3 or uiY < 3 or uiX > width - 3 or uiY > height - 3 then return false end

    -- The dot remains at the exact actor position. Only the label moves when
    -- several companions occupy the same tile or vehicle seat cluster.
    map:drawRect(uiX - 4, uiY - 4, 8, 8, 0.92, 0.08, 0.01, 0.01)
    map:drawRect(uiX - 2, uiY - 2, 4, 4, 1.00, 0.92, 0.08, 0.08)
    local labelX, labelY = uiX + 6, uiY - 7
    local lane = math.floor(uiX / 24) .. ":" .. math.floor(uiY / 12)
    local collision = tonumber(occupied[lane]) or 0
    occupied[lane] = collision + 1
    labelY = labelY + collision * 11
    if labelY > height - 12 then labelY = uiY - 9 - collision * 11 end
    labelY = math.max(1, math.min(math.max(1, height - 12), labelY))
    local measuredWidth = textWidth(row.name)
    local maximumX = math.max(2, width - measuredWidth - 2)
    labelX = math.max(2, math.min(maximumX, labelX))
    map:drawText(row.name, labelX + 1, labelY + 1,
        0.04, 0.04, 0.04, 0.95, UIFont.Small)
    map:drawText(row.name, labelX, labelY,
        0.98, 0.88, 0.88, 1.00, UIFont.Small)
    return true
end

local function drawFactionMarker(map, row, occupied)
    local uiX, uiY = worldToUI(map, row)
    if not uiX or not uiY then return false end
    local width, height = tonumber(map.width) or 0, tonumber(map.height) or 0
    if uiX < 10 or uiY < 10 or uiX > width - 10 or uiY > height - 10 then return false end

    if factionHouseTexture == nil and type(getTexture) == "function" then
        factionHouseTexture = getTexture("media/ui/LootableMaps/map_house.png")
    end
    if factionHouseTexture == nil then return false end

    local red, green, blue = 0.18, 0.16, 0.13
    if row.archetype == "bandit_camp" then
        red, green, blue = 0.78, 0.04, 0.03
    elseif row.standing == "Hostile" then
        red, green, blue = 0.68, 0.08, 0.06
    end
    map:drawTextureScaled(factionHouseTexture, uiX - 8, uiY - 8, 16, 16,
        1.00, red, green, blue)

    local lane = math.floor(uiX / 32) .. ":" .. math.floor(uiY / 12)
    local collision = tonumber(occupied[lane]) or 0
    occupied[lane] = collision + 1
    local labelY = uiY + 9 + collision * 11
    if labelY > height - 12 then labelY = uiY - 20 - collision * 11 end
    labelY = math.max(1, math.min(math.max(1, height - 12), labelY))
    local measuredWidth = textWidth(row.name)
    local labelX = math.max(2, math.min(math.max(2, width - measuredWidth - 2),
        uiX - measuredWidth / 2))
    map:drawText(row.name, labelX + 1, labelY + 1,
        0.96, 0.94, 0.88, 0.96, UIFont.Small)
    map:drawText(row.name, labelX, labelY,
        red, green, blue, 1.00, UIFont.Small)
    return true
end

function CompanionMap.render(map)
    if map == nil or map.mapAPI == nil then return false, "minimap_api_unavailable" end
    local occupied, drawn = {}, 0
    for _, row in ipairs(CompanionMap.rows()) do
        if drawMarker(map, row, occupied) then drawn = drawn + 1 end
    end
    local pickup=CompanionMap.pickupRow()
    if pickup and drawMarker(map,pickup,occupied) then drawn=drawn+1 end
    return true, drawn
end

function CompanionMap.renderFactions(map)
    if map == nil or map.mapAPI == nil then return false, "worldmap_api_unavailable" end
    local occupied, drawn = {}, 0
    for _, row in ipairs(CompanionMap.factionRows()) do
        if drawFactionMarker(map, row, occupied) then drawn = drawn + 1 end
    end
    local pickup=CompanionMap.pickupRow()
    if pickup and drawMarker(map,pickup,occupied) then drawn=drawn+1 end
    -- Exposed as a cheap live-harness/read-only diagnostic. This proves that the
    -- actual ISWorldMap render hook completed, rather than only that rows exist.
    CompanionMap.lastFactionDrawCount = drawn
    return true, drawn
end

local function reportOverlayFailure(system, message, okay, rendered, reason, unavailable)
    if not SC.Diagnostics or type(SC.Diagnostics.report) ~= "function" then return end
    if not okay then
        SC.Diagnostics.report(system, nil, message .. " failed", rendered)
    elseif rendered ~= true and reason ~= unavailable then
        SC.Diagnostics.report(system, nil, message .. " unavailable", reason)
    end
end

local function mapVisible(map)
    return map and type(map.isVisible) == "function" and map:isVisible() == true
end

local function finishWorldMap(map)
    if observedWorldMap == map then observedWorldMap = nil end
    if SC.ExpeditionNotesUI and SC.ExpeditionNotesUI.closed then SC.ExpeditionNotesUI.closed(map) end
    if SC.ExpeditionMap and SC.ExpeditionMap.closed then SC.ExpeditionMap.closed(map) end
end

local function observeWorldMap()
    local map = observedWorldMap
    if map and (map ~= ISWorldMap_instance or not mapVisible(map)) then
        finishWorldMap(map)
    end
end

local function mapFailure(action, errorText)
    if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        SC.Diagnostics.report("world-map", nil, action, tostring(errorText))
    end
end

function CompanionMap.openWorldMap(x, y, zoom)
    if not ISWorldMap or type(ISWorldMap.IsAllowed) ~= "function"
        or type(ISWorldMap.ShowWorldMap) ~= "function" then return nil, "map_disabled" end
    local checked, allowed = pcall(ISWorldMap.IsAllowed)
    if checked and not allowed then return nil, "map_disabled" end
    if not checked then
        mapFailure("world map availability check failed", allowed)
        return nil, "map_open_unavailable"
    end

    observeWorldMap()
    local map = ISWorldMap_instance
    if mapVisible(map) then
        if x and y then
            local centered, failure = pcall(function()
                map.mapAPI:centerOn(x, y)
                if zoom then map.mapAPI:setZoom(zoom) end
            end)
            if not centered then
                mapFailure("world map centering failed", failure)
                return nil, "map_open_unavailable"
            end
        end
    else
        local okay, failure = pcall(ISWorldMap.ShowWorldMap, 0, x, y, zoom)
        if not okay then mapFailure("world map open failed", failure) end
        map = ISWorldMap_instance
        if not okay or not mapVisible(map) then return nil, "map_open_unavailable" end
    end
    observedWorldMap = map
    return map
end

function CompanionMap.closeWorldMap(map)
    if map ~= ISWorldMap_instance or not mapVisible(map) or type(map.close) ~= "function" then
        return false, "map_close_unavailable"
    end
    local okay, failure = pcall(map.close, map)
    if not okay then mapFailure("world map close failed", failure) end
    if mapVisible(map) then return false, "map_close_unavailable" end
    finishWorldMap(map)
    return true
end

function CompanionMap.install()
    if installed then return true, "already_installed" end
    if type(ISMiniMapInner) ~= "table" or type(ISWorldMap) ~= "table" then
        return false, "map_class_unavailable"
    end
    local event = Events and Events.OnRenderTick
    if not event or type(event.Add) ~= "function" or type(event.Remove) ~= "function" then
        return false, "map_event_unavailable"
    end
    -- Stock map close saves vanilla settings. Keep its call chain intact.
    local attached, reason = pcall(event.Add, observeWorldMap)
    if not attached or reason == false then return false, "map_event_unavailable" end
    renderTick = event
    originalMiniMapRender = ISMiniMapInner.render
    miniMapRenderWrapper = function(self, ...)
        if type(originalMiniMapRender) == "function" then originalMiniMapRender(self, ...) end
        local ok, rendered, reason = pcall(CompanionMap.render, self)
        reportOverlayFailure("companion-minimap", "companion minimap overlay",
            ok, rendered, reason, "minimap_api_unavailable")
    end
    originalWorldMapRender = ISWorldMap.render
    worldMapRenderWrapper = function(self, ...)
        if type(originalWorldMapRender) == "function" then originalWorldMapRender(self, ...) end
        if self == ISWorldMap_instance and observedWorldMap ~= self then
            observeWorldMap()
            observedWorldMap = self
        end
        local ok, rendered, reason = pcall(CompanionMap.renderFactions, self)
        reportOverlayFailure("faction-worldmap", "faction world-map overlay",
            ok, rendered, reason, "worldmap_api_unavailable")
        if SC.ExpeditionNotesUI then
            local success, failure = pcall(SC.ExpeditionNotesUI.render, self)
            if not success and SC.Diagnostics then
                SC.Diagnostics.report("expedition-notes", nil, "map overlay failed", tostring(failure))
            end
        end
        if SC.ExpeditionMap then
            local success, failure = pcall(SC.ExpeditionMap.render, self)
            if not success and SC.Diagnostics then
                SC.Diagnostics.report("expedition-map", nil, "map overlay failed", tostring(failure))
            end
        end
    end
    originalWorldMapRightMouseUp = ISWorldMap.onRightMouseUp
    originalWorldMapMouseUp=ISWorldMap.onMouseUp
    worldMapMouseUpWrapper=function(self,x,y)
        local tool=self.symbolsUI and self.symbolsUI.currentTool
        local child=type(self.isMouseOverChild)=="function" and self:isMouseOverChild()
        if self.dragging and not self.dragMoved and not tool and not child then
            if SC.ExpeditionMap and SC.ExpeditionMap.click(self,x,y) then
                self.dragging=false
                return true
            end
            local nativeMarker = self.mouseOverPrintMedia ~= nil or self.mouseOverStashMap ~= nil
            if SC.ExpeditionNotesUI and SC.ExpeditionNotesUI.click(self,x,y,nativeMarker) then
                self.dragging=false
                return true
            end
        end
        if originalWorldMapMouseUp then return originalWorldMapMouseUp(self,x,y) end
    end
    worldMapRightMouseUpWrapper = function(self, x, y)
        local symbolTool = self.symbolsUI and self.symbolsUI.currentTool
        local consumed = type(originalWorldMapRightMouseUp) == "function"
            and originalWorldMapRightMouseUp(self, x, y) or false
        if symbolTool then return consumed end
        local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
        if not player or (self.playerNum or 0) ~= 0 or not self.mapAPI or not ISContextMenu then return consumed end
        local worldX,worldY = self.mapAPI:uiToWorldX(x,y),self.mapAPI:uiToWorldY(x,y)
        if type(worldX)~="number" or type(worldY)~="number" then return consumed end
        local target={x=worldX,y=worldY,z=0}
        local absoluteX,absoluteY=x+self:getAbsoluteX(),y+self:getAbsoluteY()
        local context=type(getPlayerContextMenu)=="function" and getPlayerContextMenu(0) or nil
        local existing=context and context.requestX==absoluteX and context.requestY==absoluteY
            and type(context.isVisible)=="function" and context:isVisible()
        if consumed and not existing then return consumed end
        if not existing then context=ISContextMenu.get(0,absoluteX,absoluteY) end
        if not context then return consumed end
        local added=SC.ExpeditionMap and SC.ExpeditionMap.fillContext(self,context,target) or false
        if SC.ExpeditionNotesUI then
            added=SC.ExpeditionNotesUI.fillContext(self,context,x,y) or added
        end
        if SC.PickupUI then added=SC.PickupUI.fillMap(context,player,target) or added end
        local service=SC.TaxiService
        if SC.TaxiBooking and SC.TaxiBooking.dispatchReady==true and service
            and type(service.previewPoint)=="function" then
            local selected=service.previewPoint(player,target)
            if selected then
                local option=SC.ContextMenu.action(context,"taxi.map",taxiText("UI_SC_Taxi_MapDrive",
                    tostring(selected.required)),
                    nil, function()
                        local okay, reason, detail = service.departToPoint(player,
                            nil, target)
                        local message
                        if okay then
                            message = taxiText("UI_SC_Taxi_departed")
                        elseif reason == "fare_waiting" and type(detail) == "table" then
                            message = taxiText("UI_SC_Taxi_fare_waiting",
                                tostring(detail.required), tostring(detail.offered or 0))
                        else
                            message = taxiText("UI_SC_Taxi_MapFailure")
                        end
                        if type(player.setHaloNote) == "function" then
                            player:setHaloNote(message)
                        end
                    end)
                option.scTaxiMapAction=true
                added=true
            end
        end
        if not added and (not existing or #(context.options or {})==0)
            and type(context.hideAndChildren)=="function" then context:hideAndChildren() end
        return added or consumed
    end
    ISMiniMapInner.render = miniMapRenderWrapper
    ISWorldMap.render = worldMapRenderWrapper
    ISWorldMap.onRightMouseUp = worldMapRightMouseUpWrapper
    ISWorldMap.onMouseUp=worldMapMouseUpWrapper
    installed = true
    return true, "installed"
end

function CompanionMap.remove()
    if not installed then return true, "not_installed" end
    if type(ISMiniMapInner) ~= "table" or ISMiniMapInner.render ~= miniMapRenderWrapper
        or type(ISWorldMap) ~= "table" or ISWorldMap.render ~= worldMapRenderWrapper
        or ISWorldMap.onRightMouseUp ~= worldMapRightMouseUpWrapper
        or ISWorldMap.onMouseUp ~= worldMapMouseUpWrapper then
        if SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("companion-map", nil,
                "map hooks removal deferred", "another wrapper owns a render chain")
        end
        return false, "render_chain_changed"
    end
    local detached, reason = pcall(renderTick.Remove, observeWorldMap)
    if not detached or reason == false then return false, "map_event_still_attached" end
    if observedWorldMap and SC.ExpeditionNotesUI and SC.ExpeditionNotesUI.closed then
        SC.ExpeditionNotesUI.closed(observedWorldMap)
    end
    observedWorldMap, renderTick = nil, nil
    ISMiniMapInner.render = originalMiniMapRender
    ISWorldMap.render = originalWorldMapRender
    ISWorldMap.onRightMouseUp = originalWorldMapRightMouseUp
    ISWorldMap.onMouseUp=originalWorldMapMouseUp
    originalWorldMapMouseUp,worldMapMouseUpWrapper=nil,nil
    originalMiniMapRender, miniMapRenderWrapper = nil, nil
    originalWorldMapRender, worldMapRenderWrapper = nil, nil
    originalWorldMapRightMouseUp, worldMapRightMouseUpWrapper = nil, nil
    factionHouseTexture, installed = nil, false
    return true, "removed"
end

function CompanionMap.isInstalled()
    return installed
end

return CompanionMap
