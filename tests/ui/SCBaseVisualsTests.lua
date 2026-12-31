-- SPDX-License-Identifier: MIT

local Visuals = LivingFellows and LivingFellows.BaseVisuals
assert(Visuals, "SCBaseVisuals must be loaded before this test")
local fixture = SCBaseVisualsFixture

local installed, reason = Visuals.install()
assert(installed == true and reason == "installed")
assert(Events.OnRenderTick.callback == Visuals.onRenderTick)
assert(Events.OnPreUIDraw.callback == Visuals.onPreUIDraw)
assert(Visuals.isInstalled() == true)

local function drawFrame()
    Events.OnPreUIDraw.callback()
    fixture.drawWorldNames()
end

assert(#fixture.worldElements == 0, "name overlays register lazily")
Events.OnPreUIDraw.callback()
assert(#fixture.labels == 0, "the UI pass must not draw companion names")
Events.OnRenderTick.callback()
assert(#fixture.worldElements == 1 and fixture.worldElements[1].worldPlayer == 0
        and fixture.worldElements[1].wantMouseEvents == false,
    "the first render tick registers one non-input overlay for the active viewport")
local firstOverlay = fixture.worldElements[1]
Events.OnRenderTick.callback()
assert(#fixture.worldElements == 1 and fixture.worldElements[1] == firstOverlay,
    "an unchanged viewport must reuse its registered overlay")
do
    -- The engine clears its element list on entering a world, without telling anybody.
    local oldManager = UIManager
    firstOverlay.javaObject = firstOverlay
    UIManager = { getUI = function()
        return { contains = function(_, element) return element == fixture.worldElements[1] end }
    end }
    fixture.clock = fixture.clock + 1001
    Events.OnRenderTick.callback()
    assert(#fixture.worldElements == 1, "a listed overlay is left alone")
    fixture.worldElements, firstOverlay.added = {}, false
    Events.OnRenderTick.callback()
    assert(#fixture.worldElements == 0, "the list is read once a second")
    fixture.clock = fixture.clock + 1001
    Events.OnRenderTick.callback()
    assert(#fixture.worldElements == 1 and fixture.worldElements[1] == firstOverlay,
        "names come back after the engine dropped their overlay")
    UIManager, firstOverlay.javaObject = oldManager, nil
end
fixture.drawWorldNames()
assert(#fixture.labels == 2 and fixture.labels[1].value == "Addy"
        and fixture.labels[2].value == "Addy",
    "a recruited visible companion needs one shadowed first-name label even when base visuals are hidden; labels="
        .. tostring(#fixture.labels) .. " report="
        .. tostring(fixture.reports[1] and fixture.reports[1][4]))
assert(fixture.labels[2].x == 321 - fixture.companion.renderOffsetX / fixture.zoom
        and fixture.labels[2].y == 222
            - (fixture.companion.renderOffsetY
                + fixture.config.companionNameLabelHeadClearance) / fixture.zoom
            - 14 - fixture.config.companionNameLabelOffsetY
        and fixture.nameCoordsCall == nil,
    "companion names must project through the player's explicit camera")
assert(fixture.labels[2].red == 0.84 and fixture.labels[2].green == 0.92,
    "a name is blue without speech colours")
-- With them, each name takes the colour of that person's voice lines.
local voices = { ["sc-addy"] = { 0.7, 0.8, 0.9 }, ["sc-beth"] = { 0.9, 0.7, 0.6 } }
local realRole = LivingFellows.role
LivingFellows.role = function(name)
    if name ~= "speechIdentity" then return realRole(name) end
    return { forRecord = function(record)
        local voice = voices[record.id]
        return voice[1], voice[2], voice[3]
    end }
end
local baseLabelY = fixture.labels[2].y

do
    local actor, oldZoom = fixture.companion, fixture.zoom
    local function label(rise, zoom, expected)
        actor.getCompanionInjuryBedRise = function() return rise end
        fixture.zoom, fixture.labels = zoom, {}
        drawFrame()
        assert(#fixture.labels == 2 and fixture.labels[2].y == expected,
            "bed name must follow the visible model through lowering at the current zoom")
    end
    label(52, 2, baseLabelY - 26)
    label(25, 2, baseLabelY - 13)
    label(0, 2, baseLabelY)
    local single = 222 - actor.renderOffsetY - fixture.config.companionNameLabelHeadClearance
        - 14 - fixture.config.companionNameLabelOffsetY
    label(52, 1, single - 52)
    label(52, 0, single - 52)
    actor.square.visible, actor.square.couldSee = false, false
    fixture.labels = {}
    drawFrame()
    assert(#fixture.labels == 2, "the name of a companion in bed stays when out of sight")
    actor.square.visible, actor.square.couldSee = true, true
    actor.getCompanionInjuryBedRise, fixture.zoom = nil, oldZoom
end

local identity = fixture.records[1].identity
identity.nameText = { forename = { translate = "UI_Folk_WorldName" } }
local reads, language = 0, "PTBR"
LivingFellows.AddonText = { localeToken = function() reads = reads + 1 return language end }
LivingFellows.FolkIdentity = { nameParts = function(record, locale)
    assert(record == identity and locale == language)
    return locale == "PTBR" and "Ada" or "Addy"
end }
fixture.labels = {}
fixture.drawWorldNames()
assert(fixture.labels[2].value == "Ada" and reads == 1, "world name did not use the current locale")
language = "EN"
fixture.labels = {}
fixture.drawWorldNames()
assert(fixture.labels[2].value == "Addy" and reads == 2, "world-name locale did not change")
identity.nameText = nil
LivingFellows.AddonText, LivingFellows.FolkIdentity = nil, nil

-- Names must show once in every world frame, even when the UI skips frames.
local actor = fixture.companion
local actorX, actorY = actor.x, actor.y
for frame = 1, 6 do
    fixture.clock = fixture.clock + 8
    actor.x, actor.y = actorX + frame / 4, actorY - frame / 8
    -- Out of sight on the second frame, and not drawn at all on the third.
    local visible = frame ~= 3
    actor.square.visible, actor.square.couldSee = frame ~= 2 and visible, frame ~= 2 and visible
    actor.alpha, actor.targetAlpha = visible and 1 or 0, visible and 1 or 0
    fixture.cameraShift[0] = 3 * frame
    fixture.labels = {}
    if frame == 2 then Events.OnPreUIDraw.callback() end
    fixture.drawWorldNames()
    if frame == 5 then Events.OnPreUIDraw.callback() end
    local sx = isoToScreenX(0, actor.x, actor.y, actor.z) - actor.renderOffsetX / fixture.zoom
    local sy = isoToScreenY(0, actor.x, actor.y, actor.z)
        - (actor.renderOffsetY + fixture.config.companionNameLabelHeadClearance) / fixture.zoom
        - 14 - fixture.config.companionNameLabelOffsetY
    if visible then
        assert(#fixture.labels == 2 and fixture.labels[1].x == sx + 1
                and fixture.labels[1].y == sy + 1 and fixture.labels[2].x == sx
                and fixture.labels[2].y == sy and fixture.labels[2].view == 0,
            "every visible world frame needs a name at the current actor and camera position: " .. frame)
    else
        assert(#fixture.labels == 0, "a person nobody draws has no name, even without a UI redraw")
    end
end
actor.x, actor.y = actorX, actorY
fixture.cameraShift[0] = nil
local originalIsoToScreenY = isoToScreenY
isoToScreenY = function(index, x, y, z)
    return originalIsoToScreenY(index, x, y, z) - 96 * z
end
for _, stairHeight in ipairs({ 0.25, 0.75 }) do
    fixture.companion.z = stairHeight
    fixture.labels = {}
    drawFrame()
    assert(#fixture.labels == 2 and fixture.labels[2].y == baseLabelY - 96 * stairHeight,
        "the companion name follows the character's fractional height on stairs")
end
fixture.companion.z = 1
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 0, "name projection must still respect the viewing player's floor")
fixture.companion.z = 0
isoToScreenY = originalIsoToScreenY
fixture.labels = {}

local previousBridge = SCBridge
local active3D = false
local modeReads = 0
SCBridge = { isViewpoint3DActive = function()
    modeReads = modeReads + 1
    return active3D
end }
drawFrame()
assert(#fixture.labels == 2 and modeReads == 1,
    "installed but inactive Viewpoint must retain isometric names")
fixture.labels = {}
active3D = true
fixture.splitScreen = true
Events.OnRenderTick.callback()
LivingFellows.UI = { instance = { selectedId = "sc-addy" } }
local modeReadsBeforeSplit = modeReads
drawFrame()
assert(#fixture.labels == 0 and modeReads - modeReadsBeforeSplit == 2,
    "active 3D must suppress both world viewports with one mode query per viewport")
active3D = false
drawFrame()
assert(#fixture.labels == 4, "returning to isometric must restore both viewport names immediately")
fixture.labels = {}
local previousLabels = LivingFellows.Config._setForTests("companionNameLabels", false)
active3D = true
drawFrame()
active3D = false
drawFrame()
assert(#fixture.labels == 0 and LivingFellows.Config.get("companionNameLabels") == false,
    "camera toggles must never enable the player's disabled name setting")
LivingFellows.Config._setForTests("companionNameLabels", previousLabels)
fixture.splitScreen = false
Events.OnRenderTick.callback()
LivingFellows.UI = nil
SCBridge.isViewpoint3DActive = function() error("optional renderer unavailable") end
drawFrame()
assert(#fixture.labels == 2, "an optional compatibility failure must not break ordinary labels")
fixture.labels = {}
SCBridge = previousBridge

fixture.splitScreen = true
Events.OnRenderTick.callback()
assert(#fixture.worldElements == 2 and fixture.worldElements[1] == firstOverlay
        and fixture.worldElements[2].worldPlayer == 1,
    "opening a second view adds only its name overlay")
LivingFellows.UI = { instance = { selectedId = "sc-addy" } }
drawFrame()
assert(#fixture.labels == 4 and fixture.labels[2].x == 318
        and fixture.labels[4].x == 1278
        and fixture.labels[2].y == fixture.labels[4].y,
    "each split-screen view must anchor the same companion over its own camera")
assert(fixture.labels[2].red == 0.7 and fixture.labels[2].green == 0.8
        and fixture.labels[4].red == 0.7 and fixture.labels[4].blue == 0.9
        and fixture.labels[2].alpha == 1 and fixture.labels[4].alpha == 1,
    "the selected companion's name has their voice colour at full strength in each view")
fixture.labels = {}
fixture.viewportTop[1] = 120
fixture.drawWorldNames()
assert(#fixture.labels == 4 and fixture.labels[4].view == 1
        and fixture.labels[4].localX == fixture.labels[2].x
        and fixture.labels[4].localY == fixture.labels[2].y
        and fixture.labels[4].x == fixture.labels[2].x + 960
        and fixture.labels[4].y == fixture.labels[2].y + 120,
    "world-text submissions subtract both viewport origins exactly once")
fixture.viewportTop[1] = nil
fixture.labels = {}
fixture.cameraShift[0] = 1000
drawFrame()
assert(#fixture.labels == 2 and fixture.labels[2].x == 1278,
    "a name outside the first viewport must not fly across the second view")
fixture.cameraShift[0] = nil
local originalSecondPlayer = fixture.secondPlayer
fixture.secondPlayer = fixture.companion
fixture.otherCompanion = setmetatable({ x = 13, y = 11, z = 0,
    square = fixture.companion.square, speech = "",
    renderOffsetX = 6, renderOffsetY = -10 },
    { __index = fixture.companion })
fixture.records[2] = { id = "sc-beth", actor = fixture.otherCompanion,
    recruited = true, identity = { forename = "Beth" }, runtime = {} }
LivingFellows.UI.instance.selectedId = "sc-beth"
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 6 and fixture.labels[2].value == "Addy"
        and fixture.labels[4].value == "Beth"
        and fixture.labels[6].value == "Beth"
        and fixture.labels[6].x > 960,
    "a companion leading the second view sees teammates' names there, not her own")
assert(fixture.labels[2].red == 0.7 and fixture.labels[4].red == 0.9
        and fixture.labels[6].red == 0.9 and fixture.labels[2].alpha < 1
        and fixture.labels[4].alpha == 1 and fixture.labels[6].alpha == 1,
    "each name keeps its own voice colour, and only the selected one has full strength")
local originalPlayerX, originalPlayerY = fixture.player.x, fixture.player.y
fixture.player.x, fixture.player.y = 1000, 1000
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 2 and fixture.labels[2].value == "Beth"
        and fixture.labels[2].x > 960,
    "Base Watch labels must follow the camp viewer when the primary player leaves")
fixture.player.x, fixture.player.y = originalPlayerX, originalPlayerY
fixture.secondPlayer = originalSecondPlayer
fixture.splitScreen = false
Events.OnRenderTick.callback()
assert(#fixture.worldElements == 1 and fixture.worldElements[1] == firstOverlay,
    "ending a second view removes only its overlay")
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 4 and fixture.labels[2].value == "Addy"
        and fixture.labels[4].value == "Beth" and fixture.labels[2].x < 960,
    "ending Base Watch must restore the former leader's name in the single player view")
fixture.records[2] = nil
fixture.otherCompanion = nil
fixture.secondPlayer = originalSecondPlayer
fixture.splitScreen = false
LivingFellows.UI = nil
fixture.labels = {}

-- Panning the camera must not re-stack separated stationary names when a
-- screen-grid boundary passes between them.
local neighbor=setmetatable({x=20,y=11,z=0},{__index=fixture.companion})
fixture.otherCompanion=neighbor
fixture.records[2]={id="sc-beth",actor=neighbor,recruited=true,
    identity={forename="Beth"},runtime={}}
drawFrame()
local baseNameY=fixture.labels[4].y
for shift=0,-40,-1 do
    fixture.cameraShift[0]=shift fixture.labels={}
    drawFrame()
    assert(#fixture.labels==4 and fixture.labels[4].y==baseNameY,
        "camera pan must not make non-overlapping names jump; shift="..shift)
end
-- Genuine overlap still needs separation, and the spacing must survive panning.
neighbor.x=13
fixture.cameraShift[0]=0 fixture.labels={}
drawFrame()
local stackedY=fixture.labels[4].y
assert(stackedY+14<fixture.labels[2].y,"overlapping names retain readable separation")
for shift=0,-40,-1 do
    fixture.cameraShift[0]=shift fixture.labels={}
    drawFrame()
    assert(fixture.labels[4].y==stackedY,"overlap layout stays stable during camera pan")
end
fixture.records[2]=nil fixture.otherCompanion=nil fixture.cameraShift[0]=nil fixture.labels={}

Events.OnRenderTick.callback()
assert(#fixture.lines == 0, "the persistent layout must be opt-in")
assert(#fixture.foodObject.calls == 0, "disabled visualization must not touch storage")

local enabled, enabledState = Visuals.setEnabled(true)
assert(enabled == true and enabledState == true)
Events.OnRenderTick.callback()
local status = Visuals.status()
assert(#fixture.fills == 0, "world renders must not submit UI-lived area highlights")
assert(status.enabled == true and status.visibleZones == 2 and status.visibleStorages == 1,
    "only nearby records on the player's floor may enter the render cache")
assert(#fixture.lines == 8, "each visible zone needs a four-line isometric perimeter")
assert(#fixture.foodObject.calls == 2, "storage needs an outline and category color")
assert(#fixture.upperObject.calls == 0, "storage on another floor must remain untouched")
assert(fixture.foodObject.calls[1].name == "setOutlineHighlight"
        and fixture.foodObject.calls[1].args[1] == 0
        and fixture.foodObject.calls[1].args[2] == true,
    "storage highlight must be scoped to the local player")

Events.OnPreUIDraw.callback()
assert(#fixture.labels == 6 and fixture.labels[6].view == nil,
    "the UI redraw must retain base labels without a companion name")
fixture.drawWorldNames()
assert(#fixture.labels == 8, "base records and the recruited companion need shadowed labels")
assert(fixture.labels[1].value == "Camp area"
        and fixture.labels[3].value == "Workshop"
        and fixture.labels[5].value == "Food" and fixture.labels[7].value == "Addy",
    "labels must identify zones, localized storage categories, and the companion first name")
local isometricLabels = fixture.labels
local isometricLegend = fixture.legend
SCBridge = { isViewpoint3DActive = function() return true end }
fixture.labels = {}
fixture.legend = {}
fixture.fills = {}
drawFrame()
assert(#fixture.labels == 6 and fixture.labels[1].value == "Camp area"
        and fixture.labels[5].value == "Food",
    "3D compatibility must suppress only companion names, preserving base labels")
fixture.labels = isometricLabels
fixture.legend = isometricLegend
SCBridge = previousBridge

assert(#fixture.fills == 3 and fixture.fills[1].player == 0
        and fixture.fills[1].x1 == 8 and fixture.fills[1].x2 == 19
        and fixture.fills[1].alpha < fixture.fills[2].alpha
        and fixture.fills[2].red == 0.96,
    "each visible zone needs a colored floor tint, fainter for the camp area")
assert(fixture.fills[3].x1 == 13 and fixture.fills[3].y1 == 13
        and fixture.fills[3].x2 == 14 and fixture.fills[3].y2 == 14
        and fixture.fills[3].green == 0.86,
    "registered storage needs a tile in its category color under the container")
for _, line in ipairs(fixture.lines) do
    assert(line.thickness == math.floor(line.thickness),
        "Build 42 renderIsoLine takes a whole-number thickness")
end
assert(#fixture.legend == 4 and fixture.legend[1].value == "Base layout"
        and fixture.legend[2].value == "  Area" and fixture.legend[3].value == "  Work"
        and fixture.legend[3].red == 0.96 and fixture.legend[4].value == "  Food storage",
    "the legend must name each visible zone kind and storage category in its color")
fixture.legend = {}

local groupedA = { id = "zone:room-a", kind = "rest", name = "Bedroom",
    roomGroupId = "room:visual", x1 = 9, y1 = 11, x2 = 11, y2 = 12, z = 0 }
local groupedB = { id = "zone:room-b", kind = "rest", name = "Bedroom",
    roomGroupId = "room:visual", x1 = 9, y1 = 13, x2 = 9, y2 = 14, z = 0 }
fixture.summary.zoneRows[#fixture.summary.zoneRows + 1] = groupedA
fixture.summary.zoneRows[#fixture.summary.zoneRows + 1] = groupedB
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills, fixture.labels = {}, {}, {}
Events.OnRenderTick.callback()
drawFrame()
local bedroomLabels = 0
for _, label in ipairs(fixture.labels) do
    if label.value == "Bedroom" then bedroomLabels = bedroomLabels + 1 end
end
assert(#fixture.fills == 5 and bedroomLabels == 2,
    "all room rectangles receive floor tint but the grouped mark gets one shadowed label")
Visuals.flashRoom("room:visual")
fixture.fills = {}
Events.OnRenderTick.callback()
drawFrame()
assert(fixture.fills[4].alpha > 0.3 and fixture.fills[5].alpha > 0.3,
    "the complete grouped room flashes immediately after marking")
table.remove(fixture.summary.zoneRows)
table.remove(fixture.summary.zoneRows)
fixture.clock = fixture.clock + 3000
Visuals.refresh()
fixture.lines, fixture.fills, fixture.labels = {}, {}, {}

fixture.foodObject.calls = {}
fixture.clock = fixture.clock + 500
drawFrame()
assert(#fixture.foodObject.calls == 0,
    "refreshing an unchanged base must not clear its storage outline between frames")
local foodStorage = table.remove(fixture.summary.storageRows, 1)
fixture.clock = fixture.clock + 500
drawFrame()
local removedOutline = fixture.foodObject.calls[#fixture.foodObject.calls]
assert(removedOutline and removedOutline.name == "setOutlineHighlight"
        and removedOutline.args[2] == false,
    "removing a marked storage must still clear its old outline")
table.insert(fixture.summary.storageRows, 1, foodStorage)
fixture.clock = fixture.clock + 500
fixture.labels = {}
Events.OnRenderTick.callback()
assert(fixture.foodObject.calls[#fixture.foodObject.calls - 1].args[2] == true,
    "restoring marked storage must re-enable its outline")
fixture.lines, fixture.fills, fixture.labels, fixture.legend = {}, {}, {}, {}

local parkingVisual = { id = "zone:parking", kind = "parking", name = "Parking area",
    x1 = 20, y1 = 10, x2 = 22, y2 = 12, z = 0 }
fixture.summary.zoneRows[#fixture.summary.zoneRows + 1] = parkingVisual
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills, fixture.labels, fixture.legend = {}, {}, {}, {}
Events.OnRenderTick.callback()
drawFrame()
local parkingLabel, parkingLegend = false, false
for _, label in ipairs(fixture.labels) do
    if label.value == "Parking area" then parkingLabel = true end
end
for _, label in ipairs(fixture.legend) do
    if label.value == "  Parking" then parkingLegend = true end
end
assert(parkingLabel and parkingLegend and Visuals.status().visibleZones == 3,
    "a marked parking area draws its label and legend in the primary view")
fixture.summary.zoneRows[#fixture.summary.zoneRows] = nil
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills, fixture.labels, fixture.legend = {}, {}, {}, {}
Events.OnRenderTick.callback()

fixture.splitScreen = true
local previousLegendX = LivingFellows.Config._setForTests("baseLayoutLegendX", 1100)
fixture.lines, fixture.fills, fixture.labels = {}, {}, {}
Events.OnRenderTick.callback()
drawFrame()
assert(#fixture.lines == 0 and #fixture.fills == 3
        and fixture.fills[1].player == 0
        and fixture.fills[2].player == 0
        and fixture.fills[3].player == 0,
    "split-screen areas must use player-zero highlights without current-camera lines")
local splitOutline = fixture.foodObject.calls[#fixture.foodObject.calls - 1]
assert(splitOutline.name == "setOutlineHighlight"
        and splitOutline.args[1] == 0 and splitOutline.args[2] == true,
    "storage object outlines must remain scoped to the primary player in split screen")
assert(#fixture.labels == 10 and fixture.labels[1].value == "Camp area"
        and fixture.labels[3].value == "Workshop"
        and fixture.labels[5].value == "Food"
        and fixture.labels[1].x < 960 and fixture.labels[3].x < 960
        and fixture.labels[5].x < 960
        and fixture.labels[10].x > 960,
    "base area labels must stay in the primary viewport while companion names remain per view")
assert(#fixture.legend == 4 and fixture.legend[1].x < 960
        and fixture.legend[4].x < 960,
    "the base legend must move inside the narrower primary viewport")
fixture.splitScreen = false
LivingFellows.Config._setForTests("baseLayoutLegendX", previousLegendX)
Events.OnRenderTick.callback()
fixture.lines, fixture.fills, fixture.labels, fixture.legend = {}, {}, {}, {}

fixture.companion.square.visible = false
fixture.companion.square.couldSee = false
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 8 and fixture.labels[8].value == "Addy",
    "a companion's name must stay through a wall and outside the view cone")
fixture.records[1].recruited = false
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 6, "somebody outside the squad has no name")
fixture.records[1].recruited = true
fixture.companion.square.visible = true
fixture.companion.square.couldSee = true
fixture.companion.speech = "One zombie ahead."
fixture.companion.speaking = true
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 8 and fixture.labels[8].value == "Addy",
    "native lifted speech must keep the companion's identifying name visible")
fixture.companion.speaking = false
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 8 and fixture.labels[8].value == "Addy",
    "a retained say line must not hide the name after speech ends")
fixture.companion.speech = ""
fixture.companion.square.visible = false
fixture.companion.alpha = 1
fixture.companion.targetAlpha = 0
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 8 and fixture.labels[8].value == "Addy",
    "line of sight and rendered alpha should keep a visible companion named")
fixture.companion.alpha = 0
fixture.labels = {}
drawFrame()
assert(#fixture.labels == 6, "a fully faded companion must not receive a name")
fixture.companion.square.visible = true
fixture.companion.alpha = 1
fixture.companion.targetAlpha = 1

Visuals.focus("zone", "zone:work")
fixture.lines = {}
Events.OnRenderTick.callback()
local focusedLines = 0
for _, line in ipairs(fixture.lines) do
    if line.thickness == 4 then focusedLines = focusedLines + 1 end
end
assert(focusedLines == 4, "the selected zone must use a stronger perimeter")

Visuals.focus("storage", "storage:food")
fixture.foodObject.calls = {}
Events.OnRenderTick.callback()
local finalColor = fixture.foodObject.calls[#fixture.foodObject.calls]
assert(finalColor.name == "setOutlineHighlightCol"
        and finalColor.args[2] == 1 and finalColor.args[3] == 1
        and finalColor.args[4] == 1,
    "the selected storage container must use a white focus outline")

Visuals.setEnabled(false)
local clearCall = fixture.foodObject.calls[#fixture.foodObject.calls]
assert(clearCall.name == "setOutlineHighlight" and clearCall.args[2] == false,
    "turning visualization off must clear owned object outlines")
assert(Visuals.status().focusId == nil, "turning visualization off must clear focus")

fixture.draft = { kind = "work", first = { x = 11, y = 11, z = 0 } }
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and #fixture.circles == 2,
    "zone creation needs a live perimeter and two corner markers even while layout is hidden")
assert(fixture.lines[1].red < 1,
    "a valid draft inside the camp must retain its zone color")

fixture.draft.lockedEndpoint = { x = 15, y = 14, z = 0 }
fixture.mouseX, fixture.mouseY = 500, 500
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and #fixture.circles == 2
        and fixture.circles[2].x == 15.5 and fixture.circles[2].y == 14.5
        and fixture.lines[1].red < 1,
    "a right-clicked endpoint must remain fixed while the mouse navigates the menu")

fixture.draft = { kind = "parking", first = { x = 20, y = 11, z = 0 },
    lockedEndpoint = { x = 22, y = 12, z = 0 } }
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and fixture.lines[1].red < 1,
    "a driveway draft uses parking validation outside the camp boundary")
fixture.draft.lockedEndpoint = { x = 40, y = 12, z = 0 }
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and fixture.lines[1].red == 1,
    "an out-of-band driveway previews as invalid")
fixture.draft = { kind = "work", first = { x = 11, y = 11, z = 0 } }

fixture.draft.lockedEndpoint = nil
fixture.mouseX, fixture.mouseY = 500, 500
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and fixture.lines[1].red == 1
        and fixture.lines[1].green == 0.08,
    "an invalid draft outside the camp must preview in red")

ISCoordConversion = nil
IsoUtils = {
    XToIso = function(x) return x / 10 end,
    YToIso = function(_, y) return y / 10 end,
    XToScreen = function(x) return x * 10 + 3 end,
    YToScreen = function(_, y) return y * 10 + 4 end,
}
function getCameraOffX() return 3 end
function getCameraOffY() return 4 end
fixture.mouseX, fixture.mouseY = 140, 160
fixture.lines, fixture.circles = {}, {}
Events.OnRenderTick.callback()
assert(#fixture.lines == 4 and #fixture.circles == 2
        and fixture.lines[1].red < 1,
    "native IsoUtils projection must support clients without the server-side helper")

fixture.draft = nil
local previousCell = getCell
getCell = function() return { getGridSquare = function(_, x, y, z)
    if x == 12 and y == 12 and z == 0 then return {} end
    return nil
end } end
local ghosts, barricadeGhosts = 0, 0
LivingFellows.ConstructionPlanner = {
    renderBuildGhost = function(recipe, face, x, y, z)
        assert((recipe == "wood_wall" and face == 2
                or recipe == "wood_floor" and face == 1)
            and x == 12 and y == 12 and z == 0)
        ghosts = ghosts + 1
        return true
    end,
    renderBarricadeGhost = function(row, color, alpha)
        assert(row.type == "barricade" and row.x == 12 and row.y == 12
            and row.z == 0 and row.north == true and row.side == "opposite"
            and color.r > 0 and alpha > 0)
        barricadeGhosts = barricadeGhosts + 1
        return true
    end,
}
fixture.summary.constructionRows = { {
    id = "job:barricade", type = "barricade",
    x = 12, y = 12, z = 0, north = true, side = "opposite",
    state = "pending",
}, {
    id = "job:blueprint", type = "build", kind = "wall",
    x = 12, y = 12, z = 0, face = 2,
    stages = { "wood_frame", "wood_wall" }, state = "pending",
}, {
    id = "job:floor", type = "build", kind = "floor",
    x = 12, y = 12, z = 0, face = 1,
    stages = { "wood_floor" }, state = "pending",
} }
fixture.summary.blueprints = true
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills = {}, {}
Events.OnRenderTick.callback()
assert(ghosts == 2 and barricadeGhosts == 1,
    "queued builds and barricades must render outside Base Layout mode")
assert(#fixture.fills == 0, "construction tints must also wait for the UI redraw")
Events.OnPreUIDraw.callback()
assert(#fixture.lines == 8 and #fixture.fills == 1
        and fixture.lines[1].x1 == 12 and fixture.lines[1].y1 == 12
        and fixture.lines[1].x2 == 13 and fixture.lines[1].y2 == 12
        and fixture.lines[2].z1 == 1 and fixture.lines[3].z2 == 1
        and fixture.fills[1].x1 == 12 and fixture.fills[1].x2 == 13,
    "wall plans need an upright edge and floor plans a filled tile after placement")
fixture.splitScreen = true
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills = {}, {}
Events.OnRenderTick.callback()
Events.OnPreUIDraw.callback()
assert(ghosts == 2 and barricadeGhosts == 1
        and #fixture.lines == 0 and #fixture.fills == 3
        and fixture.fills[1].player == 0
        and fixture.fills[2].player == 0
        and fixture.fills[3].player == 0,
    "split-screen construction guides must stay in the player view without shared ghost sprites")
fixture.splitScreen = false
fixture.summary.blueprints = false
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills = {}, {}
Events.OnRenderTick.callback()
Events.OnPreUIDraw.callback()
assert(ghosts == 2 and barricadeGhosts == 1
        and #fixture.lines == 0 and #fixture.fills == 0,
    "hidden construction blueprints must stop rendering")
assert(#fixture.reports == 0, "normal rendering must not emit diagnostics")
fixture.summary.blueprints = true
LivingFellows.ConstructionPlanner.renderBarricadeGhost = function()
    error("test sprite failure")
end
fixture.clock = fixture.clock + 500
Events.OnRenderTick.callback()
assert(ghosts == 4 and #fixture.reports == 1
        and fixture.reports[1][1] == "base-visuals-barricade",
    "one broken barricade ghost must not suppress the next build ghost")
fixture.summary.constructionRows = {}
Visuals.refresh()
fixture.clock = fixture.clock + 500
fixture.lines, fixture.fills = {}, {}
Events.OnRenderTick.callback()
Events.OnPreUIDraw.callback()
assert(#fixture.lines == 0 and #fixture.fills == 0 and ghosts == 4,
    "removing a saved plan must clear its persistent guide")
fixture.reports = {}
LivingFellows.ConstructionPlanner = nil
getCell = previousCell
assert(Visuals.reset() == true and #fixture.worldElements == 0,
    "reset must detach the world label overlay")
Events.OnRenderTick.callback()
assert(#fixture.worldElements == 1, "an installed renderer can register again after reset")
local removed, removeReason = Visuals.remove()
assert(removed == true and removeReason == "removed")
assert(Events.OnRenderTick.callback == nil and Events.OnPreUIDraw.callback == nil)
assert(#fixture.worldElements == 0, "removal must detach every world label overlay")
assert(Visuals.isInstalled() == false)
assert(#fixture.reports == 0, "normal rendering must not emit diagnostics")
