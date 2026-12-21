-- SPDX-License-Identifier: MIT
-- Scratch O0 capture. LF world-menu construction and the stock ISContextMenu
-- option tree run unchanged. Lua actor and Java window edges are fixtures.
local T, SC = MEDICAL_CONTEXT_TEST, LivingFellows
local Context, I, E = SC.UIContext, SC.Interaction, SC.Expedition
local restoreNative = T.installNativeMenus()
local rows, records, routes, output, menuKeys = {}, {}, {}, {}, {}
local noItems = {}
local scenario, view
local companionId = "sc-o0-subject"
local player = T.doctor
local subject = T.actor(companionId, "Alice King", 11, 10, false)
subject.companion = true
subject.state = { order = "follow", group = "alpha" }
function subject:getFullName() return self.name end
function subject:getModData() return { SC_Id = self.id } end
function subject:getVehicle() return self.vehicle end
function subject:getCurrentSquare() return self.square end
local record = { id = companionId, actor = subject, recruited = true, name = subject.name,
    identity = { forename = "Alice", surname = "King" } }
local squad = T.actor("sc-o0-nearby", "Bess Dean", 13, 11, false)
squad.companion = true
squad.state = { order = "stay", group = "alpha" }
function squad:getFullName() return self.name end
function squad:getModData() return { SC_Id = self.id } end
local other = { id = squad.id, actor = squad, recruited = true, name = squad.name,
    identity = { forename = "Bess", surname = "Dean" } }
local floor = T.square(13, 10)
local ground = { getSquare = function() return floor end }
local camp = { id = "o0-camp", core = { x = 39, y = 39, z = 0 },
    zones = { { kind = "area", x1 = 38, y1 = 38, x2 = 42, y2 = 42, z = 0 } } }
local aperture = T.square(12, 10)
local doorway = { kind = "IsoDoor", square = aperture }
function doorway:getSquare() return self.square end
function doorway:getObjectIndex() return 0 end
function doorway:getNorth() return false end
function doorway:IsOpen() return false end
function doorway:isDoor() return true end
local car = { kind = "BaseVehicle", speed = 0 }
function car:getCurrentSpeedKmHour() return self.speed end

local keyByText = {}
local function tr(key, ...)
    local template = O0_LABELS[key] or key
    local args = { ... }
    local text = template:gsub("%%(%d+)", function(index)
        local value = args[tonumber(index)]
        return value == nil and "%" .. index or tostring(value)
    end)
    keyByText[text] = key
    return text
end
getText = tr
SC.UI = {
    instance = { selectedId = subject.id },
    text = tr,
    refresh = function() end,
    baseFailureReason = function(reason) return reason end,
    displayName = function(value, fallback) return value.name or fallback end,
    open = function(page, id)
        routes[#routes + 1] = "screen:" .. page .. ":" .. id
    end,
    describeEntry = function(value)
        return { id = value.id, actor = value.actor, name = value.name, alive = true, available = true,
            recruited = value.recruited, distance = player:DistTo(value.actor) }
    end,
    confirmDismiss = function(name, callback)
        routes[#routes + 1] = "confirm:dismiss:" .. name
        assert(type(callback) == "function")
    end,
}
SC.Registry = { living = function() return rows end,
    byId = function(id) return records[id] end, idOf = function(value) return value.id end,
    isActive = function(actor, id) return records[id] and records[id].actor == actor end }
local function scalar(value)
    if value == nil then return "-" end
    if value == player then return "player" end
    if value == subject then return subject.id end
    if value == squad then return squad.id end
    if value == doorway then return "fixture-door" end
    if type(value) ~= "table" then return tostring(value) end
    if value.id and value.actor then return "row:" .. value.id end
    local keys, fields = {}, {}
    for key in pairs(value) do
        if type(key) ~= "string" then return "engine-list" end
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do fields[#fields + 1] = key .. "=" .. scalar(value[key]) end
    return "{" .. table.concat(fields, ",") .. "}"
end
local commandSpies = {
    peekExisting = function(value) return value.state end,
    peek = function(value) return value.state end,
    issue = function(id, command, payload, operator)
        assert(operator == player)
        routes[#routes + 1] = "command:" .. id .. ":" .. command .. ":" .. scalar(payload)
        return true
    end,
    whistle = function(operator) assert(operator == player) routes[#routes + 1] = "signal:whistle" return true end,
    handSign = function(operator, signal)
        assert(operator == player) routes[#routes + 1] = "signal:" .. signal return true
    end,
}
for key, callback in pairs(commandSpies) do SC.Commands[key] = callback end
SC.BaseLife = { active = function() return camp end, isInside = function() return false end }
SC.Persistence = { commitRemoteArrival = function() end,
    abortRemoteArrival = function() end, completeRemoteArrival = function() end }
SCSplitScreenProbe = { remoteArrivalCapability = function() return true end }
SC.ViewSession = { slotSqlId = function() end, blockedFor = function() return false end }
SC.Vehicle = { statusFor = function() error("the stock menu should read the car's speed") end }
SC.ViewControl = {
    status = function() return {} end,
    watch = function(id, value)
        assert(records[id].actor == value)
        routes[#routes + 1] = "screen:watch:" .. id
        return true
    end,
}
SC.UIHomeTrip = { openSheet = function(selection)
    routes[#routes + 1] = "screen:send_home:" .. selection.record.id
    return true
end }
ISTextBox = { new = function(_, _, _, _, _, _, _, _, _, _, person, operator)
    assert(operator == player)
    routes[#routes + 1] = "screen:nickname:" .. person.id
    return { initialise = function() end, setValidateFunction = function() end,
        setValidateTooltipText = function() end, addToUIManager = function() end }
end }
SC.GameplayUtil = {
    text = tr,
    isZombie = function(value) return value and value.kind == "IsoZombie" end,
    isGoneTarget = function() return false end,
    isValidActor = function(value) return value ~= nil and not value.dead end,
    isDead = function(value) return value == nil or value.dead == true end,
    instanceOf = function(value, kind) return value and value.kind == kind end,
    call = function(value, method, ...)
        if value and type(value[method]) == "function" then return value[method](value, ...), true end
        return nil, false
    end,
    distance = function(left, right) return left:DistTo(right) end,
    position = function(value)
        if value.getX then return value:getX(), value:getY(), value:getZ() end
        return value.x, value.y, value.z
    end,
    nameOf = function(value) return value.name end,
    sameFloor = function(left, right) return left:getZ() == right:getZ() end,
    nowMs = function() return 10000 end,
    canSee = function() return true end,
    directInteractionAccess = function() return true end,
    squareOf = function(value) return value:getSquare() end,
    isSquareFree = function() return true end,
    inventory = function() return noItems end,
    inventoryItems = function() return noItems end,
    config = function(name) return name == "maxInventoryItems" and 128 or nil end,
    inventoryItemsDeep = function() return noItems end,
    gridSquare = function(x, y, z)
        local square = T.square(x, y, z)
        function square:TreatAsSolidFloor() return true end
        return square
    end,
}
instanceof = SC.GameplayUtil.instanceOf
SC.Config = { get = function(key)
    if key == "nicknamesEnabled" then return true end
    if key == "nicknameMaxLength" then return 16 end
end }
SC.Topology = {
    squareHasStairs = function() return false end,
    classifyEdge = function(_, from, to)
        if from.y == 10 and to.y == 10 and from.x == 11 and to.x == 12 then
            return { affordance = "closed", object = doorway }
        end
        return { affordance = "open", traversable = true }
    end,
}

local function quote(cell)
    return tostring(cell):gsub("\\", "\\\\"):gsub("\r", "\\r"):gsub("\n", "\\n"):gsub("\t", "\\t")
end
local function line(...)
    local fields = { ... }
    for i, cell in ipairs(fields) do fields[i] = quote(cell) end
    output[#output + 1] = table.concat(fields, "\t")
end
local function action(option)
    if option.param1 == subject.id or option.param1 == squad.id then
        return table.concat({ "issue", option.param1, option.param2, scalar(option.param3) }, ":")
    end
    if option.scMenuKey and option.scMenuKey:find("^expedition%.cancel:") then
        return table.concat({ "recall", option.target.id, scalar(option.param2) }, ":")
    end
    if option.param1 == "whistle" or option.param1 == "hold" or option.param1 == "fall_back"
        or option.param1 == "cease_fire" or option.param1 == "fire" then
        return "signal:" .. option.param1
    end
    if type(option.param1) == "table" and option.param1.actor then
        return "bound:" .. option.param1.id
    end
    return option.onSelect and "callback" or "-"
end
local function walk(menu, parent)
    assert(menu.numOptions == #menu.options + 1, "stock option count drift")
    for index, option in ipairs(menu.options) do
        assert(index == option.id, "stock option remains in direct position")
        local child = option.subOption and menu:getSubMenu(option.subOption)
        assert(not child or #child.options > 0, "an empty group escaped the real builder")
        local name = option.scFullLabel or option.name
        local key = option.scMenuKey or keyByText[name] or name
        local path = parent == "." and key or parent .. "/" .. key
        assert(not menuKeys[path], "duplicate leaf/group path " .. path)
        menuKeys[path] = option
        local state = (option.notAvailable or option.isDisabled) and "disabled"
            or child and "group" or option.onSelect and "enabled" or "inert"
        local reason = option.toolTip and option.toolTip.description or "-"
        line("menu", scenario, view, parent, index, key, name, state,
            option.checkMark == true and "checked" or "-", reason, action(option))
        if child then walk(child, path) end
    end
end
local function countKey(key)
    local n = 0
    for path, option in pairs(menuKeys) do
        if option.scMenuKey == key or keyByText[option.scFullLabel or option.name] == key then n = n + 1 end
    end
    return n
end
local function pick(key)
    if menuKeys[key] then return menuKeys[key] end
    local found
    for _, option in pairs(menuKeys) do
        if option.scMenuKey == key or keyByText[option.scFullLabel or option.name] == key then
            assert(not found, "ambiguous callback key " .. key)
            found = option
        end
    end
    return assert(found, key)
end
local function invoke(key)
    local option = pick(key)
    assert(option.onSelect and not option.isDisabled and not option.notAvailable, "callback unavailable " .. key)
    local before = #routes
    option.onSelect(option.target, option.param1, option.param2, option.param3, option.param4, option.param5,
        option.param6, option.param7, option.param8, option.param9, option.param10)
    assert(#routes == before + 1, "real callback did not reach a recorded boundary: " .. key)
    line("callback", scenario, view, key, routes[#routes])
    return routes[#routes]
end
local function panelRead()
    local row = SC.UI.describeEntry(record, player)
    for _, descriptor in ipairs({ "doing", "status", "encourage", "follow", "stay", "regroup",
        "retreat", "guard", "send_home" }) do
        local allowed, reason, argument = I.availability(row, descriptor, player)
        line("interaction", scenario, view, descriptor, allowed and "enabled" or "disabled",
            reason or "-", argument or "-")
    end
end
local function capture(name, surface, objects)
    scenario, view, menuKeys = name, surface, {}
    local menu = T.nativeMenu()
    T.nativeRoot = menu
    keyByText = {}
    Context.fillWorldObjectContextMenu(0, menu, objects, false)
    line("state", scenario, view, record.recruited and "recruited" or "unrecruited",
        subject.state.order, records[subject.id] and "registered" or "unregistered")
    walk(menu, ".")
    if #menu.options == 0 then line("empty", scenario, view) end
    return menu
end

rows, records = { subject, squad }, { [subject.id] = record, [squad.id] = other }
capture("recruited", "body", { subject })
assert(pick("leaf:" .. companionId .. ":follow").checkMark)
assert(invoke("leaf:" .. companionId .. ":follow") == "command:" .. companionId .. ":follow:-")
assert(invoke("orders:" .. squad.id) == "screen:orders:" .. squad.id)
panelRead()
capture("recruited", "selected_ground", { ground })
assert(countKey("leaf:" .. companionId .. ":guard") == 1)
assert(invoke("leaf:" .. companionId .. ":guard") ==
    "command:" .. companionId .. ":guard:{target={x=13,y=10,z=0}}")

rows, records = { subject }, { [subject.id] = record }
record.recruited, subject.state.order = false, "wander"
capture("stranger", "body", { subject })
assert(countKey("leaf:" .. companionId .. ":follow") == 0)
assert(invoke("talk:" .. companionId) == "screen:talk:" .. companionId)
panelRead()

record.recruited, subject.state.order = true, "guard"
subject.state.anchor = { x = 11, y = 10, z = 0 }
subject.state.guardSide = { x = -1, y = 0 }
local post = assert(SC.GuardPost.detect(subject, subject.state.anchor, subject.state.guardSide))
assert(post.kind == "door" and post.x == 11 and post.y == 10 and post.dx == -1 and post.dy == 0)
capture("posted", "body", { subject })
line("fixture", scenario, view, "door", post.x, post.y, post.z, post.dx, post.dy)
panelRead()
capture("posted", "selected_door", { doorway })
assert(countKey("leaf:" .. companionId .. ":open_door") == 2)
assert(invoke("leaf:" .. companionId .. ":open_door") ==
    "command:" .. companionId .. ":open_door:{object=fixture-door,objectIndex=0,x=12,y=10,z=0}")

subject.state.order, subject.state.anchor, subject.state.guardSide = "follow", nil, nil
local accepted, reason = E.restore({ schema = 3, roster = { companionId }, leaderId = companionId,
    survivors = { companionId }, radioSession = "o0-trip", radioSequence = 0,
    scout = { kind = "scout", phase = "outbound", destination = { x = 32, y = 32, z = 0 },
        returnPoint = { x = 10, y = 10, z = 0 }, legs = 1, trail = { { x = 10, y = 10, z = 0 } } } })
assert(accepted, reason)
local trip = assert(E.current())
-- Attach the native fixture actor exactly where recovery would publish it.
trip.leader.actor, trip.members[subject] = subject, true
trip.restoring, trip.technicalIssue = false, nil
assert(E.isMember(subject) and E.nearbyCancellation(player, subject) == "o0-trip")
local requestReturn = E._requestReturn
E._requestReturn = function(why)
    assert(E.current() == trip)
    routes[#routes + 1] = "recall:" .. trip.radioSession .. ":" .. why
    return true
end
capture("on_trip", "body", { subject })
assert(pick("leaf:" .. companionId .. ":follow").isDisabled)
assert(invoke("expedition.cancel:" .. companionId) == "recall:o0-trip:called_off_nearby")
panelRead()
E._requestReturn = requestReturn
trip.suspended = true
assert(E.reset())

subject.vehicle = car
capture("in_vehicle", "stopped", { subject })
assert(invoke("leaf:" .. companionId .. ":exit_vehicle") ==
    "command:" .. companionId .. ":exit_vehicle:-")
panelRead()
car.speed = 12
capture("in_vehicle", "moving", { subject })
assert(countKey("leaf:" .. companionId .. ":exit_vehicle") == 0)
subject.vehicle = nil

record.recruited, subject.state.order = false, "dismissed"
capture("dismissed", "still_loaded", { subject })
assert(countKey("leaf:" .. companionId .. ":follow") == 0)
assert(invoke("talk:" .. companionId) == "screen:talk:" .. companionId)
panelRead()
rows, records = {}, {}
assert(#capture("dismissed", "unregistered", { subject }).options == 0)
restoreNative()
SC_TEST_GOLDEN = table.concat(output, "\n")
SC_TEST_REPORT = "O0_MENU_CAPTURE_PASS core_states=6 menu_views=10 rows=" .. #output
