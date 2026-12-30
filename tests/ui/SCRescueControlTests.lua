-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, MEDICAL_CONTEXT_TEST
local player = getSpecificPlayer(0)
local actor = T and T.patient or { id = "patient" }
local row = { id = actor.id, actor = actor, alive = true, available = true, recruited = true,
    distance = 1, order = "follow", intent = "waiting_for_help", activity = "waiting_for_help" }
local current = { id = row.id, actor = actor, recruited = true }
local checks, calls, steps = 0, {}, 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "rescue controls " .. checks .. " " .. message)
end
local function equal(value, expected, message) check(value == expected, message .. " got " .. tostring(value)) end
local state, unsafe, link, fail
local revision = 0
SC.Registry = { byId = function(id) if id == row.id then return current end end,
    idOf = function(a) return a.id end, living = function() return { actor } end }
SC.Commands = { issue = function() error("care must not issue an ordinary order") end,
    blocksOrder = function(a, command)
        return a == actor and state ~= nil and (command == "follow" or command == "board_vehicle")
    end }
SC.Rescue = {
    revision = function() return revision end,
    status = function(a, p) if a == actor and p == player then return state end end,
    available = function(a, p, action)
        if unsafe then return false, "UI_SC_Disabled_Unavailable" end
        return a == actor and p == player
    end,
    act = function(a, p, action)
        check(a == actor and p == player, "actor and player bound")
        calls[#calls+1] = action
        if fail then return false, "UI_SC_Disabled_CommandService" end
        return true
    end,
    linked = function(p) if p == player then return link end end,
}
state = "down"
local ok, reason = SC.Interaction.availability(row, "follow", player)
check(ok == false and reason == "UI_SC_Feedback_cannot_walk_cause", "quick movement disabled")
if T then
    local close = T.installNativeMenus()
    local menu = T.nativeMenu()
    T.nativeRoot = menu
    local foreign = menu:addOption("ordinary", nil, function() end)
    local square = T.square(11, 11)
    local selected = square
    function getCell() return { getGridSquare = function(_, x, y, z)
        if x == 11 and y == 11 and z == 0 then return selected end
    end } end
    function screenToIsoX() return 11.25 end
    function screenToIsoY() return 11.25 end
    menu.requestX, menu.requestY = 1, 1
    local function find(child, key)
        for _, v in ipairs(child.options) do
            if v.scMenuKey == key then return v end
            if v.subOption then
                local found = find(child:getSubMenu(v.subOption), key)
                if found then return found end
            end
        end
    end
    local function build()
        SC.UIContext.fillWorldObjectContextMenu(0, menu, {actor}, false)
        check(menu.options[1] == foreign, "ordinary option retained")
        return find(menu, "care:carry"), find(menu, "care:help_walk"), find(menu, "care:set_down"), find(menu,"care:walk")
    end
    local function click(option)
        return option.onSelect(option.target, option.param1, option.param2, option.param3)
    end
    do
        local hits = 0
        SC.Rescue.onMattress = function(a, tile)
            hits = hits + 1
            return a == actor and tile == square
        end
        local function mattress(objects)
            -- The selected recruit can have a care submenu on ordinary ground.
            -- Only a direct hit gets this person's top-level Talk shortcut.
            local root = T.nativeMenu()
            T.nativeRoot = root
            root.requestX, root.requestY = 1, 1
            SC.UIContext.fillWorldObjectContextMenu(0, root, objects, false)
            local matched
            for _, option in ipairs(root.options) do
                if option.scMenuKey == "talk:" .. row.id then matched = find(root, "care:carry") end
            end
            T.nativeRoot = menu
            return matched
        end
        check(mattress({ actor }) and hits == 0, "explicit actor precedes the mattress")
        selected = actor:getSquare()
        check(mattress({}) and hits == 0, "physical post precedes the mattress")
        selected = T.square(11, 11)
        check(not mattress({}) and hits > 0, "unrelated tile has no direct patient shortcut")
        selected = square
        local option = mattress({})
        check(option and not option.isDisabled and menu.options[1] == foreign, "mattress offers the patient's care menu")
        SC.Rescue.onMattress = nil
    end
    local carry, help, stop, destination = build()
    check(carry and not help and not stop and not destination, "down only offers carry")
    local quick = find(menu, "leaf:" .. row.id .. ":follow")
    check(quick and quick.isDisabled and quick.onSelect == nil, "world Follow disabled")
    check(find(menu, "leaf:" .. row.id .. ":open_inventory"), "inventory preserved")
    click(carry)
    equal(calls[1], "carry", "carry dispatch")
    unsafe = true
    click(carry)
    check(#calls == 1 and player.note == "UI_SC_Disabled_Unavailable", "later wall blocks click")
    carry = build()
    check(carry.isDisabled and carry.onSelect == nil, "disabled carry without reach")
    unsafe, state = false, "assisted"
    carry, help, stop, destination = build()
    check(carry and help and not stop and not destination, "both choices after treatment")
    current.actor = T.selected
    click(help)
    check(#calls == 1 and player.note == "UI_SC_Context_Changed", "replacement under same id refused")
    current.actor = actor
    current.recruited = false
    click(help)
    equal(#calls, 1, "no care after dismissal")
    current.recruited = true
    state = "down"
    click(help)
    equal(#calls, 1, "old help button rejected after splint removed")
    state = "assisted"
    click(help)
    check(calls[2] == "help_walk" and player.note == "UI_SC_Rescue_PickDestination", "help and destination hint")
    state, link = "carry", actor
    carry, help, stop, destination = build()
    check(not carry and not help and stop and stop.name == "UI_SC_Rescue_SetDown" and not destination,
        "carry only offers set down")
    click(stop)
    equal(calls[3], "set_down", "set down dispatch")
    state = "help_walk"
    click(stop)
    equal(#calls, 3, "old release cannot stop another kind of contact")
    carry, help, stop, destination = build()
    check(not carry and not help and stop and stop.name == "UI_SC_Rescue_StopHelping" and destination,
        "linked walk shows stop and destination")
    click(stop)
    equal(calls[4], "set_down", "stop dispatch")
    SC.Rescue.walkWith = function(a,p,s)
        check(a == actor and p == player and s == square, "walk with exact linked pair and projected square")
        steps = steps + 1
        if fail then return false, "UI_SC_Disabled_CommandService" end
        return true
    end
    link = T.selected
    click(destination)
    equal(steps, 0, "replaced partner cannot inherit destination")
    link, state = actor, "carry"
    click(destination)
    equal(steps, 0, "carrying cannot inherit an assisted destination")
    state, selected = "help_walk", T.square(11,11)
    click(destination)
    equal(steps, 0, "replaced square refused")
    selected = nil
    click(destination)
    equal(steps, 0, "unloaded square refused")
    selected, fail = square, true
    click(destination)
    check(steps == 1 and player.note == "UI_SC_Disabled_CommandService", "walk refusal reason")
    fail = false
    click(destination)
    equal(steps, 2, "walk accepted")
    check(not find(menu, "care:release"), "no duplicate stop for recruits")
    current.recruited, current.rescueLeg = false, "left"
    build()
    local letGo = find(menu, "care:release")
    check(letGo and letGo.name == "UI_SC_Rescue_StopHelping", "visitor has stop without a dashboard")
    click(letGo)
    equal(calls[5], "set_down", "visitor stop")
    revision = revision + 1
    click(letGo)
    click(destination)
    check(#calls == 5 and steps == 2, "new grip rejects both old controls")
    state, unsafe = "carry", true
    build()
    letGo = find(menu, "care:release")
    check(letGo and letGo.isDisabled and not letGo.onSelect, "disabled while lowering unsafe")
    selected, unsafe = nil, false
    build()
    letGo = find(menu, "care:release")
    check(letGo and letGo.name == "UI_SC_Rescue_SetDown", "no destination required to release visitor")
    current.actor = T.selected
    click(letGo)
    equal(#calls, 5, "visitor identity rechecked")
    current.actor = actor
    click(letGo)
    equal(calls[6], "set_down", "visitor set down")
    current.recruited, current.rescueLeg, state = true, nil, "help_walk"
    selected = nil
    carry, help, stop, destination = build()
    check(not destination, "no walk to a fallback object when projected tile unloaded")
    link, selected = nil, square
    carry, help, stop, destination = build()
    check(not destination, "no stale destination after unlink")
    state = nil
    carry, help, stop, destination = build()
    check(not carry and not help and not stop and not destination, "ordinary menu restored")
    quick = find(menu, "leaf:" .. row.id .. ":follow")
    check(quick and quick.onSelect ~= nil and not quick.isDisabled, "Follow restored")
    SC.Rescue = nil
    carry, help, stop, destination = build()
    check(not carry and not help and not stop and not destination, "ordinary menu with no service")
    close()
else
    ISButton = ISPanel:derive("ISButton")
    function ISButton:new(x,y,w,h,label,target,callback)
        local b = ISPanel.new(self,x,y,w,h)
        b.title,b.target,b.callback=label,target,callback
        return b
    end
    function ISButton:setEnable(ok) self.enable = ok end
    local detail = BasePolicyFixture.classes.SCUIDetail:new(0,0,500,300,{ selectedRow = row })
    detail.tab = "loadout"
    local function noop(self, panel, y) return y end
    detail.addCommand, detail.addSection, detail.addInformationLine = noop, noop, noop
    detail.addCommandSelector, detail.addBooleanCommand = noop, noop
    local function render(expected)
        detail.content = ISPanel:new(0,0,500,300)
        detail:buildLoadout(detail.content, row)
        equal(#detail.content.childrenInOrder, expected, "loadout buttons")
        return detail.content.childrenInOrder[1], detail.content.childrenInOrder[2]
    end
    local function click(button)
        button.callback(button.target, button)
    end
    local UI = SC.UI
    local function orders()
        local selector, held
        detail.addInformationLine = function(self, panel, y, key, value)
            if key == "UI_SC_Info_Order" then held = value end
            return y
        end
        detail.addCommandSelector = function(self, panel, y, key)
            if key == "UI_SC_Select_MainOrder" then selector = true end
            return y
        end
        detail.tab = "orders"
        detail:buildOrders(ISPanel:new(0,0,500,300))
        detail.tab = "loadout"
        return selector, held
    end
    local selector, held = orders()
    check(not selector and held == "UI_SC_Rescue_OnHold", "no misleading Follow selector for patient")
    local b = render(1)
    check(b.enable and b.title == "UI_SC_Rescue_Carry", "down can carry")
    equal(UI.orderText(row), "UI_SC_Rescue_OnHold", "order not Follow")
    equal(UI.actionSummaryText({active=true, owner="rescue", action="carry", phase="approaching"}),
        "UI_SC_Rescue_Carrying", "patient is already being carried")
    equal(UI.actionSummaryText({active=true, owner="rescue", action="help_walk", phase="approaching"}),
        "UI_SC_Rescue_Helping", "patient has support")
    equal(UI.activityText(row), "UI_SC_Rescue_Down", "down activity")
    local board, blocker = UI.commandAvailability(row, "board_vehicle", {})
    check(board == false and blocker == "UI_SC_Feedback_cannot_walk_cause", "dashboard board disabled")
    click(b)
    equal(calls[1], "carry", "carry from dashboard")
    unsafe = true
    check(detail:refreshValues() and b.enable == false and b.tooltip == "UI_SC_Disabled_Unavailable",
        "reachability refresh")
    click(b)
    check(#calls == 1 and detail.feedback == "UI_SC_Disabled_Unavailable", "stale button rechecks reachability")
    unsafe = false
    check(detail:refreshValues() and b.enable, "reachability restored")
    state = "assisted"
    check(detail:refreshValues() == false, "rebuild when splinted")
    local carry, help = render(2)
    check(carry.title == "UI_SC_Rescue_Carry" and help.title == "UI_SC_Rescue_HelpWalk", "supported options")
    equal(UI.activityText(row), "UI_SC_Rescue_Assisted", "needs assistance")
    detail.root.selectedRow = { actor = {}, id = row.id }
    click(help)
    check(#calls == 1 and detail.feedback == "UI_SC_Context_Changed", "no cross-selection dispatch")
    detail.root.selectedRow = row
    fail = true
    click(help)
    check(#calls == 2 and detail.feedback == "UI_SC_Disabled_CommandService", "native refusal reported")
    fail = false
    click(help)
    check(calls[3] == "help_walk" and detail.feedback == "UI_SC_Rescue_PickDestination", "assisted help")
    state = "help_walk"
    local stop = render(1)
    check(stop.title == "UI_SC_Rescue_StopHelping" and UI.activityText(row, row.intent) == "UI_SC_Rescue_Helping",
        "contact wins over waiting")
    click(stop)
    equal(calls[4], "set_down", "stop helping")
    state = "carry"
    local down = render(1)
    check(down.title == "UI_SC_Rescue_SetDown" and UI.activityText(row) == "UI_SC_Rescue_Carrying",
        "carry activity and release")
    click(stop)
    equal(#calls, 4, "stale release refused")
    click(down)
    equal(calls[5], "set_down", "set down from dashboard")
    state = nil
    check(detail:refreshValues() == false, "rebuild after healing")
    render(0)
    check(orders(), "ordinary order selector restored")
    equal(UI.orderText(row), UI.stateText("follow"), "ordinary order preserved")
    equal(UI.activityText(row), UI.stateText(row.activity), "ordinary activity preserved")
    equal(UI.commandAvailability(row, "follow"), true, "ordinary follow restored")
    SC.Rescue = nil
    render(0)

    -- Exercise scheduled Status refresh with unchanged membership. A pending
    -- patient is a notice, never an extra selectable roster entry.
    local saved, blocked = SC.Persistence, false
    SC.Persistence = { hasBlockedPatient = function() return blocked end }
    local roster = ISScrollingListBox:new(0, 0, 160, 300)
    roster.items = {}
    function roster:clear() self.items = {} end
    function roster:addItem(name, member) self.items[#self.items + 1] = { text = name, item = member } end
    local root = setmetatable({ roster = roster, selectedTab = "status" },
        { __index = BasePolicyFixture.classes.SCUIRoot })
    local status = BasePolicyFixture.classes.SCUIDetail:new(0, 0, 220, 300, root)
    root.detail = status
    function status:rebuild()
        self.displayedTab, self.displayedCompanionId = self.tab, root.selectedId
        self.content, self.infoBindings = ISPanel:new(0, 0, 220, 300), {}
        self:buildStatus(self.content, root.selectedRow)
    end
    local function refresh(waiting, member)
        blocked, root.preparedRefreshEntries = waiting, { member }
        root:refreshRoster(nil, nil, true)
        local shown = {}
        for _, child in ipairs(status.content.childrenInOrder) do
            if child.tooltip then shown[child.tooltip] = true end
        end
        return shown
    end
    local notice = "UI_SC_Info_Message:UI_SC_Rescue_ReturnBlocked"
    local empty = "UI_SC_Info_Message:UI_SC_NoSelection"
    check(refresh(false)[empty], "ordinary empty Status")
    local shown = refresh(true)
    check(shown[notice] and not shown[empty] and not shown.UI_SC_Talk_Open
        and #roster.items == 0 and not root.selectedId, "blocked return replaces empty prompt and Talk")
    local panel = status.content
    check(refresh(true)[notice] and status.content == panel, "same notice reuses controls")
    check(refresh(false)[empty], "clear notice even while roster stays empty")
    local member = { id = "visible", name = "Alex", recruited = true, order = "stay" }
    shown = refresh(true, member)
    check(shown[notice] and shown["UI_SC_Info_Name:Alex"] and shown.UI_SC_Talk_Open
        and #roster.items == 1 and root.selectedId == member.id, "other companion keeps Status and Talk")
    shown = refresh(false, member)
    check(not shown[notice] and shown.UI_SC_Talk_Open and root.selectedId == member.id,
        "notice clears without changing selection")
    check(refresh(true, member)[notice], "another blocked return while the roster stays unchanged")
    SC.Persistence = saved
    check(not refresh(true, member)[notice], "no stale notice without persistence")
end
print("SC_RESCUE_CONTROLS_PASS checks="..checks)
