-- SPDX-License-Identifier: MIT
-- Exercise the public handles, LF card callbacks, host and scheduler together.
-- Only the widget shell, world and the physical rescue service are doubles.
local SC = LivingFellows
local host, bus = SC.ApiHost, SC.Lifecycle
local count = 0
local function check(ok, message)
    assert(ok, message)
    count = count + 1
end
local function refused(reason, value, why)
    check(not value and why == reason, "expected " .. reason .. ", got " .. tostring(why))
end
local deliver
local scheduler = {
    register = function(name, _, _, callback)
        assert(name == "api.events")
        deliver = callback
        return true
    end,
    lowestStockPriority = function() return 2 end,
    unregister = function() deliver = nil end,
}
local function flush()
    deliver(nil, 100)
end
local clock = 1000
function getTimestampMs() return clock end
function getGameTime() return { getWorldAgeHours = function() return 12 end } end
function require() return true end

local panel, covered
local function noop() end
local widget = {}
function widget:derive() return self end
function widget:initialise() end
function widget:addChild(b) self.children[#self.children+1] = b end
function widget:setEnable(v) self.enable = v end
function widget:setVisible(v) self.visible = v end
function widget:getIsVisible() return self.visible end
function widget:isMouseOver() return not covered end
function widget:addToUIManager() assert(not panel) panel = self end
function widget:removeFromUIManager() assert(self == panel) panel = nil end
function widget:new(x, y, w, h, title, target, click)
    return setmetatable({ x = x, y = y, width = w, height = h, visible = true, title = title,
        target = target, click = click, drawText = noop, children = {}, backgroundColor = {} }, { __index = self })
end
ISPanel = setmetatable({prerender = noop, derive = function(self)
    return setmetatable({}, { __index = self })
end}, { __index = widget })
ISButton, UIFont = widget, { Small = 12 }
function getPlayerScreenTop() return 0 end
function getPlayerScreenLeft() return 0 end
function getPlayerScreenWidth() return 1280 end
function getPlayerScreenHeight() return 720 end
function getTextManager() return {
    MeasureStringX = function(_, _, s) return #s * 7 end, getFontHeight = function() return 12 end,
} end

local function body()
    return { square = {}, getCurrentSquare = function(a) return a.square end,
        isDead = function(a) return a.dead end }
end
local id, patient, player, tile = "sc-person-11", body(), body(), {}
local entry = { id = id, name = "Lee Chen", actor = patient, recruited = true, source = "other.family" }
local command = { commandSerial = 4 }
local cell = { getGridSquare = function(_,x,y,z) if x == 21 and y == 35 and z == 1 then return tile end end }
function getCell() return cell end
function getSpecificPlayer(index) assert(index == 0) return player end
SC.Registry = {
    byId = function(key) if key == id then return entry end end,
    isActive = function(a, key) return a == patient and key == id end,
}
SC.Commands = { peekExisting = function(a) assert(a == patient) return command end }
SC.Names = { displayName = function(e) return e.name end }
SC.GameplayUtil = { text = function(_, fallback) return fallback end }
local hooks, revision, approvals, state, veto, requestor, side, failed, nested
local session = { actor = patient, player = player, entry = entry }
revision, approvals, side = 0, 0, "left"
SC.Rescue = {
    bindOffers = function(service) hooks = service end,
    revision = function() return revision end,
    status = function() return state end,
    fullRecruit = function(e) return e == entry and e.recruited and not e.factionId and not e.trial end,
    offerCandidate = function(a, p, action, target)
        assert(a == patient and p == player)
        if veto then return false, veto end
        if action == "walk_with" then return target == tile and state == "help_walk" end
        if action == "set_down" then return state == "carry" or state == "help_walk" end
        if state == "carry" or state == "help_walk" then return false end
        return true, nil, side
    end,
    approve = function(a, p, action, target, record)
        assert(not panel and a == patient and p == player and hooks.authorized(record))
        if failed then return false end
        if action == "walk_with" then assert(target == tile)
        elseif action ~= "set_down" then state = action end
        approvals, revision, requestor = approvals + 1, revision + 1, record
        hooks.started(record, id, action)
        if nested then nested() end
        return true
    end,
}
local function click(button)
    button:onMouseDown(3, 3)
    button:onMouseUp(3, 3)
end
local function arm()
    panel:prerender()
    clock = clock + 651
    panel:prerender()
    return panel.accept
end
-- A built-in encounter can display and consume the real LF choice before
-- the first add-on registers, with no author callbacks or private receipts.
do
    local allow, handled = true, 0
    local previous = SC.Rescue.approve
    local story = { id = id, action = "help_walk", ready = function() return allow end }
    entry.recruited = false
    SC.Rescue.approve = function(a, p, action, q, request)
        assert(not panel and a == patient and p == player and q == nil)
        assert(action == "help_walk" and request == story and not hooks)
        handled = handled + 1
        return true
    end
    check(SC.RescueOffers.story(story) and panel.author == "Strange Folk"
        and panel.patient == "Will you help Lee Chen?" and handled == 0, "internal offer without API binding")
    local stale = arm()
    allow = false
    SC.RescueOffers.update()
    click(stale)
    check(not panel and handled == 0, "withdrawn invitation cannot be accepted")
    allow = true
    check(SC.RescueOffers.story(story), "renewed invitation")
    click(stale)
    check(panel and handled == 0, "renewal cannot inherit the old click")
    local button = arm()
    click(button)
    click(button)
    check(not panel and handled == 1 and not entry.recruited, "internal consent delivered once")
    SC.Rescue.approve, entry.recruited = previous, true
end
local one = assert(SC.API.addon { id = "test.one", name = "One", version = "1", api = "1.0" })
local two = assert(SC.API.addon { id = "test.two", name = "Two", version = "1", api = "1.0" })
local a, b, first, second = {}, {}, one.people, two.people
local function record(list)
    return function(e)
        assert(e.id == id and not e.actor and not e.owner and not e.session)
        list[#list + 1] = e.action .. "." .. e.state
        e.id = nil
    end
end
local function expect(left, right)
    flush()
    check(table.concat(a, " ") == left, "first got " .. table.concat(a, " "))
    check(table.concat(b, " ") == right, "second got " .. table.concat(b, " "))
    for i = #a, 1, -1 do a[i] = nil end
    for i = #b, 1, -1 do b[i] = nil end
end
assert(one.events.on("rescue.changed", record(a)))
assert(two.events.on("rescue.changed", record(b)))
refused("api_unavailable", first.carry(id))
refused("api_unavailable", second.rescueStatus(id))
SC.ApiRescue.bind()
assert(host.seal())
SC.State = { active = true }
host.startRuntime(scheduler, { preciseNowMs = function() return clock end })
bus.notify("game.ready", {})
flush()
-- The first read of this unrelated ordinary recruit must be entirely passive.
local copy = assert(first.rescueStatus(id))
check(copy.state == "available" and copy.canCarry and copy.canAssist and not copy.canSetDown, "fresh choices")
copy.state, copy.actor, copy.canCarry = "bad", patient, false
local again = assert(first.rescueStatus(id))
check(again.canCarry and again.state == "available" and not again.actor and not again.injury, "copy only")
refused("rescue_unavailable", first.carry(patient))
refused("rescue_unavailable", first.rescueStatus("sc-foreign"))
entry.recruited = false
refused("rescue_unavailable", first.assist(id))
entry.recruited = true
refused("rescue_target_invalid", first.walkWith(id, { x = 21, y = 35, z = 1, fast = true }))
refused("rescue_target_invalid", first.walkWith(id, { x = 21.5, y = 35, z = 1 }))
refused("rescue_target_invalid", first.walkWith(id, setmetatable({}, {})))
refused("rescue_target_invalid", first.walkWith(id, { x = 21, y = 35, z = 0/0 }))
refused("rescue_unavailable", first.walkWith(id, { x = 21, y = 35, z = 2 }))
for reason, code in pairs({
    Busy = "rescue_busy", Wait = "rescue_busy", FreeHands = "rescue_hands_full",
    Load = "rescue_overloaded", Rest = "rescue_tired", Destination = "rescue_target_invalid",
    Landing = "rescue_landing_required", MoveCloser = "rescue_too_far",
}) do
    veto = "UI_SC_Rescue_" .. reason
    refused(code, second.carry(id))
end
veto = nil
check(approvals == 0 and not panel and not entry.rescueLeg, "no side effects on rejection")
assert(first.carry(id))
check(panel.author == "Suggested by One" and panel.patient == "Will you help Lee Chen?"
    and panel.accept.title == "Carry", "visible decision")
local stale, no = panel.accept, panel.children[1]
refused("rescue_busy", second.carry(id))
click(stale)
check(panel and approvals == 0, "cannot click before shown")
no.click(no.target)
check(not panel and #a == 0, "no synchronous callback")
expect("carry.declined", "")
assert(first.carry(id))
arm()
clock = clock + 15000
SC.RescueOffers.update()
check(not panel, "expired")
expect("carry.expired", "")
assert(second.assist(id))
arm()
revision = revision + 1
SC.RescueOffers.update()
expect("", "assist.changed")
assert(first.carry(id))
local button = arm()
command.commandSerial = command.commandSerial + 1
click(button)
expect("carry.changed", "")
assert(first.carry(id))
button = arm()
side = "right"
click(button)
expect("carry.changed", "")
assert(first.carry(id))
button = arm()
entry.name = "Replaced"
click(button)
entry.name = "Lee Chen"
expect("carry.changed", "")
assert(first.carry(id))
button = arm()
veto = "UI_SC_Rescue_Busy"
click(button)
veto = nil
expect("carry.changed", "")
assert(first.carry(id))
button = arm()
failed = true
click(button)
failed = nil
expect("carry.changed", "")
assert(first.assist(id))
button = arm()
click(stale)
covered = true
click(button)
covered = nil
check(approvals == 0 and panel and not entry.rescueLeg, "stale and covered buttons fail closed")
nested = function() refused("rescue_busy", second.assist(id)) end
click(button)
nested = nil
click(button)
check(approvals == 1 and requestor.id == "test.one" and not panel and #a == 0, "one click only")
local original = requestor
hooks.progress(session, "ready")
expect("assist.started assist.ready", "")
-- A marked patient can keep a resting post across a trial. Do not expose the mode.
entry.trial = true
refused("rescue_unavailable", second.rescueStatus(id))
entry.trial = nil
entry.factionId = "home"
refused("rescue_unavailable", second.rescueStatus(id))
entry.factionId = nil
local active = assert(second.rescueStatus(id))
check(active.state == "help_walk" and active.canSetDown and not active.canCarry, "linked snapshot")
local target = { x = 21, y = 35, z = 1 }
assert(second.walkWith(id, target))
target.x = 0
check(panel.detail == "Walk together to 21, 35 on level 1.", "player sees fixed destination")
click(arm())
hooks.progress(session, "arrived")
expect("", "walkWith.started walkWith.arrived")
check(approvals == 2 and requestor.id == "test.two", "separate walk request")
assert(second.setDown(id))
click(arm())
hooks.progress(session, "released")
expect("assist.released", "setDown.started setDown.released")
state, side, entry.rescueLeg = "down", nil, "right"
assert(second.carry(id))
click(arm())
hooks.progress(session, "interrupted")
expect("", "carry.started carry.interrupted")
hooks.progress(session, "released")
bus.publishRescueChanged("test.one", id, "carry", "arrived")
bus.publishRescueChanged("test.two", id, "walkWith", "released")
bus.publishRescueChanged("test.two", id, "bogus", "started")
bus.publishRescueChanged("test.one", patient, "assist", "ready")
expect("", "")
state = "down"
assert(first.carry(id))
button = arm()
host.disable(original, "people", "test")
click(button)
check(not panel and approvals == 4, "disabled requester")
refused("api_unavailable", first.carry(id))
refused("api_unavailable", first.rescueStatus(id))
assert(second.carry(id))
button = arm()
SC.RescueOffers.clear()
hooks.clear()
click(button)
check(not panel and approvals == 4, "no replay on world change")
expect("", "")
assert(second.carry(id))
click(arm())
expect("", "carry.started")
host.disable(requestor, "people", "test")
hooks.progress(session, "ready")
hooks.progress(session, "released")
expect("", "")
check(approvals == 5 and state == "carry", "losing notifications does not move anyone")
print("API_RESCUE_PASS checks=" .. count)
