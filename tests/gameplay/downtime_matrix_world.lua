-- SPDX-License-Identifier: MIT
-- Extend the reading and furniture test worlds with repeatable downtime inputs.
local SC, M = LivingFellows, SC_DOWNTIME_MATRIX
local U, D, F = SC.GameplayUtil, SC.Downtime, M.furniture
local L = assert(SC_TEST_CAPTURED_LOCALS.SCDowntime)
local _, _, _, _, _, _, _, _, _, reserve, _, stateFor = D._furnitureForTests()
local N = SC.NativeActions
local originalMove = U.move
local hour, outdoor, activeRecord
local room = { id = "matrix_room", getName = function() return "bedroom" end }
room.getID = function() return 1 end
room.getBuilding = function() return room end

function M.square(x, y, z)
    local result = F.square(x, y, z or 0)
    function result:getX() return self.x end
    function result:getY() return self.y end
    function result:getZ() return self.z end
    function result:getRoom() return not outdoor and not self.exterior and room or nil end
    function result:isOutside() return outdoor end
    function result:isFree() return not self.blocked end
    function result:TreatAsSolidFloor() return true end
    function result:getMovingObjects() return self.moving or {} end
    return result
end

local function clientObject(square, id, properties)
    local object = F.object(square, id, properties)
    function object:getSquare() return self.square end
    function object:getX() return self.x end
    function object:getY() return self.y end
    function object:getZ() return self.z end
    return object
end

local function record(actor, name, detail)
    local calls = actor.matrixCalls
    calls[#calls + 1] = { name = name, detail = detail }
end

U.gridSquare = M.square
function U.isDue(actor, key) return actor.probeDue end
function U.isSquareFree(square) return not square.blocked end
function U.setVariable(actor, key, value) actor.variables[key] = value end
function U.move(actor, mode, intent)
    record(actor, "move", intent and intent.action or mode)
    if actor.refuseMove then return false, "fixture_native_action_refused" end
    return originalMove(actor, mode, intent)
end
function U.stop(actor)
    record(actor, "stop")
    return true
end
function U.characterStatValue(actor, key, fallback)
    return actor.stats[key] or fallback
end
function U.setCharacterStatValue(actor, key, value)
    actor.stats[key] = value
    record(actor, "stat", key)
    return true
end
function U.moodleLevel(actor, key, fallback) return actor.moodles[key] or fallback end
function U.pathStatus() return nil end
function U.instanceOf(object, name) return object and object.className == name end
function U.canSee(a, b) return a.z == b.z end
function U.safeSubsystem(_, _, callback, ...) return pcall(callback, ...) end
function U.listSize(list) return list and #list or 0 end
function U.listGet(list, index) return list and list[index + 1] or nil end
U.containerContainsIdentity = U.inventoryContains
function U.isCurrentSquareLoaded(square) return square ~= nil end
function U.modData(object) return object and object.data or nil end
function U.inventoryItemsDeep(container) return container and container.items or {} end
function U.squareStaticMovingObjects(square, visit, limit)
    local bodies = square.bodies or {}
    for index = 1, math.min(#bodies, limit or #bodies) do
        if visit(bodies[index]) == false then break end
    end
end
function U.worldAgeHours() return hour end
function getGameTime()
    return {
        getWorldAgeHours = function() return hour end,
        getHour = function() return math.floor(hour) % 24 end,
        getTimeOfDay = function() return hour % 24 end,
        getMultipliedSecondsSinceLastUpdate = function() return 1 end,
    }
end
function SC.Navigation.requestAny(actor)
    record(actor, "route")
    return not actor.refuseMove, actor.refuseMove and "fixture_route_refused" or "native_path_owned"
end
SC.Navigation.request = SC.Navigation.requestAny
function SC.Navigation.standingSquareClear(_, square) return U.isSquareFree(square) end
function SC.Navigation.cancel(actor, reason)
    record(actor, "cancel_route", reason)
    return true
end
function N.seatingStatus(actor) return actor.seatState or "standing" end
function N.leaveSeating(actor)
    record(actor, "leave_seating", actor.seatState)
    if actor.deferStand then return false, "standing_from_rest" end
    actor.seatState = "standing"
    return true
end
function N.cancelFurnitureApproach(actor, reason)
    record(actor, "cancel_furniture", reason)
    return true
end
function N.noteResult(actor, action, status)
    record(actor, "native_result", tostring(action) .. ":" .. tostring(status))
    return true
end
SC.BaseLife = {
    isInside = function(actor) return not outdoor and actor ~= nil end,
}
SC.Registry = {
    byId = function(id)
        if activeRecord and activeRecord.id == id then return activeRecord end
    end,
    records = function() return activeRecord and { activeRecord } or {} end,
}
SC.Dialogue = {
    speak = function(actor, topic) record(actor, "speak", topic); return true end,
    say = function(actor, topic) record(actor, "say", topic); return true end,
}

local function stockActor(options, id, book)
    local actor = SC_READING_ACTOR(id, book and { book } or nil)
    actor.commands.order = options.order or "stay"
    actor.stats = { FATIGUE = options.fatigue or 0, ENDURANCE = options.endurance or 1 }
    actor.moodles, actor.variables, actor.matrixCalls, actor.worn = {}, {}, {}, {}
    actor.probeDue, actor.refuseMove = options.probeDue == true, options.begin == "refused"
    actor.square = M.square(actor.x, actor.y, actor.z)
    function actor:getSquare() return self.square end
    function actor:getCurrentSquare() return self.square end
    function actor:getInventory() return self.inventory end
    function actor:getWornItem(location) return self.worn[location] end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:isAsleep() return self.asleep == true end
    function actor:setAsleep(value) self.asleep = value; record(self, "asleep", value) end
    function actor:setVariable(key, value) self.variables[key] = value end
    function actor:faceLocation(x, y) record(self, "face", { x, y }) end
    function actor:setSneaking(value) self.sneaking = value end
    function actor:getStats() return self.stats end
    function actor:getPerkLevel() return 0 end
    function actor:getSleepingTabletEffect() return 0 end
    function actor.inventory:getSoapList() return {} end
    return actor
end

local function stockFurniture(actor, options)
    local x, y, z = math.floor(actor.x), math.floor(actor.y), actor.z
    local offset = options.begin == "route" and 3 or 0
    local chair = clientObject(M.square(x + offset, y, z), "chair", { seats = 1, name = "Chair" })
    local bed = F.mattress(x + offset, y + 1, "mattress", "Double Bed", "goodBed")
    M.square(bed.x, bed.y, z)
    M.square(bed.x + 1, bed.y, z)
    function bed:getSquare() return self.square end
    local sill = M.square(x, y - 1, z)
    M.square(x, y - 2, z).exterior = true
    local window = clientObject(sill, "window", { name = "Window" })
    window.className = "IsoWindow"
    function window:getNorth() return true end
    return chair, bed, window
end

local function corpseFixture(square)
    local body = { id = "corpse", className = "IsoDeadBody", square = square, data = {},
        x = square.x, y = square.y, z = square.z }
    function body:isZombie() return true end
    function body:isFakeDead() return false end
    function body:getReanimateTime() return 0 end
    function body:getOutfitName() return "Fireman" end
    square.bodies = { body }
    return body
end

local function borrowedBook(actor, book, activity, finished)
    activity.borrowedReading = true
    activity.borrowedFrom = SC_READING_INVENTORY()
    activity.borrowedOwner = clientObject(actor.square, "bookshelf", { name = "Bookshelf" })
    book.data.SC_BookLoan = { actorId = actor.id, finished = finished, source = "bookshelf" }
end

local function washFixture(actor, square, dirty)
    local shower = clientObject(square, "shower", { name = "Shower" })
    shower.fluid = 80
    function shower:getFluidAmount() return self.fluid end
    function shower:isTaintedWater() return false end
    function shower:useFluid(amount) self.fluid = self.fluid - amount end
    function shower:transmitModData() end
    if dirty then
        BloodBodyPartType = { MAX = { index = function() return 2 end }, FromIndex = function(index) return index end }
        local visual = { getBlood = function() return 0.4 end, getDirt = function() return 0.4 end }
        function actor:getHumanVisual() return visual end
    end
    return shower
end

function M.captures()
    return M.actor and M.actor.matrixCalls or {}
end

function M.reset(kind, options)
    options = options or {}
    F.reset()
    SC_READING_CLOCK = options.now or 1000
    SC_READING_RANDOM.values, SC_READING_RANDOM.calls = {}, 0
    hour = options.hour or 12
    outdoor = options.world == "empty"
    local book = not outdoor and SC_READING_BOOK(1, 100) or nil
    local id = "matrix_" .. (kind or "ambient")
    local actor = stockActor(options, id, book)
    if options.purpose == "sleep_interrupt" then actor.stats.FATIGUE = 0.98 end
    M.actor = actor
    local state = stateFor(actor)
    if options.probeDue then state.safeSince = SC_READING_CLOCK - U.config("downtimeStudySafeMs") end
    local member = { id = id, actor = actor, state = {} }
    activeRecord = member
    local runtime = { snapshot = { indoors = not outdoor, threatCount = 0, immediateCount = 0 },
        assessment = options.assessment }
    local activity = { kind = kind, score = 20, durationMs = 6000, square = actor.square,
        fact = { activity = kind }, entries = kind == "patch" and {} or nil }
    if not outdoor then
        local chair, bed, window = stockFurniture(actor, options)
        local careSquare = M.square(actor.x + (options.begin == "route" and 2 or 0), actor.y, actor.z)
        local shower = washFixture(actor, careSquare, options.dirty or kind == "shower" or kind == "wash_self")
        if kind == "study_corpse" or kind == "pay_respects" or options.corpse then
            local bodySquare = M.square(actor.x + 1, actor.y + 1, actor.z)
            activity.object, activity.square = corpseFixture(bodySquare), bodySquare
        end
        if kind == "window_watch" then
            activity.object, activity.square, activity.watchSquare = window, window.square, window.square
            activity.watchTarget = { x = window.x + 0.5, y = window.y - 0.5, z = window.z }
        end
        if kind == "shower" or kind == "wash_self" or kind == "wash_equipment" or kind == "wash_bandage" then
            activity.object, activity.square, activity.water = shower, careSquare, 10
        end
        if kind == "sit" then activity.object, activity.square = chair, chair.square end
        if kind == "rest_bed" then activity.object, activity.square = bed, bed.square end
        if kind == "read" then
            activity.item = book
            if options.purpose == "cancel_finished_loan" or options.purpose == "finish" then
                borrowedBook(actor, book, activity, options.purpose == "cancel_finished_loan")
            end
        end
    end
    if options.begin == "refused" then
        local conflict = activity.item or activity.object
        if conflict then assert(reserve(conflict, stockActor({}, "matrix_reservation_holder"), SC_READING_CLOCK)) end
    end
    return actor, member, runtime, state, activity, L
end
