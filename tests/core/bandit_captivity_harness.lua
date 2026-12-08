-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Captivity = SC.BanditCaptivity
local checks, now, hour = 0, 1000, 240
local rows, records, heard, ground = {}, {}, {}, {}
local navigation, drops, removals = {}, 0, 0
local allowDrop, clearSight, pathStatus = true, true, "walking"
local function check(value, message)
    checks = checks + 1
    assert(value, "bandit captivity check " .. checks .. ": " .. message)
end

local function actor(id, x)
    return { id = id, x = x, y = 0, z = 0, health = 100, square = {x = x, y = 0, z = 0},
        items = {}, modData = {} }
end
local player = actor("player", 5)
local first = actor("a", 0)
local second = actor("b", 1)
local helper = actor("companion", 4)
local distant = actor("distant", 40)
local group = {
    id = "bandits", archetype = "bandit_camp", lifecycle = "settled", standing = "Hostile",
    house = { anchor = {x = -8, y = 0, z = 0} }, bandit = { engagement = "attacking" },
    members = { {key = "a", actorId = first.id}, {key = "b", actorId = second.id} },
}
local a, b = group.members[1], group.members[2]
local function distance(left, right)
    local dx, dy = left.x - right.x, left.y - right.y
    return math.sqrt(dx * dx + dy * dy)
end
local methods = {
    getWorldAgeHours = function() return hour end,
    getPrimaryHandItem = function(target) return target.primary end,
    getSecondaryHandItem = function(target) return target.secondary end,
    setPrimaryHandItem = function(target, value) target.primary = value end,
    setSecondaryHandItem = function(target, value) target.secondary = value end,
    getVariableString = function(target) return target.emote end,
    getVariableBoolean = function(target) return target.emotePlaying end,
    setVariable = function(target, key, value)
        if key == "EmotePlaying" then target.emotePlaying = value end
    end,
    clearVariable = function(target, key) if key == "emote" then target.emote = nil end end,
    getCategory = function(target) return target.category end,
    getContainer = function(target) return target.container end,
}
getGameTime = function() return {} end
SC.GameplayUtil = {
    call = function(target, name, ...) return methods[name](target, ...), true end,
    nowMs = function() return now end,
    idOf = function(target) return target.id end,
    nativeHealth = function(target) return target.health end,
    isDead = function(target) return target.dead == true end,
    isValidActor = function(target) return target and not target.dead and not target.removed end,
    sameFloor = function(left, right) return left.z == right.z end,
    canSee = function(left, right) return clearSight and not left.blind and not right.hidden end,
    distance = distance,
    position = function(value) return value.x, value.y, value.z end,
    squareOf = function(value) return value.square end,
    inventory = function(value) return value.items end,
    inventoryContains = function(container, item) return container[item] == true end,
    dropItem = function(container, square, item)
        if not allowDrop then return false, "ground_unavailable" end
        assert(container[item], "native ownership already changed")
        container[item], item.container = nil, nil
        ground[#ground + 1], drops = { square = square, item = item }, drops + 1
        return true, {}
    end,
    stop = function(target) target.stopped = true; return true end,
    move = function(target, _, intent)
        target.emote, target.emotePlaying = intent.emote, true
        return true, "native_emote_started"
    end,
    gridSquare = function(x,y,z) return {x=x,y=y,z=z} end,
    squareKey = function(square) return square.x .. ":" .. square.y .. ":" .. square.z end,
    isSquareFree = function() return true end,
}
SC.Registry = { snapshot = function() return rows end, byId = function(id) return records[id] end }
SC.Navigation = {
    cancel = function(target) target.navigationCancelled = true end,
    request = function(target, square, speed, intent)
        navigation[#navigation + 1] = { target = target, square = square, speed = speed, intent = intent }
        if pathStatus == "blocked" then return false, "path_blocked:test" end
        return true, pathStatus
    end,
}
SC.Dialogue = {
    say = function(target, topic) heard[#heard + 1] = { subject = target, topic = topic } end,
}
local deferRemoval, removalAttempts, snapshots = false, 0, 0
SC.Actor = {
    remove = function(target)
        removalAttempts = removalAttempts + 1
        local record = assert(records[target.id])
        if deferRemoval then
            record.runtime.inactive, record.runtime.removalPending = true, true
            return false, "native_cleanup_pending"
        end
        records[target.id] = nil
        target.removed, removals = true, removals + 1
        return true
    end,
}
SC.Persistence = {
    captureRecord = function(record)
        snapshots = snapshots + 1
        return { id = record.id, formerBandit = record.formerBandit }
    end,
}
SC.Scheduler = { dueFor = function() return true end }
local transitionFailed, captured
SC.Factions = {
    presentCount = function() return b.alive ~= false and 2 or 1 end,
    member = function(_, key) return key == "a" and a or key == "b" and b or nil end,
    memberIsPresent = function(row) return row.alive ~= false and row.departed ~= true end,
    takeBanditPrisoner = function(id, key, receipt)
        assert(id == group.id and key == a.key and receipt.takenHour == hour, "exact prisoner handoff")
        if transitionFailed then return false, "fixture_transition_refused" end
        captured = receipt
        records[first.id].factionId, records[first.id].formerBandit = nil, receipt
        a.surrendered, a.departed = nil, true
        return true, first.id
    end,
}
local function register(target, recruited, factionId)
    local record = { id = target.id, actor = target, recruited = recruited, factionId = factionId, runtime = {} }
    rows[#rows + 1], records[target.id] = record, record
end
register(first,false,group.id)
register(second,false,group.id)
register(helper,true)
register(distant,true)

local function hostility(left, right, mode)
    group.bandit.engagement = mode
    local facts = { sourceExists = true, targetExists = true }
    if left == "party" then facts.sourceParty = true else facts.sourceAffiliation = { group = group, member = a } end
    if right == "party" then facts.targetParty = true else facts.targetAffiliation = { group = group, member = a } end
    return SC.Allegiance.isHostile(facts), SC.Allegiance.isProtected(facts)
end
for _, mode in ipairs({"unaware","challenging","demanding","paid"}) do
    local hostile, protected = hostility("party", "camp", mode)
    check(not hostile and protected, "party holds fire while " .. mode)
    check(hostility("camp", "party", mode), "camp can still see party during " .. mode)
end
check(hostility("party", "camp", "attacking") and hostility("party", "camp", "grudge"), "party may fight after hostilities")
check(SC.Allegiance.isHostile({sourceExists=true,targetExists=true,externalHostile=true}), "external NPC lane unchanged")
local threat = { actor = player, visible = true, distance = 5 }
local function intent(target, member)
    local item = Captivity.intentFor(target, group, member, player, threat)
    return item and item.mode, item
end

group.bandit.engagement = "attacking"
first.health = 35
check(intent(first,a) == nil, "35 percent is the flee boundary")
first.health = 34
local mode, action = intent(first,a)
check(mode == "bandit_flee", "wounded non-last bandit flees")
check(Captivity.update(first,group,a,player,action) and navigation[#navigation].speed == "jog"
    and navigation[#navigation].square.x == -8, "flee reuses ordinary movement to camp")
threat.distance, pathStatus = 2, "blocked"
local turned = false
check(Captivity.update(first,group,a,player,action,function() turned = true; return true end)
    and turned, "cornered bandit takes a normal fight response")
threat.distance, pathStatus = 5, "walking"

b.alive = false
first.health, helper.x, now = 50, 40, now + 300
check(intent(second,b) == nil, "dead member is never usable")
local atBoundary = intent(first,a)
check(atBoundary ~= "bandit_surrender", "50 percent alone does not surrender")
now = now + 300
helper.x = 4
check(intent(first,a) == "bandit_surrender", "last bandit yields to two visible nearby party members")
helper.hidden, now = true, now + 300
check(intent(first,a) ~= "bandit_surrender", "another room does not count towards surrender")
first.health = 49
mode, action = intent(first,a)
check(mode == "bandit_surrender", "last wounded bandit surrenders at 49 percent")
local weapon = { category = "Weapon", id = 412, container = first.items }
first.items[weapon], first.primary, first.secondary = true, weapon, weapon
allowDrop = false
check(Captivity.update(first,group,a,player,action) and a.surrendered and first.primary == weapon
    and first.secondary == weapon and drops == 0, "failed ground transfer keeps the exact held weapon")
check(not Captivity.canResolve(player, group, a), "no prisoner choice until disarm succeeds")
check(not hostility("camp","party","attacking") and not hostility("party","camp","attacking"),
    "surrendered bandit is protected in both directions")
allowDrop, now = true, now + 500
check(Captivity.update(first,group,a,player,action) and drops == 1 and ground[1].item == weapon
    and first.primary == nil and first.secondary == nil and first.emote == "surrender",
    "exact weapon is dropped once and the native surrender emote begins")
first.emotePlaying, now = false, now + 500
check(Captivity.update(first,group,a,player,action) and first.emotePlaying and drops == 1,
    "loop release replays the emote without duplicating the item")
check(Captivity.canResolve(player,group,a), "nearby player may choose")
player.x = 6.1
check(not Captivity.canResolve(player,group,a), "distance is verified when choosing")
player.x, clearSight = 5, false
check(not Captivity.canResolve(player,group,a), "sight is verified when choosing")
clearSight, helper.hidden = true, false
transitionFailed = true
check(not Captivity.resolve(player,group,a,"prisoner") and a.surrendered and first.emotePlaying
    and records[first.id].factionId == group.id, "rejected handoff preserves surrender")
transitionFailed = false
check(Captivity.resolve(player,group,a,"prisoner") and captured and captured.takenHour == 240
    and not first.emotePlaying and records[first.id].factionId == nil,
    "prisoner handoff preserves the actor and ends the surrender emote")
check(heard[#heard].subject == helper and heard[#heard].topic == "faction.bandit.prisoner",
    "nearby recruited companion comments once")

local saved = Captivity.savedFacts(captured)
check(saved ~= captured and saved.takenHour == hour, "prisoner marker is a private stable value")
check(not Captivity.savedFacts({takenHour=0/0}) and not Captivity.savedFacts({takenHour="240"}),
    "invalid persisted clock cannot bypass custody")
hour = 251.99
check(not Captivity.canRecruit(saved), "ordinary recruiting waits twelve game hours")
hour = 252
check(Captivity.canRecruit(saved) and Captivity.updatePrisoner(first,player,saved)
    and not first.removed, "prisoner holds at the post when recruitment opens")
hour = 288
check(not Captivity.canRecruit(saved) and Captivity.updatePrisoner(first,player,saved)
    and navigation[#navigation].square.x < first.x, "unrecruited prisoner leaves after two days")
first.x, first.hidden, deferRemoval = 30, true, true
local removing = records[first.id]
check(not Captivity.updatePrisoner(first, player, saved) and removals == 0 and removalAttempts == 1
    and removing.runtime.banditDepartureActor == first
    and removing.runtime.inactive and removing.runtime.removalPending
    and removing.runtime.lastStableSnapshot and removing.runtime.lastStableSnapshot.id == first.id and snapshots == 1,
    "unverified departure keeps an exact cleanup owner and a save snapshot")
local impostor = { id = first.id, actor = distant, formerBandit = saved, runtime = removing.runtime }
check(not Captivity.finishPrisonerDeparture(impostor) and removalAttempts == 1,
    "same ID on a different record cannot inherit pending cleanup")
deferRemoval = false
local priorRows = rows
rows = { removing }
SC.Runtime._vitalsTaskForTests(now + 1000)
rows = priorRows
check(removals == 1 and removalAttempts == 2 and snapshots == 1 and records[first.id] == nil,
    "ordinary inactive vitals lane retries the exact native departure once")
check(Captivity.canRecruit({takenHour=240,joined=true}), "former recruit's later dismissal keeps ordinary options")

b.surrendered, b.alive, second.emote, second.emotePlaying = true, true, "surrender", true
check(Captivity.resolve(player,group,b,"release") and b.banditLeaving and not b.surrendered
    and not second.emotePlaying, "letting go leaves the actor in the faction departure lane")
check(intent(second,b) == "bandit_departing", "departing actor keeps an ordinary withdrawal intent")
check(not Captivity.resolve(player,group,b,"release"), "stale surrender choice cannot run twice")
b.surrendered, b.banditLeaving = true, nil
Captivity.onSurrenderedKilled(player,group,b)
check(heard[#heard].topic == "faction.bandit.prisoner_killed", "nearby companion notices a surrendered bandit's death")


-- A household's refugee waits at camp, then says goodbye and walks off three
-- days after arriving, and is retired once out of the player's sight.
do
    local Refugee = SC.HouseholdRefugee
    local guest, far = actor("guest", 2), actor("far-guest", 60)
    register(guest, false)
    register(far, false)
    local guestRecord, farRecord = records[guest.id], records[far.id]
    guestRecord.householdRefugee, farRecord.householdRefugee = true, true
    local stamps = 0
    SC.Commands = {
        setRefugeeLeaveHour = function(target, value)
            stamps = stamps + 1
            records[target.id].refugeeLeaveHour = value
            return true
        end,
        peek = function(target) return records[target.id] end,
    }
    hour = 300
    local waiting, waitReason = Refugee.update(guest, player, guestRecord)
    check(waiting and waitReason == "household_waiting_at_camp" and guest.stopped
        and stamps == 1 and guestRecord.refugeeLeaveHour == 372,
        "a refugee from an older save waits and gets three days from now")
    Refugee.update(guest, player, guestRecord)
    check(stamps == 1, "the leaving hour is set once")
    hour = 371.9
    local walks = #navigation
    check(select(2, Refugee.update(guest, player, guestRecord)) == "household_waiting_at_camp"
        and #navigation == walks, "the refugee still waits a moment before the third day is up")
    hour = 372
    local spoken = #heard
    Refugee.update(guest, player, guestRecord)
    check(#heard == spoken + 1 and heard[#heard].subject == guest
        and heard[#heard].topic == "faction.household.refugee_leaving"
        and navigation[#navigation].target == guest
        and navigation[#navigation].intent.action == "household_refugee_leave"
        and navigation[#navigation].square.x < guest.x and not guest.removed,
        "after three days the refugee says goodbye and walks away from the player")
    Refugee.update(guest, player, guestRecord)
    check(#heard == spoken + 1, "the goodbye is said once")
    guest.x, guest.hidden, deferRemoval = 30, true, true
    local attempts = removalAttempts
    check(not Refugee.update(guest, player, guestRecord) and removalAttempts == attempts + 1
        and guestRecord.runtime.refugeeDepartureActor == guest
        and guestRecord.runtime.inactive and guestRecord.runtime.removalPending
        and guestRecord.runtime.lastStableSnapshot and guestRecord.runtime.lastStableSnapshot.id == guest.id,
        "out of sight the refugee is retired; unfinished cleanup keeps its owner and a save snapshot")
    deferRemoval = false
    local priorRows, gone = rows, removals
    rows = { guestRecord }
    SC.Runtime._vitalsTaskForTests(now + 2000)
    rows = priorRows
    check(removals == gone + 1 and records[guest.id] == nil,
        "the ordinary inactive vitals lane finishes the refugee's removal")

    local joined = { id = "joined", actor = actor("joined", 50), recruited = true,
        householdRefugee = true, refugeeLeaveHour = 1, runtime = {} }
    records.joined = joined
    check(not Refugee.finishDeparture(joined) and records.joined == joined,
        "someone who joined the camp is never retired as a refugee")

    -- A leaving refugee whose area unloads is retired, not brought back.
    farRecord.refugeeLeaveHour = 372
    local priorCall = SC.Call
    SC.Call = SC.Call or { method = function(target, name, ...)
        local method = type(target) == "table" and target[name]
        if type(method) ~= "function" then return false end
        return true, method(target, ...)
    end }
    local priorValidate = SC.Actor.validateNative
    SC.Actor.validateNative = function(target)
        if target == far then return false, "living native companion has no current world square" end
        return true
    end
    rows = { farRecord }
    gone = removals
    SC.Runtime._vitalsTaskForTests(now + 5000)
    check(records[far.id] == farRecord, "one missing look waits for the square to settle")
    SC.Runtime._vitalsTaskForTests(now + 7000)
    rows = priorRows
    SC.Actor.validateNative = priorValidate
    SC.Call = priorCall
    check(removals == gone + 1 and records[far.id] == nil,
        "a leaving refugee in an unloaded area is retired")
    SC.Commands = nil
end
SC_TEST_REPORT = "BANDIT_CAPTIVITY_PASS checks=" .. checks
