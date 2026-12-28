-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local now = 2000000
local hours = 24 * 5 + 9 -- day five, 09:00: the 08:00 slot has passed
local player = { id = "player", x = 0, y = 0, z = 0, inv = { items = {} } }
local dwayne = { id = "dwayne", x = 30, y = 0, z = 0, inv = { items = {} } }
local fellow = { id = "fellow", x = 1, y = 1, z = 0 }
player.inv.owner, dwayne.inv.owner = player, dwayne
local radioData = { range = 20000 }
local van = { x = 32, y = 0, z = 0, sqlId = 7001 }
local vanLoaded = true
local spawnedVans = {}
local sent = {}
local visible = true
local boardCalls, routeCalls = 0, 0
local seatAvailable, atDoor = true, false
local door = { locked = true }
local passengerDoor = { door = door }
local boardError = false

IsoDirections = { N = "north" }
addVehicleDebug = function(script, facing, _, square)
    spawnedVans[#spawnedVans + 1] = { script = script, facing = facing, square = square }
    return van
end
getZomboidRadio = function()
    return { SendTransmission = function(self, x, y, channel, text, guid, code, r, g, b, range, tv)
        sent[#sent + 1] = { x = x, y = y, channel = channel, text = text, guid = guid,
            code = code, range = range, tv = tv }
    end }
end
getGameTime = function() return {} end

SC.GameplayUtil = {
    config = function() return nil end,
    nowMs = function() return now end,
    isValidActor = function(value) return value ~= nil end,
    isDead = function(value) return value == nil end,
    idOf = function(value) return value and value.id end,
    position = function(value) return value.x, value.y, value.z end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    sameFloor = function(a, b) return a.z == b.z end,
    canSee = function() return visible end,
    gridSquare = function(x, y, z) return { x = x, y = y, z = z } end,
    inventory = function(value) return value.inv end,
    inventoryItemsDeep = function(inv) return inv.items end,
    itemType = function(item) return item.kind end,
    itemName = function(item) return item.label or item.kind end,
    addItem = function(inv, kind)
        local item = { kind = kind, data = {}, pages = {}, container = inv }
        inv.items[#inv.items + 1] = item
        return item
    end,
    transferItemVerified = function(source, destination, item)
        for index, value in ipairs(source.items) do
            if value == item then
                table.remove(source.items, index)
                destination.items[#destination.items + 1] = item
                item.container = destination
                return true
            end
        end
        return false
    end,
    modData = function(item) return item.data end,
    say = function(actor, line) actor.lastLine = line return true end,
    call = function(value, method, a, b)
        if method == "getWorldAgeHours" then return hours, true end
        if value == van then
            if method == "getSqlId" then return van.sqlId, true end
            if method == "getPartById" and a == "Radio" then return { radioPart = true }, true end
            if method == "getSquare" then return van, true end
            if method == "getPassengerDoor" then return passengerDoor, true end
            if method == "transmitPartDoor" then return nil, true end
        end
        if value == passengerDoor and method == "getDoor" then return door, true end
        if value == door then
            if method == "isLocked" then return door.locked, true end
            if method == "setLocked" then door.locked = a return nil, true end
        end
        if method == "getVehicle" then return value.vehicle, true end
        if type(value) == "table" and value.radioPart then
            if method == "getDeviceData" then return radioData, true end
        end
        if value == radioData and method == "getTransmitRange" then return radioData.range, true end
        if method == "getContainer" then return value.container, true end
        if method == "setName" then value.name = a return nil, true end
        if method == "addPage" then value.pages[a] = b return nil, true end
        return nil, false
    end,
}
SC.Vehicle = {
    loadedBySqlId = function(id) return vanLoaded and id == van.sqlId and van or nil end,
    isNativeSeated = function(actor)
        return actor.vehicle == van and van.passenger == actor, actor.vehicle, actor.seat
    end,
    isStationary = function(vehicle) return vehicle.moving ~= true end,
    boardingSquares = function(actor, vehicle, seat, allowDriver)
        assert(vehicle == van and allowDriver == false, "only the saved van's passenger seats are used")
        if seatAvailable then return { van }, 1 end
    end,
    preflightBoard = function(actor, vehicle, seat)
        if atDoor then return { actor = actor, vehicle = vehicle, seat = seat } end
    end,
    board = function(actor, vehicle, seat, options)
        assert(atDoor and options.allowVirtualSeat == false and options.preflight.actor == actor)
        assert(door.locked == false, "native entry uses a temporarily unlocked passenger door")
        if boardError then error("native boarding error") end
        boardCalls = boardCalls + 1
        actor.vehicle, actor.seat, van.passenger = vehicle, seat, actor
        return true
    end,
}
SC.Navigation = { requestAny = function(actor, targets, mode, intent)
    assert(actor == dwayne and mode == "walk" and intent.action == "dwayne_return_to_van")
    routeCalls = routeCalls + 1
    return true
end }
SC.Registry = {
    byId = function(id)
        if id == "dwayne" then return { actor = dwayne } end
        if id == "fellow" then return { actor = fellow, recruited = true } end
        return nil
    end,
    living = function() return { dwayne, fellow } end,
}

local P = SC.OddballPreacher

local function newGroup()
    return { id = "preacher-group", standing = "Neutral",
        members = { { actorId = "dwayne" } },
        oddball = { id = "radio_preacher_dwayne", stage = "unmet",
            site = { kind = "resident", spawn = { x = 30, y = 0, z = 0 },
                van = { x = 32, y = 0, z = 0 } } } }
end

-- Broadcasts have a title and three sermon lines or four reading lines.
for number = 41, 52 do
    local sermon = P.SERMONS[number]
    assert(sermon and #sermon == 4, "sermon " .. number .. " has a title and three lines")
end
for category, lines in pairs(P.READINGS) do
    assert(#lines == 4, category .. " reading has four lines")
end

assert(P.bookCategory("Base.Book_Bible") == "bible"
    and P.bookCategory("Base.Paperback_Bible") == "bible"
    and P.bookCategory("Base.Book_Cooking") == "cooking"
    and P.bookCategory("Base.Book_Farming") == "growing"
    and P.bookCategory("Base.Magazine_Car") == "engines"
    and P.bookCategory("Base.Magazine_Car_New") == "engines"
    and P.bookCategory("Base.Book_Military") == "soldiering"
    and P.bookCategory("Base.Book_Fiction") == "other",
    "the book decides what kind of reading goes on air")
for index = 1, 5 do
    assert(P.bookCategory("Base.BookMechanic" .. index) == "engines",
        "actual mechanics skill books receive engine readings")
    assert(P.bookCategory("Base.BookCarpentry" .. index) == "other"
            and P.bookCategory("Base.BookCarving" .. index) == "other",
        "carpentry and carving are not car manuals")
end
for index = 1, 3 do
    assert(P.bookCategory("Base.MechanicMag" .. index) == "engines",
        "actual mechanics recipe magazines receive engine readings")
end
assert(P.bookCategory("Base.Paperback_Scary") == "other"
        and P.bookCategory("Base.Book_Caravan") == "other",
    "the letters car in unrelated titles do not make them engine books")

local group = newGroup()
assert(P.onSpawn(group, dwayne))
assert(#spawnedVans == 1 and spawnedVans[1].script == "Base.VanRadio"
        and spawnedVans[1].square.x == 32 and group.oddball.vanSqlId == 7001,
    "one station van is spawned on the road site and remembered by its id")
local binder = dwayne.inv.items[1]
assert(binder and binder.kind == "Base.Notebook" and binder.name == "Reverend Mabry's last sermons"
        and string.find(binder.pages[1], "forty-one", 1, true)
        and string.find(binder.pages[12], "last one", 1, true),
    "the Reverend's twelve sermons are readable in a real binder")
assert(P.onSpawn(group, dwayne))
assert(#spawnedVans == 1 and #dwayne.inv.items == 1, "a setup retry never adds a second van or binder")
assert(routeCalls == 1 and boardCalls == 0, "Dwayne walks to the real passenger door instead of teleporting")
atDoor, now = true, now + 1100
assert(P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group))
assert(SC.Vehicle.isNativeSeated(dwayne) and dwayne.seat == 1 and group.oddball.vanSeat == 1,
    "Dwayne occupies a verified passenger seat inside the station van")
assert(door.locked == true and group.oddball.entryDoorRelockSeat == nil,
    "the station van keeps its original passenger lock after native entry")
assert(P.onSpawn(group, dwayne) and boardCalls == 1 and #dwayne.inv.items == 1,
    "seating reconciliation is idempotent and keeps the existing binder")
player.x = 30
assert(P.canTalkFromVehicle(group, player) and P.avoidsZombieCombat(dwayne, group),
    "a nearby listener can talk through the van without Dwayne leaving to chase zombies")
player.x = 0
vanLoaded, dwayne.vehicle, dwayne.seat, van.passenger = false, nil, nil, nil
P.onSpawn(group, dwayne)
assert(boardCalls == 1 and #spawnedVans == 1, "an unloaded saved van is never replaced")
vanLoaded, seatAvailable, now = true, false, now + 1100
P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group)
assert(boardCalls == 1 and routeCalls == 1, "an occupied or inaccessible passenger seat is not stolen")
seatAvailable, van.moving, now = true, true, now + 1100
P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group)
assert(boardCalls == 1, "Dwayne waits for the van to stop before boarding")
van.moving, now = false, now + 1100
P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group)
assert(boardCalls == 2 and #spawnedVans == 1 and #dwayne.inv.items == 1,
    "an unseated Dwayne returns to the same van with the same kit")
boardError, dwayne.vehicle, dwayne.seat, van.passenger, now = true, nil, nil, nil, now + 1100
P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group)
assert(door.locked == true and group.oddball.entryDoorRelockSeat == nil and boardCalls == 2,
    "a native boarding exception still restores the original lock without claiming a seat")
boardError, now = false, now + 1100
P.update(dwayne, player, {}, P.intentFor(dwayne, player, {}, group), group)
for _, hostility in ipairs({ "standing", "lifecycle", "permanentHostility" }) do
    group[hostility] = hostility == "standing" and "Hostile"
        or hostility == "lifecycle" and "hostile" or true
    local intent = P.intentFor(dwayne, player, {}, group)
    assert(intent.mode == "hostile" and intent.priority == 110,
        "hostile Dwayne delegates to human combat: " .. hostility)
    group.standing, group.lifecycle, group.permanentHostility = "Neutral", nil, nil
end

-- The first slot he sees has already passed: nothing until the next one.
assert(P.pulse(group, player, now))
assert(#sent == 0 and group.oddball.lastSlot == 24 * 5 + 8)
hours = 24 * 5 + 12.5
now = now + 1000
P.pulse(group, player, now)
assert(#sent == 0, "no broadcast between slots")

-- 13:00: sermon forty-one goes out line by line from the van.
hours = 24 * 5 + 13.1
local function drain()
    for _ = 1, 20 do
        now = now + 12100
        P.pulse(group, player, now)
        if group.oddball.airing == nil then return end
    end
    error("a broadcast never finished")
end
now = now + 1000
P.pulse(group, player, now)
drain()
assert(#sent == 6, "intro, title, three sermon lines and an outro: " .. #sent)
for index, entry in ipairs(sent) do
    assert(entry.channel == 103400 and entry.range == 20000 and entry.x == 32
            and entry.guid == "LF-GOSPEL-HOUR" and entry.code == "SERMON-41-" .. index
            and entry.tv == false,
        "every line is a native transmission on 103.4 from the van with its own range")
end
assert(sent[2].text == P.SERMONS[41][1] and sent[5].text == P.SERMONS[41][4],
    "the sermon is read in order")
assert(group.oddball.sermon == 42)
local count = #sent
now = now + 60000
P.pulse(group, player, now)
assert(#sent == count, "the same slot is never aired twice")

-- Lines are spaced out, not dumped at once.
hours = 24 * 5 + 19.2
now = now + 1000
P.pulse(group, player, now)
assert(#sent == count + 1)
now = now + 5000
P.pulse(group, player, now)
assert(#sent == count + 1, "twelve seconds between lines")
drain()

-- Without the van in reach, he still transmits from where it stood.
vanLoaded = false
hours = 24 * 6 + 8.5
now = now + 1000
P.pulse(group, player, now)
assert(sent[#sent].range == 7500 and sent[#sent].x == 32,
    "fallback: the smaller ham set's range from the saved van spot")
drain()
vanLoaded = true

-- Meeting him: greeting, the second line after a breath, a companion once.
assert(#P.menuOptions(group, player) == 0, "nothing to ask before you've met")
player.x = 25
fellow.x = 26
P.pulse(group, player, now)
assert(group.oddball.met == true and group.discovered == true and dwayne.lastLine == P.LINES.greet[1])
now = now + 2600
P.pulse(group, player, now)
assert(dwayne.lastLine == P.LINES.greet2[1] and fellow.lastLine ~= nil, "Dwayne finishes; a companion remarks")
fellow.lastLine = nil
now = now + 2600
P.pulse(group, player, now)
assert(fellow.lastLine == nil, "the companion remarks only once")

-- The menu, in reach only.
assert(#P.menuOptions(group, player) == 0, "five meters is too far for the menu")
player.x = 28
local options = P.menuOptions(group, player)
assert(#options == 3 and options[3].id == "give_dwayne_book" and options[3].enabled == false,
    "with no book, the offer is shown but cannot be made")
assert(P.action(group, "ask_dwayne_why", player))
assert(dwayne.lastLine == "Fifty-two sermons. He wrote one a week for a year. I'm on 44.",
    "he says the real next sermon number: " .. tostring(dwayne.lastLine))
assert(P.action(group, "ask_dwayne_reverend", player)
    and dwayne.lastLine == P.LINES.reverend[1])
assert(select(1, P.canRecruit(group)) == false, "not while tapes are left")

-- A real cookbook changes hands and decides what he reads later.
local cookbook = SC.GameplayUtil.addItem(player.inv, "Base.Book_Cooking")
cookbook.label = "The Joy of Cooking"
options = P.menuOptions(group, player)
assert(options[3].enabled == true and string.find(options[3].label, "The Joy of Cooking", 1, true))
assert(P.action(group, "give_dwayne_book", player))
assert(#player.inv.items == 0 and dwayne.inv.items[#dwayne.inv.items] == cookbook
        and group.oddball.bookCategory == "cooking" and dwayne.lastLine == P.LINES.book[1],
    "the exact book moves to Dwayne")
assert(select(1, P.action(group, "give_dwayne_book", player)) == false, "one book is enough")

-- Run the remaining sermons; with a book, no sign-off after fifty-two.
local function nextSlot()
    for _ = 1, 4 do
        hours = hours + 6
        now = now + 1000
        P.pulse(group, player, now)
        if group.oddball.airing then break end
    end
    drain()
end
while group.oddball.sermon <= 52 do nextSlot() end
for _, entry in ipairs(sent) do
    assert(entry.text ~= P.LINES.signOff[1], "with a book in hand he does not sign off yet")
end
nextSlot()
assert(sent[#sent - 4].text == P.READINGS.cooking[1] and group.oddball.readings == 1,
    "then he reads the listener's cookbook on air")
nextSlot()
nextSlot()
assert(sent[#sent].text == P.LINES.signOff[1] and group.oddball.stage == "silent",
    "after three readings, the Gospel Hour signs off")
count = #sent
nextSlot()
assert(#sent == count, "off the air for good")
assert(P.canRecruit(group) == true, "with nothing left to read, he can come along")
assert(P.action(group, "ask_dwayne_why", player) and dwayne.lastLine == P.LINES.whyDone[1])

-- A second Dwayne with no book signs off right after sermon fifty-two.
local quiet = newGroup()
quiet.oddball.vanAttempted = true
quiet.oddball.vanSqlId = 7001
quiet.oddball.sermon = 52
quiet.oddball.lastSlot = 0
group = quiet
sent = {}
nextSlot()
assert(sent[#sent].text == P.LINES.signOff[1] and quiet.oddball.stage == "silent",
    "no book: sermon fifty-two ends with the sign-off")
assert(#sent == 6, "intro, the title, three lines of the farewell note, and the sign-off: " .. #sent)

-- Native recipe-magazine names do not start with Book or Magazine.
local manualGroup = newGroup()
local manual = SC.GameplayUtil.addItem(player.inv, "Base.MechanicMag1")
assert(P.action(manualGroup, "give_dwayne_book", player)
        and manual.container == dwayne.inv and manualGroup.oddball.bookCategory == "engines",
    "a real mechanics recipe magazine is accepted and transferred as engine literature")
local carpentryGroup = newGroup()
local carpentry = SC.GameplayUtil.addItem(player.inv, "Base.BookCarpentry1")
assert(P.action(carpentryGroup, "give_dwayne_book", player)
        and carpentry.container == dwayne.inv and carpentryGroup.oddball.bookCategory == "other",
    "a carpentry book is still accepted without promising engine readings")

-- The offer names one copy, but the exchange independently selects by type.
do
    local custody, listener = SC.Custody, newGroup()
    listener.oddball.met = true
    local letter = SC.GameplayUtil.addItem(player.inv, "Base.Magazine")
    SC.Custody = { noteProtected = function(item) return item == letter end }
    assert(P.menuOptions(listener, player)[3].enabled == false,
        "Dwayne does not offer an authored magazine for broadcast")
    local gave, why = P.action(listener, "give_dwayne_book", player)
    assert(not gave and why == "player_has_no_book" and listener.oddball.bookCategory == nil
        and letter.container == player.inv, "Dwayne refuses a note even after the menu opens")
    local ordinary = SC.GameplayUtil.addItem(player.inv, letter.kind)
    ordinary.label = "Spring issue"
    local option = P.menuOptions(listener, player)[3]
    assert(option.enabled and string.find(option.label, ordinary.label, 1, true),
        "Dwayne names the ordinary issue behind an authored copy")
    assert(P.action(listener, "give_dwayne_book", player)
        and ordinary.container == dwayne.inv and letter.container == player.inv
        and #player.inv.items == 1 and player.inv.items[1] == letter,
        "the exchange transfers only the offered ordinary issue")
    assert(not SC.OddballExchange.take(player, dwayne, { [letter.kind] = 1 })
        and letter.container == player.inv, "the exchange cannot fill an order with a note")
    SC.Custody = custody
end

-- No native radio: nothing crashes, nothing is claimed.
getZomboidRadio = nil
local ok, reason = P.transmit(quiet.oddball, "test", "T")
assert(ok == false and reason == "native_radio_unavailable")

-- The real vehicle menu uses the generic stock smash action.
do
    local speech = {}
    local utility = SC.GameplayUtil
    local nativeCall, nativeSay = utility.call, utility.say
    local cleanGroup = newGroup()
    cleanGroup.oddball.vanAttempted, cleanGroup.oddball.vanSqlId = true, van.sqlId
    cleanGroup.oddball.notebookSeeded = true
    local otherVan = { sqlId = van.sqlId + 1 }
    local stock = function(_, character, window, part)
        return { character = character, window = window, vehiclePart = part,
            start = function(self) self.started = true end,
            perform = function(self) self.performed = true end,
            stop = function(self) self.stopped = true end }
    end
    ISSmashWindow = { new = stock }
    getSpecificPlayer = function(index) if index == 0 then return player end end
    SC.Factions = { list = function() return { cleanGroup } end }
    utility.call = function(value, method, a, b)
        if method == "getVehicle" and value and value.partVehicle then return value.partVehicle, true end
        if method == "getSqlId" and value == otherVan then return value.sqlId, true end
        if method == "isDestroyed" and value and value.broken ~= nil then return value.broken, true end
        return nativeCall(value, method, a, b)
    end
    utility.say = function(actor, line)
        speech[#speech + 1] = line
        return nativeSay(actor, line)
    end
    player.x = dwayne.x - 2
    assert(P.onSpawn(cleanGroup, dwayne))
    local hooked = ISSmashWindow.new
    assert(hooked ~= stock and P.onSpawn(cleanGroup, dwayne) and ISSmashWindow.new == hooked)
    local vanPart, otherPart = { partVehicle = van }, { partVehicle = otherVan }
    local function smash(character, part, window)
        local action = ISSmashWindow:new(character, window, part)
        action:start()
        assert(action.started)
        return action
    end
    local canceled = smash(player, vanPart, { broken = false })
    canceled:stop()
    assert(canceled.stopped and #speech == 0, "a canceled swing at intact glass stays quiet")
    local otherPane = { broken = false }
    local other = smash(player, otherPart, otherPane)
    otherPane.broken = true
    other:perform()
    local foreignPane = { broken = false }
    local foreign = smash(fellow, vanPart, foreignPane)
    foreignPane.broken = true
    foreign:perform()
    local oldPane = smash(player, vanPart, { broken = true })
    oldPane:perform()
    assert(other.performed and foreign.performed and oldPane.performed and #speech == 0,
        "other vans, other characters, and already broken glass stay quiet")

    local pane = { broken = false }
    local hit = smash(player, vanPart, pane)
    assert(#speech == 0, "the queued swing says nothing before impact")
    pane.broken = true
    hit:perform()
    hit:stop()
    assert(hit.performed and hit.stopped and #speech == 1 and speech[1] == P.LINES.windowWarning[1],
        "new damage to his own window gets one warning")
    local secondPane = { broken = false }
    local second = smash(player, vanPart, secondPane)
    secondPane.broken = true
    second:stop()
    assert(second.stopped and #speech == 2 and speech[2] == P.LINES.windowWarning[2],
        "a second broken pane gets a different warning even if the action then stops")
    assert(cleanGroup.standing == "Neutral" and cleanGroup.oddball.stage == "broadcasting",
        "a warning preserves standing and the broadcast")
    local departure = cleanGroup.oddball.departure
    assert(departure and departure.origin.x == van.x, "a confirmed smash records the original van position")
    local occupiedDriver, driven, driving, finished = fellow, 0, false, false
    local function pulseAfter(ms)
        now = now + ms
        return P.pulse(cleanGroup, player, now)
    end
    local warningCall = utility.call
    utility.call = function(value, method, a, b)
        if value == van then
            if method == "getMaxPassengers" then return 2, true end
            if method == "getCharacter" then
                if a == 0 and occupiedDriver then return occupiedDriver, true end
                return a == dwayne.seat and dwayne or nil, true
            end
            if method == "getVehicleTowing" or method == "getVehicleTowedBy" then return nil, true end
            if method == "isEngineRunning" or method == "isEngineStarted" then return driving, true end
            if method == "shutOff" then driving = false return nil, true end
        end
        return warningCall(value, method, a, b)
    end
    SC.Vehicle.serviceClaim = function() return nil end
    SC.Vehicle.safeExitSquares = function() return { { x = van.x + 2, y = van.y, z = 0 } } end
    SC.Vehicle.switchStationarySeat = function(actor, vehicle, requested)
        assert(actor == dwayne and vehicle == van and not occupiedDriver)
        actor.seat = requested
        return true
    end
    utility.isClearActorSpawnSquare = function() return true end
    SC.ExpeditionCar = { planRoadAccess = function() return { roadLength = 48 } end }
    SC.TaxiService = { departureGoal = function(vehicle, info, plan)
        assert(vehicle == van and info.dropoff.x == 32 and plan(info.dropoff, { x = 80, y = 0, z = 0 }))
        return { x = 80, y = 0, z = 0 }, nil, { x = 32, y = 0, z = 0 }
    end }
    SC.Driving = {
        hasKey = function(actor, vehicle) return actor == dwayne and vehicle == van end,
        drive = function(actor, goal, options)
            assert(actor == dwayne and actor.seat == 0 and goal.x == 80
                and options.roadAccessEntry.x == 32 and options.speedKmh == 20)
            driven, driving = driven + 1, true
            return true
        end,
        jobStatus = function() return { owned = true, result = finished and "arrived" or nil } end,
        stop = function(actor) assert(actor == dwayne) return true end,
    }
    dwayne.vehicle, dwayne.seat, van.passenger = van, 1, dwayne
    pulseAfter(1)
    pulseAfter(1500)
    assert(driven == 0 and dwayne.seat == 1 and cleanGroup.oddball.departure == nil,
        "an occupied driver seat prevents departure without evicting anyone")

    occupiedDriver = nil
    local thirdPane = { broken = false }
    local third = smash(player, vanPart, thirdPane)
    thirdPane.broken = true
    third:perform()
    pulseAfter(1)
    assert(P.storyRules.ownsLifecycle(cleanGroup.oddball), "the active departure owns its actor")
    pulseAfter(1500)
    assert(dwayne.seat == 0 and driven == 0, "the native driver seat is acquired before starting")
    pulseAfter(900)
    assert(driven == 1 and cleanGroup.oddball.departure ~= nil and #P.menuOptions(cleanGroup, player) == 0)
    assert(cleanGroup.oddball.site.van.x == 32, "a planned stop does not become the encounter site early")
    van.x, finished = 80, true
    pulseAfter(900)
    pulseAfter(900)
    assert(dwayne.seat == 1 and not driving and cleanGroup.oddball.departure == nil
        and not P.storyRules.ownsLifecycle(cleanGroup.oddball), "the original passenger seat is restored at a stop")
    assert(cleanGroup.house.anchor.x == 82 and cleanGroup.location.coordinates.x == 82
        and cleanGroup.oddball.site.spawn.x == 82 and cleanGroup.oddball.site.van.x == 80
        and cleanGroup.oddball.vanSqlId == van.sqlId and cleanGroup.oddball.stage == "broadcasting",
        "the same van moves the story, wake square and radio site together")
    local exited = false
    SC.Vehicle.exit = function(actor, vehicle, seat, options)
        assert(actor == dwayne and vehicle == van and seat == 1 and options.immediateExit == true)
        dwayne.vehicle, dwayne.seat, van.passenger = nil, nil, nil
        exited = true
        return true
    end
    local dwayneRecord = { actor = dwayne }
    dwayne.vehicle = otherVan
    assert(P.storyRules.prepareHibernate(cleanGroup, dwayneRecord) == false and not exited,
        "a different vehicle's seat is never released for Dwayne's hibernation")
    dwayne.vehicle = van
    assert(P.storyRules.prepareHibernate(cleanGroup, dwayneRecord) and exited
        and dwayne.vehicle == nil and van.passenger == nil,
        "Dwayne vacates his own seat before faction hibernation")
    assert(P.storyRules.prepareHibernate(cleanGroup, dwayneRecord),
        "a companion already outside can be hibernated")
    P.reset()
    assert(ISSmashWindow.new == stock, "world reset restores the original window action")
end

print("Preacher PASS: one van, binder, hostile combat, schedule, native transmissions with van range, fallback, meeting, menu, exact book categories, real books, readings, sign-off")
