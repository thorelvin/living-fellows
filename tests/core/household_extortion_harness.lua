-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Extortion, Toll = SC.FactionExtortion, SC.BanditToll
local checks, now, wallTime, starts, stops = 0, 100, 0, 0, 0
local function check(value, message)
    checks = checks + 1
    assert(value, "household extortion check " .. checks .. ": " .. message)
end

local home = { id = "home-0001", name = "The Creek House", archetype = "barricaded_household",
    house = { anchor = { x = 0, y = 0, z = 0 } }, extortion = nil, members = {},
    life = { personality = { primary = "Resourceful" },
        resources = { level = "Stable", levels = { food = "Stable", ammunition = "Stable" } } } }
local camp = { id = "camp-0001", name = "The County Men", archetype = "bandit_camp",
    house = { anchor = { x = 150, y = 0, z = 0 }, bounds = {} }, members = {},
    bandit = { stash = { locator = { x = 150, y = 0, z = 0 } } } }
local farther = { id = "camp-0002", archetype = "bandit_camp",
    house = { anchor = { x = 151, y = 0, z = 0 } } }
local third = { id = "camp-0003", archetype = "bandit_camp",
    house = { anchor = { x = 142, y = 0, z = 0 } }, members = {} }
local groups = { [home.id] = home, [camp.id] = camp, [farther.id] = farther }
local player, actors, speeches = { x = 61, y = 0, z = 0 }, {}, {}
local stash, cache = { items = {} }, { items = {} }
local loaded, partyStatus, sight, capacity, mode, pending = true, "pending", true, true, "ready", false
local function addMember(group, key, role, x, y)
    local actor = { id = group.id .. ":" .. key, x = x, y = y, z = 0, inventory = { items = {} } }
    local member = { key = key, role = role, actorId = actor.id }
    actors[actor.id] = { actor = actor }
    group.members[#group.members + 1] = member
    return actor, member
end

local leader, lead = addMember(home, "leader", "leader", 8, 0)
local watch, guard = addMember(home, "watch", "watch", 8, 1)
local collector, raider = addMember(camp, "collector", "leader", 7, 0)
local other, second = addMember(camp, "second", "watch", 7, 1)
local spareActor, spare = addMember(camp, "spare", "builder", 150, 1)

function getGameTime() return { getWorldAgeHours = function() return now end } end
local function position(p) return p and p.x, p and p.y, p and p.z end
local function distanceSq(a, b)
    if not a or not b then return math.huge end
    return (a.x - b.x)^2 + (a.y - b.y)^2 + 9 * ((a.z or 0) - (b.z or 0))^2
end
local function contains(holder, item)
    for _, otherItem in ipairs(holder.items) do if otherItem == item then return true end end
    return false
end
local function move(from, to, item)
    for index, value in ipairs(from.items) do
        if value == item then
            table.remove(from.items, index)
            to.items[#to.items + 1] = item
            return true
        end
    end
    return false, "item_missing"
end
SC.GameplayUtil = {
    position = position, loadedSquare = function(p) if loaded then return p end end,
    squareOf = function(a) return a end, isDead = function(a) return a.dead == true end,
    isValidActor = function(a) return a.dead ~= true end,
    inventory = function(a) return a.inventory end,
    distanceSq = distanceSq, distance = function(a,b) return math.sqrt(distanceSq(a,b)) end,
    canSee = function() return sight end, sameFloor = function(a,b) return a.z == b.z end,
    nowMs = function() return wallTime end, stableHash = function() return 12 end,
    modData = function(item) return item.data end,
    call = function(obj, method)
        local callback = obj and obj[method]
        if type(callback) == "function" then return callback(obj), true end
    end,
    itemType = function(item) return item.kind end, itemName = function(item) return item.kind end,
    itemStableId = function(item, create) if create then item.data.id = item.id end return item.data.id end,
    inventoryItems = function(c) return c.items end,
    containerHasRoom = function() return capacity end, containerContainsIdentity = contains,
    transferItemVerified = move, directInteractionAccess = function() return true end,
}
SC.Registry = { byId = function(id) return actors[id] end }
SC.HouseholdStash = { container = function() return stash end }
SC.Factions = {
    group = function(id) return groups[id] end,
    list = function() local result = {} for _, group in pairs(groups) do result[#result + 1] = group end return result end,
    member = function(group, key) for _, member in ipairs(group.members) do if member.key == key then return member end end end,
    memberIsPresent = function(member)
        return member ~= nil and member.alive ~= false and not member.departed and not member.away
    end,
    isActiveGroup = function(group) return group ~= nil and group.lifecycle ~= "destroyed" and group.lifecycle ~= "dispersed" end,
    resolveQuestContainer = function() return cache end,
}
local earshot = true
SC.FactionBehavior = {
    sayExtortion = function(actor, _, topic)
        if not earshot then return false end
        speeches[#speeches + 1] = { actor = actor, topic = topic }
        return true
    end,
}
SC.FactionLife = { canTrade = function(_, actor) return not actor.sick end }
SC.Trade = {
    itemCategory = function(item) return item.category end,
    usableTollSupply = function(item) return not item.bad end,
    hasPendingFaction = function() return pending end,
}
SC.FactionCollection = {
    start = function(homeGroup, campGroup)
        starts = starts + 1
        if mode == "cap" then return false, "collection_actor_cap" end
        campGroup.extortionCollection = { homeId = homeGroup.id }
        return true
    end,
    update = function() return partyStatus end,
    finish = function(_, campGroup) stops = stops + 1 campGroup.extortionCollection = nil end,
    meetingPoint = function() return { x = 7, y = 0, z = 0 } end,
    includes = function(group,member) return group == camp and (member == raider or member == second) end,
    actor = function(_, index)
        if index == 1 then return collector, raider end
        return other, second
    end,
}
local function item(id, category, protected, favorite)
    local value = { id = id, kind = "Base." .. id, category = category,
        data = protected and { LF_QuestReward = true } or {} }
    function value:hasModData() return true end
    function value:isFavorite() return favorite == true end
    return value
end

check(not Extortion.pulse(home, player, wallTime) and home.extortion.campId == camp.id,
    "camp 150 tiles away pairs and the camp at 151 does not")
check(home.extortion.nextDueHour == 172 and starts == 0 and Extortion.validate(home),
    "first collection is due in exactly three days")
groups[third.id] = third
now = 171.9
check(not Extortion.pulse(home, player, wallTime) and starts == 0 and home.extortion.campId == camp.id,
    "a new closer camp cannot steal a current collection schedule")
now, loaded = 172, false
check(Extortion.pulse(home, player, wallTime) and home.extortion.lastOutcome == "abstract"
    and starts == 0 and home.extortion.nextDueHour == 244 and home.extortion.pressure == "food",
    "off-screen collection applies pressure without a native party or item movement")
check(home.life.resources.shortage == "food" and Extortion.resourcePressure(home) == "food"
    and home.life.resources.level == "Stable" and home.life.resources.levels.food == "Stable",
    "abstract collection names the shortage without faking the counted level")
player.x, loaded, earshot = 5, true, false
check(not Extortion.pulse(home, player, wallTime) and #speeches == 0 and home.extortion.fearPending == true,
    "a warning that nobody hears stays pending")
earshot = true
check(not Extortion.pulse(home, player, wallTime) and speeches[1].topic == "extortion_afraid"
    and home.extortion.fearPending == nil,
    "approaching the loaded house delivers one deferred warning")
player.x, now, mode = 60, 244, "cap"
local okay, reason = Extortion.pulse(home, player, wallTime)
check(not okay and reason == "collection_actor_cap" and home.extortion.nextDueHour == now and starts == 1,
    "nearby full native actor cap leaves the collection due")
wallTime, mode = 100, "ready"
check(not Extortion.pulse(home, player, wallTime) and starts == 1, "blocked party waits before retry")
wallTime = 5200
home.life.resources.level, home.life.resources.shortage = "Critical", "water"
check(Extortion.pulse(home, player, wallTime) and home.extortion.stage == "travelling"
    and Extortion.validate(home), "exact edge distance starts the witnessed party once")
check(home.life.resources.shortage == "water" and home.life.resources.level == "Critical",
    "a worse real shortage keeps its name when the bandits come")
home.life.resources.level, home.life.resources.shortage = "Stable", "food"
partyStatus = "arrived"
check(Extortion.pulse(home, player, wallTime) and home.extortion.stage == "meeting"
    and home.extortion.representativeKey == lead.key and Extortion.validate(home),
    "ordinary household's leader goes to the door")
check(Extortion.householdIntent(leader, home, lead).mode == "extortion_handover"
    and Extortion.householdIntent(watch, home, guard) == nil, "only assigned leader approaches")
check(not Extortion.activeRaid(home, camp, lead, raider), "peaceful visit owns no combat allegiance")
local kept, fav = item("reward", "food", true), item("favorite", "food", false, true)
local a, b = item("beans", "food"), item("lentils", "food")
stash.items = { kept, fav, a, b }
sight = false
check(not Extortion.pulse(home, player, wallTime) and #stash.items == 4, "a wall blocks the handover")
local occupied, open = { x = 7, y = 1, z = 0 }, { x = 6, y = 0, z = 0 }
SC.GameplayUtil.movingBlocker = function(square) return square == occupied and other or nil end
local survey, requested
SC.Navigation = {
    interactionTargets = function(actor, target, options)
        survey = { actor = actor, target = target, options = options }
        return { occupied, open }
    end,
    requestAny = function(actor, squares, movement, intent)
        requested = { actor = actor, squares = squares, movement = movement, intent = intent }
        return true, "meeting_route_selected"
    end,
    request = function() return true, "meeting_fixed_route" end,
}
local _, route = Extortion.updateHouseholdActor(leader, player, home,
    Extortion.householdIntent(leader, home, lead))
check(route == "meeting_route_selected", "closed doorway chooses the native adjacent route")
check(survey and survey.actor == leader and survey.target == collector
    and survey.options.requireDirectAccess and survey.options.avoidDoorThreshold
    and survey.options.maximum == 8, "handover surveys legal direct sides of the real collector")
check(requested and requested.actor == leader and requested.movement == "walk"
    and #requested.squares == 1 and requested.squares[1] == open
    and requested.intent.target == collector and requested.intent.targetSquare == nil,
    "handover routes beside the exact actor and excludes the occupied threshold")
SC.Navigation, SC.GameplayUtil.movingBlocker = nil, nil
sight, pending = true, true
check(not Extortion.pulse(home, player, wallTime) and #stash.items == 4, "an unsettled exact trade blocks tribute")
pending, capacity = false, false
check(not Extortion.pulse(home, player, wallTime) and #stash.items == 4 and not camp.bandit.stash.cargo,
    "a full collector owns no item and no cargo receipt")
capacity = true
check(Extortion.pulse(home, player, wallTime) and home.extortion.tribute == 1 and contains(collector.inventory, a)
    and not contains(stash, a) and camp.bandit.stash.cargo[1].id == a.id and camp.bandit.stash.cargo[1].memberKey == raider.key
    and Extortion.validate(home),
    "one exact handover and carrier receipt survive the between-items state")
check(Extortion.pulse(home, player, wallTime) and home.extortion.stage == "waiting"
    and home.extortion.lastOutcome == "paid" and home.extortion.nextDueHour == 316 and stops == 1,
    "second exact item ends collection and leaves the two protected pieces")
check(#stash.items == 2 and contains(stash, kept) and contains(stash, fav)
    and contains(collector.inventory, b) and #cache.items == 0, "supplies reach a real actor before the bandit stash")
check(Toll.update(collector, camp, player, {mode = "bandit_store_toll", memberKey = raider.key})
    and Toll.update(collector, camp, player, {mode = "bandit_store_toll", memberKey = raider.key})
    and contains(cache, a) and contains(cache, b) and #camp.bandit.stash.cargo == 0,
    "normal camp deposit accounts for both original items once")

now, player.x, home.life.personality.primary = 316, 42, "Militarized"
check(Extortion.pulse(home, player, wallTime) and Extortion.pulse(home, player, wallTime)
    and home.extortion.stage == "fighting" and Extortion.validate(home)
    and Extortion.householdIntent(leader, home, lead), "a Militarized household with two present fighters refuses at the door")
check(Extortion.activeRaid(home, camp, lead, raider) and Extortion.activeRaid(camp, home, second, guard),
    "both exact rosters become hostile for this collection")
check(not Extortion.activeRaid(home, camp, lead, spare) and not Extortion.activeRaid(home, third, lead, raider)
    and not Extortion.activeRaid(home, camp, nil, raider), "bystanders and off-party bandits get no raid allegiance")
now = 318
check(Extortion.pulse(home, player, wallTime) and not Extortion.activeRaid(home, camp, lead, raider)
    and home.extortion.lastOutcome == "resisted", "fight deadline removes hostility symmetrically")

now, watch.sick = 388, true
check(Extortion.pulse(home, player, wallTime) and Extortion.pulse(home, player, wallTime)
    and home.extortion.stage == "meeting", "a laid-up member cannot match two fighters")
camp.lifecycle = "destroyed"
check(not Extortion.pulse(home, player, wallTime) and home.extortion.campId == third.id
    and home.extortion.nextDueHour == 460 and not Extortion.resourcePressure(home), "camp destruction releases the old pressure and party")
home.extortion.campId = home.id
check(not Extortion.validate(home), "self-linked extortion is rejected on restore")
print("HOUSEHOLD_EXTORTION_PASS checks=" .. checks)
