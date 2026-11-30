-- SPDX-License-Identifier: MIT
local SC,F=LivingFellows,BasePolicyFixture
local M,T=SC.ExpeditionMap,SC.ExpeditionTargets
local oldText,oldButton=SC.UI.text,ISButton
local oldResolve=T.resolveAtPoint
local oldValidate,oldWoodArea=T.validate,T.resolveWoodArea
T.resolveAtPoint=function()error("map render must not query destinations")end
SC.UI.text=function(key,...)
    if key=="UI_SC_Map_Instructions" then return "Scout a building: right-click a location. Drag to pan; scroll to zoom. Range: 5000 tiles. Beyond 200 tiles, the location must be visited or revealed on your map." end
    if key=="UI_SC_Map_TargetSummary" then return "Selected woodland near Oak Street | 4895 tiles | Known on your map; conditions checked on arrival" end
    return key
end
ISButton={new=function(_,x,y,w,h)
    return {x=x,y=y,width=w,height=h,initialise=function()end,
        setX=function(self,value)self.x=value end,setY=function(self,value)self.y=value end,
        getY=function(self)return self.y end,setEnable=function(self,v)self.enabled=v end}
end}
local checks=0
for _,size in ipairs({{1280,720},{1366,768},{1920,1080},{2560,1440}}) do
    for _,fontHeight in ipairs({16,24,32}) do
        F.fontHeight=fontHeight
        local rectangles,children={},{}
        local map={width=size[1],height=size[2]}
        function map:getWidth()return self.width end
        function map:getHeight()return self.height end
        function map:addChild(child)children[#children+1]=child end
        function map:removeChild()end
        function map:drawRect(x,y,w,h)rectangles[#rectangles+1]={x=x,y=y,width=w,height=h}end
        function map:drawText()end
        function map:drawLine2(x,y,x2,y2)assert(x==x and y==y and x2==x2 and y2==y2)end
        map.mapAPI={worldToUIX=function(_,x,y)return (x-y)*0.05+map.width/2 end,
            worldToUIY=function(_,x,y)return (x+y)*0.025+map.height/2 end}
        map.keyUI={isVisible=function()return true end,getX=function()return 10 end,getWidth=function()return 300 end}
        map.symbolsUI={isVisible=function()return true end,getX=function()return map.width-300 end}
        local actor={getX=function()return 100 end,getY=function()return 100 end}
        M.session={map=map,owner={},kind="wood",context=function()return T.context(actor,"drive")end,
            highlight={anchor={x=110,y=110,z=0},workBounds={x1=78,y1=78,x2=142,y2=142},label="Woodland",distance=4895,mapKnown=true}}
        M.render(map)
        assert(rectangles[1].x>=322 and rectangles[1].x+rectangles[1].width<=map.width-312,
            "instruction banner leaves the native legend and symbols visible")
        local back=children[1]
        assert(back and back.x>=0 and back.y>=0 and back.x+back.width<=map.width and back.y+back.height<=map.height,
            "Back control remains on screen")
        local card=rectangles[#rectangles]
        assert(card.x>=0 and card.x+card.width<=map.width and card.y+card.height<=back.y,
            "wrapped selection card fits above the controls")
        M.render(map)
        assert(#children==3,"redraw reuses the logging picker controls")
        M.reset()
        checks=checks+1
    end
end
do
    local choices, closed, shown = {}, 0, false
    local actor = { getX = function() return 100 end, getY = function() return 100 end }
    local map = { mapAPI = {
        uiToWorldX = function(_, x) return x end, uiToWorldY = function(_, _, y) return y end,
    } }
    map.close = function()
        closed = closed + 1
        M.closed(map)
    end
    local owner = { setVisible = function(_, value) shown = value end, bringToTop = function() end }
    local context = function() return T.context(actor, "road") end
    M.session = { map = map, owner = owner, kind = "scout", context = context,
        draft = { kind = "scout" }, accept = function(target) choices[#choices + 1] = target end }
    T.resolveAtPoint = function(kind, point)
        if point.x < 101 then return nil, "map_target_not_building" end
        return { version = 1, kind = kind, label = "Farmhouse", id = "101:109:109:117", anchor = point }
    end
    local validated
    T.validate = function(target, ctx)
        validated = ctx.actor == actor
        return target
    end
    assert(M.click(map, 100, 110) and M.session.error == "map_target_not_building" and closed == 0,
        "clicking the wrong ground explains why without closing or accepting the picker")
    assert(M.click(map, 102, 110) and validated and closed == 1 and shown
        and #choices == 1 and choices[1].id == "101:109:109:117",
        "one valid click returns a validated destination to the planner")
end
do
    local mode, now = "straight", 1000
    local oldUtil = SC.GameplayUtil
    local oldExpedition = SC.ExpeditionPrototype
    SC.GameplayUtil = { nowMs = function() return now end }
    local actor = { getX = function() return 100 end, getY = function() return 100 end }
    local map = { getWidth = function() return 1280 end, getHeight = function() return 720 end,
        drawRect = function() end, drawText = function() end, addChild = function() end, removeChild = function() end,
        mapAPI = { uiToWorldX = function(_, x) return x end, uiToWorldY = function(_, _, y) return y end,
            worldToUIX = function(_, x) return x end, worldToUIY = function(_, _, y) return y end } }
    local session = { map = map, owner = {}, kind = "wood", draft = { kind = "wood" },
        context = function() return T.context(actor, mode) end }
    T.resolveWoodArea = function(bounds)
        if bounds.x1 == 100 then return nil, "wood_area_protected" end
        return { version = 2, kind = "wood", workBounds = bounds, distance = 12 }
    end
    M.session = session
    M.render(map)
    assert(not session.useButton.enabled and not session.redrawButton.enabled,
        "logging controls start unavailable while there is nothing to use or redraw")
    assert(M.click(map, 100, 100) and session.redrawButton.enabled and not session.useButton.enabled)
    assert(M.click(map, 109, 110) and session.error == "wood_area_protected" and not session.useButton.enabled)
    assert(M.click(map, 110, 110) and session.firstCorner.x == 110 and not session.bounds and not session.error,
        "the next click starts a fresh area after a validation failure")
    assert(M.click(map, 118, 118) and session.useButton.enabled and session.redrawButton.enabled,
        "a valid walking area can be used immediately")
    M.redraw(map)
    assert(not session.useButton.enabled and not session.redrawButton.enabled,
        "redraw clears the area and disables both actions immediately")
    mode = "drive"
    SC.ExpeditionPrototype = { previewWoodAreaStop = function()
        if now == 1000 then return nil, "wood_area_route_pending" end
        if now == 1200 then return nil, "wood_area_car_reach" end
        return { exit = { x = 116, y = 116, z = 0 } }
    end }
    assert(M.click(map, 110, 110) and M.click(map, 118, 118) and not session.useButton.enabled)
    M.update(map)
    assert(not session.useButton.enabled and session.pendingPreview and M.click(map, 114, 115)
        and session.firstCorner.x == 110, "a pending car route neither confirms nor clears a selection")
    now = 1200
    M.update(map)
    assert(not session.useButton.enabled and M.click(map, 112, 112) and session.firstCorner.x == 112,
        "a final car route failure also allows direct correction")
    assert(M.click(map, 121, 121))
    now = 1400
    M.update(map)
    assert(session.useButton.enabled and session.workStop.x == 116,
        "the exact verified road stop enables the driving area")
    M.reset()
    SC.GameplayUtil, SC.ExpeditionPrototype = oldUtil, oldExpedition
end
T.resolveAtPoint,SC.UI.text,ISButton=oldResolve,oldText,oldButton
T.validate,T.resolveWoodArea=oldValidate,oldWoodArea
F.fontHeight=16
SC_TEST_REPORT=(SC_TEST_REPORT or "").."; Map layout: "..checks.." resolution/font cases, rotated coordinates, query-free redraw and destination selection PASS"
