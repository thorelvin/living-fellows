-- SPDX-License-Identifier: MIT

local Map = LivingFellows and LivingFellows.CompanionMap
assert(Map, "SCCompanionMap must be loaded before this test")

local fixture = SCCompanionMapFixture
fixture.records[1] = {
    id = "joined-alice", recruited = true,
    identity = { forename = "Alice" },
    actor = { x = 10, y = 20, z = 0, name = "Wrong Name" },
}
fixture.records[2] = {
    id = "neutral-bob", recruited = false,
    identity = { forename = "Bob" },
    actor = { x = 12, y = 22, z = 0, name = "Bob Neutral" },
}
fixture.records[3] = {
    id = "dead-cara", recruited = true,
    identity = { forename = "Cara" },
    actor = { x = 14, y = 24, z = 0, name = "Cara Dead", dead = true },
}
fixture.records[4] = {
    id = "joined-daryl", recruited = true, factionId = "departed-household",
    actor = { x = 30, y = 40, z = 0, name = "Daryl Dixon" },
}
fixture.factions[1] = {
    id = "faction-rangers", name = "Ashwood Rangers", discovered = true,
    lifecycle = "settled", standing = "Trusted",
    location = { coordinates = { x = 60, y = 35, z = 0 } },
    house = { anchor = { x = 1, y = 1, z = 0 } },
}
fixture.factions[2] = {
    id = "faction-hidden", name = "Hidden Household", discovered = false,
    lifecycle = "settled", standing = "Wary",
    location = { coordinates = { x = 70, y = 45, z = 0 } },
}
fixture.factions[3] = {
    id = "faction-destroyed", name = "Lost Patrol", discovered = true,
    lifecycle = "destroyed", standing = "Wary",
    house = { anchor = { x = 80, y = 55, z = 0 } },
}
fixture.factions[4] = {
    id = "faction-hostile", name = "Red Knives", discovered = true,
    lifecycle = "hostile", standing = "Hostile",
    house = { anchor = { x = 95, y = 65, z = 0 } },
}
fixture.factions[5] = {
    id = "faction-bandit", name = "The Ash Creek Jackals", discovered = true,
    archetype = "bandit_camp", lifecycle = "settled", standing = "Hostile",
    location = { coordinates = { x = 120, y = 75, z = 0 } },
}

local rows = Map.rows()
assert(#rows == 2, "only living recruited companions belong on the minimap")
assert(rows[1].name == "Alice" and rows[1].id == "joined-alice")
assert(rows[2].name == "Daryl" and rows[2].id == "joined-daryl")

local identity = fixture.records[1].identity
identity.nameText = { forename = { translate = "UI_Folk_MapName" } }
fixture.factions[1].oddball = { id = "fixture.name:map" }
local reads, language = 0, "PTBR"
LivingFellows.AddonText = { localeToken = function() reads = reads + 1 return language end }
LivingFellows.FolkIdentity = { nameParts = function(record, locale)
    assert(record == identity and locale == language)
    return locale == "PTBR" and "Alicia" or "Alice"
end }
LivingFellows.Factions.displayName = function(group, locale)
    assert(locale == language)
    if group.oddball and locale == "PTBR" then return "Patrulha Ashwood" end
    return group.name
end
assert(Map.rows()[1].name == "Alicia" and Map.factionRows()[1].name == "Patrulha Ashwood" and reads == 2)
language = "EN"
assert(Map.rows()[1].name == "Alice" and Map.factionRows()[1].name == "Ashwood Rangers" and reads == 4)
identity.nameText, fixture.factions[1].oddball = nil, nil
LivingFellows.AddonText, LivingFellows.FolkIdentity, LivingFellows.Factions.displayName = nil, nil, nil

local viewer = {}
getSpecificPlayer = function(index) return index == 0 and viewer or nil end
LivingFellows.Expedition = {
    isMember = function(actor)
        return actor == fixture.records[1].actor
            or actor == fixture.records[4].actor
    end,
    playerCanObserve = function(actor, player)
        assert(player == viewer, "map visibility uses the local player's sight")
        return actor == fixture.records[4].actor
    end,
}
rows = Map.rows()
assert(#rows == 1 and rows[1].id == "joined-daryl",
    "the map hides an unseen expedition member but retains a visible one")
LivingFellows.Expedition = nil

local map = {
    width = 180,
    height = 120,
    mapAPI = {
        worldToUIX = function(_, x) return x + 5 end,
        worldToUIY = function(_, _, y) return y + 5 end,
    },
    rectangles = {},
    labels = {},
    textures = {},
}

function map:drawRect(x, y, width, height, alpha, red, green, blue)
    self.rectangles[#self.rectangles + 1] = {
        x = x, y = y, width = width, height = height,
        alpha = alpha, red = red, green = green, blue = blue,
    }
end

function map:drawText(value, x, y)
    self.labels[#self.labels + 1] = { value = value, x = x, y = y }
end


function map:drawTextureScaled(texture, x, y, width, height, alpha, red, green, blue)
    self.textures[#self.textures + 1] = {
        texture = texture, x = x, y = y, width = width, height = height,
        alpha = alpha, red = red, green = green, blue = blue,
    }
end

local factionRows = Map.factionRows()
assert(#factionRows == 3, "only known living factions belong on the world map")
assert(factionRows[1].name == "Ashwood Rangers" and factionRows[1].x == 60,
    "persisted location coordinates must take precedence over the house fallback")
assert(factionRows[2].name == "Red Knives" and factionRows[2].x == 95,
    "the house anchor must remain a compatibility fallback")
assert(factionRows[3].name == "The Ash Creek Jackals"
        and factionRows[3].archetype == "bandit_camp",
    "discovered bandit camps retain their archetype in map rendering data")

local stockClose = ISWorldMap.close
local previousUp=ISWorldMap.onMouseUp
local stockUps=0
ISWorldMap.onMouseUp=function()stockUps=stockUps+1 return false end
local installed, installReason = Map.install()
assert(installed == true and installReason == "installed")
assert(ISWorldMap.close == stockClose, "install leaves the stock map close method untouched")
ISMiniMapInner.render(map)
assert(map.baseRendered == true and fixture.baseRenderCount == 1,
    "the vanilla multiplayer-style map render must remain in the chain")
assert(#map.rectangles == 4, "each recruited companion needs one red dot with a core")
assert(#map.labels == 4, "each recruited companion needs a shadowed first-name label")
assert(map.labels[1].value == "Alice" and map.labels[3].value == "Daryl")
assert(#fixture.reports == 0, "the minimap overlay must render without diagnostics")

ISWorldMap.render(map)
assert(map.worldMapBaseRendered == true and fixture.worldMapBaseRenderCount == 1,
    "the vanilla full world-map render must remain in the chain")
assert(#map.textures == 3, "each known living faction needs one native house symbol")
assert(map.textures[1].texture.path == "media/ui/LootableMaps/map_house.png")
assert(map.textures[1].width == 16 and map.textures[1].height == 16)
assert(map.textures[2].red > map.textures[2].green,
    "hostile faction houses must be visually distinguishable")
assert(map.textures[3].red > map.textures[2].red,
    "bandit camps need a stronger red house marker than other hostile factions")
assert(#map.labels == 10, "faction names need the same readable small-font shadow treatment")
assert(map.labels[5].value == "Ashwood Rangers" and map.labels[7].value == "Red Knives")
assert(map.labels[9].value == "The Ash Creek Jackals")
assert(#fixture.reports == 0, "the world-map overlay must render without diagnostics")
assert(Map.lastFactionDrawCount == 3,
    "the live harness must be able to confirm the actual world-map draw count")

local previousPicker=LivingFellows.ExpeditionMap
local clicks=0
LivingFellows.ExpeditionMap={click=function()clicks=clicks+1 return true end}
map.dragging,map.dragMoved=true,false
ISWorldMap.onMouseUp(map,20,20)
assert(clicks==1 and not map.dragging and stockUps==0,"a stationary map click selects an area corner")
map.dragging,map.dragMoved=true,true
ISWorldMap.onMouseUp(map,30,30)
assert(clicks==1 and stockUps==1,"a map pan reaches the stock handler without selecting a corner")
map.dragging,map.dragMoved=true,false
map.symbolsUI={currentTool={}}
ISWorldMap.onMouseUp(map,30,30)
assert(clicks==1 and stockUps==2,"native symbol editing keeps its mouse event")
map.symbolsUI=nil
map.isMouseOverChild=function()return true end
ISWorldMap.onMouseUp(map,30,30)
assert(clicks==1 and stockUps==3,"clicking map controls cannot select a corner behind them")
local previousNotes=LivingFellows.ExpeditionNotesUI
local notesClicks=0
LivingFellows.ExpeditionNotesUI={click=function(_,x,y,nativeMarker)
    notesClicks=notesClicks+1
    return not nativeMarker or x==31
end}
LivingFellows.ExpeditionMap={click=function()return false end}
map.isMouseOverChild=nil
map.dragging,map.dragMoved=true,false
ISWorldMap.onMouseUp(map,30,30)
assert(notesClicks==1 and stockUps==3,"a note receives an otherwise unhandled map click")
map.dragging,map.dragMoved=true,false
map.mouseOverStashMap={}
ISWorldMap.onMouseUp(map,30,30)
assert(notesClicks==2 and stockUps==4,"the notes overlay can yield to a native stash marker")
map.dragging,map.dragMoved=true,false
ISWorldMap.onMouseUp(map,31,30)
assert(notesClicks==3 and stockUps==4,"the notes overlay can own controls over a native stash marker")
local notesClosed, pickerClosed = 0, 0
function map:isVisible() return self.visible end
LivingFellows.ExpeditionNotesUI = { closed = function(closedMap)
    assert(closedMap == map)
    notesClosed = notesClosed + 1
end }
LivingFellows.ExpeditionMap = { closed = function(closedMap)
    assert(closedMap == map)
    pickerClosed = pickerClosed + 1
end }
ISWorldMap_instance = map
ISWorldMap.IsAllowed = function() return true end
ISWorldMap.ShowWorldMap = function() map.visible = true end
setmetatable(map, { __index = ISWorldMap })
assert(Map.openWorldMap() == map)
local requested
map.mapAPI.centerOn = function(_, x, y) requested = {x,y} end
map.mapAPI.setZoom = function(_, zoom) requested[3] = zoom end
local stockOpen = ISWorldMap.ShowWorldMap
ISWorldMap.ShowWorldMap = function() error("a visible stock map does not need to be reopened") end
assert(Map.openWorldMap(12, 13, 14) == map and requested[1] == 12 and requested[2] == 13
    and requested[3] == 14, "reuse and center an already-visible stock world map")
ISWorldMap.ShowWorldMap = stockOpen
map:close()
assert(notesClosed == 0 and pickerClosed == 0, "stock close returns before the LF observer")
fixture.renderTick()
fixture.renderTick()
assert(notesClosed == 1 and pickerClosed == 1, "a stock close settles both LF owners exactly once")
assert(Map.openWorldMap() == map and Map.closeWorldMap(map))
fixture.renderTick()
assert(notesClosed == 2 and pickerClosed == 2, "an explicit LF close settles before its caller returns")
ISWorldMap.ShowWorldMap = function() error("restricted stock open") end
local denied, why = Map.openWorldMap()
assert(not denied and why == "map_open_unavailable" and not map:isVisible(),
    "a refused open never adopts the stale native map")
LivingFellows.ExpeditionMap=previousPicker
LivingFellows.ExpeditionNotesUI=previousNotes
local removed, removeReason = Map.remove()
assert(removed == true and removeReason == "removed")
assert(not fixture.renderTick and ISWorldMap.close == stockClose,
    "removing the companion map detaches only its own observer")
assert(ISMiniMapInner.render ~= nil)
assert(ISWorldMap.render ~= nil)
ISWorldMap.onMouseUp=previousUp
