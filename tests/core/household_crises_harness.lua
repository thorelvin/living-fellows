-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Life, Factions, Contracts = SC.FactionLife, SC.Factions, SC.FactionContracts
local hour, checks, removed = 240, 0, {}
local people, houses, squares = {}, {}, {}
local camp, nativeBed, bedStatus, requested, moves
local topFloor, gridLookups = 0, 0
local houseBuilding = {
    getDef = function()
        return { getMinLevel = function() return 0 end,
            getMaxLevel = function() return topFloor end }
    end,
}
local player = { x = 101, y = 100, z = 0, id = "player" }

local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. message)
end

local function square(x, y, z)
    local key = tostring(x) .. "," .. tostring(y) .. "," .. tostring(z)
    if not squares[key] then
        squares[key] = { x = x, y = y, z = z, key = key, building = houseBuilding,
            getBuilding = function(self) return self.building end }
    end
    return squares[key]
end

local gameTime = {
    getWorldAgeHours = function() return hour end,
    getTimeOfDay = function() return hour % 24 end,
}
function getGameTime() return gameTime end
function getPlayer() return player end

SC.Config = { get = function(key) return key == "debugSpawnEnabled" and true or nil end }
local function distance(a, b)
    if not a or not b then return math.huge end
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

SC.GameplayUtil = {
    nowMs = function() return hour * 3600000 end,
    distance = distance,
    position = function(value) if value then return value.x, value.y, value.z end end,
    squareKey = function(value) return value.key end,
    loadedSquare = function(value) return square(value.x, value.y, value.z) end,
    gridSquare = function(x, y, z)
        gridLookups = gridLookups + 1
        return square(x, y, z)
    end,
    squareObjects = function(value, visit)
        for _, object in ipairs(value.objects or {}) do visit(object) end
    end,
    isSquareFree = function(value) return value ~= nil and not value.blocked end,
    roomName = function(value) return value.room end,
    isDead = function(value) return value.dead == true end,
    idOf = function(value) return value.id end,
    inventory = function(value) return value and value.inventory end,
    itemType = function(value) return value.type end,
    call = function(value, method, ...)
        if value and type(value[method]) == "function" then
            return value[method](value, ...), true
        end
        return nil, false
    end,
    canSee = function(observer) return observer.blockSight ~= true end,
    stop = function() return true end,
    move = function(actor, _, action)
        moves = action
        if action.action == "rest_bed" then
            check(actor.id ~= nil and action.object.id ~= nil, "uses the actual bed object")
        end
        return true, action.action
    end,
    say = function() return true end,
}
SC.Registry = { byId = function(id) return people[id] end }
Factions.group = function(id) return houses[id] end
SC.FactionWorld = { onGroupRemoved = function(id) removed[#removed + 1] = id end }
SC.BaseLife = {
    active = function() return camp end,
    isInside = function(point) return point.x >= 109 and point.x <= 113 and point.y >= 99 and point.y <= 102 end,
}
SC.Navigation = { request = function(_, target, mode, intent)
    requested = { target = target, mode = mode, intent = intent }
    return true, "path_requested"
end }
nativeBed = { id = "bed", rank = 1 }
square(100, 100, 0).objects = { nativeBed }
SC.Downtime = { sleepPriority = function(object) return object.rank end }
SC.BedGeometry = { occupant = function(object) return object.occupied end }
SC.NativeActions = {
    bedStatus = function() return bedStatus end,
    leaveSeating = function(actor) actor.onBed = false return true end,
}

local function house(id, standing)
    local group = { id = id, name = id, archetype = "barricaded_household",
        lifecycle = "settled", standing = standing or "Trusted", discovered = true, jobs = {},
        house = { anchor = { x = 100, y = 100, z = 0 },
            bounds = { x1 = 99, x2 = 102, y1 = 98, y2 = 104 },
            interior = { { x = 102, y = 100, z = 0 } } },
        members = {} }
    for index, role in ipairs({ "leader", "watch" }) do
        local actor = { x = 100, y = 100 + index, z = 0, id = id .. ":" .. index, inventory = {} }
        function actor:isOnBed() return self.onBed end
        function actor:setVariable(key, value) self[key] = value end
        people[actor.id] = { actor = actor, factionId = id, factionRole = role }
        group.members[index] = { key = role, actorId = actor.id, role = role, alive = true }
    end
    houses[id] = group
    Life.initialize(group)
    return group, people[id .. ":1"].actor, people[id .. ":2"].actor
end

local function crisis(group, fields)
    group.life.crisis.active = fields
    fields.startedHour = hour
    fields.state = "active"
    return fields
end

local function advance(group, hours)
    hour = hour + hours
    group.life.nextPulseAt = nil
    group.life.resources.level = "Critical"
    group.life.resources.levels = { medicine = "Critical" }
    group.life.resources.lastAuditHour = hour
    check(Life.pulseGroup(group, player), "normal faction life pulse succeeds")
end

local serious, patient, watch = house("serious")
local illness = crisis(serious, { kind = "illness", target = "leader", severity = 60 })
serious.social = { contract = { cooldownUntilHour = hour + 300, history = {},
    offer = { kind = "medical", status = "offered", targetMemberKey = "watch" } } }
advance(serious, 35.99)
check(illness.state ~= "laid_up", "severity 60 remains mobile before 36 hours")
advance(serious, .01)
check(illness.state == "laid_up", "severity 60 lays the resident up at 36 hours")
check(illness.laidUpUntilHour - hour >= 48 and illness.laidUpUntilHour - hour <= 96,
    "saved 2–4-day deadline is bounded from the actual illness threshold")
check(Life.summary(serious).routines.leader == "laid_up", "the routine reports laid up")
check(not Life.canTrade(serious, patient) and Life.canTrade(serious, watch),
    "sick resident leaves trade to the healthy household member")
local talking, representative = Life.canTalk(serious, player)
check(talking and representative == watch, "healthy housemate answers at the door")
local intent = Life.intentFor(patient, serious, player, {})
check(intent.mode == "life_laid_up", "bed rest takes priority over watch")
check(Life.updateActor(patient, player, {}, intent, serious)
    and Life.updateActor(patient, player, {}, intent, serious)
    and moves.action == "rest_bed" and moves.object == nativeBed,
    "native bed action uses mattress outside the safe spawn tiles")
bedStatus, patient.onBed = "entered", true
check(Life.updateActor(patient, player, {}, intent, serious) and patient.OnBedAnim == "Asleep",
    "native mattress pose settles before sleep rendering is set")
check(Contracts.initialize(serious).contract.offer.targetMemberKey == "leader",
    "medical offer targets the patient even with a different old medical offer")
local saved = illness.laidUpUntilHour
check(Life.validate(serious), "the full rest deadline survives save validation")
illness.laidUpUntilHour = illness.startedHour + 30
check(not Life.validate(serious), "an early malformed lay-up deadline is rejected")
illness.laidUpUntilHour = saved
advance(serious, 12)
check(illness.laidUpUntilHour == saved and illness.state == "laid_up", "pulses cannot extend bed rest")
check(Life.resolveCrisis(serious, "player_help", "illness"), "the medical aid completion resolves illness")
advance(serious, .1)
intent = Life.intentFor(patient, serious, player, {})
check(intent.mode ~= "life_laid_up", "treatment restores ordinary action choice")
Life.updateActor(patient, player, {}, intent, serious)
check(not patient.onBed and not serious.members[1].householdLeaving, "treated resident exits bed and stays home")

local untreated = house("untreated")
local linger = crisis(untreated, { kind = "illness", target = "watch", severity = 75 })
advance(untreated, 36)
local medical = Contracts.initialize(untreated).contract.offer
check(medical.kind == "medical" and medical.targetMemberKey == "watch", "new medical offer uses actual patient")
local social = untreated.social
medical.status, social.contract.active, social.contract.offer = "active", medical, nil
social.promises = { { id = medical.id, status = "active" } }
advance(untreated, linger.laidUpUntilHour - hour - .01)
check(not untreated.members[2].householdLeaving, "resident stays until saved deadline")
advance(untreated, .011)
check(untreated.members[2].householdLeaving and untreated.lifecycle == "settled"
    and untreated.members[2].alive, "one untreated resident leaves alive")
check(social.contract.active == nil and social.promises[1].status == "patient_departed"
    and social.trade.brokenPromises == 0, "medical promise closes without blaming the player")
Factions.retireHouseholdMember = function() return false end
requested = nil
local leaving = people[untreated.members[2].actorId].actor
check(Life.updateActor(leaving, player, {}, Life.intentFor(leaving, untreated, player, {}), untreated)
    and requested.mode == "walk" and requested.intent.action == "faction_leave_household",
    "visible resident uses the normal walking request")

local mild = house("mild")
crisis(mild, { kind = "illness", target = "leader", severity = 59 })
advance(mild, 36)
check(not mild.life.crisis.active and mild.life.crisis.history[1].outcome == "illness_stabilized",
    "severity 59 keeps existing recovery behavior")

topFloor, bedStatus, moves = 1, nil, nil
local occupiedBed = { id = "occupied mattress", rank = 1, occupied = true }
local otherHouseBed = { id = "adjacent upstairs mattress", rank = 1 }
local upstairsBed = { id = "vacant upstairs mattress", rank = 1 }
square(100, 100, 0).objects = { occupiedBed }
local neighbouring = square(100, 100, 1)
neighbouring.building, neighbouring.objects = {}, { otherHouseBed }
square(102, 103, 1).objects = { upstairsBed }
local twoStorey, upstairsPatient = house("two-storey")
crisis(twoStorey, { kind = "illness", target = "leader", severity = 60 })
advance(twoStorey, 36)
local upstairsIntent = Life.intentFor(upstairsPatient, twoStorey, player, {})
local passes = 0
while not moves and passes < 4 do
    passes, gridLookups = passes + 1, 0
    Life.updateActor(upstairsPatient, player, {}, upstairsIntent, twoStorey)
    check(gridLookups <= 24, "bed search respects the per-update square budget")
end
check(passes > 1 and moves and moves.object == upstairsBed,
    "scans occupied and upstairs tiles but only chooses the vacant bed in this building")
upstairsPatient.z, requested = 1, nil
advance(twoStorey, twoStorey.life.crisis.active.laidUpUntilHour - hour + .25)
local departure = Life.intentFor(upstairsPatient, twoStorey, player, {})
check(departure.mode == "life_departure"
    and Life.updateActor(upstairsPatient, player, {}, departure, twoStorey)
    and requested.target.z == 0, "an untreated upstairs patient walks down to a usable outdoor floor")

local stash = house("stash")
local container = { { type = "Base.Bandage" }, { type = "Base.Pills" } }
SC.HouseholdStash = { container = function(value) if value == stash then return container end end }
check(Life.auditResources(stash, true) and stash.life.resources.counts.medicine == 2
    and stash.life.resources.source == "inventory_and_stash", "loaded stash participates in bounded totals")
SC.HouseholdStash.container = function() return nil end
check(Life.auditResources(stash, true) and stash.life.resources.counts.medicine == 0,
    "unloaded stash is never guessed from a stale holder")

camp = { core = square(110, 100, 0), zones = { { kind = "area", x1 = 109, x2 = 113, y1 = 99, y2 = 102, z = 0 } } }
local accepted = house("accepted", "Tolerated")
accepted.stash = { token = "untouched" }
crisis(accepted, { kind = "supply_collapse", resource = "food" })
advance(accepted, 47.75)
check(not Life.shelterOffer(accepted, player), "no shelter offer before the 48-hour cutoff")
advance(accepted, .25)
check(Life.shelterOffer(accepted, player), "eligible household asks right at 48 hours")
player.blockSight = true
check(not Life.replyToShelterOffer(accepted.id, player, true), "no remote or hidden acceptance")
player.blockSight = false
SC.GameplayUtil.edgeBlocked = function() return true end
check(Life.replyToShelterOffer(accepted.id, player, true), "accept through the same public action as UI with the gate shut")
SC.GameplayUtil.edgeBlocked = nil
check(accepted.lifecycle == "departed" and not Factions.isActiveGroup(accepted)
    and accepted.departure.destination.x == 108 and accepted.stash.token == "untouched",
    "accepted move frees old claim, leaves belongings, and routes to the nearest exterior camp edge")
check(accepted.members[1].householdLeaving and accepted.members[2].householdLeaving
    and accepted.members[1].alive and accepted.members[2].alive, "each survivor is staged separately")
check(not Life.replyToShelterOffer(accepted.id, player, true), "duplicate acceptance is refused")

local declined = house("declined")
crisis(declined, { kind = "supply_collapse", resource = "food" })
advance(declined, 48)
check(Life.replyToShelterOffer(declined.id, player, false)
    and not declined.departure.destination, "refusal starts normal walking departure")

local wary = house("wary", "Wary")
crisis(wary, { kind = "supply_collapse", resource = "food" })
advance(wary, 48)
check(wary.lifecycle == "departed" and not wary.departure.destination
    and not Life.shelterOffer(wary, player), "wary household leaves without an offer")

local ignored = house("ignored")
crisis(ignored, { kind = "supply_collapse", resource = "food" })
advance(ignored, 48)
local expiry = ignored.life.crisis.active.replyUntilHour
advance(ignored, expiry - hour)
check(ignored.lifecycle == "departed" and not ignored.departure.destination,
    "unanswered shelter offer expires into ordinary departure")
check(#removed == 4, "each abandoned house retires its world relations once")

camp = nil
local noCamp = house("no-camp")
crisis(noCamp, { kind = "supply_collapse", resource = "food" })
advance(noCamp, 48)
check(noCamp.lifecycle == "departed" and noCamp.departure.destination == nil,
    "no camp means no shelter offer")

-- A lone resident who walks out sick leaves an empty house. Its open
-- contract and map marker close with it, as an abandonment does.
local lone = house("lone")
lone.members[2].alive, lone.history = false, {}
check(Contracts.debugOffer("lone", "supply"), "the lone resident offers a supply job")
local loneSocial = lone.social
local loneJob = loneSocial.contract.offer
loneJob.status, loneSocial.contract.active, loneSocial.contract.offer = "active", loneJob, nil
loneSocial.promises = { { id = loneJob.id, status = "active" } }
local loneIllness = crisis(lone, { kind = "illness", target = "leader", severity = 75 })
advance(lone, 36)
advance(lone, loneIllness.laidUpUntilHour - hour + .01)
check(lone.members[1].householdLeaving and Factions.isActiveGroup(lone)
    and loneSocial.contract.active == loneJob, "the untreated lone resident sets out")
Factions.finishHouseholdMemberDeparture(lone, lone.members[1], "household_resident_left")
check(lone.lifecycle == "departed" and loneSocial.contract.active == nil
    and loneSocial.promises[1].status == "household_departed"
    and loneSocial.access.state == "denied",
    "the empty house closes its contract without blame")

-- Bandit extortion names what the bandits take as the shortage, but the
-- counted levels stay real: a restocked household recovers from a supply
-- collapse, and a worse real shortage keeps its own name.
local function stockedShelf(includeWater)
    local list = {}
    local function add(itemType, count, category)
        for _ = 1, count do
            list[#list + 1] = { type = itemType,
                getCategory = category and function() return category end or nil }
        end
    end
    add("Base.Bread", 5, "Food")
    if includeWater then add("Base.WaterBottle", 5) end
    add("Base.Bandage", 3)
    add("Base.Plank", 3)
    add("Base.Bullets9mm", 5)
    add("Base.Hammer", 3)
    return list
end
local shelves, pressures = {}, {}
SC.HouseholdStash = { container = function(value) return shelves[value] end }
SC.FactionExtortion = { resourcePressure = function(value) return pressures[value] end }
local function recoveringHousehold(id, pressure)
    local group = house(id)
    shelves[group], pressures[group] = stockedShelf(true), pressure
    crisis(group, { kind = "supply_collapse", resource = "water" })
    local started = hour
    hour = hour + 6.5
    group.life.nextPulseAt, group.life.resources.lastAuditHour = nil, nil
    Life.pulseGroup(group, player)
    hour = started
    return group
end
local ordinary = recoveringHousehold("restocked-free", nil)
check(ordinary.life.crisis.active == nil and ordinary.life.resources.level == "Stable",
    "a restocked household recovers from its supply collapse")
local squeezed = recoveringHousehold("restocked-squeezed", "food")
check(squeezed.life.crisis.active == nil and squeezed.life.resources.level == "Stable",
    "an extorted household restocked to the same level recovers as well")
check(squeezed.life.resources.shortage == "food" and squeezed.life.resources.levels.food == "Stable",
    "with nothing worse, the shortage names what the bandits take without changing its level")
local thirsty = house("thirsty-squeezed")
shelves[thirsty], pressures[thirsty] = stockedShelf(false), "food"
check(Life.auditResources(thirsty, true) and thirsty.life.resources.level == "Critical"
    and thirsty.life.resources.shortage == "water" and thirsty.life.resources.levels.food == "Stable",
    "a real critical water shortage keeps its name under extortion")
check(Life.debugTriggerCrisis(thirsty.id, "supply_collapse")
    and thirsty.life.crisis.active.resource == "water",
    "the supply collapse asks for the water that is really missing")
SC.HouseholdStash, SC.FactionExtortion = nil, nil

print("household crises checks=" .. checks)
