-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local checks = 0

local function check(condition, message)
    checks = checks + 1
    if not condition then error("check " .. tostring(checks) .. " failed: " .. message) end
end

-- ---------------------------------------------------------------------------
-- World fakes
-- ---------------------------------------------------------------------------

-- Profanity-off coverage includes every registered pool and voice/mood register.
do
    local roughWords = {
        "damn", "damned", "dammit", "goddamn", "hell", "shit", "shitty",
        "bullshit", "fuck", "fucking", "fucked", "ass", "asses", "dumbass",
        "bastard", "bastards", "bitch", "christ",
    }
    local failures, inspected, offenses = 0, 0, {}
    local function roughWord(line)
        local lower = string.lower(line)
        for _, word in ipairs(roughWords) do
            if string.find(lower, "%f[%a]" .. word .. "%f[%A]") then return word end
        end
        return nil
    end
    local function inspectRows(topic, rows, path)
        for key, entry in pairs(rows) do
            local location = path .. "." .. tostring(key)
            if type(key) == "number" and (type(entry) == "string"
                or (type(entry) == "table" and type(entry[1]) == "string")) then
                inspected = inspected + 1
                local spoken = type(entry) == "string" and entry or entry[1]
                local clean = type(entry) == "table" and entry.clean or nil
                local reason
                if type(entry) == "string" and roughWord(spoken) then
                    reason = "rough plain string"
                elseif type(entry) == "table" and type(clean) ~= "string" then
                    reason = "missing clean twin"
                elseif type(clean) == "string" and roughWord(clean) then
                    reason = "rough clean twin"
                end
                if reason then
                    failures = failures + 1
                    local offense = "CLEAN_TWIN_LINT " .. topic .. location .. ": " .. reason
                        .. ": " .. spoken .. " | clean=" .. tostring(clean)
                    offenses[#offenses + 1] = offense
                    print(offense)
                end
            elseif type(key) == "number" then
                failures = failures + 1
                local offense = "CLEAN_TWIN_LINT " .. topic .. location
                    .. ": malformed dialogue entry: " .. tostring(entry)
                offenses[#offenses + 1] = offense
                print(offense)
            elseif type(entry) == "table" then
                inspectRows(topic, entry, location)
            end
        end
    end
    for topic, pool in pairs(LivingFellows.Dialogue._allPoolsForTests()) do
        inspectRows(topic, pool, "")
    end
    check(inspected > 1000 and failures == 0,
        "all registered dialogue has exact-word clean twins; failures=" .. tostring(failures)
            .. "\n" .. table.concat(offenses, "\n"))
    check(roughWord("assault hello Christmas") == nil
            and roughWord("Damn, that hurt.") == "damn"
            and roughWord("For fuck's sake.") == "fuck",
        "clean-twin lint matches whole rough words without innocent prefixes")
end

-- Voice-pool expansion floors count common plus one stable voice; moods are extra.
do
    local Dialogue = LivingFellows.Dialogue
    local targets = {
        -- Priority 1
        { "burial.ritual.rubber_duck_oracle", 4, 0 },
        { "burial.ritual.bourbon_blessing", 4, 0 },
        { "burial.ritual.spiffo_salute", 4, 0 },
        { "burial.ritual.gnome_commander", 4, 0 },
        { "burial.ritual.sports_pep_talk", 4, 0 },
        { "burial.ritual.mannequin_apology", 4, 0 },
        -- Priority 3
        { "burn.fire_spread", 6, 0 },
        { "burn.rain", 6, 0 },
        { "burial.haul.threat", 6, 0 },
        { "work.fell.tired", 6, 0 },
        { "work.tool.broken", 6, 1 },
        { "burial.dig.done", 6, 0 },
        { "burial.haul.drop", 6, 0 },
        { "burn.watch", 6, 0 },
    }
    local voices = { "brave", "cautious", "caring", "practical" }
    local placeholderSets = {
        ["doing.target"] = { [1] = true, [2] = true },
        ["doing.failed"] = { [1] = true, [2] = true },
        ["nickname.coin"] = { [1] = true, [2] = true },
        ["nickname.coin.reject"] = { [1] = true, [2] = true },
        ["nickname.coin.accept"] = { [2] = true },
    }
    for _, row in ipairs(targets) do
        local topic, floor, maxPlaceholder = row[1], row[2], row[3]
        local pool = Dialogue._poolForTests(topic)
        check(type(pool) == "table" and type(pool.common) == "table",
            "expanded dialogue topic has a common pool: " .. topic)
        for _, voice in ipairs(voices) do
            local count = #Dialogue._candidatesForTests(pool, voice, nil, false)
            check(count >= floor, topic .. "." .. voice .. " floor="
                .. tostring(floor) .. " actual=" .. tostring(count))
        end
        local cap = (string.match(topic, "^banter%.refusal%.")
            or string.match(topic, "^banter%.distraction%.")
            or topic == "danger.sitting") and 12 or 18
        local problems, seenRaw, seenClean = {}, {}, {}
        local function lintText(line, location)
            if type(line) ~= "string" or line == "" then
                problems[#problems + 1] = location .. ": missing text"
                return
            end
            if string.find(line, "[^\032-\126]") or string.find(line, '"', 1, true)
                or string.find(line, "%s$") then
                problems[#problems + 1] = location .. ": format: " .. line
            end
            local words = 0
            for _ in string.gmatch(line, "%S+") do words = words + 1 end
            if words > cap then
                problems[#problems + 1] = location .. ": words="
                    .. tostring(words) .. "/" .. tostring(cap) .. ": " .. line
            end
            for marker in string.gmatch(line, "%%(%d+)") do
                local number = tonumber(marker)
                if number < 1 or number > maxPlaceholder
                    or (placeholderSets[topic] and not placeholderSets[topic][number]) then
                    problems[#problems + 1] = location .. ": unsupported %" .. marker .. ": " .. line
                end
            end
        end
        local function lintRows(rows, path)
            for key, entry in pairs(rows) do
                local location = topic .. path .. "." .. tostring(key)
                if type(key) == "number" and (type(entry) == "string"
                    or (type(entry) == "table" and type(entry[1]) == "string")) then
                    local raw = type(entry) == "table" and entry[1] or entry
                    local clean = type(entry) == "table" and entry.clean or entry
                    lintText(raw, location)
                    lintText(clean, location .. ".clean")
                    if seenRaw[raw] then
                        problems[#problems + 1] = location .. ": duplicate rough: " .. raw
                    end
                    if type(clean) == "string" and seenClean[clean] then
                        problems[#problems + 1] = location .. ": duplicate clean: " .. clean
                    end
                    seenRaw[raw] = true
                    if type(clean) == "string" then seenClean[clean] = true end
                elseif type(key) == "number" then
                    problems[#problems + 1] = location
                        .. ": malformed dialogue entry: " .. tostring(entry)
                elseif type(entry) == "table" and key ~= "professions" then
                    lintRows(entry, path .. "." .. tostring(key))
                end
            end
        end
        lintRows(pool, "")
        for _, problem in ipairs(problems) do print("VOICE_POOL_LINT " .. problem) end
        check(#problems == 0, "expanded dialogue topic obeys line rules: " .. topic
            .. " failures=" .. tostring(#problems) .. "\n" .. table.concat(problems, "\n"))
    end
end
local nextNativeId = 5000
local makeItem

local function removeIdentity(values, target)
    for index, value in ipairs(values) do
        if value == target then table.remove(values, index) return true end
    end
    return false
end

local function makeInventory(kind)
    local inventory = { items = {}, kind = kind or "inventory", room = true }
    function inventory:getItems() return self.items end
    function inventory:contains(item)
        for _, value in ipairs(self.items) do if value == item then return true end end
        return false
    end
    function inventory:getCapacityWeight()
        local weight = 0
        for _, item in ipairs(self.items) do weight = weight + item:getActualWeight() end
        return weight
    end
    function inventory:getEffectiveCapacity(actor)
        self.lastCapacityOwner = actor
        return self.effectiveCapacity or self.capacity or 1000
    end
    function inventory:getFreeCapacity(actor)
        return math.max(0, self:getEffectiveCapacity(actor) - self:getCapacityWeight())
    end
    function inventory:getCapacity() return self.capacity end
    function inventory:hasRoomFor(actor, item)
        return self.room == true and (self.capacity == nil and self.effectiveCapacity == nil
            or self:getCapacityWeight() + item:getUnequippedWeight() <= self:getEffectiveCapacity(actor))
    end
    function inventory:getType() return self.kind end
    function inventory:AddItem(value)
        local item = type(value) == "string" and makeItem(value) or value
        if item == nil or self.room ~= true then return nil end
        if not self:contains(item) then self.items[#self.items + 1] = item end
        item.container, item.worldItem = self, nil
        return item
    end
    function inventory:DoAddItemBlind(item) return self:AddItem(item) end
    function inventory:Remove(item)
        if removeIdentity(self.items, item) and item.container == self then item.container = nil end
    end
    function inventory:DoRemoveItem(item) return self:Remove(item) end
    function inventory:getFirstTagEvalRecurse(tag, predicate)
        for _, item in ipairs(self.items) do
            if item:hasTag(tag) and (predicate == nil or predicate(item)) then return item end
        end
        return nil
    end
    return inventory
end

makeItem = function(fullType, options)
    options = options or {}
    nextNativeId = nextNativeId + 1
    local item = {
        __class = "InventoryItem", fullType = fullType, nativeId = nextNativeId,
        modData = options.modData or {}, tags = options.tags or {},
        broken = options.broken == true, treeDamage = options.treeDamage or 5,
        twoHanded = options.twoHanded == true, favorite = options.favorite == true,
    }
    function item:getFullType() return self.fullType end
    function item:getType() return string.match(self.fullType, "[^%.]+$") end
    function item:getDisplayName() return self:getType() end
    function item:getID() return self.nativeId end
    function item:getModData() return self.modData end
    function item:getContainer() return self.container end
    function item:getWorldItem() return self.worldItem end
    function item:isBroken() return self.broken end
    function item:isFavorite() return self.favorite end
    function item:isTwoHandWeapon() return self.twoHanded end
    function item:getTreeDamage() return self.treeDamage end
    function item:hasTag(tag)
        local wanted = type(tag) == "table" and tag.tag or string.lower(tostring(tag))
        return self.tags[wanted] == true
    end
    function item:getActualWeight() return self.fullType == "Base.Log" and 9 or 1 end
    function item:getUnequippedWeight() return self:getActualWeight() end
    function item:getInventory() return nil end
    function item:getAllWeaponParts() return {} end
    return item
end

local squares = {}

local function squareKey(x, y, z)
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z or 0)
end

local function sq(x, y)
    return squares[squareKey(x, y, 0)]
end

local function makeSquare(x, y, z)
    local square = {
        __square = true, x = x, y = y, z = z or 0, objects = {}, worldItems = {},
        specialObjects = {}, staticMoving = {}, room = false,
        floorTexture = "floors_interior_tilesandwood_01_0",
    }
    function square:getX() return self.x end
    function square:getY() return self.y end
    function square:getZ() return self.z end
    function square:isFree() return true end
    function square:getObjects() return self.objects end
    function square:getWorldObjects() return self.worldItems end
    function square:getSpecialObjects() return self.specialObjects end
    function square:getStaticMovingObjects() return self.staticMoving end
    function square:getTree() return self.tree end
    function square:isInARoom() return self.room == true end
    function square:getRoom() return self.room == true and self or nil end
    function square:isOutside() return self.room ~= true end
    function square:haveFire() return self.fire == true end
    function square:getFloor()
        local floor = { owner = self }
        function floor:getTextureName() return self.owner.floorTexture end
        return floor
    end
    function square:transmitRemoveItemFromSquare(worldItem) removeIdentity(self.worldItems, worldItem) end
    function square:removeWorldObject(worldItem) removeIdentity(self.worldItems, worldItem) end
    function square:AddWorldInventoryItem(item)
        local wrapper = { item = item, square = self, x = self.x, y = self.y, z = self.z }
        function wrapper:getItem() return self.item end
        function wrapper:getSquare() return self.square end
        function wrapper:removeFromWorld()
            if self.square then removeIdentity(self.square.worldItems, self) end
        end
        function wrapper:removeFromSquare() self.square = nil end
        self.worldItems[#self.worldItems + 1] = wrapper
        item.container, item.worldItem = nil, wrapper
        return item
    end
    squares[squareKey(x, y, z)] = square
    return square
end

local cell = {}
function cell:getGridSquare(x, y, z) return squares[squareKey(x, y, z)] end
function getCell() return cell end

local function makeActor(id, square)
    local actor = {
        __class = "IsoPlayer", x = square.x, y = square.y, z = square.z, square = square,
        inventory = makeInventory("inventory"), modData = { SC_Id = id },
        enduranceOk = true, lines = {},
    }
    actor.characterActions = { values = {} }
    function actor.characterActions:add(value) self.values[#self.values + 1] = value end
    function actor.characterActions:remove(value) removeIdentity(self.values, value) end
    function actor.characterActions:contains(value)
        for _, candidate in ipairs(self.values) do if candidate == value then return true end end
        return false
    end
    function actor:getCharacterActions() return self.characterActions end
    function actor:getX() return self.x end
    function actor:getY() return self.y end
    function actor:getZ() return self.z end
    function actor:getSquare() return self.square end
    function actor:getCurrentSquare() return self.square end
    function actor:getInventory() return self.inventory end
    function actor:getModData() return self.modData end
    function actor:isDead() return false end
    function actor:getPlayerNum() return 3 end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:setPrimaryHandItem(item) self.primary = item end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setSecondaryHandItem(item) self.secondary = item end
    function actor:isEnduranceSufficientForAction() return self.enduranceOk end
    function actor:addLineChatElement(line) self.lines[#self.lines + 1] = line end
    function actor:isMoving() return false end
    function actor:isDraggingCorpse() return self.draggedBody ~= nil end
    function actor:setDoGrappleLetGo()
        SC_TEST_LAND_DRAGGED(self, nil)
        return true
    end
    return actor
end

local function makeStorage(square)
    local object = { x = square.x, y = square.y, z = square.z,
        square = square, container = makeInventory("crate"), modData = {} }
    function object:getSquare() return self.square end
    function object:getContainer() return self.container end
    function object:getModData() return self.modData end
    function object:transmitModData() return true end
    function object:getObjectIndex()
        for index, value in ipairs(self.square.objects) do
            if value == self then return index - 1 end
        end
        return -1
    end
    function object:getObjectName() return "IsoObject" end
    square.objects[#square.objects + 1] = object
    return object
end

local function makeTree(square, health, options)
    options = options or {}
    local tree = { __class = "IsoTree", square = square, health = health or 12,
        size = options.size or 3, logYield = options.logs or 2 }
    function tree:getHealth() return self.health end
    function tree:getSize() return self.size end
    function tree:getObjectIndex() return self.removed and -1 or 0 end
    function tree:getSquare() return self.square end
    function tree:WeaponHit(character, weapon)
        if self.removed then return end
        self.health = self.health - (weapon and weapon.treeDamage or 5)
        if self.health <= 0 then
            self.removed = true
            self.square.tree = nil
            for _ = 1, self.logYield do self.square:AddWorldInventoryItem(makeItem("Base.Log")) end
        end
    end
    square.tree = tree
    return tree
end

local function makeGraveHalf(square, spriteType, north)
    local grave = { __class = "IsoThumpable", square = square, north = north == true,
        modData = { spriteType = spriteType, corpses = 0, filled = false } }
    function grave:getName() return "EmptyGraves" end
    function grave:getModData() return self.modData end
    function grave:getNorth() return self.north end
    function grave:getSquare() return self.square end
    square.specialObjects[#square.specialObjects + 1] = grave
    return grave
end

local function createGrave(x, y, z, north, halfOnly)
    local first = squares[squareKey(x, y, z)]
    local px, py = x - 1, y
    if north then px, py = x, y - 1 end
    local one = makeGraveHalf(first, "sprite1", north)
    if halfOnly then return one end
    local two = makeGraveHalf(squares[squareKey(px, py, z)], "sprite2", north)
    one.partner, two.partner = two, one
    return one, two
end

SC_TEST_CREATE_GRAVE = function(x, y, z, north, halfOnly) createGrave(x, y, z, north, halfOnly) end
SC_TEST_GRAVE_PARTNERS = function(grave) return grave.partner and { grave.partner } or {} end

local function makeBody(square, options)
    options = options or {}
    local body = { __class = "IsoDeadBody", square = square, x = square.x, y = square.y,
        z = square.z, modData = options.modData or {}, container = makeInventory("corpse"),
        fake = options.fake == true, animal = options.animal == true }
    function body:getModData() return self.modData end
    function body:getSquare() return self.square end
    function body:isFakeDead() return self.fake end
    function body:isAnimal() return self.animal end
    function body:getContainer() return self.container end
    if options.descriptor then
        local descriptor = options.descriptor
        function descriptor:getForename() return self.forename end
        function descriptor:getSurname() return self.surname end
        function descriptor:isFemale() return self.female == true end
        function body:getDescriptor() return descriptor end
    end
    if options.player == true then
        function body:isPlayer() return true end
    end
    for _, itemType in ipairs(options.items or {}) do body.container:AddItem(itemType) end
    square.staticMoving[#square.staticMoving + 1] = body
    return body
end

local function onSquare(square, body)
    for _, value in ipairs(square.staticMoving) do if value == body then return true end end
    return false
end

-- ---------------------------------------------------------------------------
-- Runtime seams: real SCNativeActions work family, stubbed movement/visuals
-- ---------------------------------------------------------------------------

local emotes = {}
local spokenTopics = {}
local directProvider = { directNative = true }

SC.Actor._isRegistryActor = function() return true end
SC.Actor.isCompanion = function() return true end
SC.Actor.stop = function() return true end
SC.Actor.setMovement = function(actor, mode, intent)
    local action = type(intent) == "table" and intent.action or nil
    if action and SC.NativeWorkActions.handles(action) then
        local ok, reason = SC.NativeWorkActions.dispatch(actor, action, intent, directProvider)
        return ok == true, reason
    end
    if action == "hand_signal" then
        emotes[#emotes + 1] = intent.emote
        return true, "emote_started"
    end
    -- A bounded step to a point arrives at once.
    if type(intent) == "table" and intent.movementTarget == true
        and type(intent.targetPosition) == "table" then
        actor.x, actor.y = intent.targetPosition.x, intent.targetPosition.y
        return true, "moving"
    end
    return true, "visual_started"
end
SC.NativeActions.visualStatus = function() return "completed" end
-- The synthetic visual dispatcher completes synchronously without a native token.
SC.NativeActions.visualToken = nil
SC.NativeActions.clearVisual = function() return true end
SC.NativeActions.cancelVisual = function() return true end
SC.NativeActions.stopDirect = function() return true end

local originalSay = SC.Dialogue.say
SC.Dialogue.say = function(actor, topic, specification, arguments, options)
    local entry = { actor = actor, topic = topic }
    spokenTopics[#spokenTopics + 1] = entry
    local spoken, line, detail = originalSay(actor, topic, specification, arguments, options)
    if spoken == true then entry.line = line end
    return spoken, line, detail
end

SC.Navigation = {
    cancel = function() return true end,
    interactionTargets = function(_, target)
        if type(target) == "table" and target.__square then
            local result = {}
            for _, offset in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
                local adjacent = squares[squareKey(target.x + offset[1],
                    target.y + offset[2], target.z)]
                if adjacent then result[#result + 1] = adjacent end
            end
            return result
        end
        return { target }
    end,
    requestAny = function(actor, candidates)
        local target = SC.GameplayUtil.squareOf(candidates and candidates[1])
        if not target then return false, "fixture_target_missing" end
        if SC.GameplayUtil.sameSquare(actor, target) then return true, "arrived", target end
        actor.square, actor.x, actor.y, actor.z = target, target.x, target.y, target.z
        return true, "fixture_path_started", target
    end,
}

local contextSerial = 0

local function setup(options)
    options = options or {}
    contextSerial = contextSerial + 1
    SC.BaseWork.reset()
    SC.Production.reset()
    if not options.keepDocument then SC.BaseLife.reset() end
    SC.Registry.reset()
    SC.NativeActions.resetWork()
    ISTimedActionQueue.queues = setmetatable({}, { __mode = "k" })
    SC_TEST_SAW_FAILS = false
    squares = {}
    -- The whole 25 x 25 default camp is loaded.
    for x = -12, 12 do
        for y = -12, 12 do makeSquare(x, y, 0) end
    end
    local core = sq(0, 0)
    local ok, base = SC.BaseLife.create(core, "Harness Camp")
    check(ok == true and base ~= nil, "base creation must succeed")
    local function zone(kind, x1, y1, x2, y2)
        check(SC.BaseLife.beginZone(kind, sq(x1, y1)) == true, kind .. " zone must begin")
        local zoneOk, value = SC.BaseLife.finishZone(sq(x2, y2), kind)
        check(zoneOk == true, kind .. " zone must finish: " .. tostring(value))
        return value
    end
    local lumber = zone("lumber", 2, 2, 4, 3)
    local burial = zone("burial", -4, -4, -1, -2)
    for x = -4, -1 do
        for y = -4, -2 do sq(x, y).floorTexture = "blends_natural_01_16" end
    end
    local toolsObject = makeStorage(sq(1, -1))
    local logsObject = makeStorage(sq(-1, 1))
    local planksObject = makeStorage(sq(1, 1))
    local toolsOk, tools = SC.BaseLife.registerStorage(toolsObject, "tools")
    local logsOk, logs = SC.BaseLife.registerStorage(logsObject, "general")
    local planksOk, planks = SC.BaseLife.registerStorage(planksObject, "construction")
    check(toolsOk == true and logsOk == true and planksOk == true, "storages must register")
    local actors = {}
    for index = 1, options.workers or 1 do
        local id = "sc-prod-" .. tostring(contextSerial) .. "-" .. tostring(index)
        local actor = makeActor(id, core)
        check(SC.Registry.register(actor, { id = id, recruited = true }) ~= nil,
            "worker must register")
        check(SC.BaseLife.assign(id, "generalist", true) == true, "worker must join base duty")
        actors[#actors + 1] = actor
    end
    emotes, spokenTopics = {}, {}
    return {
        base = base, lumber = lumber, burial = burial, tools = tools, logs = logs,
        planks = planks, toolsObject = toolsObject, logsObject = logsObject,
        planksObject = planksObject, actors = actors, actor = actors[1],
        id = actors[1] and actors[1].modData.SC_Id or nil,
    }
end

-- The default step outlasts the native facade's human pacing pause (at most
-- 2.75 s after a finished work action); timing-sensitive tests pass their own.
local function tick(ctx, runtime, actor, advance)
    SC_TEST_CLOCK = SC_TEST_CLOCK + (advance or 3000)
    return SC.BaseWork.update(actor or ctx.actor, nil, runtime or {})
end

local function current(actor)
    return ISTimedActionQueue.getTimedActionQueue(actor).current
end

local function start(ctx, spec)
    spec.workers = spec.workers or { ctx.id }
    local ok, order = SC.BaseLife.createProductionOrder(spec)
    check(ok == true and order ~= nil, "production order must be created: " .. tostring(order))
    return order
end

local function countType(container, fullType)
    local count = 0
    for _, item in ipairs(container.items) do
        if item.fullType == fullType then count = count + 1 end
    end
    return count
end

-- ---------------------------------------------------------------------------
-- Order schema, creation guards and persistence
-- ---------------------------------------------------------------------------

do
    local ctx = setup()
    local ok, reason = SC.BaseLife.createProductionOrder({
        operation = "smelt", workers = { ctx.id },
    })
    check(ok == false and reason == "unsupported_production_operation",
        "unknown production operations are rejected")
    ok, reason = SC.BaseLife.createProductionOrder({
        operation = "fell_trees", zoneId = ctx.burial.id, workers = { ctx.id },
        settings = { haulLogs = false },
    })
    check(ok == false and reason == "invalid_production_zone", "felling needs a lumber zone")
    ok, reason = SC.BaseLife.createProductionOrder({
        operation = "fell_trees", zoneId = ctx.lumber.id, workers = { ctx.id },
    })
    check(ok == false and reason == "invalid_production_destination",
        "hauling felled logs needs a registered destination")
    ok, reason = SC.BaseLife.createProductionOrder({
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.logs.id, workers = { ctx.id },
    })
    check(ok == false and reason == "production_storage_conflict",
        "sawing never deposits into its own source")
    SC.BaseLife.setDuty(ctx.id, false)
    ok, reason = SC.BaseLife.createProductionOrder({
        operation = "dig_graves", zoneId = ctx.burial.id, workers = { ctx.id },
    })
    check(ok == false and reason == "production_worker_off_duty",
        "an off-duty worker needs an explicit duty change")
    local order
    ok, order = SC.BaseLife.createProductionOrder({
        operation = "dig_graves", zoneId = ctx.burial.id, workers = { ctx.id },
        enableDuty = true, requested = 99,
    })
    check(ok == true and order.requested == 6, "requested quantity is clamped by the schema")
    check(SC.BaseLife.resident(ctx.id).duty == true, "creation enables duty when asked")
    local job
    for _, row in ipairs(SC.BaseLife.active().jobs) do
        if row.type == "production" then job = row end
    end
    check(job ~= nil and job.target.orderId == order.id and job.assignedId == ctx.id,
        "the production job targets its order and worker")
    local removable, removableReason = SC.BaseLife.canRemoveZone(ctx.burial.id)
    check(removable == false and removableReason == "production_order_uses_zone",
        "the removal check the context menu asks also sees the order")
    local removed, removeReason = SC.BaseLife.removeZone(ctx.burial.id)
    check(removed == false and removeReason == "production_order_uses_zone",
        "an active production order pins its zone")
    local exported = SC.BaseLife.export()
    SC.BaseLife.reset()
    local restored, restoreReason = SC.BaseLife.restore(exported)
    check(restored == true, "production document restores: " .. tostring(restoreReason))
    local again = SC.BaseLife.productionOrder(order.id)
    check(again ~= nil and again.operation == "dig_graves" and again.requested == 6
        and again.state == "running", "a production order survives save/restore")
    local summary = SC.BaseLife.summary()
    check(#summary.productionOrders == 1 and summary.productionOrders[1].unit == "graves"
        and #summary.productionOrders[1].workerPhases == 1,
        "the base summary exposes production rows for the UI")
    check(SC.BaseLife.pauseProductionOrder(order.id, "player_paused") == true
        and SC.BaseLife.productionOrder(order.id).state == "paused", "orders pause")
    check(SC.BaseLife.resumeProductionOrder(order.id) == true
        and SC.BaseLife.productionOrder(order.id).state == "running", "orders resume")
    check(SC.BaseLife.completeProductionOrder(order.id) == false,
        "an order cannot complete before its quota is proven")
    check(SC.BaseLife.recordProductionProgress(order.id, 50) == true
        and SC.BaseLife.productionOrder(order.id).completed == 6,
        "progress is capped at the requested quantity")
    check(SC.BaseLife.completeProductionOrder(order.id, "graves_dug") == true,
        "a proven quota completes the order")
    local jobsLeft = 0
    for _, row in ipairs(SC.BaseLife.active().jobs) do
        if row.type == "production" then jobsLeft = jobsLeft + 1 end
    end
    check(jobsLeft == 0, "completion retires the production jobs")
end

do
    local ctx = setup({ workers = 2 })
    check(SC.BaseLife.beginZone("lumber", sq(5, 2)) == true,
        "a second lumber zone can begin")
    local finished, second = SC.BaseLife.finishZone(sq(7, 3), "lumber")
    check(finished == true and second.id ~= ctx.lumber.id,
        "a base keeps multiple lumber zones")
    makeTree(sq(2, 2), 20)
    makeTree(sq(5, 2), 20)
    makeTree(sq(6, 2), 20)
    makeTree(sq(7, 2), 20)

    local first = start(ctx, {
        operation = "fell_trees", requested = 2, settings = { haulLogs = false },
    })
    check(first.zoneId == second.id,
        "automatic logging picks the zone with the most uncommitted standing trees")

    local secondWorkerId = ctx.actors[2].modData.SC_Id
    local created, nextOrder = SC.BaseLife.createProductionOrder({
        operation = "fell_trees", requested = 1, workers = { secondWorkerId },
        settings = { haulLogs = false },
    })
    check(created == true and nextOrder.zoneId == ctx.lumber.id,
        "automatic logging balances equal remaining supply by existing commitments")
end

do
    local ctx = setup()
    local order = start(ctx, {
        operation = "dig_graves", zoneId = ctx.burial.id, requested = 2,
    })
    local revision = SC.BaseLife.workConsistencyRevision()
    check(SC.BaseLife.recordProductionProgress(order.id, 1) == true
        and SC.BaseLife.workConsistencyRevision() > revision,
        "production progress advances the scheduled-save consistency revision")
    revision = SC.BaseLife.workConsistencyRevision()
    check(SC.BaseLife.noteProductionGrave(order.id, { x = -2, y = -3, z = 0 }) == true
        and SC.BaseLife.workConsistencyRevision() > revision,
        "tracked grave mutations advance the scheduled-save consistency revision")
    revision = SC.BaseLife.workConsistencyRevision()
    check(SC.BaseLife.noteProductionCounter("gravesDug", 1) == true
        and SC.BaseLife.workConsistencyRevision() > revision,
        "production counter mutations advance the scheduled-save consistency revision")
end

do
    local ctx = setup()
    local order = start(ctx, {
        operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        destinationStorageId = ctx.logs.id,
    })
    check(SC.BaseLife.linkProductionHaul(order.id, 98) == true,
        "the first linked hauling batch is created")
    check(SC.BaseLife.linkProductionHaul(order.id, 4) == true,
        "linked hauling accepts demand beyond one child cap")
    local total, active = 0, 0
    for _, gather in ipairs(SC.BaseLife.workOrders(false)) do
        if gather.material == "logs" and gather.zoneId == ctx.lumber.id then
            total, active = total + gather.requested, active + 1
        end
    end
    local saved = SC.BaseLife.productionOrder(order.id)
    check(total == 102 and active == 2 and saved.pendingHaul == 0,
        "98 + 4 logs remain represented as 100 + 2 linked demand")
    check(SC.BaseLife.workOrder(saved.linkedGatherOrderId).requested == 2,
        "the production order points at the newest overflow child")
end

do
    local ctx = setup()
    local exported = SC.BaseLife.export()
    local base = exported.bases[exported.activeBaseId]
    base.production = {
        version = 1, nextOrderSerial = 3,
        orders = {
            { id = "production-order:1", operation = "smelt_iron", requested = 2,
                workers = { ctx.id }, state = "running" },
        },
        counters = { treesFelled = 4 },
    }
    local ok, reason = SC.BaseLife.restore(exported)
    check(ok == true, "unknown operation rows restore: " .. tostring(reason))
    check(#SC.BaseLife.productionOrders(true) == 0, "an unknown operation never enters runtime work")
    local saved = SC.BaseLife.export().bases[exported.activeBaseId].production
    check(type(saved.quarantine) == "table" and type(saved.quarantine.orders) == "table"
        and saved.quarantine.orders[1].operation == "smelt_iron",
        "an unknown operation row is re-emitted unchanged")
    check(saved.counters.treesFelled == 4, "production counters survive restore")
    check(SC.BaseLife.registerProductionOperation("smelt_iron", {
        unit = "bars", maxRequested = 5, defaultRequested = 1, settings = {},
    }) == true, "a new operation schema registers")
    check(SC.BaseLife.restore(SC.BaseLife.export()) == true, "the quarantined document reloads")
    local promoted = SC.BaseLife.productionOrder("production-order:1")
    check(promoted ~= nil and promoted.operation == "smelt_iron" and promoted.state == "running",
        "a quarantined row returns to service once its operation is known")
    SC.BaseLife.PRODUCTION_OPERATIONS.smelt_iron = nil
    check(SC.BaseLife.registerProductionOperation("bad id!", { unit = "x",
        maxRequested = 1, defaultRequested = 1 }) == false, "operation ids are validated")
end

do
    local ctx = setup()
    local exported = SC.BaseLife.export()
    local base = exported.bases[exported.activeBaseId]
    base.production = {
        version = 1, nextOrderSerial = 2,
        orders = {
            { id = "production-order:1", operation = "dig_graves", zoneId = ctx.burial.id,
                requested = 1, workers = {}, state = "running" },
        },
    }
    check(SC.BaseLife.restore(exported) == false,
        "a running production order without workers blocks restore")
    base.production.orders[1].workers = { ctx.id }
    base.production.orders[1].zoneId = ctx.lumber.id
    check(SC.BaseLife.restore(exported) == false,
        "an active order bound to the wrong zone kind blocks restore")
    base.production = { version = 99, anything = { nested = true } }
    check(SC.BaseLife.restore(exported) == true, "a future production document is preserved")
    local saved = SC.BaseLife.export().bases[exported.activeBaseId].production
    check(type(saved.quarantine) == "table"
        and saved.quarantine.reason == "unsupported_production_version"
        and saved.quarantine.raw.version == 99,
        "a future production document is quarantined unchanged")
end

-- ---------------------------------------------------------------------------
-- Fell trees: native events, verified felling, linked hauling
-- ---------------------------------------------------------------------------

do
    local ctx = setup()
    local weak = makeItem("Base.LargeBranch", {
        tags = { choptree = true }, treeDamage = 1,
    })
    local strong = makeItem("Base.Axe", {
        tags = { choptree = true }, treeDamage = 35,
    })
    ctx.actor.inventory:AddItem(weak)
    ctx.actor.inventory:AddItem(strong)
    makeTree(sq(3, 2), 70)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, reason = tick(ctx)
    check(reason == "production_chop_started" and ctx.actor.primary == strong,
        "felling selects the strongest carried chopping tool instead of the first tagged item")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", {
        tags = { choptree = true }, treeDamage = 5,
    }))
    local treeSquare = sq(3, 2)
    makeTree(treeSquare, 10)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id,
        requested = 1, settings = { haulLogs = false } })
    local originalTargets, originalRequestAny =
        SC.Navigation.interactionTargets, SC.Navigation.requestAny
    local offered, approachIntent
    SC.Navigation.interactionTargets = function() return { treeSquare } end
    SC.Navigation.requestAny = function(actor, targets, mode, intent)
        offered = targets
        approachIntent = intent
        return originalRequestAny(actor, targets, mode, intent)
    end
    local handled, reason = tick(ctx)
    SC.Navigation.interactionTargets = originalTargets
    SC.Navigation.requestAny = originalRequestAny
    check(handled and reason == "production_chop_started"
            and type(offered) == "table" and #offered > 0
            and offered[1] ~= treeSquare
            and math.abs(offered[1].x - treeSquare.x)
                + math.abs(offered[1].y - treeSquare.y) == 1,
        "woodcutting approaches a cardinal side when the interaction helper offers the trunk")
    check(approachIntent and approachIntent.requireSameSquare == false
            and approachIntent.arrivalDistance <= 0.55,
        "woodcutting keeps walking until centered beside the tree")
end

do
    local ctx = setup()
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, twoHanded = true, treeDamage = 5 })
    ctx.actor.inventory:AddItem(axe)
    local tree = makeTree(sq(3, 2), 10, { logs = 2 })
    local order = start(ctx, {
        operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        destinationStorageId = ctx.logs.id,
    })
    local handled, reason = tick(ctx)
    check(handled == true and reason == "production_chop_started",
        "the worker starts the native chop: " .. tostring(reason))
    local action = current(ctx.actor)
    check(action ~= nil and action.Type == "ISChopTreeAction" and action.tree == tree,
        "vanilla ISChopTreeAction owns the tree")
    check(ctx.actor.primary == axe and ctx.actor.secondary == axe, "a two-handed axe is equipped")
    check(SC.NativeActions.workKind(ctx.actor) == "chop_tree", "the work family tracks the chop")
    action:animEvent("ChopTree")
    handled, reason = tick(ctx)
    check(handled == true and reason == "production_chopping", "chopping continues")
    check(SC.Production.diagnostics().chopNativeEvents == true,
        "a native hit proves the animation events reach the companion")
    action:animEvent("ChopTree")
    check(tree.removed == true and #sq(3, 2).worldItems == 2, "the felled tree drops its logs")
    action:perform()
    handled, reason = tick(ctx)
    check(reason == "production_order_completed", "felling completes the order: " .. tostring(reason))
    local saved = SC.BaseLife.productionOrder(order.id)
    check(saved.state == "completed" and saved.completed == 1, "the tree is counted once")
    check(ctx.actor.primary == nil and ctx.actor.secondary == nil, "hands are restored after work")
    local counters = SC.BaseLife.productionCounters()
    check(counters.treesFelled == 1 and counters.logsDropped == 2,
        "counters record the verified felling")
    local gather = SC.BaseLife.workOrder(saved.linkedGatherOrderId)
    check(gather ~= nil and gather.material == "logs" and gather.requested == 2
        and gather.zoneId == ctx.lumber.id and gather.destinationStorageId == ctx.logs.id,
        "felled logs link one gathering order over the lumber zone")
    local valid = SC.GatherWork.validateZone(gather)
    check(valid == true, "gathering accepts a lumber zone")
end

do
    local ctx = setup()
    local axe = makeItem("Base.Axe", {
        tags = { choptree = true }, twoHanded = true, treeDamage = 20,
    })
    ctx.actor.inventory:AddItem(axe)
    local tree = makeTree(sq(3, 2), 20, { logs = 2 })
    local order = start(ctx, {
        operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        destinationStorageId = ctx.logs.id,
    })
    tick(ctx)
    local action = current(ctx.actor)
    action:animEvent("ChopTree")
    action:perform()
    check(tree.removed == true and SC.Production.cancelActor(ctx.actor, "player_paused") == true,
        "teardown reconciles a completed-but-unpolled chop")
    local saved = SC.BaseLife.productionOrder(order.id)
    local counters = SC.BaseLife.productionCounters()
    local gather = SC.BaseLife.workOrder(saved.linkedGatherOrderId)
    check(saved.completed == 1 and counters.treesFelled == 1 and counters.logsDropped == 2
            and gather and gather.material == "logs" and gather.requested == 2,
        "completed chop cancellation accounts progress, counters and linked hauling exactly once")
    check(SC.Production.cancelActor(ctx.actor, "second_teardown") == true
            and SC.BaseLife.productionCounters().treesFelled == 1,
        "repeated teardown cannot account the same felled tree twice")
end

do
    local ctx = setup()
    local axe = makeItem("Base.Axe", {
        tags = { choptree = true }, treeDamage = 20,
    })
    ctx.actor.inventory:AddItem(axe)
    local tree = makeTree(sq(3, 2), 20)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id,
        requested = 1, settings = { haulLogs = false } })
    tick(ctx)
    local action = current(ctx.actor)
    action:animEvent("ChopTree")
    action:perform()
    -- This harness normally stubs visuals as immediately completed so
    -- production dialogue cannot delay assertions.  Suppress that artificial
    -- owner while exercising the real work-result timeout.
    local savedVisualStatus = SC.NativeActions.visualStatus
    SC.NativeActions.visualStatus = function() return "none" end
    local phase, owner = SC.NativeActions.activityStatus(ctx.actor)
    SC_TEST_CLOCK = SC_TEST_CLOCK + SC.Config.get("workResultClaimMs") + 1
    local released = SC.NativeActions.activityStatus(ctx.actor)
    SC.NativeActions.visualStatus = savedVisualStatus
    local _, completed = tick(ctx, nil, nil, 1)
    check(tree.removed == true and phase == "result_pending" and owner == "work"
            and released == "none" and SC.NativeActions.workKind(ctx.actor) == nil
            and completed == "production_order_completed"
            and SC.BaseLife.productionOrder(order.id).completed == 1,
        "an unclaimed completed work action releases locomotion and remains provable later: "
            .. table.concat({ tostring(tree.removed), tostring(phase), tostring(owner),
                tostring(released), tostring(SC.NativeActions.workKind(ctx.actor)),
                tostring(completed),
                tostring(SC.BaseLife.productionOrder(order.id).completed) }, "/"))
end

do
    local ctx = setup()
    local weak = makeItem("Base.LargeBranch", {
        tags = { choptree = true }, treeDamage = 1,
    })
    local strong = makeItem("Base.WoodAxe", {
        tags = { choptree = true }, treeDamage = 55,
    })
    ctx.actor.inventory:AddItem(weak)
    ctx.toolsObject.container:AddItem(strong)
    makeTree(sq(3, 2), 70)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local reason
    for _ = 1, 6 do
        _, reason = tick(ctx, nil, nil, 21000)
        if reason == "production_chop_started" then break end
    end
    check(strong.container == ctx.actor.inventory and reason == "production_chop_started"
            and ctx.actor.primary == strong,
        "felling replaces a weak carried tool with a stronger camp axe before chopping: "
            .. tostring(reason))
end

do
    local ctx = setup()
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 2 })
    ctx.actor.inventory:AddItem(axe)
    local tree = makeTree(sq(3, 2), 20)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, reason = tick(ctx)
    check(reason == "production_chop_started", "the fallback chop starts: " .. tostring(reason))
    local action = current(ctx.actor)
    tick(ctx, nil, nil, 3000)
    check(action.hits == nil, "no emulated hit inside the stall window")
    tick(ctx, nil, nil, 3500)
    check(action.hits == 1 and tree.health == 18, "a stalled chop receives one server-parity hit")
    check(SC.Production.diagnostics().chopFallback == true, "the fallback is enabled after a stall")
    tick(ctx, nil, nil, 500)
    check(action.hits == 1, "the fallback honours the 1500 ms cadence")
    tick(ctx, nil, nil, 1100)
    check(action.hits == 2, "a second emulated hit follows the cadence")
    action:animEvent("ChopTree")
    tick(ctx, nil, nil, 1600)
    local diagnostics = SC.Production.diagnostics()
    check(diagnostics.chopNativeEvents == true and diagnostics.chopFallback == false,
        "a native hit disables the fallback for the session")
    check(action.hits == 3, "no emulation runs once native events are proven")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 1 }))
    makeTree(sq(3, 2), 1000)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, reason = tick(ctx)
    check(reason == "production_chop_started", "the capped chop starts")
    local _, timeoutReason = tick(ctx, nil, nil, 181000)
    check(timeoutReason == "chop_timeout" and SC.NativeActions.isWorkActive(ctx.actor) ~= true,
        "the hard cap cancels an endless chop: " .. tostring(timeoutReason))
    check(SC.BaseLife.productionOrder(order.id).completed == 0, "a timed-out tree is not counted")
    check(ctx.actor.primary == nil, "cancelled work restores the hands")
    ctx.actor.enduranceOk = false
    local handled, restReason = tick(ctx)
    check(handled == true and restReason == "production_resting",
        "a winded worker rests before chopping: " .. tostring(restReason))
    local _, exhaustedReason = tick(ctx, nil, nil, 61000)
    check(exhaustedReason == "worker_exhausted"
        and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "rest is bounded and then blocks with a reason")
end

do
    local ctx = setup()
    local runtime = { snapshot = { threats = { { distanceSq = 25 } } } }
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", { tags = { choptree = true } }))
    makeTree(sq(3, 2), 10)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, reason = tick(ctx, runtime)
    check(reason == "unsafe_area" and current(ctx.actor) == nil,
        "loud work never starts with a visible threat nearby: " .. tostring(reason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", { tags = { choptree = true } }))
    makeTree(sq(3, 2), 10)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local originalMove = SC.Actor.setMovement
    SC.Actor.setMovement = function(actor, mode, intent)
        if type(intent) == "table" and intent.action == "chop_tree" then
            return false, "action_pacing:dismantle"
        end
        return originalMove(actor, mode, intent)
    end
    local handled, reason = tick(ctx)
    SC.Actor.setMovement = originalMove
    check(handled == true and reason == "action_pacing:dismantle",
        "a pacing rejection is a wait, not a failure: " .. tostring(reason))
    local _, started = tick(ctx)
    check(started == "production_chop_started",
        "the same tree starts once the pause ends: " .. tostring(started))
end

do
    local ctx = setup()
    makeTree(sq(3, 2), 10)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    order.attempts = 7
    local _, reason = tick(ctx)
    check(reason == "missing_tool:choptree"
        and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a missing axe blocks with a readable reason: " .. tostring(reason))
    local retryAt = order.retryAt
    check(order.attempts == 7 and retryAt - SC_TEST_CLOCK == 60000
        and SC.BaseLife.jobFor(ctx.id) == nil,
        "a blocked production order waits one minute and releases its worker")
    tick(ctx, nil, nil, 59999)
    check(SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a blocked order is ineligible until its deadline")
    local actorSquare = ctx.actor:getSquare()
    local _, stillMissing = tick(ctx, nil, nil, 1)
    check(stillMissing == reason and order.attempts == 7 and order.retryAt - SC_TEST_CLOCK == 60000
        and ctx.actor:getSquare() == actorSquare,
        "the due empty-shelf check preserves the failure history without sending the worker to storage")
    local axe = makeItem("Base.Axe", { tags = { choptree = true } })
    ctx.toolsObject.container:AddItem(axe)
    tick(ctx, nil, nil, 60000)
    for _ = 1, 4 do
        tick(ctx, nil, nil, 21000)
        if axe.container == ctx.actor.inventory then break end
    end
    check(axe.container == ctx.actor.inventory,
        "the axe is fetched through the verified storage withdrawal")
    check(SC.BaseLife.blockProductionOrder(order.id, "production_test_failure")
        and order.retryAt - SC_TEST_CLOCK == 480000, "the next failure resumes the saved backoff")
    check(SC.BaseLife.recordProductionProgress(order.id, 1), "record verified production progress")
    check(SC.BaseLife.blockProductionOrder(order.id, "production_test_failure")
        and order.retryAt - SC_TEST_CLOCK == 60000, "verified production progress resets the interval")
end

-- ---------------------------------------------------------------------------
-- Lumber areas outside the camp: bounded reach band, admission, night pause
-- ---------------------------------------------------------------------------

do
    local ctx = setup()
    local accepted, order = SC.BaseLife.createGatherOrder({
        material = "logs", zoneId = ctx.lumber.id, destinationStorageId = ctx.logs.id,
        requested = 2, workers = { ctx.id },
    })
    check(accepted and order.state == "running", "gathering order starts")
    local nextCandidate = SC.GatherWork.nextCandidate
    local scans, reason = 0, "gather_area_empty"
    order.attempts = 5
    SC.GatherWork.nextCandidate = function()
        scans = scans + 1
        return nil, reason, true
    end
    tick(ctx)
    check(scans == 1 and order.state == "blocked" and order.retryAt - SC_TEST_CLOCK == 60000
        and order.attempts == 5 and SC.BaseLife.jobFor(ctx.id) == nil,
        "empty gather area schedules a check and frees its worker")
    tick(ctx, nil, nil, 59999)
    check(scans == 1, "gathering waits for its order deadline")
    tick(ctx, nil, nil, 1)
    check(scans == 2 and order.retryAt - SC_TEST_CLOCK == 60000 and order.attempts == 5,
        "a due gathering order rechecks an empty area each minute")
    reason = "gather_candidates_exhausted"
    check(SC.BaseLife.changeGatherDestination(order.id, ctx.planks.id),
        "edit the blocked gathering destination")
    tick(ctx)
    SC.GatherWork.nextCandidate = nextCandidate
    check(scans == 3 and order.retryAt - SC_TEST_CLOCK == 360000 and order.attempts == 6,
        "an edited gathering order tries immediately and preserves its failure count")
end

local function outsideLumber(ctx)
    for x = 7, 42 do
        for y = -2, 4 do makeSquare(x, y, 0) end
    end
    check(SC.BaseLife.beginZone("lumber", sq(20, 0)) == true, "an outside lumber area begins")
    local ok, zone = SC.BaseLife.finishZone(sq(23, 2), "Forest")
    check(ok == true and zone.kind == "lumber",
        "a lumber area may lie outside the camp inside the reach band: " .. tostring(zone))
    return zone
end

do
    local ctx = setup()
    for x = 0, 2 do
        for y = -2, 0 do makeSquare(x, y, 1) end
    end
    local upper = squares[squareKey(1, -1, 1)]
    check(SC.BaseLife.beginZone("area", upper),
        "an upper camp floor can be marked for storage")
    check(SC.BaseLife.finishZone(squares[squareKey(2, 0, 1)], "Upper storage"),
        "the upper camp storage area is saved")
    local owner = makeStorage(upper)
    local registered, storage = SC.BaseLife.registerStorage(owner, "tools")
    check(registered, "upper-floor storage can be registered")
    local edgeAccess = squares[squareKey(0, -1, 1)]
    check(not SC.BaseLife.isInside(edgeAccess)
            and SC.BaseLife.atStorageAccess(edgeAccess),
        "a standing tile just outside upper storage remains a valid job approach")
    local axe = owner.container:AddItem(makeItem("Base.Axe",
        { tags = { choptree = true } }))
    local intents = {}
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(_, _, _, intent)
        intents[#intents + 1] = intent
        return true, "fixture_path_started"
    end
    local approached = SC.BaseWork.withdrawFromStorage(ctx.actor, {}, storage,
        owner.container, axe)
    check(approached and intents[1] and intents[1].workCampOnly == true
            and intents[1].workReach == true,
        "base supply trips across floors admit an edge access tile")
    local outside = makeSquare(20, 0, 0)
    ctx.actor.square, ctx.actor.x, ctx.actor.y, ctx.actor.z =
        outside, 20, 0, 0
    approached = SC.BaseWork.withdrawFromStorage(ctx.actor, {}, storage,
        owner.container, axe)
    check(approached and intents[2] and intents[2].workCampOnly == true
            and intents[2].workReach == true,
        "a worker outside camp retains reach admission when fetching upstairs")
    SC.Navigation.requestAny = originalRequestAny
end

do
    local ctx = setup()
    local outside = outsideLumber(ctx)
    -- The default camp reaches 12 tiles from its core and the reach band adds
    -- 30 more, so the band ends at x = 42. Draw the draft just past it.
    for x = 43, 47 do
        for y = -2, 4 do makeSquare(x, y, 0) end
    end
    check(SC.BaseLife.beginZone("lumber", sq(44, 0)) == true, "a far lumber draft begins")
    local far, farReason = SC.BaseLife.finishZone(sq(47, 1), "Too far")
    check(far == false and farReason == "lumber_zone_out_of_reach",
        "a lumber area beyond the reach band is refused: " .. tostring(farReason))
    SC.BaseLife.cancelZone()
    check(SC.BaseLife.beginZone("rest", sq(20, 0)) == true, "an outside rest draft begins")
    local rest, restReason = SC.BaseLife.finishZone(sq(21, 1), "rest")
    check(rest == false and restReason == "zone_outside_base_area",
        "every other zone kind stays inside the camp")
    SC.BaseLife.cancelZone()
    local reachIntent = { workCampOnly = true, workReach = true }
    check(SC.BaseLife.admitsWork(sq(20, 0), reachIntent) == true
        and SC.BaseLife.admitsWork(sq(20, 0), { workCampOnly = true }) == false
        and SC.BaseLife.admitsWork(sq(44, 0), reachIntent) == false
        and SC.BaseLife.admitsWork(sq(0, 0), { workCampOnly = true }) == true,
        "only lumber work crosses the bounded reach band")
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 20 })
    ctx.actor.inventory:AddItem(axe)
    makeTree(sq(21, 1), 10, { logs = 3 })
    local order = start(ctx, {
        operation = "fell_trees", zoneId = outside.id, requested = 1,
        destinationStorageId = ctx.logs.id,
    })
    local intents = {}
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        intents[#intents + 1] = intent
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local _, reason = tick(ctx)
    check(reason == "production_chop_started",
        "the worker fells a tree outside the camp: " .. tostring(reason))
    check(intents[#intents].workCampOnly == true and intents[#intents].workReach == true,
        "the felling trip asks for reach-band admission")
    check(SC.BaseLife.isInside(ctx.actor) ~= true, "the worker stands outside the camp")
    local handled, still = tick(ctx)
    check(handled == true and still == "production_chopping",
        "base work never drags an outside lumber worker home: " .. tostring(still))
    current(ctx.actor):animEvent("ChopTree")
    current(ctx.actor):perform()
    local _, done = tick(ctx)
    check(done == "production_order_completed", "the outside tree counts: " .. tostring(done))
    local gather = SC.BaseLife.workOrder(SC.BaseLife.productionOrder(order.id).linkedGatherOrderId)
    check(gather ~= nil and gather.zoneId == outside.id and gather.requested == 3
        and SC.GatherWork.validateZone(gather) == true,
        "the linked haul gathers from the outside lumber area")
    local gatherTrip = false
    for _ = 1, 4 do
        tick(ctx)
        for _, intent in ipairs(intents) do
            if intent.action == "move_to_gather_item" and intent.workReach == true then
                gatherTrip = true
            end
        end
        if gatherTrip then break end
    end
    SC.Navigation.requestAny = originalRequestAny
    check(gatherTrip, "hauling logs from the lumber area also uses reach admission")
    check(SC.BaseLife.isInside(ctx.actor) ~= true,
        "a lumber-area gathering job may keep the worker outside the camp")
end

do
    local ctx = setup()
    local outside = outsideLumber(ctx)
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", { tags = { choptree = true } }))
    local requests = {}
    SC.Navigation.request = function(actor, square, mode, intent)
        requests[#requests + 1] = intent
        return true, "fixture_path_started", square
    end
    ctx.actor.square, ctx.actor.x, ctx.actor.y = sq(22, 1), 22, 1
    local dig = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "fixture_path_started" and requests[1] ~= nil
        and requests[1].action == "return_to_base",
        "non-lumber work outside the camp walks home first: " .. tostring(reason))
    check(SC.BaseLife.cancelProductionOrder(dig.id) == true, "the dig order cancels")
    makeTree(sq(22, 2), 10)
    start(ctx, { operation = "fell_trees", zoneId = outside.id, requested = 1,
        settings = { haulLogs = false } })
    -- The reach band ends 30 tiles past the 12-tile default camp, at x = 42.
    for x = 43, 45 do
        for y = -2, 4 do makeSquare(x, y, 0) end
    end
    ctx.actor.square, ctx.actor.x, ctx.actor.y = sq(44, 1), 44, 1
    requests = {}
    tick(ctx)
    check(requests[1] ~= nil and requests[1].action == "return_to_base",
        "a worker beyond the reach band walks home even with lumber work")
    SC.Navigation.request = nil
end

do
    local ctx = setup()
    local outside = outsideLumber(ctx)
    ctx.actor.inventory:AddItem(makeItem("Base.Axe", { tags = { choptree = true } }))
    makeTree(sq(21, 1), 10)
    local order = start(ctx, { operation = "fell_trees", zoneId = outside.id, requested = 1,
        settings = { haulLogs = false } })
    local previousGameTime = getGameTime
    local hour = 23
    getGameTime = function()
        local gameTime = {}
        function gameTime:getTimeOfDay() return hour end
        return gameTime
    end
    local job
    for _, candidate in ipairs(ctx.base.jobs) do
        if candidate.type == "production" and candidate.target.orderId == order.id then
            job = candidate
            break
        end
    end
    check(job ~= nil, "the night felling order has a worker job")
    local _, reason = SC.Production.update(ctx.actor, {}, job, {})
    check(reason == "lumber_night" and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "production itself refuses to fell an outdoor tree at night: " .. tostring(reason))
    tick(ctx)
    check(SC.NativeActions.workKind(ctx.actor) == nil
            and SC.BaseLife.productionCounters().treesFelled == 0,
        "camp scheduling does not start outdoor felling at night")
    hour = 9
    tick(ctx, nil, nil, order.retryAt - SC_TEST_CLOCK)
    getGameTime = previousGameTime
    check(SC.NativeActions.workKind(ctx.actor) == "chop_tree", "felling resumes in daylight")
end

-- LF-33: deleting an active build job first cancels its exact accepted timed
-- action. Even a stale external reference cannot perform construction later.
do
    local ctx = setup()
    local previousBuilder = ISBuildIsoEntity
    local constructed, craftStops = 0, 0
    local inputs = ArrayList.new()
    local recipe = {
        getInputs = function() return inputs end,
        getTime = function() return 10 end,
    }
    local info = {
        getScript = function()
            return { getName = function() return "FixtureWall" end }
        end,
        getRecipe = function()
            return { getCraftRecipe = function() return recipe end }
        end,
    }
    ISBuildIsoEntity = {
        GetAllBuildableEntities = function() return { info } end,
        new = function(_, actor, _, _, containers)
            check(containers and containers.values
                    and containers.values[1] == actor:getInventory(),
                "companion construction supplies a native container list")
            local entity = {
                character = actor, north = false,
                buildPanelLogic = {
                    startCraftAction = function(self, action) self.action = action end,
                    stopCraftAction = function(self) self.action = nil craftStops = craftStops + 1 end,
                },
            }
            function entity:getSprite() return "walls_fixture_01" end
            function entity:isValid() return true end
            function entity:onActionComplete() return true end
            function entity:create() constructed = constructed + 1 end
            return entity
        end,
    }
    local queued, job = SC.BaseLife.enqueueJob({
        type = "build", priority = 5, recipeId = "FixtureWall",
        target = { x = 0, y = 1, z = 0 },
    })
    local action, startReason
    for _ = 1, 4 do
        local _, reason = tick(ctx)
        startReason = reason
        action = current(ctx.actor)
        if action and action.Type == "SCCompanionBuildAction" then break end
    end
    check(queued == true and action ~= nil and startReason == "build_started",
        "the fixture build action is accepted before cancellation: " .. tostring(startReason))
    local cancelled, cancelReason = SC.BaseLife.cancelJob(job.id)
    check(cancelled == true and SC.BaseLife.job(job.id) == nil and current(ctx.actor) == nil
            and craftStops > 0,
        "job cancellation removes the exact accepted build action: " .. tostring(cancelReason))
    action:perform()
    ISBuildIsoEntity = previousBuilder
    check(constructed == 0 and action.scStopped == true,
        "a cancelled build action cannot execute through a stale reference")
end

-- LF-36: the remaining order quota is reserved before a native chop starts.
-- Two workers may select trees concurrently, but only one may own the final
-- unit and order completion must not erase a peer's accepted action.
do
    local ctx = setup({ workers = 2 })
    for _, actor in ipairs(ctx.actors) do
        actor.inventory:AddItem(makeItem("Base.Axe", {
            tags = { choptree = true }, treeDamage = 20,
        }))
    end
    local firstTree = makeTree(sq(3, 2), 20)
    makeTree(sq(4, 2), 20)
    local order = start(ctx, {
        operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        workers = { ctx.actors[1].modData.SC_Id, ctx.actors[2].modData.SC_Id },
        settings = { haulLogs = false },
    })
    local startsBefore = #SC_PRODUCTION_CALLS.chop
    local _, firstReason = tick(ctx, nil, ctx.actors[1])
    local _, secondReason = tick(ctx, nil, ctx.actors[2])
    check(firstReason == "production_chop_started"
            and secondReason == "production_quota_reserved"
            and current(ctx.actors[2]) == nil
            and #SC_PRODUCTION_CALLS.chop == startsBefore + 1,
        "only one worker starts the final reserved chop: " .. tostring(secondReason))
    local action = current(ctx.actors[1])
    action:animEvent("ChopTree")
    action:perform()
    local _, doneReason = tick(ctx, nil, ctx.actors[1])
    check(firstTree.removed == true and doneReason == "production_order_completed"
            and SC.BaseLife.productionOrder(order.id).completed == 1
            and current(ctx.actors[2]) == nil,
        "settling the reserved chop completes exactly one unit without a peer action")
end

-- LF-40: production tool discovery enters carried bags and stages the exact
-- selected tool into the root inventory required by vanilla timed actions.
do
    local ctx = setup()
    local bag = makeItem("Base.Bag_Normal")
    bag.nested = makeInventory("bag")
    function bag:getInventory() return self.nested end
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 20 })
    ctx.actor.inventory:AddItem(bag)
    bag.nested:AddItem(axe)
    makeTree(sq(3, 2), 20)
    start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, reason = tick(ctx)
    check(reason == "production_chop_started" and ctx.actor.inventory:contains(axe)
            and not bag.nested:contains(axe) and ctx.actor.primary == axe,
        "an axe carried in a bag is found, staged, and used: " .. tostring(reason))
end

-- ---------------------------------------------------------------------------
-- Saw planks: pinned inputs, proven outputs, verified deposits
-- ---------------------------------------------------------------------------

do
    local ctx = setup()
    local saw = makeItem("Base.Saw", { tags = { saw = true } })
    ctx.actor.inventory:AddItem(saw)
    ctx.logsObject.container:AddItem("Base.Log")
    ctx.logsObject.container:AddItem("Base.Log")
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3,
    })
    local reason
    for _ = 1, 4 do
        local _, value = tick(ctx)
        reason = value
        if SC.NativeActions.workKind(ctx.actor) == "saw_logs" then break end
    end
    check(SC.NativeActions.workKind(ctx.actor) == "saw_logs",
        "sawing starts after one verified log withdrawal: " .. tostring(reason))
    local action = current(ctx.actor)
    check(action.Type == "ISHandcraftAction" and action.craftRecipe == SC_TEST_SAW_RECIPE,
        "the vanilla SawLogs recipe drives the craft")
    local pinnedLog = action.manualInputs[0]:get(0)
    check(action.manualInputs[1]:get(0) == saw, "the saw is pinned as the kept input")
    check(pinnedLog.modData.LF_ProductionOrderId == order.id,
        "the withdrawn log carries the order marker")
    check(countType(ctx.logsObject.container, "Base.Log") == 1, "exactly one log left the source")
    action:perform()
    local _, madeReason = tick(ctx)
    check(madeReason == "production_planks_made", "three new planks are proven: " .. tostring(madeReason))
    for _ = 1, 10 do
        tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "completed" then break end
    end
    local saved = SC.BaseLife.productionOrder(order.id)
    check(saved.state == "completed" and saved.completed == 3, "three planks are delivered")
    check(countType(ctx.planksObject.container, "Base.Plank") == 3, "the destination holds the planks")
    for _, item in ipairs(ctx.planksObject.container.items) do
        check(item.modData.LF_ProductionOrderId == nil, "a delivered plank loses its work marker")
    end
    check(SC.BaseLife.productionCounters().planksMade == 3, "planks are counted once")
end

do
    local ctx = setup()
    local saw = makeItem("Base.Saw", { tags = { saw = true } })
    ctx.actor.inventory:AddItem(saw)
    ctx.logsObject.container:AddItem("Base.Log")
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3,
    })
    local restoredLog = makeItem("Base.Log", { modData = { LF_ProductionOrderId = order.id } })
    ctx.actor.inventory:AddItem(restoredLog)
    local _, reason = tick(ctx)
    check(reason == "production_sawing" and countType(ctx.logsObject.container, "Base.Log") == 1,
        "a restored marked log is sawn without a second withdrawal: " .. tostring(reason))
    SC_TEST_SAW_FAILS = true
    local blocked
    for _ = 1, 8 do
        local queued = current(ctx.actor)
        if queued then queued:perform() end
        local _, value = tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "blocked" then blocked = value break end
    end
    check(blocked == "saw_incomplete", "an unproven craft blocks after bounded attempts: "
        .. tostring(blocked))
    SC_TEST_SAW_FAILS = false
    check(SC.BaseLife.cancelProductionOrder(order.id) == true, "the saw order cancels")
    check(restoredLog.modData.LF_ProductionOrderId == nil,
        "cancellation clears the order marker from carried cargo")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Saw", { tags = { saw = true } }))
    ctx.logsObject.container:AddItem("Base.Log")
    ctx.logsObject.container:AddItem("Base.Log")
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3,
    })
    local revision = SC.BaseLife.workConsistencyRevision()
    for _ = 1, 4 do
        tick(ctx)
        if SC.NativeActions.workKind(ctx.actor) == "saw_logs" then break end
    end
    check(type(ctx.actor.modData.LF_ProductionSawReceipt) == "table"
        and SC.BaseLife.workConsistencyRevision() > revision,
        "a running saw action persists its precondition and invalidates staged saves")
    current(ctx.actor):perform()
    check(SC.BaseLife.pauseProductionOrder(order.id, "player_paused") == true,
        "a completed-but-unpolled saw action reconciles while pausing")
    local carried = 0
    for _, item in ipairs(ctx.actor.inventory.items) do
        if item.fullType == "Base.Plank" and item.modData.LF_ProductionOrderId == order.id then
            carried = carried + 1
        end
    end
    check(carried == 3 and ctx.actor.modData.LF_ProductionSawReceipt == nil
        and countType(ctx.logsObject.container, "Base.Log") == 1,
        "pause adopts each completed plank once without withdrawing a replacement log")
    check(SC.BaseLife.resumeProductionOrder(order.id) == true, "the reconciled saw order resumes")
    for _ = 1, 12 do
        tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "completed" then break end
    end
    check(SC.BaseLife.productionOrder(order.id).state == "completed"
        and countType(ctx.logsObject.container, "Base.Log") == 1
        and countType(ctx.planksObject.container, "Base.Plank") == 3,
        "resume delivers reconciled output without consuming another source log")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Saw", { tags = { saw = true } }))
    ctx.logsObject.container:AddItem("Base.Log")
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3,
    })
    for _ = 1, 4 do
        tick(ctx)
        if SC.NativeActions.workKind(ctx.actor) == "saw_logs" then break end
    end
    local realCancelWork = SC.NativeActions.cancelWork
    SC.NativeActions.cancelWork = function() return false, "fixture_cancel_refused" end
    local paused, pauseReason = SC.BaseLife.pauseProductionOrder(order.id, "player_paused")
    SC.NativeActions.cancelWork = realCancelWork
    check(paused == false and pauseReason == "fixture_cancel_refused"
        and SC.BaseLife.productionOrder(order.id).state == "running"
        and SC.NativeActions.isWorkActive(ctx.actor) == true,
        "a refused native cancellation preserves both the running order and action state")
    check(SC.BaseLife.pauseProductionOrder(order.id, "player_paused") == true,
        "the same saw action can be cancelled cleanly on a later attempt")
    check(countType(ctx.actor.inventory, "Base.Log") == 1
        and countType(ctx.actor.inventory, "Base.Plank") == 0,
        "pausing before completion conserves the exact input and creates no output")
end

do
    local ctx = setup()
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3,
    })
    local oldA = ctx.actor.inventory:AddItem("Base.Plank")
    local oldB = ctx.actor.inventory:AddItem("Base.Plank")
    oldA.modData.LF_ItemStableId = "old-plank-a"
    oldB.modData.LF_ItemStableId = "old-plank-b"
    local made = {
        ctx.actor.inventory:AddItem("Base.Plank"),
        ctx.actor.inventory:AddItem("Base.Plank"),
        ctx.actor.inventory:AddItem("Base.Plank"),
    }
    ctx.actor.modData.LF_ProductionSawReceipt = {
        orderId = order.id, logKey = "stable:gone", beforeCount = 2,
        beforeIds = "|stable:old-plank-a|stable:old-plank-b|", startedAt = 10,
    }
    check(SC.Production.cancelActor(ctx.actor, "reload_teardown") == true,
        "an orphaned persisted saw receipt reconciles during cancellation")
    check(oldA.modData.LF_ProductionOrderId == nil and oldB.modData.LF_ProductionOrderId == nil,
        "receipt reconciliation never adopts planks that predated the action")
    check(made[1].modData.LF_ProductionOrderId == order.id
        and made[2].modData.LF_ProductionOrderId == order.id
        and made[3].modData.LF_ProductionOrderId == order.id,
        "receipt reconciliation adopts only the restored action's output delta")
end

-- ---------------------------------------------------------------------------
-- Graves: dig, bury, fill, ceremony
-- ---------------------------------------------------------------------------

for filled=1,2 do
    local ctx=setup()
    local shelves={ctx.toolsObject}
    for index=2,3 do
        shelves[index]=makeStorage(sq(index+1,-1))
        check(SC.BaseLife.registerStorage(shelves[index],"tools"),"overflow tool shelf registers")
    end
    local shovel=makeItem("Base.Shovel",{tags={diggrave=true}})
    ctx.toolsObject.container:AddItem(shovel)
    local order=start(ctx,{operation="dig_graves",zoneId=ctx.burial.id,requested=1})
    local reason
    for _=1,8 do
        _,reason=tick(ctx)
        if SC.NativeActions.workKind(ctx.actor)=="dig_grave" then break end
    end
    check(SC.NativeActions.workKind(ctx.actor)=="dig_grave" and shovel.container==ctx.actor.inventory,
        "overflow grave job first borrows the exact shovel")
    for index=1,3 do
        shelves[index].container.capacity=1
        if index<=filled then shelves[index].container:AddItem("Base.Stone") end
    end
    current(ctx.actor):perform()
    for _=1,14 do
        _,reason=tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state=="completed" then break end
    end
    check(shovel.container==shelves[filled+1].container
        and SC.BaseLife.productionOrder(order.id).state=="completed",
        "completed production repays the exact tool to shelf " .. (filled+1)
            .. " when earlier shelves fill: " .. tostring(reason))
    check(shovel.modData.LF_ProductionToolKey==nil and shovel.modData.LF_ProductionOrderId==nil,
        "successful overflow repayment clears the production ownership markers")
end

do
    local ctx = setup()
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.toolsObject.container:AddItem(shovel)
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local reason
    for _ = 1, 8 do
        _, reason = tick(ctx)
        if SC.NativeActions.workKind(ctx.actor) == "dig_grave" then break end
    end
    check(SC.NativeActions.workKind(ctx.actor) == "dig_grave"
        and shovel.container == ctx.actor.inventory,
        "grave work borrows the stored shovel only when digging begins: " .. tostring(reason))
    current(ctx.actor):perform()
    _, reason = tick(ctx)
    check(reason == "production_tool_return_pending",
        "completed digging schedules the borrowed shovel return before completion: " .. tostring(reason))
    for _ = 1, 6 do
        _, reason = tick(ctx)
        if shovel.container == ctx.toolsObject.container then break end
    end
    check(shovel.container == ctx.toolsObject.container
        and SC.BaseLife.productionOrder(order.id).state == "completed",
        "the exact shovel returns to its marked source container: " .. tostring(reason))
end

do
    local ctx = setup()
    local farmingObject = makeStorage(sq(2, -1))
    local registered = SC.BaseLife.registerStorage(farmingObject, "farming")
    check(registered == true, "farming supplies storage registers for grave-tool retrieval")
    local shovel = makeItem("Base.Shovel", {
        tags = { diggrave = true, digplow = true },
    })
    farmingObject.container:AddItem(shovel)
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local reason
    for _ = 1, 8 do
        _, reason = tick(ctx)
        if SC.NativeActions.workKind(ctx.actor) == "dig_grave" then break end
    end
    check(SC.NativeActions.workKind(ctx.actor) == "dig_grave"
        and shovel.container == ctx.actor.inventory,
        "gravekeeper borrows a shovel sorted into Farming supplies: " .. tostring(reason))
    current(ctx.actor):perform()
    for _ = 1, 7 do
        _, reason = tick(ctx)
        if shovel.container == farmingObject.container then break end
    end
    check(shovel.container == farmingObject.container
        and SC.BaseLife.productionOrder(order.id).state == "completed",
        "gravekeeper returns the exact shovel to Farming supplies: " .. tostring(reason))
end

-- Parking may legally sit beyond the camp edge. The real BaseWork outer guard
-- must keep the unloading job in control there, and a settled blocked order
-- must become claimable by a second resident.
do
    local ctx = setup({ workers = 2 })
    for x = 13, 20 do
        for y = 0, 2 do makeSquare(x, y, 0) end
    end
    local parking = { id = "parking:driveway", kind = "parking",
        x1 = 17, x2 = 18, y1 = 0, y2 = 2, z = 0 }
    ctx.base.zones[#ctx.base.zones + 1] = parking
    local target = { vehicleId = 41, zoneId = parking.id, x = 17, y = 1, z = 0 }
    check(SC.BaseLife.parkingZoneValid(parking, ctx.base.zones) == true
        and SC.BaseLife.jobAllowsWorkReach({ type = "unload_vehicle", target = target })
            == true,
        "validated driveway parking admits bounded unloading work")
    check(SC.BaseLife.jobAllowsWorkReach({ type = "unload_vehicle",
        target = { vehicleId = 41, zoneId = parking.id,
            x = 50, y = 1, z = 0 } }) == false,
        "an unrelated car target cannot borrow driveway reach")
    local previousUnload = SC.VehicleUnload
    local updates, releases, cancelled = 0, 0, 0
    SC.VehicleUnload = {
        update = function()
            updates = updates + 1
            return true, "car_unload_probe"
        end,
        cancel = function(_, job)
            cancelled = cancelled + 1
            job.assignedId = nil
            return true
        end,
        releaseAffinity = function(_, job)
            releases = releases + 1
            job.assignedId = nil
            return true
        end,
    }
    ctx.base.settings.workOutsideAtNight = true
    local queued, job = SC.BaseLife.enqueueJob({ type = "unload_vehicle",
        priority = 3, target = target })
    check(queued and SC.BaseLife.claimJob(ctx.id) == job,
        "driveway car job is claimed by its first worker")
    job.assignedId = ctx.id
    ctx.actor.square, ctx.actor.x, ctx.actor.y, ctx.actor.z =
        sq(17, 1), 17, 1, 0
    local handled, reason = tick(ctx)
    check(handled and reason == "car_unload_probe" and updates == 1,
        "BaseWork continues unloading outside camp instead of returning home")
    ctx.actor.square, ctx.actor.x, ctx.actor.y = sq(12, 1), 12, 1
    handled, reason = tick(ctx)
    check(handled and reason == "car_unload_probe" and updates == 2,
        "the same unloading lease continues after returning across the boundary")
    local released = SC.BaseLife.releaseJob(job.id, ctx.id, "worker_reassigned")
    check(released and cancelled == 1 and job.assignedId == nil,
        "releasing a clean unload settles its first-worker affinity")
    job.assignedId = ctx.id -- a restored pending row with stale affinity
    check(SC.BaseLife.claimJob(ctx.actors[2].modData.SC_Id) == job
        and releases == 1 and job.assignedId == nil,
        "a restored cargo-free unload becomes claimable by another resident")
    check(SC.BaseLife.releaseJob(job.id, ctx.actors[2].modData.SC_Id) == true,
        "second resident can release the claimed order")
    check(SC.BaseLife.claimJob(ctx.id) == job, "first worker can reclaim pending order")
    job.assignedId = ctx.id
    check(SC.BaseLife.blockJob(job.id, ctx.id, "capacity") == true
        and releases == 2 and job.assignedId == nil,
        "a cargo-free blocked unload releases temporary worker affinity")
    check(SC.BaseLife.retryJob(job.id) == true
        and SC.BaseLife.claimJob(ctx.actors[2].modData.SC_Id) == job,
        "second resident can claim the retried unload")
    SC.VehicleUnload = previousUnload
end

do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local bodySquare = sq(4, -4)
    makeBody(bodySquare)
    local blockedSide, reachableSide = sq(3, -4), sq(4, -3)
    function blockedSide:canReachTo() return false end
    function reachableSide:canReachTo() return true end
    local originalTargets, originalRequestAny = SC.Navigation.interactionTargets,
        SC.Navigation.requestAny
    local sawReachableApproach = false
    SC.Navigation.interactionTargets = function(actor, target, options)
        if target == bodySquare then
            check(options and options.requireDirectAccess == true,
                "corpse pickup asks for a clear interaction edge")
            return { blockedSide, reachableSide }
        end
        return originalTargets(actor, target, options)
    end
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "move_to_production_body" then
            sawReachableApproach = #candidates == 1 and candidates[1] == reachableSide
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    for _ = 1, 30 do
        tick(ctx)
        if sawReachableApproach then break end
    end
    SC.Navigation.interactionTargets, SC.Navigation.requestAny =
        originalTargets, originalRequestAny
    check(sawReachableApproach,
        "corpse pickup excludes a neighboring tile that native canReachTo rejects")
end

do
    local ctx = setup()
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.toolsObject.container:AddItem(shovel)
    local originalWithdraw = SC.BaseWork.withdrawFromStorage
    SC.BaseWork.withdrawFromStorage = function() return false, "base_storage_changed" end
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local _, reason = tick(ctx)
    SC.BaseWork.withdrawFromStorage = originalWithdraw
    check(reason == "base_storage_changed"
        and SC.BaseLife.productionOrder(order.id).blocker == "base_storage_changed",
        "an authoritative marked-storage failure is surfaced on the production order")
end

do
    local ctx = setup()
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.actor.inventory:AddItem(shovel)
    start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "production_digging", "the worker digs on natural ground: " .. tostring(reason))
    local action = current(ctx.actor)
    check(action.Type == "SCCompanionGraveAction" and action.item.character == ctx.actor
        and action.x == -3 and action.y == -4,
        "the companion grave action carries its builder and the first valid site")
    check(action.bridgedPlayer == ctx.actor and getSpecificPlayer(3) == nil,
        "getSpecificPlayer is bridged only while the grave action starts")
    check(not (ctx.actor.x == -4 and ctx.actor.y == -4) and not (ctx.actor.x == -3 and ctx.actor.y == -4),
        "the digger never stands on either grave half")
    action:perform()
    local _, doneReason = tick(ctx)
    check(doneReason == "production_order_completed",
        "a verified grave completes the order: " .. tostring(doneReason))
    check(#sq(-3, -4).specialObjects == 1 and #sq(-4, -4).specialObjects == 1,
        "both grave halves exist")
    check(SC.BaseLife.productionCounters().gravesDug == 1, "the grave is counted")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "production_digging", "the half-grave test starts digging")
    local action = current(ctx.actor)
    action.item.halfOnly = true
    action:perform()
    local _, incompleteReason = tick(ctx)
    check(incompleteReason == "dig_incomplete"
        and SC.BaseLife.productionOrder(order.id).completed == 0,
        "a single grave half is never counted: " .. tostring(incompleteReason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    for x = -4, -1 do
        for y = -4, -2 do sq(x, y).floorTexture = "floors_interior_tilesandwood_01_0" end
    end
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    local reason
    for _ = 1, 4 do
        local _, value = tick(ctx)
        reason = value
        if SC.BaseLife.productionOrder(order.id).state == "blocked" then break end
    end
    check(reason == "grave-site_area_empty" and current(ctx.actor) == nil,
        "graves are dug only on natural ground: " .. tostring(reason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    local grave, partner = createGrave(-2, -3, 0, false)
    local carrying = makeBody(sq(-1, -3), { items = { "Base.Hat" } })
    local fake = makeBody(sq(-2, -4), { fake = true })
    local staleCarrying = makeBody(sq(-2, -2), { items = { "Base.Hat" },
        modData = { lastPlayerGrabbed = 3 } })
    local victim = makeBody(sq(-2, -2))
    local order = start(ctx, { operation = "bury_bodies", zoneId = ctx.burial.id,
        requested = 1, settings = { closeWhenDone = true } })
    local _, reason = tick(ctx)
    check(reason == "production_burying", "the worker buries a graveside body: " .. tostring(reason))
    check(victim.modData.lastPlayerGrabbed == 3 and staleCarrying.modData.lastPlayerGrabbed == nil,
        "exactly one body carries the burier tag")
    local action = current(ctx.actor)
    check(action.Type == "ISBuryCorpse" and action.grave == grave and action.bodySquare == sq(-2, -2),
        "vanilla ISBuryCorpse receives the grave and body square")
    action:perform()
    local _, buriedReason = tick(ctx)
    check(buriedReason == "production_body_buried" and not onSquare(sq(-2, -2), victim)
        and onSquare(sq(-2, -2), staleCarrying),
        "only the tagged body is buried: " .. tostring(buriedReason))
    check(grave.modData.corpses == 1 and partner.modData.corpses == 1, "both halves count the body")
    local _, fillReason = tick(ctx)
    check(fillReason == "production_filling", "the finished order fills its grave: " .. tostring(fillReason))
    current(ctx.actor):perform()
    local before = #spokenTopics
    local _, closedReason = tick(ctx)
    check(closedReason == "production_grave_closed" and grave.modData.filled == true,
        "a verified fill closes the grave: " .. tostring(closedReason))
    local ceremonyTopic = spokenTopics[#spokenTopics] and spokenTopics[#spokenTopics].topic or nil
    check(#spokenTopics == before + 1
        and (ceremonyTopic == "burial.prayer" or ceremonyTopic == "burial.gallows"),
        "the ceremony speaks one prayer or gallows line: " .. tostring(ceremonyTopic))
    local _, pacingReason = tick(ctx, nil, nil, 50)
    check(pacingReason == "production_pacing",
        "production waits out the native pacing pause: " .. tostring(pacingReason))
    local _, saluteReason = tick(ctx)
    check(saluteReason == "production_ceremony" and emotes[#emotes] == "salute",
        "the ceremony salutes after the pause: " .. tostring(saluteReason))
    local _, doneReason = tick(ctx)
    check(doneReason == "production_order_completed"
        and SC.BaseLife.productionOrder(order.id).state == "completed",
        "the burial order completes after closing: " .. tostring(doneReason))
    check(onSquare(sq(-1, -3), carrying) and onSquare(sq(-2, -4), fake),
        "bodies with belongings and fake-dead zombies are never buried")
    local counters = SC.BaseLife.productionCounters()
    check(counters.bodiesBuried == 1 and counters.gravesClosed == 1, "burial counters are exact")
end

do
    local ctx = setup({ workers = 2 })
    for _, actor in ipairs(ctx.actors) do
        actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    end
    local grave = createGrave(-2, -3, 0, false)
    makeBody(sq(-2, -2))
    local order = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 2,
        workers = { ctx.actors[1].modData.SC_Id, ctx.actors[2].modData.SC_Id },
        settings = { closeWhenDone = false, digIfNeeded = false },
    })
    local _, firstReason = tick(ctx, nil, ctx.actors[1])
    check(firstReason == "production_burying" and current(ctx.actors[1]) ~= nil,
        "the first burial worker owns the physical target")
    local secondHandled, secondReason = tick(ctx, nil, ctx.actors[2])
    check(secondHandled == true and current(ctx.actors[2]) == nil
        and (secondReason == "production_burial_pair_pending"
            or secondReason == "production_burial_targets_claimed"),
        "a second worker cannot queue the claimed body or grave: " .. tostring(secondReason))
    current(ctx.actors[1]):perform()
    local _, buriedReason = tick(ctx, nil, ctx.actors[1])
    tick(ctx, nil, ctx.actors[2])
    check(buriedReason == "production_body_buried"
        and SC.BaseLife.productionOrder(order.id).completed == 1
        and SC.BaseLife.productionCounters().bodiesBuried == 1
        and grave.modData.corpses == 1,
        "one physical burial produces exactly one order credit with two workers")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    local empty = createGrave(-3, -4, 0, false)
    local usable = createGrave(-2, -2, 0, false)
    makeBody(sq(-2, -2))
    local realConfig = SC.Config._setForTests("productionBurialBodyRadius", 0)
    local order = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { closeWhenDone = false, digIfNeeded = false },
    })
    local _, firstReason = tick(ctx)
    local _, secondReason = tick(ctx)
    SC.Config._setForTests("productionBurialBodyRadius", realConfig)
    check(firstReason == "production_burial_pair_pending"
        and secondReason == "production_burying" and current(ctx.actor) ~= nil
        and current(ctx.actor).grave == usable and current(ctx.actor).grave ~= empty,
        "an empty remembered grave cannot starve a later viable grave/body pair")
    current(ctx.actor):perform()
    tick(ctx)
    check(SC.BaseLife.productionOrder(order.id).completed == 1,
        "burial progresses at the viable grave")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    makeBody(sq(-1, -3), { items = { "Base.Hat" } })
    local order = start(ctx, { operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1 })
    local reason
    for _ = 1, 4 do
        local _, value = tick(ctx)
        reason = value
        if SC.BaseLife.productionOrder(order.id).state == "blocked" then break end
    end
    check(reason == "bodies_carry_items:1"
        and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "bodies carrying items block with a count: " .. tostring(reason))
    check(SC.BaseLife.cancelProductionOrder(order.id) == true, "the blocked burial cancels")
    local withBelongings = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { withBelongings = true, closeWhenDone = false },
    })
    local _, buryReason = tick(ctx)
    check(buryReason == "production_burying",
        "an explicit belongings order buries the body: " .. tostring(buryReason))
    current(ctx.actor):perform()
    tick(ctx)
    local _, doneReason = tick(ctx)
    check(doneReason == "production_order_completed"
        and SC.BaseLife.productionOrder(withBelongings.id).state == "completed",
        "without closing, the order completes after the burial: " .. tostring(doneReason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    local diary = makeItem("LivingFellows.PrivateDiary", { favorite = true, modData = {
        LF_Diary = { schema = 1, diaryId = "diary:sc-fallen:1", authorId = "sc-fallen",
            authorName = "Fallen Author", authoredLocale = "EN", volume = 1, revision = 0,
            entryCount = 0, entries = {} },
    } })
    local body = makeBody(sq(-1, -3))
    body.container:AddItem(diary)
    local order = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { withBelongings = true, closeWhenDone = false },
    })
    local buried = false
    for _ = 1, 4 do
        local _, value = tick(ctx)
        if value == "production_burying" then buried = true end
    end
    check(SC.DiaryItem ~= nil and not buried and body.container:contains(diary)
        and SC.BaseLife.productionOrder(order.id).completed == 0,
        "a body carrying a private diary is never buried, even with its belongings")
    SC.BaseLife.cancelProductionOrder(order.id)
end

-- F1: the same protection reaches inside bags, and an incomplete look at a
-- corpse never authorises an irreversible disposal.
do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    local function diaryItem(id)
        return makeItem("LivingFellows.PrivateDiary", { favorite = true, modData = {
            LF_Diary = { schema = 1, diaryId = id, authorId = "sc-fallen",
                authorName = "Fallen Author", authoredLocale = "EN", volume = 1,
                revision = 0, entryCount = 0, entries = {} },
        } })
    end
    local bag = makeItem("Base.Bag_Normal")
    bag.nested = makeInventory("bag")
    function bag:getInventory() return self.nested end
    local hidden = diaryItem("diary:sc-fallen:2")
    bag.nested:AddItem(hidden)
    local body = makeBody(sq(-1, -3))
    body.container:AddItem(bag)
    local order = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { withBelongings = true, closeWhenDone = false },
    })
    local buried = false
    for _ = 1, 4 do
        local _, value = tick(ctx)
        if value == "production_burying" then buried = true end
    end
    check(not buried and bag.nested:contains(hidden)
            and SC.BaseLife.productionOrder(order.id).completed == 0,
        "a diary inside a bag on the body blocks burial just like one in plain sight")
    SC.BaseLife.cancelProductionOrder(order.id)

    -- With a scan budget too small to see everything, disposal waits.
    local realConfig = SC.Config._setForTests("productionDisposalScanBudget", 1)
    local deepBody = makeBody(sq(-1, -2))
    deepBody.container:AddItem(makeItem("Base.Hat"))
    deepBody.container:AddItem(diaryItem("diary:sc-fallen:3"))
    local deepOrder = start(ctx, {
        operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { withBelongings = true, closeWhenDone = false },
    })
    local deepBuried = false
    for _ = 1, 4 do
        local _, value = tick(ctx)
        if value == "production_burying" then deepBuried = true end
    end
    SC.Config._setForTests("productionDisposalScanBudget", realConfig)
    check(not deepBuried and SC.BaseLife.productionOrder(deepOrder.id).completed == 0,
        "an incomplete look inside a corpse never authorises burial")
    SC.BaseLife.cancelProductionOrder(deepOrder.id)
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    local victim = makeBody(sq(-2, -2))
    local order = start(ctx, { operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1 })
    local reason
    for _ = 1, 6 do
        local _, value = tick(ctx)
        reason = value
        if SC.NativeActions.workKind(ctx.actor) == "dig_grave" then break end
    end
    check(SC.NativeActions.workKind(ctx.actor) == "dig_grave",
        "burial digs a grave when none is open: " .. tostring(reason))
    current(ctx.actor):perform()
    tick(ctx)
    check(#SC.BaseLife.productionOrder(order.id).graves == 1
        and SC.BaseLife.productionOrder(order.id).completed == 0,
        "the dug grave is remembered without counting it as a burial")
    check(onSquare(sq(-2, -2), victim), "the body waits for its grave")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    local order = start(ctx, { operation = "bury_bodies", zoneId = ctx.burial.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "production_burial_pair_pending"
        and SC.BaseLife.productionOrder(order.id).state == "running",
        "one empty grave is skipped before the whole burial area is exhausted")
    for _ = 1, 8 do
        _, reason = tick(ctx, nil, nil, 31000)
        if SC.BaseLife.productionOrder(order.id).state == "blocked" then break end
    end
    local digs = 0
    for x = -4, -1 do
        for y = -4, -2 do
            for _, object in ipairs(sq(x, y).specialObjects) do
                if object.modData.spriteType == "sprite1" then digs = digs + 1 end
            end
        end
    end
    check(digs == 1 and SC.NativeActions.workKind(ctx.actor) ~= "dig_grave"
        and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "without any eligible body, burial blocks without digging an unrelated grave: "
            .. tostring(reason))
end

-- ---------------------------------------------------------------------------
-- Collect and burn the dead: grapple, drag, tag, then bury or burn
-- ---------------------------------------------------------------------------

local function makeLighter()
    return makeItem("Base.Lighter", { tags = { startfire = true } })
end

local function makeFirestarter(fullType)
    return makeItem(fullType, { tags = { startfire = true } })
end

local function makePetrol(amount)
    local can = makeItem("Base.PetrolCan")
    can.fluid = { amount = amount or 1 }
    local fluid = { owner = can }
    function fluid:contains(kind) return kind == Fluid.Petrol and self.owner.fluid.amount > 0 end
    function fluid:getAmount() return self.owner.fluid.amount end
    function can:getFluidContainer() return fluid end
    return can
end

local function pyreArea()
    for x = 14, 30 do
        for y = -6, 8 do makeSquare(x, y, 0) end
    end
end

local function outsidePyre()
    pyreArea()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a pyre draft begins")
    local ok, zone = SC.BaseLife.finishZone(sq(22, 2), "Pyre")
    check(ok == true and zone.kind == "pyre",
        "a clear pyre in the reach band is accepted: " .. tostring(zone))
    return zone
end

local function tickUntil(ctx, predicate, limit, runtime, advance)
    local reason
    for _ = 1, limit or 12 do
        local _, value = tick(ctx, runtime, nil, advance)
        reason = value
        if predicate(value) then return true, value end
    end
    return false, reason
end

local function spoke(topic)
    for _, entry in ipairs(spokenTopics) do
        if entry.topic == topic then return true end
    end
    return false
end

local function fallenRegister()
    local previous = SC.Community
    SC.Community = {
        deathMatching = function(name)
            if name == "Ada Vance" then
                return "sc-ada", { subjectName = "Ada Vance", subjectGender = "female" }
            end
            return nil
        end,
    }
    return previous
end

local ADA = { forename = "Ada", surname = "Vance", female = true }

do
    local ctx = setup()
    local ok, reason = SC.BaseLife.createProductionOrder({
        operation = "burn_bodies", zoneId = ctx.burial.id, workers = { ctx.id },
    })
    check(ok == false and reason == "invalid_production_zone", "burning needs a pyre")
    ok, reason = SC.BaseLife.createProductionOrder({
        operation = "collect_bodies", zoneId = ctx.burial.id, workers = { ctx.id },
        settings = { fromCamp = false, fromLumber = false },
    })
    check(ok == false and reason == "collect_sources_missing", "collection needs a source area")
    check(SC.BaseLife.beginZone("pyre", sq(2, -2)) == true, "a pyre beside storage begins")
    ok, reason = SC.BaseLife.finishZone(sq(3, -1), "Too close")
    check(ok == false and reason == "pyre_unsafe:storage_near",
        "a pyre within reach of stored goods is refused: " .. tostring(reason))
    SC.BaseLife.cancelZone()
    pyreArea()
    makeTree(sq(24, 1), 10)
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a pyre beside a tree begins")
    ok, reason = SC.BaseLife.finishZone(sq(22, 2), "By the tree")
    check(ok == false and reason == "pyre_unsafe:tree_near",
        "a pyre within its clearance of a tree is refused: " .. tostring(reason))
    SC.BaseLife.cancelZone()
    sq(24, 1).tree = nil
    sq(21, -1):AddWorldInventoryItem(makeItem("Base.Hat"))
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a pyre beside loose items begins")
    ok, reason = SC.BaseLife.finishZone(sq(22, 2), "Cluttered")
    check(ok == false and reason == "pyre_unsafe:loose_items",
        "loose items within the clearance are refused: " .. tostring(reason))
    SC.BaseLife.cancelZone()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "an oversized pyre begins")
    ok, reason = SC.BaseLife.finishZone(sq(23, 2), "Too big")
    check(ok == false and reason == "pyre_zone_too_large",
        "a pyre is at most nine tiles: " .. tostring(reason))
    SC.BaseLife.cancelZone()
    local pyre = outsidePyre()
    local order
    ok, order = SC.BaseLife.createProductionOrder({
        operation = "burn_bodies", zoneId = pyre.id, workers = { ctx.id },
    })
    check(ok == true and order.settings.requireDry == true,
        "a safe pyre takes a burn order that waits for dry weather")
    check(SC.BaseLife.jobAllowsWorkReach({ type = "production", target = { orderId = order.id } })
        == true, "a pyre outside the camp admits reach-band trips")
    local dig
    ok, dig = SC.BaseLife.createProductionOrder({
        operation = "dig_graves", zoneId = ctx.burial.id, workers = { ctx.id },
    })
    check(ok == true and SC.BaseLife.jobAllowsWorkReach({
        type = "production", target = { orderId = dig.id } }) == false,
        "a burial ground inside the camp keeps its work inside the camp")
end

do
    local ctx = setup()
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.toolsObject.container:AddItem(shovel)
    local machete = ctx.actor.inventory:AddItem(makeItem("Base.Machete"))
    ctx.actor.primary = machete
    local grave, partner = createGrave(-2, -3, 0, false)
    local indoorBodySquare = sq(4, -4)
    indoorBodySquare.room = true
    local victim = makeBody(indoorBodySquare, { items = { "Base.RippedSheets" } })
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false, withBelongings = true },
    })
    local graveSquare, outsideStand = sq(-2, -3), sq(-1, -3)
    local insideStand = sq(-2, -2)
    insideStand.room = true
    local intents = {}
    local originalRequestAny = SC.Navigation.requestAny
    local originalTargets = SC.Navigation.interactionTargets
    SC.Navigation.interactionTargets = function(actor, target, options)
        if target == graveSquare then
            check(options and options.requireDirectAccess == true,
                "grave work asks Navigation for a clear interaction edge")
            return { insideStand, outsideStand }
        end
        return originalTargets(actor, target, options)
    end
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        intents[#intents + 1] = intent
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local grabbing, reason = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the collector takes hold of a camp body: " .. tostring(reason))
    check(shovel.container == ctx.toolsObject.container,
        "body collection leaves the shovel stored until a grave actually needs digging")
    local grab = current(ctx.actor)
    check(grab ~= nil and grab.Type == "ISGrabCorpseAction" and grab.corpseBody == victim,
        "vanilla ISGrabCorpseAction takes hold of a body inside the house")
    check(intents[#intents].action == "move_to_production_body"
        and intents[#intents].targetSquare == indoorBodySquare,
        "an indoor corpse remains a valid source for an outdoor grave")
    check(ctx.actor.primary == nil, "the grapple starts with empty hands")
    local tag = victim.modData.LF_CorpseHaul
    check(type(tag) == "string" and string.find(tag, order.id, 1, true) == 1,
        "the body carries its haul tag before the grab")
    grab:perform()
    local _, dragReason = tick(ctx)
    check(dragReason == "production_dragging" and ctx.actor:isDraggingCorpse(),
        "a verified grab becomes a drag: " .. tostring(dragReason))
    local _, placeReason = tick(ctx)
    check(placeReason == "production_placing",
        "the drag reaches the graveside: " .. tostring(placeReason))
    check(ctx.actor.square == outsideStand,
        "an outdoor grave is approached from outdoors rather than through the kitchen")
    check(intents[#intents].draggingBody == true and intents[#intents].action == "drag_body_to_grave"
        and intents[#intents].targetSquare == graveSquare,
        "the indoor-to-outdoor drag asks navigation for a route a dragged body can take")
    local drop = current(ctx.actor)
    check(drop ~= nil and drop.Type == "ISDropCorpseAction",
        "vanilla ISDropCorpseAction lays the body down")
    drop:perform()
    local _, buryReason = tick(ctx)
    check(buryReason == "production_burying",
        "the respawned body is found by its tag and buried: " .. tostring(buryReason))
    local bury = current(ctx.actor)
    check(bury.Type == "ISBuryCorpse" and bury.grave == grave and bury.bodySquare ~= sq(4, -4),
        "the burial uses the reserved grave and the body where it was laid")
    bury:perform()
    local _, buriedReason = tick(ctx)
    check(buriedReason == "production_body_buried" and grave.modData.corpses == 1
        and partner.modData.corpses == 1, "the collected body is buried: " .. tostring(buriedReason))
    check(ctx.actor.primary == machete, "the weapon put away for the grab comes back")
    local counters = SC.BaseLife.productionCounters()
    check(counters.bodiesCollected == 1 and counters.bodiesBuried == 1,
        "collection counters are exact")
    local done = tickUntil(ctx, function(value)
        return value == "production_order_completed" end, 8)
    SC.Navigation.requestAny = originalRequestAny
    SC.Navigation.interactionTargets = originalTargets
    check(done and SC.BaseLife.productionOrder(order.id).state == "completed"
        and grave.modData.corpses == 1 and grave.modData.filled == false
        and shovel.container == ctx.toolsObject.container,
        "a one-body collection leaves an ordinary grave open for four more bodies")
end

do
    local ctx = setup()
    local grave = createGrave(-2, -3, 0, false)
    local kitchen = sq(-2, -2)
    kitchen.room = true
    makeBody(sq(4, -4))
    local originalTargets = SC.Navigation.interactionTargets
    SC.Navigation.interactionTargets = function(actor, target, options)
        if target == sq(-2, -3) then return { sq(-1, -3) } end
        return originalTargets(actor, target, options)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the misplaced-drop reproducer grabs a corpse")
    current(ctx.actor):perform()
    tick(ctx)
    local placing = tickUntil(ctx, function(value) return value == "production_placing" end, 8)
    check(placing, "the corpse reaches an outdoor grave approach")
    SC_TEST_DROP_SQUARE = kitchen
    current(ctx.actor):perform()
    SC_TEST_DROP_SQUARE = nil
    local _, misplacedReason = tick(ctx)
    check(misplacedReason == "production_replacing_body" and kitchen.staticMoving[1]
            and grave.modData.corpses == 0,
        "a body dropped inside the kitchen is picked up again, not buried through the wall")
    local regrabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(regrabbing, "the gravedigger can recover a misplaced body")
    SC.Navigation.interactionTargets = originalTargets
end

-- A drop asked for while the pick-up animation still locks movement (a short
-- re-drag onto a pyre) waits it out; the body is not let go short of its
-- destination.
do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    makeBody(sq(4, -4))
    local originalSetMovement = SC.Actor.setMovement
    local busy = 0
    SC.Actor.setMovement = function(actor, mode, intent)
        if type(intent) == "table" and intent.action == "drop_body" and busy == 0 then
            busy = 1
            return false, "locomotion_actor_state_busy:movement_locked"
        end
        return originalSetMovement(actor, mode, intent)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the locked-drop test grabs a body")
    current(ctx.actor):perform()
    local seen = {}
    local placing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_placing"
    end, 10)
    SC.Actor.setMovement = originalSetMovement
    check(busy == 1 and placing and seen[#seen - 1] == "locomotion_actor_state_busy:movement_locked"
            and ctx.actor:isDraggingCorpse(),
        "a drop refused while the pick-up animation locks movement waits: " .. table.concat(seen, ","))
end

do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local kitchen = sq(4, -4)
    kitchen.room = true
    makeBody(kitchen)
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the route retry test grabs an indoor body")
    current(ctx.actor):perform()
    tick(ctx)
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave" then
            return false, "path_blocked:blocked_static"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local handled, reason = tick(ctx)
    check(handled == true and string.find(tostring(reason), "drag_route_replanning", 1, true)
            and ctx.actor:isDraggingCorpse() and #kitchen.staticMoving == 0,
        "a failed grave route keeps the indoor body in hand for a replan")
    SC.Navigation.requestAny = originalRequestAny
    local recovered, recoveryReason = tick(ctx)
    check(recovered == true and recoveryReason == "production_placing",
        "a cleared route resumes delivery to the grave: " .. tostring(recoveryReason))
end

do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local kitchen = sq(4, -4)
    kitchen.room = true
    makeBody(kitchen)
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    current(ctx.actor):perform()
    tick(ctx)
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave" then
            return false, "path_blocked:blocked_static"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local _, waiting = tick(ctx)
    local _, redirected = tick(ctx, nil, nil, 16000)
    SC.Navigation.requestAny = originalRequestAny
    check(string.find(tostring(waiting), "drag_route_replanning", 1, true)
            and (redirected == "production_approaching" or redirected == "fixture_path_started"
                or string.find(tostring(redirected), "drag_route_blocked", 1, true))
            and ctx.actor.square.room ~= true and #kitchen.staticMoving == 0,
        "a persistent blocked grave route carries the body outside before release")
end

do
    local ctx = setup()
    local grave, partner = createGrave(-2, -3, 0, false)
    grave.modData.corpses, partner.modData.corpses = 4, 4
    ctx.toolsObject.container:AddItem(makeItem("Base.Shovel", {
        tags = { diggrave = true },
    }))
    makeBody(sq(4, -4))
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local reason
    for _ = 1, 24 do
        local action = current(ctx.actor)
        if action then action:perform() end
        _, reason = tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "completed" then break end
    end
    check(grave.modData.corpses == 5 and partner.modData.corpses == 5
            and grave.modData.filled == true
            and SC.BaseLife.productionOrder(order.id).state == "completed",
        "the fifth ordinary corpse fills and closes its shared grave: " .. tostring(reason))
end

do
    local ctx = setup()
    for x = 3, 5 do
        for y = -5, -3 do makeSquare(x, y, 1) end
    end
    local upperSquare = squares[squareKey(4, -4, 1)]
    ctx.base.zones[#ctx.base.zones + 1] = {
        id = "zone:upper-corpse", kind = "area",
        x1 = 3, y1 = -5, x2 = 5, y2 = -3, z = 1,
    }
    local upperBody = makeBody(upperSquare)
    squares[squareKey(-12, -12, 0)] = nil -- an unloaded corner of the camp area
    createGrave(-2, -3, 0, false)
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromCamp = true, fromLumber = false },
    })
    local grabbing, reason, attempts = false, nil, {}
    -- The ground-floor pass ends incomplete (one unloaded corner, set above);
    -- that must not keep the search from the upper floor. The 25 x 25 ground
    -- floor takes 13 slices of 48 squares to cover.
    for _ = 1, 30 do
        local handled
        handled, reason = tick(ctx)
        attempts[#attempts + 1] = tostring(reason)
        if reason == "production_grabbing" then grabbing = true break end
    end
    check(grabbing and current(ctx.actor).corpseBody == upperBody,
        "body collection can reach a corpse on an upper camp floor: "
            .. table.concat(attempts, ", "))
end

-- LF-38: cancellation may settle an already-finished corpse drop, but that
-- reconciliation pass must not launch the next irreversible burial action.
do
    local ctx = setup()
    ctx.toolsObject.container:AddItem(makeItem("Base.Shovel", {
        tags = { diggrave = true },
    }))
    createGrave(-2, -3, 0, false)
    makeBody(sq(4, -4))
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing == true, "the cancellation reproducer reaches the native grab")
    current(ctx.actor):perform()
    tick(ctx)
    tick(ctx)
    local drop = current(ctx.actor)
    check(drop ~= nil and drop.Type == "ISDropCorpseAction",
        "the cancellation reproducer reaches the native drop")
    local burialsBefore = #SC_PRODUCTION_CALLS.bury
    drop:perform()
    local cancelled, cancelReason = SC.Production.cancelActor(ctx.actor, "player_paused")
    local landed = ctx.actor.square.staticMoving[1]
    check(cancelled == true and cancelReason == nil and current(ctx.actor) == nil
            and #SC_PRODUCTION_CALLS.bury == burialsBefore and landed ~= nil
            and landed.modData.LF_CorpseHaul == nil,
        "settle-only drop cancellation leaves the body safely landed without starting burial")
end

for _, fireType in ipairs({ "Base.Matchbox", "Base.Matches",
    "Base.LighterDisposable", "Base.LighterBBQ", "Base.Lighter_Battery",
    "Base.MagnesiumFirestarter" }) do
    local ctx = setup()
    local pyre = outsidePyre()
    local starter = makeFirestarter(fireType)
    if fireType == "Base.Matchbox" then
        local bag = makeItem("Base.Bag_Schoolbag")
        local pocket = makeInventory("bag")
        function bag:getItemContainer() return pocket end
        ctx.actor.inventory:AddItem(bag)
        pocket:AddItem(starter)
    else
        ctx.actor.inventory:AddItem(starter)
    end
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(21, 1))
    start(ctx, { operation = "burn_bodies", zoneId = pyre.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "production_burning" and ctx.actor.primary == starter,
        "a tagged firestarter can ignite a pyre, including one carried in a bag: "
            .. fireType .. "/" .. tostring(reason))
end

for _, fallback in ipairs({ false, true }) do
    local ctx = setup()
    local pyre = outsidePyre()
    local lighter = ctx.actor.inventory:AddItem(makeLighter())
    local petrol = ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(4, 0))
    local order
    if fallback then
        makeBody(sq(3, -1), { items = { "Base.Hammer" } })
        check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "gravekeeper takes base duty")
        local created
        created, order = SC.BaseLife.auditRoleProduction()
        check(created and order.zoneId == ctx.burial.id, "gravekeeper starts by preferring burial")
        local originalId = order.id
        local switched, reason = tickUntil(ctx, function(value)
            return value == "production_pyre_fallback"
        end, 12)
        check(switched and SC.BaseLife.productionOrder(originalId).zoneId == pyre.id
                and order.settings.withBelongings == false and order.settings.requireDry == true
                and order.completed == 0,
            "missing shovel retargets the same unfinished order to a safe pyre: " .. tostring(reason))
    else
        order = start(ctx, {
            operation = "collect_bodies", zoneId = pyre.id, requested = 1,
            settings = { fromLumber = false },
        })
    end
    local grabbing, reason = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the collector takes hold of a body bound for the pyre: " .. tostring(reason))
    if fallback then
        check(#sq(3, -1).staticMoving == 1
                and sq(3, -1).staticMoving[1].modData[SC.Production.HAUL_TAG] == nil,
            "pyre search skips the earlier body with belongings and takes the empty corpse")
    end
    current(ctx.actor):perform()
    tick(ctx)
    local _, placeReason = tick(ctx)
    check(placeReason == "production_placing" and ctx.actor.square == sq(22, 1),
        "the body is dragged across the middle of the pyre; the hauler stops one tile past it: "
            .. tostring(placeReason))
    -- The body trails behind the hauler and comes to rest on the middle.
    SC_TEST_DROP_SQUARE = sq(21, 1)
    current(ctx.actor):perform()
    SC_TEST_DROP_SQUARE = nil
    local _, burnReason = tick(ctx)
    local burn = current(ctx.actor)
    check(burnReason == "production_burning" and burn ~= nil and burn.Type == "ISBurnCorpseAction",
        "the body on the pyre is lit with the vanilla action: " .. tostring(burnReason))
    check(ctx.actor.primary == lighter and ctx.actor.secondary == petrol,
        "the lighter and the petrol can are in hand")
    burn:perform()
    local _, litReason = tick(ctx)
    check(litReason == "production_pyre_lit" and sq(21, 1).fire == true and petrol.fluid.amount < 1,
        "a verified fire lights the pyre: " .. tostring(litReason))
    check(SC.BaseLife.productionCounters().pyresLit == 1
        and SC.BaseLife.productionOrder(order.id).completed == 0,
        "lighting counts the fire, not yet the body")
    tick(ctx)
    local ring = math.max(0, 20 - ctx.actor.x, ctx.actor.x - 22, 0 - ctx.actor.y, ctx.actor.y - 2)
    check(ring >= 3, "the worker watches the fire from a safe distance")
    local body = sq(21, 1).staticMoving[1]
    check(body ~= nil and body.modData.LF_CorpseBurned == order.id,
        "a lit body is marked so it is never lit twice")
    sq(21, 1).fire = false
    table.remove(sq(21, 1).staticMoving, 1)
    local before = #spokenTopics
    local _, burnedReason = tick(ctx, nil, nil, 21000)
    check(burnedReason == "production_body_burned"
        and SC.BaseLife.productionOrder(order.id).completed == 1,
        "the burned body counts once the fire is out: " .. tostring(burnedReason))
    local topic = spokenTopics[#spokenTopics] and spokenTopics[#spokenTopics].topic or nil
    check(#spokenTopics > before and (topic == "burn.prayer" or topic == "burn.gallows"),
        "the pyre closes with a fire-side prayer or gallows line: " .. tostring(topic))
    local counters = SC.BaseLife.productionCounters()
    check(counters.bodiesBurned == 1 and counters.bodiesCollected == 1, "burn counters are exact")
    local done = tickUntil(ctx, function(value) return value == "production_order_completed" end, 4)
    check(done, "the collection completes after the pyre ceremony")
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "gravekeeper takes base duty")
    makeBody(sq(4, 0))
    local order = start(ctx, { operation = "collect_bodies",
        zoneId = ctx.burial.id, requested = 1 })
    SC.BaseLife.auditRoleProduction()
    local blocked = tickUntil(ctx, function(value) return value == "missing_tool:diggrave" end, 12)
    check(blocked and order.zoneId == ctx.burial.id and pyre.id ~= order.zoneId,
        "an explicitly queued burial stays put even if the legacy audit infers the worker role")
end

do
    local ctx = setup()
    outsidePyre()
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "gravekeeper takes base duty")
    makeBody(sq(4, 0), { items = { "Base.Hammer" } })
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created, "gravekeeper creates a burial for the body carrying an item")
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    local blocked = tickUntil(ctx, function(value)
        return tostring(value):find("^bodies_carry_items:") ~= nil
    end, 36)
    check(blocked and order.zoneId ~= ctx.burial.id and #sq(4, 0).staticMoving == 1
            and SC.BaseLife.productionCounters().pyresLit == 0,
        "the marked pyre route applies its belongings rule even when no other corpse is available")
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    local floor = sq(6, 5)
    local ashTile = sq(21, 1)
    check(SC.BaseLife.beginZone("sorting_floor", floor), "the camp's sorting floor starts")
    check(SC.BaseLife.finishZone(floor, "Belongings drop"), "the camp marks a sorting square")
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "the assigned Gravekeeper is on duty")

    local victim = makeBody(sq(4, 0))
    local hammer = victim.container:AddItem(makeItem("Base.Hammer"))
    local bag = victim.container:AddItem(makeItem("Base.Bag_Schoolbag"))
    local pocket = makeInventory("bag")
    function bag:getInventory() return pocket end
    local nestedPencil = pocket:AddItem(makeItem("Base.Pencil"))
    local ownHammer = ctx.actor.inventory:AddItem(makeItem("Base.Hammer"))
    ctx.actor.inventory:AddItem(makeLighter())
    local petrol = ctx.actor.inventory:AddItem(makePetrol(1))

    local created, order = SC.BaseLife.auditRoleProduction()
    check(created and order.zoneId == ctx.burial.id and order.settings.autoCorpsekeeper == true,
        "the role discovers the real corpse and issues an automatic burial order")
    local orderId, burnCount = order.id, #SC_PRODUCTION_CALLS.burn
    local switched = tickUntil(ctx, function(value) return value == "production_pyre_fallback" end, 12)
    check(switched and SC.BaseLife.productionOrder(orderId).zoneId == pyre.id,
        "missing shovel retargets the same order to the pyre")
    local _, reason = tickUntil(ctx, function(value)
        return value == "production_grabbing" or tostring(value):find("^bodies_carry_items:") ~= nil
    end, 20)
    check(reason == "production_grabbing" and current(ctx.actor).corpseBody == victim,
        "the marked floor admits the stocked corpse: " .. tostring(reason))
    current(ctx.actor):perform()
    local placing, placeReason = tickUntil(ctx, function(value) return value == "production_placing" end, 8)
    check(placing, "the worker carries the original body to the pyre: " .. tostring(placeReason))
    SC_TEST_DROP_SQUARE = ashTile
    current(ctx.actor):perform()
    SC_TEST_DROP_SQUARE = nil
    local landed = ashTile.staticMoving[1]
    check(landed and landed.container == victim.container and landed.modData == victim.modData,
        "the dropped corpse has the original inventory and haul identity")
    local collected, collectReason = tickUntil(ctx, function(value)
        return value == "production_corpse_belongings_collected"
    end, 9)
    local cargo = SC.Production.CARGO_MARKER
    check(collected and #victim.container.items == 0 and onSquare(ashTile, landed)
            and ctx.actor.inventory:contains(hammer) and ctx.actor.inventory:contains(bag)
            and hammer.modData[cargo] == orderId and bag.modData[cargo] == orderId
            and pocket:contains(nestedPencil) and #SC_PRODUCTION_CALLS.burn == burnCount,
        "the exact loose item and intact bag move from the stationary corpse before ignition: "
            .. tostring(collectReason))
    check(SC.Production.reset(ctx.actor) and hammer.modData[cargo] == orderId
            and bag.modData[cargo] == orderId,
        "discarding transient worker state leaves the exact delivery receipts available")

    for expected = 1, 2 do
        local delivered, deliveryReason = tickUntil(ctx, function(value)
            return value == "production_corpse_belongings_delivered"
        end, 9)
        check(delivered and #floor.worldItems == expected and #SC_PRODUCTION_CALLS.burn == burnCount,
            "each resumed exact drop reaches the sorting floor before fire: " .. tostring(deliveryReason))
    end
    check(hammer:getWorldItem():getSquare() == floor and bag:getWorldItem():getSquare() == floor
            and hammer.modData[cargo] == nil and bag.modData[cargo] == nil
            and pocket:contains(nestedPencil) and ctx.actor.inventory:contains(ownHammer)
            and #ashTile.worldItems == 0,
        "both exact floor items, the bag's contents, and the worker's identical tool keep their custody")
    local burning, burnReason = tickUntil(ctx, function(value) return value == "production_burning" end, 9)
    local burn = current(ctx.actor)
    check(burning and burn and burn.Type == "ISBurnCorpseAction" and burn.corpse == landed
            and #SC_PRODUCTION_CALLS.burn == burnCount + 1,
        "the next native-shaped burn is for the same emptied body: " .. tostring(burnReason))
    burn:perform()
    local _, litReason = tick(ctx)
    check(litReason == "production_pyre_lit" and ashTile.fire == true and petrol.fluid.amount < 1
            and #floor.worldItems == 2 and SC.BaseLife.productionCounters().pyresLit == 1,
        "one verified fire consumes fuel and leaves both exact recovered items on the sorting floor")
end

do
    local ctx = setup()
    outsidePyre()
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "gravekeeper takes base duty")
    ctx.toolsObject.container:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    makeBody(sq(4, 0))
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created, "gravekeeper starts a burial when the shovel is in camp storage")
    local digging, reason = tickUntil(ctx, function(value) return value == "production_digging" end, 20)
    check(digging and order.zoneId == ctx.burial.id,
        "a reachable storage shovel keeps the job at the burial ground: " .. tostring(reason))
end

-- A provisional drop retains the exact item while native ownership settles.
do
    local ctx = setup()
    local pyre = outsidePyre()
    local floor, otherFloor = sq(6, 5), sq(7, 5)
    check(SC.BaseLife.beginZone("sorting_floor", floor), "the retry sorting floor starts")
    check(SC.BaseLife.finishZone(floor, "Belongings retry"), "the retry sorting floor is marked")
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true), "the retry Gravekeeper is on duty")
    ctx.actor.square, ctx.actor.x, ctx.actor.y = floor, floor.x, floor.y
    local order = start(ctx, { operation = "collect_bodies", zoneId = pyre.id, requested = 1,
        settings = { autoCorpsekeeper = true } })
    local cargo = SC.Production.CARGO_MARKER
    local utility, disposal = SC.GameplayUtil, SC.Production._voiceForTests()
    local context = { runtime = {}, actorId = ctx.id }
    local function provision()
        local item = floor:AddWorldInventoryItem(makeItem("Base.Hammer"))
        item.modData[cargo] = order.id
        local wrapper = item:getWorldItem()
        local state = { belongingsPending = true,
            belongingsDrop = { item = item, wrapper = wrapper, square = floor } }
        return item, wrapper, state
    end
    local function detach(wrapper)
        wrapper:removeFromWorld()
        wrapper:removeFromSquare()
    end

    local item, original, state = provision()
    detach(original)
    -- Stock removal can leave this exact wrapper linked while it owns no square entry.
    local originalPresence = utility.worldItemPresent
    utility.worldItemPresent = function(square, wrapper)
        if wrapper == original then return nil end
        return originalPresence(square, wrapper)
    end
    local handled, reason = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled == false and reason == "corpse_belongings_drop_unverified"
        and order.state == "blocked" and state.belongingsDrop and item.modData[cargo] == order.id,
        "an unreadable marked floor keeps the receipt and blocks disposal")
    utility.worldItemPresent = originalPresence
    check(SC.BaseLife.retryProductionOrder(order.id), "the blocked order accepts an ordinary Retry")
    handled = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled == nil and order.state == "running" and state.belongingsDrop == nil
        and item.modData[cargo] == nil and #floor.worldItems == 0 and not ctx.actor.inventory:contains(item),
        "confirmed absence with a detached original wrapper retires the claim without replacing the lost item or reporting a delivery")

    item, original, state = provision()
    detach(original)
    local replacement = floor:AddWorldInventoryItem(item):getWorldItem()
    handled = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled == nil and state.belongingsDrop == nil and item.modData[cargo] == nil
        and #floor.worldItems == 1 and floor.worldItems[1] == replacement,
        "a replacement wrapper on the marked floor settles the original exact receipt")
    detach(replacement)

    local external = makeInventory("crate")
    item, original, state = provision()
    detach(original)
    external:AddItem(item)
    local another = ctx.actor.inventory:AddItem(makeItem("Base.Hammer"))
    another.modData[cargo] = order.id
    handled, reason = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled and reason == "production_corpse_belongings_delivered"
        and state.belongingsDrop == nil and item.modData[cargo] == nil
        and external:contains(item) and #floor.worldItems == 1
        and floor.worldItems[1]:getItem() == another and another.modData[cargo] == nil,
        "the external exact item stays where it was taken and the next belonging is delivered")
    detach(another:getWorldItem())

    item, original, state = provision()
    detach(original)
    local elsewhere = otherFloor:AddWorldInventoryItem(item):getWorldItem()
    handled = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled == nil and state.belongingsDrop == nil and item.modData[cargo] == nil
        and #floor.worldItems == 0 and otherFloor.worldItems[1] == elsewhere,
        "an exact world item moved outside the marked floor is released in place")
    detach(elsewhere)

    item, original, state = provision()
    detach(original)
    ctx.actor.inventory:AddItem(item)
    local originalDrop, sameCarried = utility.dropItem, false
    utility.dropItem = function(inventory, square, exact)
        sameCarried = inventory == ctx.actor.inventory and exact == item and exact.modData[cargo] == order.id
        return originalDrop(inventory, square, exact)
    end
    handled, reason = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    utility.dropItem = originalDrop
    check(handled and reason == "production_corpse_belongings_delivered" and sameCarried
        and #floor.worldItems == 1 and floor.worldItems[1]:getItem() == item and item.modData[cargo] == nil,
        "a returned exact item retains its claim until the normal verified retry drops it")
    detach(item:getWorldItem())

    item = ctx.actor.inventory:AddItem(makeItem("Base.Hammer"))
    item.modData[cargo] = order.id
    another = ctx.actor.inventory:AddItem(makeItem("Base.Hammer"))
    another.modData[cargo] = order.id
    state = { belongingsPending = true }
    utility.dropItem = function(inventory, square, exact)
        local dropped, wrapper = originalDrop(inventory, square, exact)
        if dropped and exact == item then
            detach(wrapper)
            external:AddItem(item)
        end
        return dropped, wrapper
    end
    handled, reason = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    utility.dropItem = originalDrop
    check(handled == true and reason == "production_corpse_belongings_reconciled"
        and order.state == "running" and state.belongingsDrop == nil
        and external:contains(item) and item.modData[cargo] == nil and #floor.worldItems == 0,
        "an interleaved pickup resolves the first inspection without blocking or claiming a delivery")
    handled, reason = disposal.deliverBelongings(ctx.actor, order, state, context, pyre)
    check(handled and reason == "production_corpse_belongings_delivered"
        and external:contains(item) and #floor.worldItems == 1 and floor.worldItems[1]:getItem() == another,
        "the next exact belonging reaches the floor automatically after an interleaved pickup")
end

-- Seeking asks whether any belongings floor exists on every pulse. That check
-- stops at the first usable tile; only a delivery compares every tile.
do
    local ctx = setup()
    check(SC.BaseLife.beginZone("sorting_floor", sq(5, -10)), "a large sorting floor starts")
    check(SC.BaseLife.finishZone(sq(10, -5), "Large belongings floor"), "a 36-tile sorting floor is marked")
    local utility = SC.GameplayUtil
    local original, lookups = utility.gridSquare, 0
    utility.gridSquare = function(...)
        lookups = lookups + 1
        return original(...)
    end
    local disposal = SC.Production._voiceForTests()
    local any = disposal.belongingsFloor(ctx.actor, nil, true)
    local anyLookups = lookups
    lookups = 0
    local nearest = SC.FloorSort.corpseBelongingsDestination(ctx.actor, makeItem("Base.Hammer"))
    utility.gridSquare = original
    check(any ~= nil and anyLookups == 1,
        "an existence check stops at the first usable floor tile: " .. tostring(anyLookups))
    check(nearest ~= nil and nearest.square == sq(5, -5) and lookups == 36,
        "a delivery still compares every tile and picks the nearest: " .. tostring(lookups))
end

-- A one-tile pyre: the hauler stops one tile past it, so the body it drags a
-- third of a tile behind it comes to rest on the pyre, not short of it.
do
    local ctx = setup()
    pyreArea()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a one-tile pyre begins")
    local made, pyre = SC.BaseLife.finishZone(sq(20, 0), "Pyre")
    check(made == true, "a one-tile pyre is accepted: " .. tostring(pyre))
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(4, 0))
    start(ctx, {
        operation = "collect_bodies", zoneId = pyre.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the one-tile pyre test takes hold of a body")
    current(ctx.actor):perform()
    local placing = tickUntil(ctx, function(value) return value == "production_placing" end, 6)
    check(placing and ctx.actor.square == sq(21, 0),
        "the hauler stops one tile past a one-tile pyre: " .. tostring(ctx.actor.square
            and ctx.actor.square.x) .. "," .. tostring(ctx.actor.square and ctx.actor.square.y))
    SC_TEST_DROP_SQUARE = sq(20, 0)
    current(ctx.actor):perform()
    SC_TEST_DROP_SQUARE = nil
    local burning = tickUntil(ctx, function(value) return value == "production_burning" end, 4)
    check(burning and sq(20, 0).staticMoving[1] ~= nil,
        "the body lying on the one-tile pyre is lit")
end

-- A body coming at a one-tile pyre on a diagonal is dragged on that
-- diagonal, so it crosses the pyre tile instead of passing beside it.
do
    local ctx = setup()
    pyreArea()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a one-tile pyre begins")
    local made, pyre = SC.BaseLife.finishZone(sq(20, 0), "Pyre")
    check(made == true, "a one-tile pyre is accepted: " .. tostring(pyre))
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(8, -8))
    start(ctx, {
        operation = "collect_bodies", zoneId = pyre.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing, grabReason = tickUntil(ctx, function(value)
        return value == "production_grabbing" end, 16)
    check(grabbing, "the diagonal pyre test takes hold of a body: " .. tostring(grabReason))
    current(ctx.actor):perform()
    local placing = tickUntil(ctx, function(value) return value == "production_placing" end, 6)
    check(placing and ctx.actor.square == sq(21, 1),
        "a diagonal approach heads for the diagonal tile past the pyre: "
            .. tostring(ctx.actor.square and ctx.actor.square.x) .. ","
            .. tostring(ctx.actor.square and ctx.actor.square.y))
end

-- The drag goes onto the pyre tile first. With the body still short of it,
-- the hauler carries on to the tile past it in the way it is walking, read
-- off its facing, whatever line it took hold along.
do
    local ctx = setup()
    pyreArea()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a one-tile pyre begins")
    local made, pyre = SC.BaseLife.finishZone(sq(20, 0), "Pyre")
    check(made == true, "a one-tile pyre is accepted: " .. tostring(pyre))
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(8, -8))
    start(ctx, {
        operation = "collect_bodies", zoneId = pyre.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 16)
    check(grabbing, "the walking-direction test takes hold of a body")
    current(ctx.actor):perform()
    -- Walking south onto the pyre, facing back north at the body.
    function ctx.actor:getForwardDirection()
        return { getX = function() return 0 end, getY = function() return -1 end }
    end
    local targets = {}
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_pyre" then
            local target = candidates[1]
            targets[#targets + 1] = tostring(target.x) .. "," .. tostring(target.y)
            local y = target == sq(20, 0) and 0.1 or 0.6
            actor.x, actor.y, actor.square = 20.5, y, sq(20, 0)
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local placing = tickUntil(ctx, function(value) return value == "production_placing" end, 8)
    SC.Navigation.requestAny = originalRequestAny
    check(placing and table.concat(targets, ";") == "20,0;20,1",
        "the hauler carries on past the pyre the way it walks: " .. table.concat(targets, ";"))
end

-- The body is laid down the moment it is over the pyre tile, before the
-- hauler reaches the tile beyond, however deep it has stepped in.
do
    local ctx = setup()
    pyreArea()
    check(SC.BaseLife.beginZone("pyre", sq(20, 0)) == true, "a one-tile pyre begins")
    local made, pyre = SC.BaseLife.finishZone(sq(20, 0), "Pyre")
    check(made == true, "a one-tile pyre is accepted: " .. tostring(pyre))
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(4, 0))
    start(ctx, {
        operation = "collect_bodies", zoneId = pyre.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the body-over-pyre test takes hold of a body")
    current(ctx.actor):perform()
    -- Facing back west at the body, the hauler steps east 0.4 at a time.
    function ctx.actor:getForwardDirection()
        return { getX = function() return -1 end, getY = function() return 0 end }
    end
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_pyre" then
            local x = actor.x < 19 and 19.6 or actor.x + 0.4
            actor.x, actor.y, actor.square = x, 0.5, sq(math.floor(x), 0)
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local placing = tickUntil(ctx, function(value) return value == "production_placing" end, 8)
    SC.Navigation.requestAny = originalRequestAny
    -- At 20.4 the body point is only 0.07 inside the pyre tile; at 20.8 it
    -- is well in.
    check(placing and math.abs(ctx.actor.x - 20.8) < 0.001,
        "the body is laid down as soon as it is over the pyre: hauler at "
            .. tostring(ctx.actor.x))
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(21, 1))
    local order = start(ctx, { operation = "burn_bodies", zoneId = pyre.id, requested = 2 })
    local _, reason = tick(ctx)
    check(reason == "production_burning", "a body already on the pyre is lit: " .. tostring(reason))
    current(ctx.actor):perform()
    local _, litReason = tick(ctx)
    check(litReason == "production_pyre_lit", "the pyre burns: " .. tostring(litReason))
    sq(26, 1).fire = true
    local _, spreadReason = tick(ctx)
    check(spreadReason == "fire_spread" and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "fire beyond the pyre stops the order: " .. tostring(spreadReason))
    check(spoke("burn.fire_spread"), "the worker shouts a fire warning")
    sq(21, 1).fire = false
    local firstCheck = order.retryAt
    tick(ctx, nil, nil, firstCheck - SC_TEST_CLOCK)
    check(SC.BaseLife.productionOrder(order.id).state == "blocked"
        and SC.BaseLife.productionOrder(order.id).blocker == "fire_spread"
        and order.retryAt == firstCheck + 60000 and order.attempts == 0 and current(ctx.actor) == nil,
        "a timed retry cannot relight an extinguished pyre while fire still burns outside it")
    sq(26, 1).fire, sq(21, 1).fire = false, false
    local function stillBlocked(label)
        local due = order.retryAt
        tick(ctx, nil, nil, due - SC_TEST_CLOCK)
        check(order.state == "blocked" and order.blocker == "fire_spread" and order.retryAt == due + 60000
            and order.attempts == 0 and current(ctx.actor) == nil, label .. " keeps the pyre paused")
    end
    local edgeKey = squareKey(26, 6, 0)
    local edge = squares[edgeKey]
    squares[edgeKey] = nil
    stillBlocked("An unloaded corner of the fire check")
    squares[edgeKey] = edge
    local read = edge.haveFire
    edge.haveFire = function() return nil end
    stillBlocked("An unreadable fire state at the outer edge")
    edge.haveFire = read
    sq(23, 1).fire = true
    check(SC.Production._voiceForTests().fireSpread(pyre) == false,
        "the ongoing fire watch keeps its configured alarm margin")
    stillBlocked("A fire one tile outside the marked pyre")
    sq(23, 1).fire, sq(27, 1).fire = false, true
    tick(ctx, nil, nil, order.retryAt - SC_TEST_CLOCK)
    check(order.blocker ~= "fire_spread", "the next timed retry reopens a clear pyre within the bounded area")
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(21, 1))
    local order = start(ctx, { operation = "burn_bodies", zoneId = pyre.id, requested = 1 })
    local edge = sq(26, 1)
    local read = edge.haveFire
    edge.haveFire = function() return nil end
    tick(ctx)
    check(order.state == "blocked" and order.blocker == "pyre_unsafe:area_unloaded"
        and current(ctx.actor) == nil, "an unreadable fire check prevents a fresh ignition")
    edge.haveFire = read
    sq(23, 1).fire = true
    tick(ctx, nil, nil, order.retryAt - SC_TEST_CLOCK)
    check(order.state == "blocked" and order.blocker == "fire_spread"
        and current(ctx.actor) == nil, "returning from another blocker cannot bypass the fire check")
    sq(23, 1).fire = false
    local _, why = tick(ctx, nil, nil, order.retryAt - SC_TEST_CLOCK)
    check(why == "production_burning" and current(ctx.actor) ~= nil,
        "a fully observed clear pyre can light again: " .. tostring(why))
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    makeBody(sq(21, 1))
    local order = start(ctx, { operation = "burn_bodies", zoneId = pyre.id, requested = 1 })
    local _, reason = tick(ctx)
    check(reason == "missing_lighter" and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "no lighter blocks with a readable reason: " .. tostring(reason))
    local lighter = makeLighter()
    ctx.toolsObject.container:AddItem(lighter)
    check(SC.BaseLife.retryProductionOrder(order.id) == true, "retry after stocking a lighter")
    for _ = 1, 6 do
        local _, value = tick(ctx)
        reason = value
        if lighter.container == ctx.actor.inventory then break end
    end
    check(lighter.container == ctx.actor.inventory,
        "the lighter is fetched from camp storage: " .. tostring(reason))
    local _, fuelReason = tickUntil(ctx, function(value) return value == "missing_fuel" end, 3)
    check(fuelReason == "missing_fuel", "no petrol blocks with a readable reason: " .. tostring(fuelReason))
    ctx.actor.inventory:AddItem(makePetrol(0.05))
    SC.BaseLife.retryProductionOrder(order.id)
    _, reason = tick(ctx)
    check(reason == "missing_fuel", "a nearly empty can is not enough for one body: " .. tostring(reason))
    ctx.actor.inventory:AddItem(makePetrol(1))
    local previousClimate = getClimateManager
    getClimateManager = function()
        local climate = {}
        function climate:isRaining() return true end
        return climate
    end
    SC.BaseLife.retryProductionOrder(order.id)
    _, reason = tick(ctx)
    getClimateManager = previousClimate
    check(reason == "raining" and current(ctx.actor) == nil,
        "nothing is lit in the rain: " .. tostring(reason))
    SC.BaseLife.retryProductionOrder(order.id)
    _, reason = tick(ctx)
    check(reason == "production_burning", "dry weather lights the pyre: " .. tostring(reason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    local used = createGrave(-2, -4, 0, false)
    used.modData.corpses, used.partner.modData.corpses = 1, 1
    local own = createGrave(-2, -2, 0, false)
    makeBody(sq(4, -4), { descriptor = ADA })
    local previousCommunity = fallenRegister()
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing, reason = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "a fallen companion is collected: " .. tostring(reason))
    current(ctx.actor):perform()
    tick(ctx)
    tick(ctx)
    current(ctx.actor):perform()
    local _, buryReason = tick(ctx)
    check(buryReason == "production_burying" and current(ctx.actor).grave == own,
        "a fallen companion gets an empty grave of their own: " .. tostring(buryReason))
    current(ctx.actor):perform()
    local _, buriedReason = tick(ctx)
    check(buriedReason == "production_body_buried" and own.modData.LF_FallenName == "Ada Vance"
        and own.partner.modData.LF_FallenName == "Ada Vance",
        "the grave keeps the companion's name: " .. tostring(buriedReason))
    check(SC.BaseLife.productionCounters().fallenBuried == 1, "named burials are counted")
    local _, fillReason = tick(ctx)
    check(fillReason == "production_filling", "a named grave closes at once: " .. tostring(fillReason))
    current(ctx.actor):perform()
    local before = #spokenTopics
    local _, closedReason = tick(ctx)
    local topic = spokenTopics[#spokenTopics] and spokenTopics[#spokenTopics].topic or nil
    SC.Community = previousCommunity
    check(closedReason == "production_grave_closed" and #spokenTopics == before + 1
        and topic == "burial.fallen", "the ceremony speaks the companion's name: " .. tostring(topic))
    check(used.modData.corpses == 1 and used.modData.filled == false and used.modData.LF_FallenName == nil,
        "the shared grave is left alone")
end

do
    local ctx = setup()
    local pyre = outsidePyre()
    ctx.actor.inventory:AddItem(makeLighter())
    ctx.actor.inventory:AddItem(makePetrol(1))
    makeBody(sq(21, 1), { descriptor = ADA })
    local previousCommunity = fallenRegister()
    start(ctx, { operation = "burn_bodies", zoneId = pyre.id, requested = 1 })
    local _, reason = tick(ctx)
    SC.Community = previousCommunity
    check(reason == "no_bodies_on_pyre" and current(ctx.actor) == nil and sq(21, 1).fire ~= true,
        "a fallen companion is never burned: " .. tostring(reason))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    local player = makeBody(sq(4, -4), { player = true })
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    -- A full pass over the 25 x 25 default camp takes 13 slices of 48 squares.
    local blocked, reason = tickUntil(ctx, function()
        return SC.BaseLife.productionOrder(order.id).state == "blocked"
    end, 30)
    check(blocked and reason == "no_bodies_in_collection_areas" and onSquare(sq(4, -4), player)
        and player.modData.LF_CorpseHaul == nil,
        "an unmatched player body is never touched: " .. tostring(reason))
end

-- A camp area on an upper floor covers ground where the game keeps no
-- upstairs tile. Over loaded ground those are no tiles, so the pass ends.
do
    local ctx = setup()
    for x = 0, 1 do
        for y = 0, 1 do makeSquare(x, y, 1).room = true end
    end
    check(SC.BaseLife.beginZone("area", { x = -3, y = -3, z = 1 })
            and SC.BaseLife.finishZone({ x = 4, y = 4, z = 1 }, "Upstairs"),
        "an upper camp area can cover more than the house")
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local seen = {}
    local blocked, reason = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return SC.BaseLife.productionOrder(order.id).state == "blocked"
    end, 40)
    check(blocked and reason == "no_bodies_in_collection_areas",
        "a camp with an upper floor still finishes its search for bodies: " .. tostring(reason)
            .. " / " .. tostring(seen[#seen]))
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    local victim = makeBody(sq(4, -4))
    SC_TEST_GRAB_FAILS = true
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local reason
    for _ = 1, 40 do
        local queued = current(ctx.actor)
        if queued then queued:perform() end
        local _, value = tick(ctx, nil, nil, 21000)
        reason = value
        if SC.BaseLife.productionOrder(order.id).state == "blocked" then break end
    end
    SC_TEST_GRAB_FAILS = false
    check(reason == "drag_unavailable",
        "a grapple that never takes hold blocks after bounded attempts: " .. tostring(reason))
    check(onSquare(sq(4, -4), victim) and victim.modData.LF_CorpseHaul == nil,
        "a failed grab leaves the body where it lay, untagged")
end

do
    local ctx = setup()
    ctx.actor.inventory:AddItem(makeItem("Base.Shovel", { tags = { diggrave = true } }))
    createGrave(-2, -3, 0, false)
    makeBody(sq(4, -4))
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, "the danger test takes hold of a body")
    current(ctx.actor):perform()
    local _, dragReason = tick(ctx)
    check(dragReason == "production_dragging", "the danger test is dragging: " .. tostring(dragReason))
    local runtime = { snapshot = { threats = { { distanceSq = 25 } } } }
    local _, reason = tick(ctx, runtime)
    check(reason == "unsafe_area" and not ctx.actor:isDraggingCorpse(),
        "danger drops the body at once: " .. tostring(reason))
    check(#ctx.actor.square.staticMoving == 1, "the dropped body stays in the world where it fell")
    check(spoke("burial.haul.threat"), "the worker calls out the drop")
    check(SC.BaseLife.productionOrder(order.id).completed == 0, "an abandoned drag is not progress")
end

-- A hauler towing a body never carries it into other work. Each test starts
-- a real grab and drag of an indoor body, then takes the haul away.
local function startIndoorDrag(ctx, label)
    createGrave(-2, -3, 0, false)
    local kitchen = sq(4, -4)
    kitchen.room = true
    makeBody(kitchen)
    local order = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
    check(grabbing, label .. " takes hold of the indoor body")
    current(ctx.actor):perform()
    local _, dragReason = tick(ctx)
    check(dragReason == "production_dragging" and ctx.actor:isDraggingCorpse(),
        label .. " is towing the body: " .. tostring(dragReason))
    return order, kitchen
end

do
    local ctx = setup()
    local order = startIndoorDrag(ctx, "the blocked-order test")
    -- A co-worker's failure blocks the whole order until its retry.
    SC.BaseLife.blockProductionOrder(order.id, "co_worker_blocked")
    local handled, reason = tick(ctx, nil, nil, 1000)
    check(handled ~= true and not ctx.actor:isDraggingCorpse()
            and #ctx.actor.square.staticMoving == 1,
        "a blocked order makes its hauler put the body down: " .. tostring(reason))
end

do
    local ctx = setup()
    startIndoorDrag(ctx, "the lost-job test")
    local job = SC.BaseLife.jobFor(ctx.id)
    check(job and job.type == "production", "the hauler holds its production job")
    -- Without that job the base scheduler hands out rest, downtime or other
    -- chores; none of them may start with the body still in tow.
    local originalJobFor = SC.BaseLife.jobFor
    SC.BaseLife.jobFor = function() return nil end
    local originalClaim = SC.BaseLife.claimJob
    SC.BaseLife.claimJob = function() return nil, "no_job" end
    tick(ctx, nil, nil, 1000)
    SC.BaseLife.jobFor, SC.BaseLife.claimJob = originalJobFor, originalClaim
    check(not ctx.actor:isDraggingCorpse() and #ctx.actor.square.staticMoving == 1,
        "base work without the haul's job puts the body down first")
end

do
    -- Build 42's Kahlua does not always publish next(). A terminal block
    -- while a borrowed shovel is out must still schedule its return.
    local ctx = setup()
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.toolsObject.container:AddItem(shovel)
    local order = start(ctx, { operation = "dig_graves", zoneId = ctx.burial.id, requested = 1 })
    for _ = 1, 8 do
        tick(ctx)
        if SC.NativeActions.workKind(ctx.actor) == "dig_grave" then break end
    end
    check(shovel.container == ctx.actor.inventory, "the no-next test borrowed the stored shovel")
    local descriptor = SC.Production.descriptor("dig_graves")
    local originalUpdate = descriptor.update
    descriptor.update = function(_, blocked)
        SC.BaseLife.blockProductionOrder(blocked.id, "test_terminal_block")
        return false, "test_terminal_block", true
    end
    local savedNext = next
    next = nil
    local called, handled, reason = pcall(tick, ctx)
    next = savedNext
    descriptor.update = originalUpdate
    check(called == true and handled == true and reason == "production_tool_return_pending"
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a terminal block schedules the borrowed tool return without reopening the order: "
            .. tostring(handled) .. " " .. tostring(reason))
end

-- The order runs out of logs after the first worker borrows a real saw.
-- The second worker has a separate saw and would otherwise start at once.
for _, offDuty in ipairs({ false, true }) do
    local ctx = setup({ workers = 2 })
    local other = ctx.actors[2]
    local otherId = other.modData.SC_Id
    local saw = makeItem("Base.Saw", { tags = { saw = true } })
    ctx.toolsObject.container:AddItem(saw)
    other.inventory:AddItem(makeItem("Base.Saw", { tags = { saw = true } }))
    local order = start(ctx, { operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3, workers = { ctx.id, otherId } })
    order.attempts = 3
    local returning = tickUntil(ctx, function(value) return value == "production_tool_return_pending" end, 12)
    local borrower = SC.BaseLife.jobFor(ctx.id)
    check(returning and borrower and borrower.target.toolReturnOnly
        and order.blocker == "no_logs_in_storage" and saw.container == ctx.actor.inventory
        and SC.Production.toolReserved(saw), "the blocked sawyer retains a physical return after an empty shelf")
    local log = makeItem("Base.Log")
    ctx.logsObject.container:AddItem(log)
    check(SC.BaseLife.noteWorkAccessChanged(ctx.logs), "restocking advances this saw order's deadline")
    local function waitForReturn(label)
        tick(ctx, nil, other, math.max(1000, order.retryAt - SC_TEST_CLOCK))
        check(order.state == "blocked" and order.blocker == "no_logs_in_storage"
            and order.attempts == 3 and order.retryAt == SC_TEST_CLOCK + 60000
            and not SC.BaseLife.jobFor(otherId) and log.container == ctx.logsObject.container
            and SC.Production.toolReserved(saw) and current(other) == nil,
            label .. " keeps the other sawyer free until the exact tool returns")
    end
    waitForReturn("An expedited retry")
    local saved = SC.BaseLife.export()
    SC.BaseWork.reset()
    SC.Production.reset()
    check(SC.BaseLife.restore(saved), "the outstanding return survives a work reset and reload")
    order = SC.BaseLife.productionOrder(order.id)
    waitForReturn("A restored retry")
    if offDuty then
        check(SC.BaseLife.setDuty(ctx.id, false), "the player can take the borrower off duty")
    else
        for _ = 1, 10 do
            tick(ctx)
            if saw.container == ctx.toolsObject.container then break end
        end
        check(saw.container == ctx.toolsObject.container and not SC.Production.toolReserved(saw)
            and order.state == "blocked" and not SC.BaseLife.jobFor(ctx.id),
            "the borrower can repay the exact saw during the order wait")
    end
    tick(ctx, nil, other, order.retryAt - SC_TEST_CLOCK)
    check(order.state == "running" and not order.blocker and SC.BaseLife.jobFor(otherId)
        and (not offDuty or saw.container == ctx.actor.inventory and SC.Production.toolReserved(saw)),
        "a settled or off-duty return permits independent work without losing custody")
end

do
    local ctx = setup()
    local order = startIndoorDrag(ctx, "the sealed-room test")
    -- The hauler stands in the same room. Neither the grave nor any outdoor
    -- square can be reached with a body: the room's only ways out are windows.
    local room = ctx.actor.square
    room.room = true
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave"
            or intent.action == "drag_body_to_safe_drop" then
            return false, "path_blocked:blocked_static"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local _, replanning = tick(ctx)
    local _, waiting = tick(ctx, nil, nil, 16000)
    check(string.find(tostring(replanning), "drag_route_replanning", 1, true)
            and string.find(tostring(waiting), "waiting_for_outdoor_drop", 1, true)
            and ctx.actor:isDraggingCorpse(),
        "a sealed room first gets a bounded search for an outdoor drop: " .. tostring(waiting))
    local _, given = tick(ctx, nil, nil, 31000)
    check(given == "no_way_out_with_body" and not ctx.actor:isDraggingCorpse()
            and #room.staticMoving == 1
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "with no way out the hauler puts the body down and the order waits: " .. tostring(given))
    -- The body keeps its haul tag through the grapple's respawn, so the next
    -- pass leaves it alone instead of grabbing it into the same dead end.
    -- Let the order's retry reopen it, then give the camp scan time to pass
    -- the body (48 squares a slice).
    local seen = {}
    tick(ctx, nil, nil, 31000)
    local regrabbed = tickUntil(ctx, function(value)
        if seen[#seen] ~= tostring(value) then seen[#seen + 1] = tostring(value) end
        return value == "production_grabbing"
    end, 40)
    SC.Navigation.requestAny = originalRequestAny
    check(not regrabbed and #room.staticMoving == 1,
        "a body that could not be taken out is not grabbed straight back: "
            .. table.concat(seen, ","))
end

-- The hauler takes hold of a body from the side its drag route leaves by. It
-- walks backwards facing the body, so the drag starts at once instead of
-- swinging the body round in a furnished room.
do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local spot = sq(4, -4)
    makeBody(spot)
    local surveyed
    SC.Navigation.beginPathSearch = function(source, _, _, options)
        surveyed = { source = source, options = options }
        return { pending = 1 }
    end
    SC.Navigation.resumePathSearch = function(job)
        if job.pending > 0 then
            job.pending = job.pending - 1
            return "pending"
        end
        return "complete", { spot, sq(4, -3), sq(4, -2) }
    end
    SC.Navigation._workSquareAdmitted = function() return true end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local grabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 14)
    SC.Navigation.beginPathSearch, SC.Navigation.resumePathSearch = nil, nil
    SC.Navigation._workSquareAdmitted = nil
    check(grabbing and ctx.actor.square == sq(4, -3),
        "the hauler grabs the body from the side its route leaves by: "
            .. tostring(ctx.actor.square and ctx.actor.square.x) .. ","
            .. tostring(ctx.actor.square and ctx.actor.square.y))
    check(surveyed and surveyed.source == spot and surveyed.options.draggingBody == true
            and type(surveyed.options.squareAdmission) == "function",
        "the departure survey plans a drag route from the body inside the work area")
end

-- A hauler is outdoors before its trailing corpse. Failed multi-door routes
-- must clear both ends of the grapple before an ordinary recovery release.
do
    local ctx = setup()
    local order, room = startIndoorDrag(ctx, "the exterior clearance test")
    local threshold, outside, otherSide = sq(5, -4), sq(5, -3), sq(6, -3)
    local proxy = { x = room.x + 0.8, y = room.y + 0.5, z = 0 }
    function ctx.actor:getGrapplingTarget() return proxy end
    ctx.actor.square, ctx.actor.x, ctx.actor.y = threshold, 5.1, -3.5
    local originalRequestAny = SC.Navigation.requestAny
    local safeRequests, allowedEdge = 0, false
    SC.Navigation.doorThresholdSquare = function(square)
        return square == threshold or square == room
    end
    SC.Navigation.dragEdgeAllowed = function() return allowedEdge end
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave" then
            return false, "path_blocked:blocked_static"
        end
        if intent.action == "drag_body_to_safe_drop" then
            safeRequests = safeRequests + 1
            for _, square in ipairs(candidates) do
                check(square ~= threshold and square ~= room,
                    "a safe corpse drop never targets either doorway threshold tile")
            end
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    tick(ctx)
    local _, waiting = tick(ctx, nil, nil, 16000)
    check(safeRequests == 1 and ctx.actor:isDraggingCorpse()
            and #room.staticMoving == 0 and #threshold.staticMoving == 0,
        "an outdoor actor with its corpse still inside keeps hauling: " .. tostring(waiting))
    ctx.actor.square, ctx.actor.x, ctx.actor.y = outside, 5.5, -2.5
    tick(ctx)
    check(ctx.actor:isDraggingCorpse(),
        "a clear outdoor actor tile does not hide the corpse still in the office")
    proxy.x, proxy.y = otherSide.x + 0.5, otherSide.y + 0.5
    tick(ctx)
    check(ctx.actor:isDraggingCorpse(),
        "nearby outdoor body coordinates across an impassable edge are not clearance")
    proxy.x, proxy.y = 5.6, -2.5
    local _, released = tick(ctx)
    SC.Navigation.requestAny = originalRequestAny
    SC.Navigation.doorThresholdSquare, SC.Navigation.dragEdgeAllowed = nil, nil
    check(not ctx.actor:isDraggingCorpse() and #outside.staticMoving == 1
            and #room.staticMoving == 0 and #threshold.staticMoving == 0
            and SC.BaseLife.productionOrder(order.id).completed == 0,
        "only a body and hauler both clear of the doorway are released, without disposal credit: "
            .. tostring(released))
end

-- A misplaced drop can relocate a body to a room whose exit is on a different
-- side. Re-grabbing must survey that new tile rather than reuse the old side.
do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local original, relocated = sq(4, -4), sq(0, -4)
    original.room, relocated.room = true, true
    makeBody(original)
    local surveyed = {}
    SC.Navigation.beginPathSearch = function(source)
        surveyed[#surveyed + 1] = source
        return { source = source }
    end
    SC.Navigation.resumePathSearch = function(job)
        local nextSquare = job.source == original and sq(4, -3) or sq(-1, -4)
        return "complete", { job.source, nextSquare }
    end
    SC.Navigation._workSquareAdmitted = function() return true end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    check(tickUntil(ctx, function(value) return value == "production_grabbing" end, 10),
        "the relocated departure test grabs from the original room")
    current(ctx.actor):perform()
    tick(ctx)
    check(tickUntil(ctx, function(value) return value == "production_placing" end, 8),
        "the relocated departure test reaches its first drop")
    SC_TEST_DROP_SQUARE = relocated
    current(ctx.actor):perform()
    SC_TEST_DROP_SQUARE = nil
    local _, misplaced = tick(ctx)
    check(misplaced == "production_replacing_body",
        "the nearby misplaced body keeps its existing haul for recovery: " .. tostring(misplaced))
    local regrabbed = tickUntil(ctx, function(value) return value == "production_grabbing" end, 10)
    SC.Navigation.beginPathSearch, SC.Navigation.resumePathSearch = nil, nil
    SC.Navigation._workSquareAdmitted = nil
    check(regrabbed and #surveyed == 2 and surveyed[2] == relocated
            and ctx.actor.square == sq(-1, -4),
        "a relocated corpse is grabbed on its new route departure side")
end

-- A slow drag that keeps reaching new tiles is not cut off by the clock. One
-- that reaches no new tile for the stall time gives up and lets go.
do
    local ctx = setup()
    local order = startIndoorDrag(ctx, "the steady-drag test")
    local originalRequestAny = SC.Navigation.requestAny
    local steps, moving = 0, true
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave" then
            if moving then
                steps = steps + 1
                local square = sq(-12 + steps % 25, 8 + math.floor(steps / 25))
                actor.square, actor.x, actor.y = square, square.x, square.y
            end
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    -- A long route search in a cluttered house is planning, not a stall.
    local searching = true
    local plainRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if searching and intent.action == "drag_body_to_grave" then
            return true, "path_searching"
        end
        return plainRequestAny(actor, candidates, mode, intent)
    end
    for _ = 1, 10 do tick(ctx) end
    check(ctx.actor:isDraggingCorpse(),
        "thirty seconds of route search does not count as a stalled drag")
    searching = false
    for _ = 1, 40 do tick(ctx) end
    check(ctx.actor:isDraggingCorpse() and steps >= 40
            and SC.BaseLife.productionOrder(order.id).state == "running",
        "a drag still making progress after two minutes keeps going: steps=" .. tostring(steps))
    moving = false
    local stalledAt
    for index = 1, 12 do
        local _, reason = tick(ctx)
        if not ctx.actor:isDraggingCorpse() then
            stalledAt = index
            check(reason == "drag_stalled"
                    and SC.BaseLife.productionOrder(order.id).state == "blocked",
                "a stalled drag puts the body down and the order waits: " .. tostring(reason))
            break
        end
    end
    SC.Navigation.requestAny = originalRequestAny
    check(stalledAt ~= nil and stalledAt >= 6 and stalledAt <= 9,
        "a drag gives up after about twenty seconds without a new tile: " .. tostring(stalledAt))
end

-- A drag that stalls indoors puts the body out of a nearby open window, then
-- the hauler goes out, takes hold of it again and carries on. Once per haul.
-- The window is in the hauler's own tile, or options.along tiles west of it,
-- where options.toWindow answers the drag there. With options.doorOut the
-- hauler can take the body out by a door once it gives the window up.
local function windowDragFixture(ctx, label, climbable, options)
    options = options or {}
    local order = startIndoorDrag(ctx, label)
    local room = ctx.actor.square
    room.room = true
    local inside = sq(room.x - (options.along or 0), room.y)
    inside.room = true
    local outside = sq(inside.x, inside.y - 1)
    local window = { outsideSquare = outside, climbable = climbable }
    function window:canClimbThrough() return self.climbable == true end
    SC.Navigation.edgeAffordance = function(a, b)
        if (a == outside and b == inside) or (a == inside and b == outside) then
            return { kind = "window", object = window, key = "window:fixture" }
        end
        return nil
    end
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_safe_drop" and options.doorOut then
            return originalRequestAny(actor, candidates, mode, intent)
        end
        if intent.action == "drag_body_to_window" and options.toWindow then
            return options.toWindow(actor, inside, window)
        end
        if intent.action == "drag_body_to_grave" or intent.action == "drag_body_to_safe_drop"
            or intent.action == "drag_body_to_window" then
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local function restore()
        SC.Navigation.requestAny, SC.Navigation.edgeAffordance = originalRequestAny, nil
    end
    return order, room, outside, restore, window
end

do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local _, _, outside, restore = windowDragFixture(ctx, "the window test", true)
    -- The drag animation locks movement for a moment; the throw waits.
    local originalSetMovement = SC.Actor.setMovement
    local busy = 0
    SC.Actor.setMovement = function(actor, mode, intent)
        if type(intent) == "table" and intent.action == "throw_body_window" and busy == 0 then
            busy = 1
            return false, "locomotion_actor_state_busy:movement_locked"
        end
        return originalSetMovement(actor, mode, intent)
    end
    local seen = {}
    local throwing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_throwing_body"
    end, 16)
    SC.Actor.setMovement = originalSetMovement
    -- The search looks at a slice of tiles per update, never all at once.
    local slices = 0
    for _, value in ipairs(seen) do
        if value == "searching_for_window" then slices = slices + 1 end
    end
    check(slices >= 4 and slices <= 6,
        "the window search is spread over several updates: " .. tostring(slices))
    check(busy == 1 and seen[#seen - 1] == "locomotion_actor_state_busy:movement_locked",
        "a throw refused while the drag animation locks movement waits: " .. table.concat(seen, ","))
    check(throwing and #SC_PRODUCTION_CALLS.throw == throwsBefore + 1,
        "a stalled indoor drag puts the body out of a nearby open window")
    current(ctx.actor):perform()
    local _, thrown = tick(ctx)
    check(thrown == "production_body_thrown_out" and not ctx.actor:isDraggingCorpse()
            and #outside.staticMoving == 1,
        "the thrown body is found outside the window: " .. tostring(thrown))
    local regrabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 6)
    check(regrabbing, "the hauler goes out and takes hold of the body again")
    current(ctx.actor):perform()
    local _, again = tick(ctx)
    check(again == "production_dragging" and ctx.actor:isDraggingCorpse(),
        "the haul carries on from outside: " .. tostring(again))
    -- Indoors again (a porch, say) with the same window in reach, a second
    -- stall must not throw the body out again.
    ctx.actor.square.room = true
    local released = tickUntil(ctx, function() return not ctx.actor:isDraggingCorpse() end, 20)
    restore()
    check(released and #SC_PRODUCTION_CALLS.throw == throwsBefore + 1,
        "a second stall puts the body down instead of throwing it again")
end

do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local _, room, _, restore = windowDragFixture(ctx, "the shut-window test", false)
    local given = tickUntil(ctx, function(value) return value == "no_way_out_with_body" end, 30)
    restore()
    check(given and #SC_PRODUCTION_CALLS.throw == throwsBefore and #room.staticMoving == 1,
        "a shut or barricaded window is never used; the body goes down indoors")
end

-- A camp-only order never puts a body out past the camp border, where it
-- would have to be dragged on ground the order does not work.
do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local _, room, outside, restore = windowDragFixture(ctx, "the camp-border window test", true)
    local originalAdmits = SC.BaseLife.admitsWork
    SC.BaseLife.admitsWork = function(square, intent)
        if square == outside then return type(intent) == "table" and intent.workReach == true end
        return originalAdmits(square, intent)
    end
    local given = tickUntil(ctx, function(value) return value == "no_way_out_with_body" end, 30)
    SC.BaseLife.admitsWork = originalAdmits
    restore()
    check(given and #SC_PRODUCTION_CALLS.throw == throwsBefore and #room.staticMoving == 1,
        "a camp-only order never puts a body out of a window past the camp border")
end

-- Upstairs a drag cannot take the stairs. The hauler stands on a landing
-- (6,6) on floor options.level (1 unless given) with the body in tow; the
-- window on the landing's north edge looks out over (6,5). options.tile is
-- what the game has there: "void" (no tile at all, the usual open air
-- outside an upper floor), "air" (a tile with no floor) or "roof" (a porch
-- roof). With options.between a roof also stands one floor below the window;
-- with options.frame the open-air window sits in a window frame.
-- The camp has upper floors; options.ground adjusts the tile on the grave
-- floor below the window, and options.outsideWork keeps it out of the work
-- area. Drags towards the grave or an outdoor drop made upstairs are
-- recorded, never moved.
local function upstairsFixture(ctx, label, options)
    options = options or {}
    local level = options.level or 1
    local order = startIndoorDrag(ctx, label)
    local landing = makeSquare(6, 6, level)
    landing.room = true
    local ground = sq(6, 5)
    function ground:TreatAsSolidFloor() return true end
    if options.ground then options.ground(ground) end
    local window = { __class = "IsoWindow", climbable = options.climbable ~= false,
        outsideSquare = ground }
    function window:canClimbThrough() return self.climbable == true end
    function window:getNorth() return true end
    local tile
    if (options.tile or "void") == "void" then
        -- The window stands on the landing's own north edge, in a frame
        -- that reports itself climbable whatever its glass does.
        if options.frame then
            local frame = { __class = "IsoWindowFrame" }
            function frame:canClimbThrough() return true end
            function frame:getNorth() return true end
            landing.objects[#landing.objects + 1] = frame
        end
        landing.objects[#landing.objects + 1] = window
    else
        tile = makeSquare(6, 5, level)
        if options.tile == "roof" then
            function tile:TreatAsSolidFloor() return true end
            window.outsideSquare = tile
        end
    end
    if options.between then
        local roof = makeSquare(6, 5, level - 1)
        function roof:TreatAsSolidFloor() return true end
        window.outsideSquare = roof
    end
    SC.Navigation.edgeAffordance = function(a, b)
        if tile and ((a == tile and b == landing) or (a == landing and b == tile)) then
            return { kind = "window", object = window, key = "window:upstairs" }
        end
        return nil
    end
    local originalInside, originalAdmits = SC.BaseLife.isInside, SC.BaseLife.admitsWork
    SC.BaseLife.isInside = function(value, kind)
        local _, _, z = SC.GameplayUtil.position(value)
        if z and z >= 1 then return true end
        return originalInside(value, kind)
    end
    SC.BaseLife.admitsWork = function(square, intent)
        if options.outsideWork and square == ground then return false end
        return originalAdmits(square, intent)
    end
    local requests = {}
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if (intent.action == "drag_body_to_grave" or intent.action == "drag_body_to_safe_drop")
            and (actor.z or 0) >= 1 then
            requests[#requests + 1] = intent.action
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    ctx.actor.square, ctx.actor.x, ctx.actor.y, ctx.actor.z = landing, landing.x, landing.y, level
    local function restore()
        SC.BaseLife.isInside, SC.BaseLife.admitsWork = originalInside, originalAdmits
        SC.Navigation.requestAny, SC.Navigation.edgeAffordance = originalRequestAny, nil
    end
    return order, landing, ground, restore, requests
end

-- Upstairs the hauler looks for a window straight away. One over open
-- ground puts the body out; it falls to the grave floor, and the hauler goes
-- down and takes hold of it again there.
for _, tileKind in ipairs({ "void", "air" }) do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local _, landing, ground, restore, requests = upstairsFixture(ctx,
        "the upstairs " .. tileKind .. " window test", { tile = tileKind })
    local seen = {}
    local throwing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_throwing_body"
    end, 8)
    check(throwing and #SC_PRODUCTION_CALLS.throw == throwsBefore + 1 and #requests == 0,
        "upstairs the hauler goes straight to a window over open ground (" .. tileKind .. "): "
            .. table.concat(seen, ",") .. " / " .. table.concat(requests, ","))
    current(ctx.actor):perform()
    local _, thrown = tick(ctx)
    check(thrown == "production_body_thrown_out" and #ground.staticMoving == 1
            and #landing.staticMoving == 0 and not ctx.actor:isDraggingCorpse(),
        "the body falls to the grave floor (" .. tileKind .. "): " .. tostring(thrown))
    local regrabbing = tickUntil(ctx, function(value) return value == "production_grabbing" end, 6)
    restore()
    check(regrabbing and ctx.actor.z == 0,
        "the hauler comes down and takes hold of the body again (" .. tileKind .. ")")
end

-- A body put out of an upper window takes a moment to fall and settle, so
-- the hauler waits longer for it than for one put out at ground level.
do
    local ctx = setup()
    local _, _, ground, restore = upstairsFixture(ctx, "the falling-body test")
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 8)
    check(throwing, "the falling-body test starts a throw")
    local body = ctx.actor.draggedBody
    SC_TEST_THROW_FAILS = true
    current(ctx.actor):perform()
    SC_TEST_THROW_FAILS = false
    ctx.actor.draggedBody = nil
    local _, first = tick(ctx)
    local _, falling = tick(ctx, nil, nil, 6000)
    ctx.actor.draggedBody = body
    SC_TEST_LAND_DRAGGED(ctx.actor, ground)
    local _, landed = tick(ctx)
    restore()
    check(first == "production_throw_verifying" and falling == "production_throw_verifying"
            and landed == "production_body_thrown_out",
        "a falling body is waited for: " .. tostring(first) .. " " .. tostring(falling)
            .. " " .. tostring(landed))
end

-- The throw animation can hold on to the body for several seconds after the
-- action ends; the fall is timed from the moment it lets go.
do
    local ctx = setup()
    local _, _, ground, restore = upstairsFixture(ctx, "the late-release test")
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 8)
    check(throwing, "the late-release test starts a throw")
    local body = ctx.actor.draggedBody
    SC_TEST_THROW_FAILS = true
    current(ctx.actor):perform()
    SC_TEST_THROW_FAILS = false
    local _, finished = tick(ctx)
    local _, held = tick(ctx, nil, nil, 7000)
    ctx.actor.draggedBody = nil
    -- Ten seconds after the action ended, three after the release.
    local _, released = tick(ctx)
    local _, falling = tick(ctx, nil, nil, 6000)
    ctx.actor.draggedBody = body
    SC_TEST_LAND_DRAGGED(ctx.actor, ground)
    local _, landed = tick(ctx)
    restore()
    check(finished == "production_throw_verifying" and held == "production_throw_verifying"
            and released == "production_throw_verifying"
            and falling == "production_throw_verifying" and landed == "production_body_thrown_out",
        "a body let go late is timed from its release: " .. tostring(finished) .. " "
            .. tostring(held) .. " " .. tostring(released) .. " " .. tostring(falling) .. " "
            .. tostring(landed))
end

-- A throw the game never carries out leaves the body standing by the window
-- as the zombie it is while dragged. It is settled back into a body where it
-- stands, taken hold of again and thrown once more.
do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local _, landing, _, restore = upstairsFixture(ctx, "the stuck throw body test")
    -- Room around the landing to take hold of the body again.
    for _, at in ipairs({ { 5, 6 }, { 7, 6 }, { 6, 7 } }) do
        makeSquare(at[1], at[2], 1).room = true
    end
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 8)
    check(throwing, "the stuck throw body test starts a throw")
    local body = ctx.actor.draggedBody
    SC_TEST_THROW_FAILS = true
    current(ctx.actor):perform()
    SC_TEST_THROW_FAILS = false
    ctx.actor.draggedBody = nil
    local zombies = {}
    local stuck = { __class = "IsoZombie", x = 6.5, y = 6.9, z = 1,
        modData = { LF_CorpseHaul = body.modData.LF_CorpseHaul } }
    function stuck:getX() return self.x end
    function stuck:getY() return self.y end
    function stuck:getZ() return self.z end
    function stuck:getModData() return self.modData end
    function stuck:isReanimatedForGrappleOnly() return true end
    function stuck:isBeingGrappled() return false end
    function stuck:die()
        ctx.actor.draggedBody = body
        SC_TEST_LAND_DRAGGED(ctx.actor, landing)
        zombies[1] = nil
    end
    -- The body stands on the landing as the zombie it is while dragged.
    zombies[1] = stuck
    function landing:getMovingObjects() return zombies end
    local _, first = tick(ctx)
    local _, settled = tick(ctx, nil, nil, 11000)
    local _, missed = tick(ctx)
    local seen = {}
    local regrab = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_grabbing"
    end, 8)
    if regrab then current(ctx.actor):perform() end
    local again = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_throwing_body"
    end, 16)
    check(first == "production_throw_verifying" and settled == "production_throw_verifying"
            and missed == "production_throw_missed" and again
            and #SC_PRODUCTION_CALLS.throw == throwsBefore + 2,
        "a body the throw left standing is settled and thrown once more: " .. tostring(first)
            .. " " .. tostring(settled) .. " " .. tostring(missed) .. " then " .. table.concat(seen, ","))
    -- A second throw that misses as well is the last: the body goes down.
    local missedAgain, givenUp
    if again then
        body = ctx.actor.draggedBody
        SC_TEST_THROW_FAILS = true
        current(ctx.actor):perform()
        SC_TEST_THROW_FAILS = false
        ctx.actor.draggedBody = nil
        stuck.modData.LF_CorpseHaul = body.modData.LF_CorpseHaul
        zombies[1] = stuck
        tick(ctx)
        tick(ctx, nil, nil, 11000)
        _, missedAgain = tick(ctx)
        local regrabbed = tickUntil(ctx, function(value) return value == "production_grabbing" end, 8)
        if regrabbed then current(ctx.actor):perform() end
        givenUp = tickUntil(ctx, function(value) return value == "no_safe_window_upstairs" end, 12)
    end
    landing.getMovingObjects = nil
    restore()
    check(missedAgain == "production_throw_missed" and givenUp
            and #SC_PRODUCTION_CALLS.throw == throwsBefore + 2,
        "a second missed throw is the last: " .. tostring(missedAgain) .. " " .. tostring(givenUp))
end

-- A window whose body would not land on open, free ground on the grave
-- floor inside the work area is never used. Upstairs the only outdoor
-- ground is a roof or a balcony, so the body goes down where the hauler
-- stands, straight away.
for _, case in ipairs({
    { name = "a porch roof", tile = "roof" },
    { name = "a lower roof", level = 2, between = true },
    { name = "indoor ground", ground = function(square) square.room = true end },
    { name = "blocked ground", ground = function(square)
        function square:isSolid() return true end
    end },
    { name = "floorless ground", ground = function(square)
        function square:TreatAsSolidFloor() return false end
    end },
    { name = "ground outside the work area", outsideWork = true },
    { name = "a shut window", climbable = false },
    { name = "a shut window in its frame", climbable = false, frame = true },
}) do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local order, landing, _, restore, requests = upstairsFixture(ctx,
        "the upstairs " .. case.name .. " test", case)
    local seen = {}
    local given = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "no_safe_window_upstairs"
    end, 8)
    restore()
    check(given and #SC_PRODUCTION_CALLS.throw == throwsBefore and #requests == 0
            and not ctx.actor:isDraggingCorpse() and #landing.staticMoving == 1
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "upstairs the window is refused for " .. case.name .. "; the body goes down there: "
            .. table.concat(seen, ",") .. " / " .. table.concat(requests, ","))
end

-- A throw that ends with the body still in hand gives the window up. The
-- hauler takes the body out by a door and leaves it alone for a while.
do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local order, room, _, restore = windowDragFixture(ctx, "the failed-throw test", true,
        { doorOut = true })
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 16)
    check(throwing, "the failed-throw test starts a throw")
    SC_TEST_THROW_FAILS = true
    current(ctx.actor):perform()
    SC_TEST_THROW_FAILS = false
    local _, verifying = tick(ctx)
    local _, given = tick(ctx, nil, nil, 5000)
    restore()
    local square = ctx.actor.square
    local body = square.staticMoving[1]
    check(verifying == "production_throw_verifying" and given == "window_throw_failed"
            and not ctx.actor:isDraggingCorpse() and square ~= room and square.room ~= true
            and #square.staticMoving == 1 and body.modData.LF_CorpseHaul ~= nil
            and #SC_PRODUCTION_CALLS.throw == throwsBefore + 1
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a throw that keeps the body in hand ends at the door: " .. tostring(verifying)
            .. " " .. tostring(given))
end

-- A thrown body that cannot be found by the window ends the trip without
-- blocking the order; the hauler holds nothing.
do
    local ctx = setup()
    local order, _, _, restore, window = windowDragFixture(ctx, "the lost-body test", true)
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 16)
    check(throwing, "the lost-body test starts a throw")
    local far = sq(-10, 10)
    window.outsideSquare = far
    current(ctx.actor):perform()
    local _, verifying = tick(ctx)
    local _, lost = tick(ctx, nil, nil, 5000)
    local _, after = tick(ctx)
    restore()
    check(verifying == "production_throw_verifying" and lost == "thrown_body_lost"
            and not ctx.actor:isDraggingCorpse() and #far.staticMoving == 1
            and SC.BaseLife.productionOrder(order.id).state == "running" and after ~= nil,
        "a thrown body that is not found ends the trip and the order carries on: "
            .. tostring(verifying) .. " " .. tostring(lost) .. " " .. tostring(after))
end

-- A throw that never finishes is cancelled at the action limit and the body
-- goes down where the hauler stands.
do
    local ctx = setup()
    local order, room, _, restore = windowDragFixture(ctx, "the stuck-throw test", true)
    local throwing = tickUntil(ctx, function(value) return value == "production_throwing_body" end, 16)
    check(throwing, "the stuck-throw test starts a throw")
    local _, given = tick(ctx, nil, nil, 121000)
    restore()
    check(given == "window_throw_timeout" and not ctx.actor:isDraggingCorpse()
            and SC.NativeActions.isWorkActive(ctx.actor) ~= true and #room.staticMoving == 1
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a throw that never finishes is cancelled and the body goes down: " .. tostring(given))
end

-- A window the body cannot be brought to is given up: out of reach for half
-- a minute, no route there, or shut on the way. The body goes out by a door.
for _, case in ipairs({
    { reason = "window_unreachable",
        toWindow = function() return true, "fixture_path_started" end },
    { reason = "window_route_blocked:path_blocked:blocked_static",
        toWindow = function() return false, "path_blocked:blocked_static" end },
    { reason = "window_closed", toWindow = function(actor, inside, window)
        window.climbable = false
        actor.square, actor.x, actor.y = inside, inside.x, inside.y
        return true, "fixture_path_started"
    end },
}) do
    local ctx = setup()
    local throwsBefore = #SC_PRODUCTION_CALLS.throw
    local order, _, _, restore = windowDragFixture(ctx, "the " .. case.reason .. " test", true,
        { along = 1, doorOut = true, toWindow = case.toWindow })
    local seen = {}
    local given = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == case.reason
    end, 30)
    restore()
    local square = ctx.actor.square
    check(given and #SC_PRODUCTION_CALLS.throw == throwsBefore
            and not ctx.actor:isDraggingCorpse() and square.room ~= true
            and #square.staticMoving == 1
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a window the body cannot be brought to is given up at the door: " .. case.reason
            .. " / " .. table.concat(seen, ","))
end

-- Arriving on the tile beside a body is not reaching it. The hauler steps in
-- until the body is within reach before taking hold, and takes hold from
-- where it stands when it cannot get closer within a few seconds.
for _, steps in ipairs({ true, false }) do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local body = makeBody(sq(4, -4))
    local taken = {}
    local originalSetMovement = SC.Actor.setMovement
    SC.Actor.setMovement = function(actor, mode, intent)
        if type(intent) == "table" and intent.movementTarget == true
            and intent.action == "move_to_production_body" then
            taken[#taken + 1] = intent.targetPosition
            if steps then actor.x, actor.y = intent.targetPosition.x, intent.targetPosition.y end
            return true, "moving"
        end
        return originalSetMovement(actor, mode, intent)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local seen = {}
    local grabbing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_grabbing"
    end, 12)
    SC.Actor.setMovement = originalSetMovement
    local distance = math.sqrt((ctx.actor.x - body.x) ^ 2 + (ctx.actor.y - body.y) ^ 2)
    check(grabbing and #taken >= 1
            and (steps and #taken == 1 and distance <= 0.85 or (not steps and #taken >= 2)),
        "a hauler steps up to the body before taking hold (" .. tostring(steps) .. "): distance "
            .. string.format("%.2f", distance) .. " steps " .. tostring(#taken) .. " "
            .. table.concat(seen, ","))
end

-- A step towards the body can carry the hauler off the tile it arrived on,
-- onto the body's own. The approach must not walk it back while it steps.
do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    -- The body lies at the far east side of its tile; the hauler arrives on
    -- the tile west of it, two tiles from the body.
    local body = makeBody(sq(4, -4))
    body.x, body.y = 4.95, -3.5
    local originalSetMovement = SC.Actor.setMovement
    SC.Actor.setMovement = function(actor, mode, intent)
        if type(intent) == "table" and intent.movementTarget == true
            and intent.action == "move_to_production_body" then
            -- Most of the way there: onto the body's tile, not yet in reach.
            actor.x = actor.x + (intent.targetPosition.x - actor.x) * 0.8
            actor.y = actor.y + (intent.targetPosition.y - actor.y) * 0.8
            actor.square = sq(math.floor(actor.x), math.floor(actor.y))
            return true, "moving"
        end
        return originalSetMovement(actor, mode, intent)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local seen = {}
    local grabbing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        return value == "production_grabbing"
    end, 12)
    SC.Actor.setMovement = originalSetMovement
    local distance = math.sqrt((ctx.actor.x - body.x) ^ 2 + (ctx.actor.y - body.y) ^ 2)
    check(grabbing and distance <= 0.85,
        "a hauler stepping onto the body's tile keeps stepping, not walked back: "
            .. string.format("%.2f", distance) .. " " .. table.concat(seen, ","))
end

-- When the side the route leaves by cannot be reached on foot, the hauler
-- takes hold of the body from another side instead of giving it up.
do
    local ctx = setup()
    createGrave(-2, -3, 0, false)
    local spot = sq(4, -4)
    makeBody(spot)
    SC.Navigation.beginPathSearch = function() return { pending = 0 } end
    SC.Navigation.resumePathSearch = function() return "complete", { spot, sq(4, -3), sq(4, -2) } end
    SC.Navigation._workSquareAdmitted = function() return true end
    local originalRequestAny = SC.Navigation.requestAny
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "move_to_production_body" and #candidates == 1
            and candidates[1] == sq(4, -3) then
            return false, "path_blocked:blocked_static"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromLumber = false },
    })
    local seen, sideRefused = {}, false
    local grabbing = tickUntil(ctx, function(value)
        seen[#seen + 1] = tostring(value)
        if value == "production_departure_side_unreachable" then sideRefused = true end
        return value == "production_grabbing"
    end, 14)
    SC.Navigation.requestAny = originalRequestAny
    SC.Navigation.beginPathSearch, SC.Navigation.resumePathSearch = nil, nil
    SC.Navigation._workSquareAdmitted = nil
    check(sideRefused and grabbing and ctx.actor.square ~= sq(4, -3),
        "an unreachable departure side falls back to any side: " .. table.concat(seen, ","))
end

-- A drag that keeps reaching new tiles still ends at the five-minute limit.
do
    local ctx = setup()
    local order = startIndoorDrag(ctx, "the five-minute test")
    local originalRequestAny = SC.Navigation.requestAny
    local steps = 0
    SC.Navigation.requestAny = function(actor, candidates, mode, intent)
        if intent.action == "drag_body_to_grave" then
            steps = steps + 1
            local square = sq(-12 + steps % 25, 8 + math.floor(steps / 25) % 4)
            actor.square, actor.x, actor.y = square, square.x, square.y
            return true, "fixture_path_started"
        end
        return originalRequestAny(actor, candidates, mode, intent)
    end
    local reason, elapsed
    for index = 1, 30 do
        local _, value = tick(ctx, nil, nil, 15000)
        if not ctx.actor:isDraggingCorpse() then
            reason, elapsed = value, index * 15000
            break
        end
    end
    SC.Navigation.requestAny = originalRequestAny
    check(reason == "drag_timeout" and elapsed > 300000 and elapsed <= 330000
            and SC.BaseLife.productionOrder(order.id).state == "blocked",
        "a drag still moving after five minutes puts the body down: " .. tostring(reason)
            .. " after " .. tostring(elapsed))
end

-- A blocked order says why in the game log, once while the reason repeats,
-- and stays out of the Support page's diagnostic reports.
do
    local ctx = setup()
    SC.Diagnostics.reset()
    makeTree(sq(3, 2), 10)
    local printed = {}
    local originalPrint = print
    print = function(text) printed[#printed + 1] = tostring(text) end
    local previousCooldown = SC.Config._setForTests("diagnosticCooldownMs", 600000)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        settings = { haulLogs = false } })
    local _, first = tick(ctx)
    local firstAt = SC.BaseLife.productionOrder(order.id).updatedAt
    tick(ctx, nil, nil, 31000)
    tick(ctx, nil, nil, 31000)
    local again = SC.BaseLife.productionOrder(order.id)
    print = originalPrint
    SC.Config._setForTests("diagnosticCooldownMs", previousCooldown)
    local wanted = "[LivingFellows][production:" .. tostring(order.id)
        .. "] blocked: missing_tool:choptree"
    local lines = 0
    for _, line in ipairs(printed) do
        if line == wanted then lines = lines + 1 end
    end
    local reports = 0
    for key in pairs(SC.Diagnostics.snapshot()) do
        if string.find(key, "production", 1, true) then reports = reports + 1 end
    end
    check(reports == 0, "routine order blocks are not Support diagnostic reports: "
        .. tostring(reports))
    check(first == "missing_tool:choptree" and again.state == "blocked"
            and again.updatedAt > firstAt and lines == 1,
        "a repeated block prints its reason once: lines=" .. tostring(lines))
end

-- ---------------------------------------------------------------------------
-- Speech policy and native action guards
-- ---------------------------------------------------------------------------

do
    local ctx = setup()
    local originalPeek = SC.Commands.peek
    local caring = { personalityProfile = { archetype = "caring" }, stress = 0, morale = 55 }
    local practical = { personalityProfile = { archetype = "practical" }, stress = 0, morale = 55 }
    local gallows = { caring = 0, practical = 0 }
    for index = 1, 200 do
        local salt = "grave:" .. tostring(index)
        SC.Commands.peek = function() return caring end
        if SC.Production._ceremonyTopicForTests(ctx.actor, salt) == "burial.gallows" then
            gallows.caring = gallows.caring + 1
        end
        SC.Commands.peek = function() return practical end
        if SC.Production._ceremonyTopicForTests(ctx.actor, salt) == "burial.gallows" then
            gallows.practical = gallows.practical + 1
        end
    end
    check(gallows.caring > 0 and gallows.caring < gallows.practical,
        "caring companions pray more and practical ones joke more")
    local ritualState = { ritual = { id = "rubber_duck_oracle" } }
    SC.Commands.peek = function() return ritualState end
    local previousQuirks = SC.Quirks
    SC.Quirks = { normalize = function(value) return type(value) == "table" and value or {} end }
    local ritualLines = 0
    for index = 1, 40 do
        if SC.Production._ceremonyTopicForTests(ctx.actor, "duck:" .. tostring(index))
            == "burial.ritual.rubber_duck_oracle" then ritualLines = ritualLines + 1 end
    end
    SC.Quirks = previousQuirks
    SC.Commands.peek = originalPeek
    check(ritualLines > 0 and ritualLines < 40, "ritual quirks blend their own burial liturgy")
    for _, topic in ipairs({ "work.fell.start", "work.fell.timber", "work.saw.done",
        "burial.dig.start", "burial.lower", "burial.prayer", "burial.gallows", "burial.amen",
        "burial.haul.start", "burial.haul.threat", "burial.fallen", "burn.ignite",
        "burn.prayer", "burn.gallows", "burn.fire_spread" }) do
        check(SC.Dialogue.has(topic) and SC.Dialogue.poolSize(topic, ctx.actor) > 0,
            "dialogue pool registered: " .. topic)
    end
    for _, topic in ipairs({ "work.fell.start", "work.fell.timber", "work.fell.tired",
        "work.tool.broken", "work.saw.done" }) do
        local base = SC.Dialogue.poolSize(topic, ctx.actor, {}, {
            voice = "practical", mood = "common",
        })
        local steady = SC.Dialogue.poolSize(topic, ctx.actor, {}, {
            voice = "practical", mood = "steady",
        })
        check(steady >= base + 2,
            "production work has two wired steady understatement lines: " .. topic)
    end
end

-- A companion names its own broken tool as that tool, never as "a" tool.
do
    local ctx = setup()
    local axe = makeItem("Base.HandAxe", { tags = { choptree = true }, treeDamage = 5 })
    function axe:getDisplayName() return "Hand Axe" end
    ctx.actor.inventory:AddItem(axe)
    makeTree(sq(3, 2), 10, { logs = 2 })
    start(ctx, {
        operation = "fell_trees", zoneId = ctx.lumber.id, requested = 1,
        destinationStorageId = ctx.logs.id,
    })
    tick(ctx)
    local action = current(ctx.actor)
    action:animEvent("ChopTree")
    tick(ctx)
    action:animEvent("ChopTree")
    axe.broken = true
    action:perform()
    -- Step past the production group speech cooldown that the chop's opening
    -- line may have started, so the broken-tool line is free to play.
    tick(ctx, nil, nil, 13000)
    local said
    for _, entry in ipairs(spokenTopics) do
        if entry.topic == "work.tool.broken" and entry.actor == ctx.actor then said = entry end
    end
    local line = said and said.line or nil
    check(type(line) == "string"
            and (line:find("[Tt]he hand axe") ~= nil or line:find("[Tt]his hand axe") ~= nil)
            and line:find("[Aa] hand axe") == nil,
        "a companion names its own broken tool as that tool: " .. tostring(line))
end

do
    local ctx = setup()
    local tree = makeTree(sq(3, 2), 10)
    local ok, reason = SC.NativeWorkActions.dispatch(ctx.actor, "chop_tree",
        { tree = tree }, directProvider)
    check(ok == false and reason == "companion needs an axe",
        "chopping without an axe fails closed: " .. tostring(reason))
    local emulated, emulateReason = SC.NativeActions.emulateWorkEvent(ctx.actor, "saw_logs", "ChopTree")
    check(emulated == false and emulateReason == "unsupported_work_event",
        "only the chop event can be emulated")
    local saw = makeItem("Base.Saw", { tags = { saw = true } })
    local log = makeItem("Base.Log")
    ctx.actor.inventory:AddItem(saw)
    ctx.actor.inventory:AddItem(log)
    SC_TEST_SAW_INPUTS[1].keep = true
    ok, reason = SC.NativeWorkActions.dispatch(ctx.actor, "saw_logs",
        { log = log, saw = saw }, directProvider)
    SC_TEST_SAW_INPUTS[1].keep = false
    check(ok == false and reason == "saw recipe inputs changed",
        "a changed saw recipe fails closed: " .. tostring(reason))
    local shovel = makeItem("Base.Shovel", { tags = { diggrave = true } })
    ctx.actor.inventory:AddItem(shovel)
    sq(-2, -3).diggable = false
    ok, reason = SC.NativeWorkActions.dispatch(ctx.actor, "dig_grave",
        { square = sq(-2, -3), tool = shovel }, directProvider)
    check(ok == false and reason == "grave site is not diggable" and ctx.actor.primary == nil,
        "an undiggable site restores the hands: " .. tostring(reason))
end

-- A saved job role is sufficient to create bounded work from actual supplies.
do
    local ctx = setup()
    local selected = SC.Commands.issue(ctx.id, "set_base_role",
        { role = "woodcutter" }, nil)
    local resident = SC.BaseLife.resident(ctx.id)
    check(selected == true and resident.role == "woodcutter"
        and resident.duty == true
        and SC.Commands.peek(ctx.actor).order == "base_duty",
        "one job selection puts the companion on working base duty")
    local saved = SC.BaseLife.export()
    check(SC.BaseLife.restore(saved) == true
        and SC.BaseLife.resident(ctx.id).role == "woodcutter"
        and SC.BaseLife.resident(ctx.id).duty == true,
        "the chosen job and duty survive a base save and restore")
    check(SC.Commands.issue(ctx.id, "follow", nil, nil) == true
        and SC.BaseLife.resident(ctx.id).duty == false,
        "choosing to follow ends base work")
end

do
    local ctx = setup()
    check(SC.BaseLife.assign(ctx.id, "woodcutter", true) == true,
        "woodcutter is a persistent base role")
    check(SC.BaseLife.auditRoleProduction() == false,
        "woodcutter does not create an order without a standing tree")
    makeTree(sq(3, 2), 20)
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.operation == "fell_trees"
        and order.workers[1] == ctx.id and order.zoneId == ctx.lumber.id,
        "woodcutter selects visible trees and owns a small logging order")
    check(SC.BaseLife.auditRoleProduction() == false,
        "an active production order is not duplicated")
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "woodcutter", true)
    makeTree(sq(3, 2), 20)
    ctx.planksObject.container.capacity = 250
    for _ = 1, 25 do ctx.planksObject.container:AddItem("Base.Log") end
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.destinationStorageId == ctx.planks.id,
        "woodcutter keeps logging while marked storage has room despite 25 logs")
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "woodcutter", true)
    makeTree(sq(3, 2), 20)
    ctx.planksObject.container.capacity = 17
    ctx.planksObject.container:AddItem("Base.Log")
    ctx.logsObject.container.capacity = 18
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.destinationStorageId == ctx.logs.id,
        "woodcutter chooses another marked container when a log cannot fit in the first")
end

do
    for _, case in ipairs({
        { name = "organized", capacity = 17, effective = 22, existing = true, expected = true },
        { name = "disorganized", capacity = 18, effective = 12, existing = true, expected = false },
        { name = "organized forecast", capacity = 7, effective = 9, expected = true },
        { name = "disorganized forecast", capacity = 12, effective = 8, expected = false },
        { name = "native restriction", capacity = 30, effective = 39,
            existing = true, rejected = true, expected = false },
    }) do
        local ctx = setup()
        SC.BaseLife.assign(ctx.id, "woodcutter", true)
        makeTree(sq(3, 2), 20)
        local destination = ctx.planksObject.container
        destination.capacity, destination.effectiveCapacity = case.capacity, case.effective
        if case.existing then destination:AddItem("Base.Log") end
        if case.rejected then destination.room = false end
        ctx.logsObject.container.capacity = 0
        local before = #destination.items
        local created, order = SC.BaseLife.auditRoleProduction()
        check((created == true) == case.expected
                and (not created or order.destinationStorageId == ctx.planks.id)
                and #destination.items == before
                and destination.lastCapacityOwner == ctx.actor,
            "automatic logging uses actor-effective " .. case.name
                .. " capacity without creating forecast items")
    end
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "woodcutter", true)
    makeTree(sq(3, 2), 20)
    ctx.planksObject.container.capacity = 9
    ctx.planksObject.container:AddItem("Base.Log")
    ctx.logsObject.container.capacity = 9
    ctx.logsObject.container:AddItem("Base.Log")
    local created, reason = SC.BaseLife.auditRoleProduction()
    check(created == false and reason == "no_production_need",
        "woodcutter stops creating orders when every marked destination is full")
end

do
    local ctx = setup()
    check(SC.BaseLife.assign(ctx.id, "builder", true) == true,
        "carpenter uses the existing saved builder role")
    check(SC.BaseLife.auditRoleProduction() == false,
        "carpenter waits when no logs are available")
    ctx.logsObject.container:AddItem(makeItem("Base.Log"))
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.operation == "saw_planks"
        and order.sourceStorageId == ctx.logs.id
        and order.destinationStorageId ~= ctx.logs.id,
        "carpenter chooses loaded log and plank storage without a form")
end

do
    local ctx = setup({ workers = 2 })
    local secondId = ctx.actors[2].modData.SC_Id
    SC.BaseLife.assign(ctx.id, "builder", true)
    SC.BaseLife.assign(secondId, "woodcutter", true)
    makeTree(sq(3, 2), 20)
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.operation == "fell_trees"
            and order.workers[1] == secondId,
        "automatic production checks the next resident when the first has no work")
end

do
    local ctx = setup()
    check(SC.BaseLife.assign(ctx.id, "corpsekeeper", true) == true,
        "gravekeeper is a persistent base role")
    check(SC.BaseLife.auditRoleProduction() == false,
        "gravekeeper does not create an order without a body")
    makeBody(sq(4, -4), { items = { "Base.RippedSheets" } })
    local created, order = SC.BaseLife.auditRoleProduction()
    check(created == true and order.operation == "collect_bodies"
        and order.zoneId == ctx.burial.id and order.workers[1] == ctx.id
        and order.settings.withBelongings == true
        and order.settings.autoCorpsekeeper == true,
        "gravekeeper finds an ordinary body on the first audit and chooses burial")
    check(SC.BaseLife.recordProductionProgress(order.id, 1) == true
        and SC.BaseLife.completeProductionOrder(order.id) == true,
        "one autonomous burial order can finish")
    sq(4, -4).staticMoving = {}
    makeBody(sq(5, -4))
    SC_TEST_CLOCK = SC_TEST_CLOCK + 5001
    local resumed, nextOrder = SC.BaseLife.auditRoleProduction()
    check(resumed == true and nextOrder.operation == "collect_bodies"
        and nextOrder.id ~= order.id,
        "gravekeeper promptly starts the next body after a completed burial")
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "corpsekeeper", true)
    local queued, sort = SC.BaseLife.enqueueJob({ type = "sort", priority = 2 })
    local claimed = SC.BaseLife.claimJob(ctx.id)
    check(queued == true and claimed == sort,
        "gravekeeper can help sorting before any body is waiting")
    makeBody(sq(4, -4))
    local originalCancel = SC.BaseWork.cancelJob
    local safelyReturned = false
    SC.BaseWork.cancelJob = function(jobId)
        safelyReturned = jobId == sort.id
        return true, "base_job_cargo_returned"
    end
    local created, order = SC.BaseLife.auditRoleProduction()
    SC.BaseWork.cancelJob = originalCancel
    check(created == true and safelyReturned and sort.state == "cancelled"
            and order.operation == "collect_bodies",
        "a safely cancelled sort yields to a waiting burial order")
    local nextSort = SC.BaseLife.enqueueJob({ type = "sort", priority = 2 })
    local nextJob = SC.BaseLife.claimJob(ctx.id)
    check(nextSort == true and nextJob.type == "production",
        "gravekeeper does not re-claim sorting while burial is urgent")
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "corpsekeeper", true)
    local queued, sort = SC.BaseLife.enqueueJob({ type = "sort", priority = 2 })
    SC.BaseLife.claimJob(ctx.id)
    makeBody(sq(4, -4))
    local originalCancel = SC.BaseWork.cancelJob
    SC.BaseWork.cancelJob = function() return false, "cargo_return_pending" end
    local created = SC.BaseLife.auditRoleProduction()
    SC.BaseWork.cancelJob = originalCancel
    check(queued == true and created == false and sort.state == "reserved"
        and SC.BaseLife.jobFor(ctx.id) == sort,
        "gravekeeper keeps sorting cargo when cancellation is unsafe")
end

do
    local ctx = setup()
    local square = sq(-12, -12)
    square.stained = true
    function square:haveStains() return self.stained end
    local originalDowntime = SC.Downtime
    local originalSupplies, originalPeek = SC.BaseWork.cleaningSuppliesAvailable, SC.Commands.peek
    local cleaningChecks, supplyChecks = 0, 0
    SC.Downtime = { canCleanAt = function()
        cleaningChecks = cleaningChecks + 1
        return false, "cleaning_supplies_missing"
    end }
    SC.BaseWork.cleaningSuppliesAvailable = function()
        supplyChecks = supplyChecks + 1
        return false, "cleaning_supplies_missing"
    end
    SC.Commands.peek = function() error("cleaning popup cannot initialize command state") end
    local advertised, target = SC.BaseLife.canRequestCleaning(square, nil, true)
    check(advertised == true and target.x == -12 and cleaningChecks == 0 and supplyChecks == 0,
        "a cold cleaning popup advertises a present duty worker without discovering supplies or routes")
    ctx.actor.x = 40
    local away, awayReason = SC.BaseLife.canRequestCleaning(square, nil, true)
    check(away == false and awayReason == "cleaning_worker_away",
        "cleaning popup does not advertise an absent duty worker")
    ctx.actor.x = 0
    SC.BaseLife.setRestriction(ctx.id, "quarantine")
    local restricted, restrictedReason = SC.BaseLife.canRequestCleaning(square, nil, true)
    check(restricted == false and restrictedReason == "cleaning_worker_missing",
        "cleaning popup does not advertise a restricted duty worker")
    SC.BaseLife.setRestriction(ctx.id, nil)
    SC.Commands.peek = originalPeek
    local refused, refusal = SC.BaseLife.requestCleaning(square)
    check(refused == false and refusal == "cleaning_supplies_missing"
            and cleaningChecks == 1 and supplyChecks == 1,
        "cleaning activation still performs full validation and refuses missing supplies")
    SC.BaseWork.cleaningSuppliesAvailable = originalSupplies
    SC.Downtime = { canCleanAt = function() return true end }
    local available = SC.BaseLife.canRequestCleaning(square)
    local queued, job = SC.BaseLife.requestCleaning(square)
    check(available == true and queued == true and job.type == "clean"
            and job.target.x == -12 and job.target.y == -12,
        "clicked stained camp tile creates one persistent targeted cleaning job")
    local saved = SC.BaseLife.export()
    check(SC.BaseLife.restore(saved) == true
            and SC.BaseLife.job(job.id).type == "clean"
            and SC.BaseLife.job(job.id).target.x == -12,
        "a targeted cleaning request survives a save reload")
    local again, reason = SC.BaseLife.requestCleaning(square)
    check(again == false and reason == "cleaning_already_queued",
        "duplicate stain clicks cannot queue duplicate work")
    local claimed = SC.BaseLife.claimJob(ctx.id)
    check(claimed and claimed.id == job.id,
        "a cleaner with supplies can claim the restored targeted job")
    SC.Downtime = originalDowntime
end

do
    local ctx = setup()
    local square = sq(0, 0)
    square.stained = true
    function square:haveStains() return self.stained end
    local priorTag, priorFluid, priorGlobals = ItemTag, Fluid, ZomboidGlobals
    ItemTag = { CLEAN_STAINS = "clean_stains" }
    Fluid = { Bleach = "bleach", CleaningLiquid = "cleaning" }
    ZomboidGlobals = { CleanBloodBleachAmount = 0.25 }
    ctx.actor.inventory:AddItem(makeItem("Base.Mop",
        { tags = { clean_stains = true } }))
    local bleach = makeItem("Base.Bleach")
    function bleach:getFluidContainer()
        return { contains = function(_, fluid) return fluid == Fluid.Bleach end,
            getAmount = function() return 1 end }
    end
    ctx.actor.inventory:AddItem(bleach)
    local originalDowntime = SC.Downtime
    SC.Downtime = {
        canCleanAt = function() return true end,
        peek = function() return nil end,
        update = function(_, _, _, desired, target)
            if desired == "clean_base" and target == square then
                square.stained = false
                return true, "clean_base"
            end
            return false, "wrong_cleaning_target"
        end,
    }
    local queued, job = SC.BaseLife.requestCleaning(square)
    SC.BaseLife.claimJob(ctx.id)
    local handled = tick(ctx)
    if SC.BaseLife.job(job.id) then
        -- The cleaned tile remains queued until borrowed supplies, if any,
        -- have been returned and verified on the next work pulse.
        handled = tick(ctx)
    end
    check(queued == true and handled == true and square.stained == false
            and SC.BaseLife.job(job.id) == nil,
        "the base scheduler completes a targeted clean only after the tile is clean")
    SC.Downtime = originalDowntime
    ItemTag, Fluid, ZomboidGlobals = priorTag, priorFluid, priorGlobals
end

do
    local ctx = setup()
    local square = sq(-12, -12)
    square.stained = true
    function square:haveStains() return self.stained end
    local originalDowntime = SC.Downtime
    SC.Downtime = { canCleanAt = function() return true end }
    -- A family may yield and resume (sorting scans storage in bounded
    -- slices), so count family turns, not calls. Cleaning must get its turn
    -- within one rotation of the ten families, whatever the others do.
    local queued, turns
    local completed = 0
    for _ = 1, 40 do
        local accepted, job, pending = SC.BaseWork.auditMaintenance()
        if pending ~= true then completed = completed + 1 end
        if accepted and type(job) == "table" and job.type == "clean" then
            queued, turns = job, completed
            break
        end
    end
    check(queued and queued.target.x == -12 and queued.target.y == -12
            and turns and turns <= 10,
        "automatic maintenance queues a stained camp tile despite other job families")
    SC.Downtime = originalDowntime
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "corpsekeeper", true)
    local legacy = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromCamp = true, fromLumber = true,
            withBelongings = false, requireDry = true },
    })
    SC.BaseLife.auditRoleProduction()
    check(legacy.settings.withBelongings == true
        and legacy.settings.autoCorpsekeeper == true,
        "existing autonomous gravekeeper orders become able to bury clothed bodies")
end

do
    local ctx = setup()
    SC.BaseLife.assign(ctx.id, "corpsekeeper", true)
    local stale = start(ctx, {
        operation = "collect_bodies", zoneId = ctx.burial.id, requested = 1,
        settings = { fromCamp = true, fromLumber = true,
            withBelongings = false, requireDry = true },
    })
    SC.BaseLife.assign(ctx.id, "chef", true)
    SC.BaseLife.auditRoleProduction()
    check(stale.state == "cancelled" and SC.BaseLife.jobFor(ctx.id) == nil,
        "a stale automatic corpse order releases a worker who changed jobs")
end

do
    -- "Maintain this barricade" must reach the same object the player marked.
    -- The job once kept only coordinates, so it failed forever as "unloaded".
    local ctx = setup()
    local windowSquare = sq(3, -3)
    local window = makeStorage(windowSquare)
    function window:getBarricadeForCharacter() return self.fullBarricade end
    function window:getBarricadeOnSameSquare() return nil end
    function window:getBarricadeOnOppositeSquare() return self.fullBarricade end
    function window:isBarricadeAllowed() return true end
    function window:IsOpen() return false end
    function window:getNorth() return true end
    local registered, row = SC.BaseLife.registerMaintenanceTarget(window, "barricade")
    check(registered == true and row.objectId ~= nil, "a window can be marked for barricade maintenance")
    local queued
    for _ = 1, 40 do
        local accepted, job = SC.BaseWork.auditMaintenance()
        if accepted and type(job) == "table" and job.type == "barricade" then queued = job break end
    end
    check(queued and queued.target.objectId == row.objectId and queued.target.maintenanceId == row.id,
        "the maintenance audit queues a barricade job that knows its object")
    check(SC.BaseLife.resolveObject(queued.target) == window,
        "a maintenance barricade job resolves to the marked window")

    local exported = SC.BaseLife.export()
    local savedBase = exported.bases[exported.activeBaseId]
    local savedJob
    for _, job in ipairs(savedBase.jobs) do if job.id == queued.id then savedJob = job end end
    savedJob.target.objectId, savedJob.target.objectSignature = nil, nil
    savedJob.state, savedJob.blocker, savedJob.attempts = "blocked", "barricade_target_unloaded", 6
    savedBase.jobs[#savedBase.jobs + 1] = { id = "job:9001", type = "barricade", state = "blocked",
        priority = 4, blocker = "barricade_target_unloaded", attempts = 6,
        target = { x = 3, y = -3, z = 0, objectIndex = 0, maintenanceId = "target:9999" } }
    check(SC.BaseLife.restore(exported) == true, "a save holding the old job shape still restores")
    local repaired = SC.BaseLife.job(queued.id)
    check(repaired and repaired.target.objectId == row.objectId and repaired.state == "pending"
            and repaired.blocker == nil and (repaired.attempts or 0) == 0
            and SC.BaseLife.resolveObject(repaired.target) == window,
        "a saved job parked by the old bug takes its target's identity and starts over")
    check(SC.BaseLife.job("job:9001") == nil,
        "a saved job whose maintenance target is gone is dropped, since it could never run")
    ;(function()
        local disabled = SC.BaseLife.export()
        for _, mark in ipairs(disabled.bases[disabled.activeBaseId].maintenanceTargets) do
            if mark.id == row.id then mark.enabled = false end
        end
        check(SC.BaseLife.restore(disabled) and SC.BaseLife.job(queued.id) == nil,
            "a saved disabled mark cannot restore its old, fully identified job")
        check(SC.BaseLife.restore(exported), "the enabled legacy fixture is restored for its worker")
    end)()

    local claimed = SC.BaseLife.claimJob(ctx.id)
    check(claimed and claimed.id == queued.id, "a worker claims the repaired barricade job")
    tick(ctx)
    local work = SC.Commands.peek(ctx.actor).workTarget
    check(work and work.kind == "barricade" and work.object == window and work.baseJobId == queued.id,
        "the worker is ordered to barricade the marked window")
    SC.BaseLife.blockJob(queued.id, ctx.id, "barricade_rejected")

    window.fullBarricade = { canAddPlank = function() return false end }
    check(SC.BaseWork.reconcileBarricadeJob(SC.BaseLife.job(queued.id), nil) == true
            and SC.BaseLife.job(queued.id) == nil,
        "a job that names no side completes when the far side is already full")

    window.fullBarricade = nil
    local _, again = SC.BaseWork.reconcileBarricadeJob({ type = "barricade", target = queued.target }, nil)
    check(again == "barricade_not_full", "an unboarded window is still work to do")
    local holder = windowSquare.objects
    windowSquare.objects = {}
    local _, gone = SC.BaseWork.reconcileBarricadeJob({ type = "barricade", target = queued.target }, nil)
    check(gone == "barricade_target_gone", "a loaded tile without the window reports it gone, not unloaded")
    windowSquare.objects = holder
    squares[squareKey(3, -3, 0)] = nil
    local _, unloaded = SC.BaseWork.reconcileBarricadeJob({ type = "barricade", target = queued.target }, nil)
    check(unloaded == "barricade_target_unloaded", "only a tile that is really unloaded reports unloaded")
    squares[squareKey(3, -3, 0)] = windowSquare

    local accepted, plan = SC.BaseLife.enqueueBarricadePlan(window, "same")
    check(accepted == true, "a barricade plan queues: " .. tostring(plan))
    windowSquare.objects = {}
    local _, absent = SC.BaseWork.reconcileBarricadeJob(plan, nil)
    check(absent == "barricade_target_gone" and SC.BaseLife.blockJob(plan.id, nil, absent)
        and SC.BaseLife.job(plan.id), "one loaded miss retains the barricade job")
    squares[squareKey(3, -3, 0)] = nil
    local _, waiting = SC.BaseWork.reconcileBarricadeJob(plan, nil)
    check(waiting == "barricade_target_unloaded" and SC.BaseLife.blockJob(plan.id, nil, waiting)
        and SC.BaseLife.jobAutoRetry(plan), "an unloaded square waits and clears the earlier miss")
    squares[squareKey(3, -3, 0)] = windowSquare
    local _, missing = SC.BaseWork.reconcileBarricadeJob(plan, nil)
    check(SC.BaseLife.blockJob(plan.id, nil, missing) and SC.BaseLife.job(plan.id),
        "one loaded miss after streaming out still retains the job")
    check(SC.BaseLife.blockJob(plan.id, nil, missing) and SC.BaseLife.job(plan.id) == nil,
        "a second consecutive loaded miss removes the barricade job")
end

-- ---------------------------------------------------------------------------
-- Cancelling barricade work
-- ---------------------------------------------------------------------------

(function()
    for _, operation in ipairs({ "cancel", "disable", "remove" }) do
        local ctx = setup()
        local window = makeStorage(sq(3, -3))
        function window:getBarricadeForCharacter() return nil end
        function window:getBarricadeOnSameSquare() return nil end
        function window:getBarricadeOnOppositeSquare() return nil end
        function window:isBarricadeAllowed() return true end
        function window:IsOpen() return false end
        function window:getNorth() return true end
        local _, target = SC.BaseLife.registerMaintenanceTarget(window, "barricade")
        local job
        for _ = 1, 40 do
            local accepted, candidate = SC.BaseWork.auditMaintenance()
            if accepted and type(candidate) == "table" and candidate.type == "barricade" then job = candidate break end
        end
        check(job ~= nil, "cancellation fixture queues real maintenance")
        check(SC.BaseLife.claimJob(ctx.id).id == job.id, "cancellation fixture claims maintenance")
        local beforeOrder = SC.Commands.peek(ctx.actor).order
        tick(ctx)
        check(SC.Commands.peek(ctx.actor).workTarget.baseJobId == job.id,
            "cancellation fixture hands maintenance to the worker's build order")
        check(SC.BaseLife.barricadeJobCurrent(job.id, ctx.id, target.objectId),
            "the exact active maintenance job authorizes its worker")
        check(not SC.BaseLife.barricadeJobCurrent(job.id, "sc-another-worker", target.objectId)
                and not SC.BaseLife.barricadeJobCurrent(job.id, ctx.id, "object:replacement"),
            "neither another worker nor another object inherits that authority")
        target.enabled = false
        check(not SC.BaseLife.barricadeJobCurrent(job.id, ctx.id, target.objectId),
            "a disabled target cannot authorize its queued action")
        target.enabled = true
        local _, separate = SC.BaseLife.enqueueBarricadePlan(window, "opposite")
        check(type(separate) == "table" and separate.id ~= job.id,
            "a separate player plan on the same window remains independent")
        local exactHammer = makeItem("Base.Hammer")
        ctx.actor:getInventory():AddItem(exactHammer)
        local function act()
            if operation == "cancel" then return SC.BaseLife.cancelJob(job.id) end
            if operation == "disable" then return SC.BaseLife.setMaintenanceTargetEnabled(target.id, false) end
            return SC.BaseLife.removeMaintenanceTarget(target.id)
        end
        local originalCancel, cancellations = SC.NativeActions.cancelWork, 0
        SC.NativeActions.cancelWork = function(actor)
            cancellations = cancellations + 1
            return false, "injected_native_cancel_pending"
        end
        local accepted = act()
        check(accepted == false and cancellations > 0 and SC.BaseLife.job(job.id) ~= nil
                and SC.Commands.peek(ctx.actor).order == "work" and target.enabled == true,
            operation .. " preserves the job, mark and order until native cancellation is proved")
        SC.NativeActions.cancelWork = originalCancel
        check(act() == true and SC.BaseLife.job(job.id) == nil,
            operation .. " retires the exact maintenance job after cleanup")
        local commands = SC.Commands.peek(ctx.actor)
        check(commands.order == beforeOrder and commands.workTarget == nil
                and ctx.actor:getModData().SC_WorkBaseJobId == nil,
            operation .. " clears the saved build order and restores the worker's prior order")
        check(SC.BaseLife.job(separate.id) == separate,
            operation .. " does not cancel the separate player plan")
        check(ctx.actor:getInventory():contains(exactHammer),
            operation .. " keeps the worker's exact tool")
    end
end)()

-- ---------------------------------------------------------------------------
-- Moving the camp
-- ---------------------------------------------------------------------------

-- A camp could never be removed: its last boundary is protected and "Set
-- camp core here" only appears without a camp. Abandoning cancels running
-- work through each order's own path, takes residents off duty and removes
-- the camp, so a new core can be set somewhere else.
do
    local ctx = setup()
    local onDuty, dutyReason = SC.Commands.issue(ctx.id, "base_duty", nil, nil)
    check(onDuty == true and SC.Commands.peek(ctx.actor).order == "base_duty",
        "the abandonment fixture puts its worker on base duty: " .. tostring(dutyReason))
    local order = start(ctx, {
        operation = "dig_graves", zoneId = ctx.burial.id, requested = 2,
    })
    local manual = { id = "job:abandon-manual", type = "build", state = "manual" }
    local liveJobs = SC.BaseLife.active().jobs
    liveJobs[#liveJobs + 1] = manual
    local refused, refusedReason = SC.BaseLife.abandon()
    check(refused == false and refusedReason == "player_build_in_progress"
            and SC.BaseLife.active() ~= nil
            and SC.BaseLife.productionOrder(order.id).state ~= "cancelled",
        "a build the player is doing by hand keeps the camp and its orders untouched")
    for index = #liveJobs, 1, -1 do
        if liveJobs[index] == manual then table.remove(liveJobs, index) end
    end

    -- A cancel that still refuses keeps the camp. Work already stopped stays
    -- stopped: each system settled its own records, and restoring only the
    -- camp's would mark orders running whose runtime was dropped. A retry
    -- finishes once the refusal clears.
    local lateJob = { id = "job:abandon-late", type = "maintain", state = "pending",
        target = { x = 0, y = 0, z = 0 } }
    SC.BaseLife.active().jobs[#SC.BaseLife.active().jobs + 1] = lateJob
    local originalCancelJob = SC.BaseLife.cancelJob
    SC.BaseLife.cancelJob = function(id)
        if id == lateJob.id then return false, "injected_late_refusal" end
        return originalCancelJob(id)
    end
    local refusedLate, lateReason = SC.BaseLife.abandon()
    SC.BaseLife.cancelJob = originalCancelJob
    check(refusedLate == false and lateReason == "injected_late_refusal"
            and SC.BaseLife.active() ~= nil
            and SC.BaseLife.productionOrder(order.id).state == "cancelled"
            and SC.BaseLife.job(lateJob.id) ~= nil,
        "a late refusal keeps the camp without reviving the work it already stopped")

    local abandoned, gone = SC.BaseLife.abandon()
    local cancelled
    for _, row in ipairs(gone and gone.production and gone.production.orders or {}) do
        if row.id == order.id then cancelled = row.state == "cancelled" end
    end
    check(abandoned == true and gone.id == ctx.base.id
            and SC.BaseLife.active() == nil and cancelled == true
            and SC.BaseLife.resident(ctx.id) == nil
            and SC.BaseLife.jobFor(ctx.id) == nil
            and SC.BaseLife.summary().configured == false,
        "abandoning cancels the running order, releases its residents and removes the camp")
    local released = SC.Commands.leaveAbandonedBase(nil)
    check(released == 1 and SC.Commands.peek(ctx.actor).order == "stay",
        "a companion left on base duty stays where it stands: "
            .. tostring(released) .. "/" .. tostring(SC.Commands.peek(ctx.actor).order))

    local moved, newBase = SC.BaseLife.create(sq(5, 5), "New Camp")
    check(moved == true and newBase.id ~= gone.id
            and newBase.core.x == 5 and newBase.core.y == 5
            and #newBase.zones == 1 and newBase.zones[1].kind == "area",
        "a new camp core can be set once the old camp is abandoned")
    local exported = SC.BaseLife.export()
    SC.BaseLife.reset()
    local restored, restoreReason = SC.BaseLife.restore(exported)
    check(restored == true and SC.BaseLife.active() ~= nil
            and SC.BaseLife.active().id == newBase.id,
        "the moved camp saves and restores without the abandoned one: "
            .. tostring(restored) .. "/" .. tostring(restoreReason))
end

-- A worker busy on a camp order does not block abandoning: the order's own
-- cancel path stops the chop, the way it always has.
do
    local ctx = setup()
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 20 })
    ctx.actor.inventory:AddItem(axe)
    makeTree(sq(3, 2), 20)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id,
        requested = 1, settings = { haulLogs = false } })
    tick(ctx)
    local chopping = current(ctx.actor) ~= nil
    local abandoned, gone = SC.BaseLife.abandon()
    local cancelled
    for _, row in ipairs(gone and gone.production and gone.production.orders or {}) do
        if row.id == order.id then cancelled = row.state == "cancelled" end
    end
    check(chopping and abandoned == true and SC.BaseLife.active() == nil
            and cancelled == true and current(ctx.actor) == nil,
        "a worker in the middle of a chop does not block abandoning the camp: "
            .. tostring(abandoned) .. "/" .. tostring(gone))
end

-- An unfinished farm receipt, even one whose carrier is gone, does not block
-- abandoning: the receipts go with the camp.
do
    setup()
    local allocated = SC.BaseLife.allocateFarmReceipt({
        kind = "output", actorId = "sc-gone-forever", jobId = "job:none",
        itemType = "Base.Carrot", destinationCategory = "food",
    })
    local abandoned, reason = SC.BaseLife.abandon()
    check(allocated == true and abandoned == true and SC.BaseLife.active() == nil,
        "an unfinished farm receipt does not block abandoning: " .. tostring(reason))
end

-- A room-zone removal must inspect active work receipts even though the
-- terminal-receipt helper is defined later in the module.
do
    local ctx = setup()
    ctx.base.work.receipts[#ctx.base.work.receipts + 1] = {
        id = "work-receipt:zone-guard", destinationZoneId = ctx.lumber.id,
        phase = "carried",
    }
    local removable, reason = SC.BaseLife.canRemoveZone(ctx.lumber.id)
    check(removable == false and reason == "work_receipt_uses_zone",
        "an active work receipt blocks removing its destination zone without crashing")
end

-- Removing one terminal farm receipt must remove that exact row, not the
-- final row after Lua's and-expression discards findById's index.
do
    local ctx = setup()
    local firstOk, first = SC.BaseLife.allocateFarmReceipt({
        kind = "output", actorId = ctx.id, jobId = "job:receipt-first",
        itemType = "Base.Tomato", destinationCategory = "food",
    })
    local secondOk, second = SC.BaseLife.allocateFarmReceipt({
        kind = "output", actorId = ctx.id, jobId = "job:receipt-second",
        itemType = "Base.Carrot", destinationCategory = "food",
    })
    check(firstOk == true and secondOk == true,
        "two farm receipts are allocated before terminal cleanup")
    SC.BaseLife.updateFarmReceipt(first.id, { phase = "delivered" })
    SC.BaseLife.updateFarmReceipt(second.id, { phase = "delivered" })
    local removed = SC.BaseLife.removeFarmReceipt(first.id)
    check(removed == true and SC.BaseLife.farmReceipt(first.id) == nil
            and SC.BaseLife.farmReceipt(second.id) ~= nil,
        "removing the first terminal farm receipt preserves the second")
end

-- A farm job whose harvest is still being put away goes with the camp too.
do
    local ctx = setup()
    local farmJob = { id = "job:abandon-farm", type = "farm", state = "pending",
        target = { zoneId = ctx.lumber.id, x = 2, y = 2, z = 0 } }
    ctx.base.jobs[#ctx.base.jobs + 1] = farmJob
    local allocated = SC.BaseLife.allocateFarmReceipt({
        kind = "output", actorId = ctx.id, jobId = farmJob.id,
        itemType = "Base.Tomato", destinationCategory = "food",
    })
    -- FarmWork's own job cancel refuses while that receipt is live; abandoning
    -- releases the farmer and drops the job instead of asking it.
    local savedFarmWork = SC.FarmWork
    SC.FarmWork = {
        releaseForAbandon = function() return true end,
        cancelJob = function() return false, "farm_recovery_pending" end,
        zoneRemoved = function() return true end,
    }
    local abandoned, reason = SC.BaseLife.abandon()
    SC.FarmWork = savedFarmWork
    check(allocated == true and abandoned == true and SC.BaseLife.active() == nil,
        "a farm job with a harvest still being put away does not block abandoning: "
            .. tostring(reason))
end

-- A log weighs 9, three quarters of an average companion's Strength limit
-- (12). Sawing is a short carry checked against the physical inventory, so an
-- ordinarily equipped sawyer (4 weight) still takes one (0.26.53 review).
;(function()
    local ctx = setup()
    ctx.actor.inventory.capacity = 50
    function ctx.actor:getMaxWeight() return 12 end
    ctx.actor.inventory:AddItem(makeItem("Base.Saw", { tags = { saw = true } }))
    ctx.actor.inventory:AddItem(makeItem("Base.Hammer"))
    ctx.actor.inventory:AddItem(makeItem("Base.WaterBottle"))
    ctx.actor.inventory:AddItem(makeItem("Base.CannedPeas"))
    ctx.logsObject.container:AddItem("Base.Log")
    local order = start(ctx, {
        operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 1,
    })
    local reason
    for _ = 1, 6 do
        local _, value = tick(ctx)
        reason = value
        if SC.NativeActions.workKind(ctx.actor) == "saw_logs" then break end
    end
    local saved = SC.BaseLife.productionOrder(order.id)
    check(SC.NativeActions.workKind(ctx.actor) == "saw_logs"
            and saved and saved.state ~= "blocked",
        "a sawyer past three quarters of its Strength limit still saws one log: "
            .. tostring(reason) .. "/" .. tostring(saved and saved.blocker))
end)()

-- Reload, unrelated stock changes and local access edits preserve exact cargo.
do
    local ctx = setup()
    SC.BaseLife.beginZone("sorting_floor", sq(5, 5))
    local marked, zone = SC.BaseLife.finishZone(sq(5, 5), "Recovery floor")
    check(marked, "a recovery sorting floor is marked")
    local cargo = makeItem("Base.Hammer")
    ctx.actor.inventory:AddItem(cargo)
    local queued, job = SC.BaseLife.enqueueJob({ type = "sort_floor", assignedId = ctx.id,
        target = { zoneId = zone.id, x = 5, y = 5, z = 0,
            floorCargo = { zoneId = zone.id, itemId = cargo.nativeId, x = 5, y = 5, z = 0 } } })
    job.state, job.blocker, job.attempts = "blocked", "movement_rejected", 6
    check(queued and SC.BaseLife.restore(SC.BaseLife.export()), "the legacy parked route loads")
    job = SC.BaseLife.job(job.id)
    local deadline = job.retryAt
    check(deadline > SC_TEST_CLOCK and not SC.BaseLife.jobParked(job)
        and job.target.floorCargo.itemId == cargo.nativeId and job.assignedId == ctx.id,
        "migration schedules the same exact route and cargo")
    SC.BaseLife.noteWorkOwnershipMutation()
    check(SC.BaseLife.noteWorkAccessChanged({ x = -11, y = -11, z = 0 }) == false
        and job.retryAt == deadline, "unrelated changes keep the scheduled deadline")
    check(SC.BaseLife.noteWorkAccessChanged(sq(5, 5)) == true
        and job.retryAt == SC_TEST_CLOCK and job.target.floorCargo.itemId == cargo.nativeId,
        "a local access edit wakes the same receipt")
end

-- Search every bounded slice before saying a tool is missing. Axes can
-- legitimately be sorted to Weapons, and every borrowed tool returns home.
do
    local ctx = setup()
    local weapons = makeStorage(sq(2, -1))
    check(SC.BaseLife.registerStorage(weapons, "weapons"), "a weapons tool fallback registers")
    for _ = 1, 180 do weapons.container:AddItem(makeItem("Base.Paperclip")) end
    local axe = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 20 })
    weapons.container:AddItem(axe)
    local tree = makeTree(sq(3, 2), 10)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id,
        requested = 1, settings = { haulLogs = false } })
    local searching, missing = 0, false
    for _ = 1, 24 do
        local _, reason = tick(ctx)
        if reason == "production_tool_scanning" then searching = searching + 1 end
        if reason == "missing_tool:choptree" then missing = true end
        if SC.NativeActions.workKind(ctx.actor) == "chop_tree" then break end
    end
    check(searching > 0 and not missing and SC.NativeActions.workKind(ctx.actor) == "chop_tree"
            and ctx.actor.primary == axe and axe.container == ctx.actor.inventory,
        "an axe beyond a crowded Weapons shelf is discovered without a false missing-tool block")
    current(ctx.actor):animEvent("ChopTree")
    check(tree.removed, "the borrowed exact axe fells the real fixture tree")
    current(ctx.actor):perform()
    for _ = 1, 12 do
        tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "completed" then break end
    end
    check(axe.container == weapons.container
            and axe.modData.LF_ProductionToolKey == nil
            and SC.BaseLife.productionOrder(order.id).state == "completed",
        "felling completes only after the same borrowed axe is returned physically")
end

-- A tool key never replaces an outstanding exact loan when that tool breaks.
do
    local ctx = setup()
    local first = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 20 })
    ctx.toolsObject.container:AddItem(first)
    makeTree(sq(3, 2), 10)
    local order = start(ctx, { operation = "fell_trees", zoneId = ctx.lumber.id,
        requested = 1, settings = { haulLogs = false } })
    for _ = 1, 12 do
        local _, reason = tick(ctx)
        if reason == "production_tool_taken" then break end
    end
    local job = SC.BaseLife.jobFor(ctx.id)
    check(first.container == ctx.actor.inventory and job.target.productionTools.choptree,
        "an axe is borrowed before its breakage")
    first.broken = true
    local replacement = makeItem("Base.Axe", { tags = { choptree = true }, treeDamage = 30 })
    ctx.toolsObject.container:AddItem(replacement)
    local returnedFirst, lostLoan = false, false
    for _ = 1, 24 do
        tick(ctx)
        if first.container == ctx.toolsObject.container then returnedFirst = true end
        if replacement.container == ctx.actor.inventory then
            if not returnedFirst then lostLoan = true end
            break
        end
        if first.container == ctx.actor.inventory
            and (not job.target.productionTools
                or job.target.productionTools.choptree.itemId ~= first.nativeId) then lostLoan = true end
    end
    check(returnedFirst and not lostLoan and replacement.container == ctx.actor.inventory,
        "a broken borrowed axe returns physically before its replacement can overwrite the receipt")
end

-- Cancelling can accept a newer order without teleporting a borrowed saw.
-- Its saved return obligation remains claimable after cancellation and load.
do
    local ctx = setup()
    local saw = makeItem("Base.Saw", { tags = { saw = true } })
    ctx.toolsObject.container:AddItem(saw)
    ctx.logsObject.container:AddItem(makeItem("Base.Log"))
    local order = start(ctx, { operation = "saw_planks", sourceStorageId = ctx.logs.id,
        destinationStorageId = ctx.planks.id, requested = 3 })
    for _ = 1, 10 do
        local _, reason = tick(ctx)
        if reason == "production_tool_taken" then break end
    end
    local job = SC.BaseLife.jobFor(ctx.id)
    check(saw.container == ctx.actor.inventory and job.target.productionTools.saw.itemId == saw.nativeId,
        "the exact saw loan is saved at verified withdrawal")
    local originalRestore = SC.BaseWork.restoreToStorage
    SC.BaseWork.restoreToStorage = function() error("tool return must not teleport") end
    check(SC.BaseLife.cancelProductionOrder(order.id), "cancellation accepts the deferred tool obligation")
    SC.BaseWork.restoreToStorage = originalRestore
    check(saw.container == ctx.actor.inventory and SC.BaseLife.job(job.id) ~= nil
            and job.target.toolReturnOnly and SC.Production.toolReserved(saw)
            and SC.WorkTransport.foreignProtected(saw, ctx.actor)
            and SC.WorkTransport.isCargoProtected(saw, ctx.actor, "surplus_sort"),
        "cancelled work preserves the carried saw and its independent pending return")
    for _ = 1, (SC.GameplayUtil.config("productionOrderRecordLimit")) + 2 do
        local newer = start(ctx, { operation = "saw_planks", sourceStorageId = ctx.logs.id,
            destinationStorageId = ctx.planks.id, requested = 1 })
        check(SC.BaseLife.cancelProductionOrder(newer.id), "newer unused history can be cancelled")
    end
    check(SC.BaseLife.productionOrder(order.id) ~= nil and SC.Production.toolReserved(saw),
        "history pruning retains a cancelled order until its exact borrowed tool is returned")
    local saved = SC.BaseLife.export()
    check(SC.BaseLife.restore(saved), "a cancelled order's pending loan survives save/load")
    check(SC.BaseLife.setDuty(ctx.id, false), "a newer order may take the borrower off duty")
    local _, offDutyReason = tick(ctx)
    check(offDutyReason == "not_on_base_duty" and saw.container == ctx.actor.inventory,
        "a pending return never overrides the worker's newer order")
    SC.BaseLife.setDuty(ctx.id, true)
    saw.nativeId = saw.nativeId + 100000 -- companion inventory restore can rebuild native IDs
    local duplicate = makeItem("Base.Saw", { tags = { saw = true } })
    duplicate.modData.LF_ProductionOrderId = order.id
    duplicate.modData.LF_ProductionToolKey = "saw"
    ctx.actor.inventory:AddItem(duplicate)
    check(SC.Production.toolReserved(duplicate) == false,
        "reusing an order/key marker never reserves an unrelated saw of the same type")
    check(SC.WorkTransport.foreignProtected(duplicate, ctx.actor) == false
            and SC.WorkTransport.isCargoProtected(duplicate, ctx.actor, "surplus_sort") == false,
        "stale tool markers cannot fall through to an unrelated live production reservation")
    duplicate.modData.LF_ItemStableId = saw.modData.LF_ItemStableId
    local _, ambiguousReason = tick(ctx)
    check(ambiguousReason == "production_tool_loan_ambiguous"
            and saw.container == ctx.actor.inventory and duplicate.container == ctx.actor.inventory,
        "duplicate saved tool markers fail closed rather than selecting a replacement")
    ctx.actor.inventory:Remove(duplicate)
    check(SC.BaseLife.retryJob(job.id), "the existing Retry control also retries a cancelled loan return")
    for _ = 1, 12 do
        tick(ctx)
        if SC.BaseLife.job(job.id) == nil then break end
    end
    check(saw.container == ctx.toolsObject.container and SC.BaseLife.job(job.id) == nil
            and countType(ctx.planksObject.container, "Base.Plank") == 0
            and countType(ctx.logsObject.container, "Base.Log") == 1,
        "resumed duty physically returns the saw without restarting cancelled production")
end

-- Metadata cleanup is ordinary production work, not a fabricated completion.
-- It wins the next free duty slot without stealing another active lease.
do
    local ctx = setup()
    local order = start(ctx, { operation = "collect_bodies", zoneId = ctx.burial.id,
        requested = 1, settings = { fromCamp = true, withBelongings = false } })
    SC.BaseLife.recordProductionProgress(order.id, 1)
    local productionJob
    for _, job in ipairs(ctx.base.jobs) do
        if job.type == "production" and job.target.orderId == order.id then productionJob = job end
    end
    productionJob.blocker = "expired_job_subsystem_owned"
    local queued, other = SC.BaseLife.enqueueJob({ type = "sort", priority = 5,
        assignedId = ctx.id, target = { x = 0, y = 0, z = 0 } })
    other.state, other.reservedBy, other.leaseUntil = "active", ctx.id, SC_TEST_CLOCK + 45000
    check(queued and SC.Production.settlementFor(ctx.actor) == productionJob
            and SC.BaseLife.claimJob(ctx.id) == other,
        "settlement facts never displace a currently owned active commitment")
    SC.BaseLife.releaseJob(other.id, ctx.id, "finished_commitment")
    check(SC.BaseLife.claimJob(ctx.id) == productionJob,
        "quota-complete recovered production wins the next free duty slot over routine sorting")
    local before = SC.BaseLife.productionCounters().bodiesBuried
    for _ = 1, 12 do
        tick(ctx)
        if SC.BaseLife.productionOrder(order.id).state == "completed" then break end
    end
    check(SC.BaseLife.productionOrder(order.id).state == "completed"
            and SC.BaseLife.productionCounters().bodiesBuried == before,
        "normal production settlement closes the old order without inventing another burial")
end

do
    local status = SC.Persistence.restoreStatus
    SC.Persistence.restoreStatus = function() return true end
    for _, count in ipairs({1, 2}) do
        local ctx = setup({workers = count})
        local ids = {ctx.id}
        if count == 2 then ids[2] = ctx.actors[2].modData.SC_Id end
        local order = start(ctx, {operation = "dig_graves", zoneId = ctx.burial.id,
            requested = 2, workers = ids})
        local job = ctx.base.jobs[1]
        job.state, job.reservedBy, job.leaseUntil = "active", ctx.id, 0
        local record = SC.Registry.byId(ctx.id)
        record.actor = nil
        check(not SC.BaseWork.reconcileExpiredJob(job, ctx.id) and job.state == "active",
            "dormant production worker retains its order")
        record.actor = ctx.actor
        SC.Registry.unregister(ctx.actor)
        check(SC.BaseLife.jobFor(ctx.id) == nil and job.state == "cancelled"
            and order.completed == 0, "production lease releases a retired worker without a fabricated unit")
        check(#order.workers == count - 1 and #ctx.base.jobs == count - 1
            and (count == 1 and order.state == "cancelled" or count == 2 and order.state == "running"
            and ctx.base.jobs[1].assignedId == ids[2]), "only the lost production worker is removed")
    end
    SC.Persistence.restoreStatus = status
end

do
    local status = SC.Persistence.restoreStatus
    SC.Persistence.restoreStatus = function() return true end
    local ctx = setup({})
    local old = start(ctx, {operation="dig_graves", zoneId=ctx.burial.id, requested=2})
    local oldTool = makeItem("Base.Saw")
    oldTool.modData.LF_ProductionOrderId, oldTool.modData.LF_ProductionToolKey = old.id, "saw"
    assert(SC.BaseLife.cancelProductionOrder(old.id))
    assert(SC.BaseLife.abandon())
    ctx = setup({keepDocument=true})
    local nextOrder = start(ctx,{operation="dig_graves",zoneId=ctx.burial.id,requested=2})
    check(nextOrder.id ~= old.id and not SC.Production.toolReserved(oldTool)
        and oldTool.modData.LF_ProductionOrderId==nil and oldTool.modData.LF_ProductionToolKey==nil,
        "an unloaded saw from a prior camp never carries a later camp's production loan")
    SC.Persistence.restoreStatus = status
end

print("PRODUCTION_HARNESS_PASS checks=" .. tostring(checks))
