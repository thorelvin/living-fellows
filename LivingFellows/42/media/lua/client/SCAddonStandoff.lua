-- SPDX-License-Identifier: MIT
-- Standoffs (lf.people.standoff). One to four of an add-on's own
-- strangers stop the player with LF's bandit challenge and toll
-- (SCBanditEncounter, SCBanditToll): they close in, name what they want, and
-- the party holds fire until the player pays, refuses, draws, closes in, runs
-- or strikes. The add-on hears one ending at the turning point: paid,
-- refused, fought or fled, or interrupted when no turning point came.
-- Afterwards the robbers pick up what was set down and walk off (after =
-- "leave"), or stay (after = "stay"): a payer is left alone, anyone else is
-- attacked on sight until the stay ends. Robbers never surrender; one badly
-- hurt breaks off and walks away.
-- The scene is shaped like a camp for LF's own code (members, bandit, house),
-- but the robbers stay the add-on's strangers. It is saved with each robber;
-- callbacks last one session, as escorts do.
local SC = LivingFellows
local Standoff = {}
SC.AddonStandoff = Standoff

local MAX_PEOPLE, MAX_ITEMS = 4, 7
local PAY_MIN, PAY_MAX, PAY_DEFAULT = 10, 60, 20
local START_M = 30
local CONTACT_MS, LOST_MS, LOSE_MS, GAP_MS = 60000, 6000, 30000, 1500
local BREAK_HEALTH = 35
local PREFIX = "lf-standoff:"
local FIGHTING = { attacking = true, grudge = true }
local DEMAND_FIELDS = { take = true, seconds = true, after = true }
local AFTER = { leave = true, stay = true }
local rules = {
    ids = "must be a list of one to four of the add-on's own people",
    demand = "must be a plain table with take and optional seconds and after",
    take = "must be \"toll\" or a list of one to seven items as { type, count }",
    item = "must be a plain table with type and count",
    type = "must name a game item such as Base.Bandage",
    count = "must be a whole number from 1 to 7",
    total = "may ask for seven items in all",
    seconds = "must be a number of seconds from 10 to 60",
    after = "must be \"leave\" or \"stay\"",
}

local scenes, byPerson = {}, {}
local prefix, serial = nil, 0
local ownerPresent

local function U() return SC.GameplayUtil end

-- Kahlua does not reliably publish next(); probe with pairs.
local function empty(value)
    for _ in pairs(value) do return false end
    return true
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function within(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper
end

local function text(value, limit)
    return type(value) == "string" and #value >= 1 and #value <= limit
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function idOf(subject)
    if subject == nil then return nil end
    if type(subject) == "table" and type(subject.id) == "string" and subject.actor ~= nil then return subject.id end
    return U().idOf(subject)
end

local function recordOf(member)
    local record = member and SC.Registry and SC.Registry.byId(member.actorId)
    if record and record.actor and not U().isDead(record.actor) then return record end
end

local function present(member)
    return member.alive ~= false and member.departed ~= true and member.banditLeaving ~= true
end

-- A game item type: Module.Name, and known to the game once it is loaded.
local function itemKnown(itemType)
    if not text(itemType, 96) or not string.find(itemType, "^[%w_]+%.[%w_%-]+$") then return false end
    local manager = type(getScriptManager) == "function" and getScriptManager() or nil
    if manager == nil then return true end
    local okay, script = SC.Call.method(manager, "FindItem", itemType)
    return okay and script ~= nil
end

-- Returns a detached { take, payMs, after } or nil, path, rule.
local function checkDemand(demand)
    if not plain(demand) then return nil, "demand", rules.demand end
    for key in pairs(demand) do
        if not DEMAND_FIELDS[key] then return nil, "demand", rules.demand end
    end
    local take = demand.take
    if take ~= "toll" then
        if not plain(take) or #take < 1 or #take > MAX_ITEMS then return nil, "demand.take", rules.take end
        local copy, total = {}, 0
        for key in pairs(take) do
            if not whole(key, 1, #take) then return nil, "demand.take", rules.take end
        end
        for index, row in ipairs(take) do
            local path = "demand.take[" .. index .. "]"
            if not plain(row) then return nil, path, rules.item end
            for key in pairs(row) do
                if key ~= "type" and key ~= "count" then return nil, path, rules.item end
            end
            if not itemKnown(row.type) then return nil, path .. ".type", rules.type end
            if not whole(row.count, 1, MAX_ITEMS) then return nil, path .. ".count", rules.count end
            total = total + row.count
            if total > MAX_ITEMS then return nil, "demand.take", rules.total end
            copy[index] = { type = row.type, count = row.count }
        end
        take = copy
    end
    local seconds = demand.seconds
    if seconds == nil then seconds = PAY_DEFAULT end
    if not within(seconds, PAY_MIN, PAY_MAX) then return nil, "demand.seconds", rules.seconds end
    local after = demand.after
    if after == nil then after = "leave" end
    if not AFTER[after] then return nil, "demand.after", rules.after end
    return { take = take, payMs = math.floor(seconds * 1000), after = after }
end

local function inVehicle(actor)
    local valid, vehicle = SC.Call.method(actor, "getVehicle")
    return valid and vehicle ~= nil
end

-- The robbers' arms decide LF's own toll pick, as for an add-on's camp
-- (0.27.470): a gun anywhere on them makes them armed.
local function arms(actors)
    local groups = SC.AddonGroups
    local kind
    for _, actor in ipairs(actors) do
        local items = {}
        for _, getter in ipairs({ "getPrimaryHandItem", "getSecondaryHandItem" }) do
            local item = U().call(actor, getter)
            if item then items[#items + 1] = item end
        end
        local inventory = U().inventory(actor)
        for _, item in ipairs(inventory and U().inventoryItems(inventory, 64) or {}) do items[#items + 1] = item end
        for _, item in ipairs(items) do
            local itemType = U().itemType(item)
            local found = itemType and groups and groups.firearmKind and groups.firearmKind(itemType)
            if found then kind = kind or found end
        end
    end
    if kind then return "armed", kind end
    return "melee", nil
end

local function people(scene)
    local list = {}
    for _, member in ipairs(scene.members) do list[#list + 1] = member.key end
    return list
end

-- What was set down, as { type, count } in first-seen order.
local function handedOver(scene)
    local drop = scene.bandit.drop
    local list, index = {}, {}
    for _, row in ipairs(drop and drop.items or {}) do
        if index[row.type] then
            list[index[row.type]].count = list[index[row.type]].count + 1
        else
            list[#list + 1] = { type = row.type, count = 1 }
            index[row.type] = #list
        end
    end
    return list
end

-- The one ending. A quiet ending (the add-on is gone or disabled) sends no
-- event or callback.
local function finish(scene, outcome, reason, quiet)
    -- A pending member may still carry the demand after the leader loads.
    if SC.Persistence and SC.Persistence.releasePendingHold then
        SC.Persistence.releasePendingHold("standoff", scene.source, scene.handle)
    end
    if scene.outcome ~= nil then return end
    scene.outcome, scene.reason = outcome, reason
    if outcome == "paid" then scene.items = handedOver(scene) end
    SC.AddonEndings.remember(scene.source, scene.handle, outcome, reason)
    local callback = scene.onFinished
    scene.onFinished = nil
    if quiet then return end
    local list, items = people(scene), scene.items or {}
    if SC.Lifecycle and SC.Lifecycle.publishStandoffFinished then
        SC.Lifecycle.publishStandoffFinished(scene.source, scene.handle, outcome, reason, list, items)
    end
    if callback then
        pcall(callback, { handle = scene.handle, outcome = outcome, reason = reason, people = list, items = items })
    end
end

local function forget(scene)
    for _, member in ipairs(scene.members) do
        if byPerson[member.key] == scene then byPerson[member.key] = nil end
    end
    if scenes[scene.handle] == scene then scenes[scene.handle] = nil end
    if SC.BanditToll and scene.bandit.drop then SC.BanditToll.forgetRuntime(scene.bandit.drop) end
end

-- The robbers are ordinary strangers again where they stand.
local function release(scene)
    for _, member in ipairs(scene.members) do
        local record = recordOf(member)
        if record and SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(record.actor, "standoff_released") end
    end
    forget(scene)
end

local function leaveMember(scene, member)
    if member.banditLeaving == true then return true end
    local record = recordOf(member)
    if not record then
        member.departed = true
        return true
    end
    member.banditLeaving = true
    if byPerson[member.key] == scene then byPerson[member.key] = nil end
    local strangers = SC.PeopleStrangers
    local left = strangers and strangers.leave(scene.source, member.key)
    if not left then
        -- A refusal (a conversation the player opened) is tried again.
        member.banditLeaving = nil
        byPerson[member.key] = scene
        return false
    end
    if SC.Navigation and SC.Navigation.cancel then SC.Navigation.cancel(record.actor, "standoff_leaving") end
    return true
end

local function leaveAll(scene)
    for _, member in ipairs(scene.members) do
        if present(member) then leaveMember(scene, member) end
    end
end

local function anyPresent(scene)
    for _, member in ipairs(scene.members) do
        if present(member) and recordOf(member) then return true end
    end
    return false
end

-- After a flight with after = "stay" the robbers attack on sight.
local function turnHostile(scene)
    SC.BanditEncounter.settle(scene, "attacking")
end

local function settleFled(scene)
    finish(scene, "fled", nil)
    if scene.after == "stay" then turnHostile(scene) else leaveAll(scene) end
end

-- The ending from the phase before and after one of LF's encounter steps.
local function turned(scene, before)
    if scene.outcome ~= nil then return end
    local after = scene.bandit.engagement
    if after == before then return end
    if after == "paid" then
        finish(scene, "paid", nil)
    elseif after == "attacking" then
        local topic = SC.BanditEncounter.lastTurn(scene)
        finish(scene, topic == "refused" and "refused" or "fought", nil)
    end
end

-- Start ---------------------------------------------------------------------

local function ownScene(owner, handle)
    local scene = type(handle) == "string" and scenes[handle] or nil
    if scene and scene.source == owner then return scene end
end

local function busy()
    for _, scene in pairs(scenes) do
        if scene.outcome == nil then return true end
    end
    return false
end

local function checkPerson(owner, id, seen)
    if type(id) ~= "string" or seen[id] then return nil, "standoff_invalid" end
    seen[id] = true
    local record = SC.Registry and SC.Registry.byId(id) or nil
    local strangers = SC.PeopleStrangers
    if not record or record.source ~= owner or not strangers or not strangers.is(record) then
        return nil, "person_not_found"
    end
    local actor = record.actor
    if not actor or U().isDead(actor) then return nil, "person_not_found" end
    if byPerson[id] or record.personLeaving == true or SC.AddonScenes and SC.AddonScenes.hasPerson(id)
        or SC.CompanionControl and SC.CompanionControl.movingPerson and SC.CompanionControl.movingPerson(id)
        or SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) then
        return nil, "person_busy"
    end
    local life = SC.CompanionLife
    if record.runtime and record.runtime.removalPending or U().squareOf(actor) == nil or inVehicle(actor)
        or life and (life.ownsDeparture(record) or life.ownsTurning(record)) then
        return nil, "person_unavailable"
    end
    return record
end

function Standoff.start(owner, ids, demand, onFinished)
    if not plain(ids) or #ids < 1 or #ids > MAX_PEOPLE then return nil, "standoff_invalid", "ids", rules.ids end
    for key in pairs(ids) do
        if not whole(key, 1, #ids) then return nil, "standoff_invalid", "ids", rules.ids end
    end
    local checked, path, rule = checkDemand(demand)
    if not checked then return nil, "standoff_invalid", path, rule end
    if onFinished ~= nil and type(onFinished) ~= "function" then
        return nil, "standoff_invalid", "onFinished", "must be a function"
    end
    local records, seen = {}, {}
    for index, id in ipairs(ids) do
        local record, reason = checkPerson(owner, id, seen)
        if not record then
            if reason == "standoff_invalid" then return nil, reason, "ids[" .. index .. "]", rules.ids end
            return nil, reason
        end
        records[#records + 1] = record
    end
    local player = localPlayer()
    if not player or U().isDead(player) or not SC.BanditEncounter or not SC.BanditToll then
        return nil, "api_unavailable"
    end
    local near, actors = false, {}
    for _, record in ipairs(records) do
        actors[#actors + 1] = record.actor
        if U().sameFloor(record.actor, player) and U().distance(record.actor, player) <= START_M then near = true end
    end
    if not near then return nil, "player_too_far" end
    if busy() then return nil, "standoff_busy" end
    local x, y, z = U().position(records[1].actor)
    if x == nil then return nil, "person_unavailable" end
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    local tier, gun = arms(actors)
    if not prefix then prefix = PREFIX .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = SC.AddonEndings.nextSerial("standoff", prefix, serial, scenes)
    local handle = prefix .. serial
    local scene = {
        handle = handle, id = handle, source = owner, standoff = true, archetype = "addon_standoff",
        members = {},
        bandit = { encounterSchema = 1, demandSerial = 0, engagement = "unaware", threatTier = tier, firearmKind = gun },
        house = { anchor = { x = x, y = y, z = z }, bounds = { x1 = x, y1 = y, x2 = x, y2 = y } },
        take = checked.take, payMs = checked.payMs, after = checked.after, onFinished = onFinished,
        startedAt = U().nowMs(),
    }
    for index, record in ipairs(records) do
        scene.members[index] = { key = record.id, actorId = record.id, role = index == 1 and "leader" or "robber" }
        byPerson[record.id] = scene
        record.personPost = nil
        if SC.People and SC.People.cancelNeutralArrival then SC.People.cancelNeutralArrival(record.id) end
    end
    scenes[handle] = scene
    return handle
end

-- A saved standoff none of whose people have loaded yet.
local function loading(owner, handle)
    local pending = SC.Persistence and SC.Persistence.pendingHold
    if pending then return pending("standoff", owner, handle) end
end

function Standoff.stop(owner, handle)
    local scene = ownScene(owner, handle)
    if not scene then
        if Standoff.status(owner, handle) ~= "pending" then return false, "standoff_not_found" end
        -- Keep the roster for the event while finish releases the saved copies.
        local saved = loading(owner, handle)
        finish({ source = owner, handle = handle, members = saved.members }, "interrupted", "standoff_stopped")
        return true
    end
    finish(scene, "interrupted", "standoff_stopped")
    if SC.BanditEncounter then SC.BanditEncounter.settle(scene, "unaware") end
    release(scene)
    return true
end

function Standoff.status(owner, handle)
    if type(handle) ~= "string" or string.sub(handle, 1, #PREFIX) ~= PREFIX then return nil, "standoff_not_found" end
    local scene = ownScene(owner, handle)
    if not scene then
        local outcome, reason = SC.AddonEndings.get(owner, handle)
        if outcome then return outcome, reason end
        scene = loading(owner, handle)
        if not scene then return nil, "standoff_not_found" end
    end
    if scene.outcome == nil then return "pending" end
    return scene.outcome, scene.reason
end

-- Reads for LF's own code -----------------------------------------------------

local function sceneFor(subject)
    if empty(byPerson) then return nil end
    local id = idOf(subject)
    local scene = id and byPerson[id]
    if not scene then return nil end
    for _, member in ipairs(scene.members) do
        if member.key == id then
            if present(member) then return scene, member end
            return nil
        end
    end
end

-- The person is held by a standoff (no conversations, actions, escorts,
-- recruitment or leave until it ends; then leave is allowed).
function Standoff.holds(record)
    return type(record) == "table" and sceneFor(record) ~= nil
end

function Standoff.blocksLeave(record)
    local scene = type(record) == "table" and sceneFor(record) or nil
    return scene ~= nil and scene.outcome == nil
end

-- The phase of the standoff holding this person, for allegiance: nil for
-- anyone else and for a robber walking off.
function Standoff.phaseOf(subject)
    local scene = sceneFor(subject)
    return scene and scene.bandit.engagement or nil
end

-- Whether this robber's scene needs it now, as LF's camp bandits rank a
-- parley or a fight: before the turning point, or in a fight with the player
-- seen in the last 30 s. A stay or a walk-off leaves room for needs.
function Standoff.pressing(subject)
    local scene = sceneFor(subject)
    if not scene then return false end
    if scene.outcome == nil then return true end
    return FIGHTING[scene.bandit.engagement] == true
        and U().nowMs() - (scene.threatAt or scene.turnedAt or 0) < LOSE_MS
end

-- A strike on a robber by the player or a companion turns it into a fight.
function Standoff.noteHit(attacker, target, player)
    local scene = sceneFor(target)
    if not scene or not attacker or attacker == target then return false end
    if attacker ~= player then
        local record = SC.Registry and SC.Registry.byId(U().idOf(attacker))
        if not record or record.recruited ~= true or record.factionId ~= nil then return false end
    end
    local before = scene.bandit.engagement
    if FIGHTING[before] then return false end
    SC.BanditEncounter.onHit(scene, attacker, player, target)
    turned(scene, before)
    return true
end

-- Pay/refuse rows for LF's bandit menu, under the leader's name.
function Standoff.menuRows(player)
    local rows = {}
    for _, scene in pairs(scenes) do
        local demand = SC.BanditEncounter.tollOffer(scene, player)
        if demand then
            local leader = recordOf(scene.members[1])
            rows[#rows + 1] = { id = scene.handle, name = leader and leader.name or nil, demand = demand.label,
                serial = demand.serial, standoff = true }
        end
    end
    table.sort(rows, function(left, right) return left.id < right.id end)
    return rows
end

function Standoff.isScene(handle)
    return type(handle) == "string" and scenes[handle] ~= nil
end

function Standoff.respond(handle, player, action, serialNumber)
    local scene = type(handle) == "string" and scenes[handle] or nil
    if not scene then return false, "bandit_no_demand" end
    local before = scene.bandit.engagement
    local accepted, detail = SC.BanditEncounter.respond(scene, player, action, serialNumber)
    turned(scene, before)
    return accepted, detail
end

-- Driving -------------------------------------------------------------------

local function behaviour()
    local behavior = SC.FactionBehavior
    if behavior and type(behavior.standoffStep) == "function" then return behavior end
end

local function equip(actor, state, now)
    if state.equipAt and now < state.equipAt then return end
    state.equipAt = now + 5000
    local combat = SC.Combat
    if combat and type(combat.equipPreferred) == "function" and U().call(actor, "getPrimaryHandItem") == nil then
        pcall(combat.equipPreferred, actor, "best", { immediateCommand = false })
    end
end

local function hold(behavior, actor, player, scene)
    if U().distance(actor, scene.house.anchor) > 3 then
        return behavior.standoffStep(actor, player, scene, "home")
    end
    return behavior.standoffStep(actor, player, scene, "parley")
end

-- After the turn: the fight, the pickup, the walk off or the stay.
local function afterTurn(behavior, scene, member, actor, player, threat, now)
    local phase = scene.bandit.engagement
    if FIGHTING[phase] then
        if (U().nativeHealth(actor) or 100) < BREAK_HEALTH then
            leaveMember(scene, member)
            return true, "standoff_breaking_off"
        end
        if threat then
            scene.threatAt, scene.threatPoint = now, { x = threat.x, y = threat.y, z = threat.z }
            return behavior.standoffStep(actor, player, scene, "fight", threat)
        end
        if now - (scene.threatAt or scene.turnedAt or now) >= LOSE_MS then
            if scene.after == "leave" then
                leaveAll(scene)
                return true, "standoff_lost_player"
            end
            return hold(behavior, actor, player, scene)
        end
        if scene.threatPoint then return behavior.standoffStep(actor, player, scene, "search", scene.threatPoint) end
        return hold(behavior, actor, player, scene)
    end
    if phase == "paid" then
        local intent = SC.BanditToll.intent(actor, scene, player)
        if intent then return behavior.standoffStep(actor, player, scene, "toll", intent) end
        local drop = scene.bandit.drop
        if scene.after == "leave" and (drop == nil or drop.settled == true) then
            leaveAll(scene)
            return true, "standoff_leaving"
        end
        return behavior.standoffStep(actor, player, scene, "parley")
    end
    return hold(behavior, actor, player, scene)
end

-- At the flight boundary another robber may see the player again before
-- their own update runs. Check at most three peers, only at that boundary.
local function anotherWitness(scene, current, player)
    for _, member in ipairs(scene.members) do
        if member ~= current and present(member) then
            local record = recordOf(member)
            if record and SC.BanditEncounter.hasContact(record.actor, player) then return true end
        end
    end
    return false
end

-- One robber's step, from SCEncounter's stranger update. Nil when this
-- person is not in a standoff, or zombies come first.
function Standoff.update(actor, player, runtime, snapshot)
    local scene, member = sceneFor(actor)
    if not scene then return nil end
    local behavior = behaviour()
    local encounter = SC.BanditEncounter
    if not behavior or not encounter or not player then return nil end
    local now = U().nowMs()
    -- One sight clock for the group. The first step after loading starts
    -- it even if nobody sees the player. Pause it with the time to pay.
    local elapsed = math.max(0, now - (scene.advancedAt or now))
    scene.advancedAt = now
    local danger = snapshot and ((tonumber(snapshot.threatCount) or 0) > 0 or (tonumber(snapshot.immediateCount) or 0) > 0)
    if elapsed > GAP_MS or danger then
        encounter.pause(scene)
        if danger then return nil end
        elapsed = 0
    end
    local state = scene.actors or setmetatable({}, { __mode = "k" })
    scene.actors = state
    state[actor] = state[actor] or {}
    local threat = behavior.standoffThreat(actor, player)
    local before = scene.bandit.engagement
    local stillTalking = scene.outcome == nil or before == "paid"
    if stillTalking then
        local inside = threat ~= nil
        local _, visible = encounter.advance(scene, actor, member, player, threat, inside)
        scene.unseenMs = visible and 0 or (scene.unseenMs or 0) + elapsed
        turned(scene, before)
        -- A flight with after = "leave" sends them off: the leave walk
        -- in SCEncounter takes over.
        if not present(member) then return nil end
    end
    local phase = scene.bandit.engagement
    if scene.outcome == nil then
        if phase == "challenging" or phase == "demanding" then
            equip(actor, state[actor], now)
            if scene.unseenMs > LOST_MS and anotherWitness(scene, member, player) then
                scene.unseenMs = 0
            end
            if scene.unseenMs > LOST_MS then
                encounter.settle(scene, "unaware")
                settleFled(scene)
                return true, "standoff_player_fled"
            end
            return behavior.standoffStep(actor, player, scene, "parley")
        end
        return behavior.standoffStep(actor, player, scene, "approach")
    end
    if FIGHTING[phase] and not scene.turnedAt then scene.turnedAt = now end
    return afterTurn(behavior, scene, member, actor, player, threat, now)
end

-- Pulse ---------------------------------------------------------------------

local function judge(scene, player, now)
    if ownerPresent and ownerPresent(scene.source) == false then
        finish(scene, "interrupted", "addon_missing", true)
        release(scene)
        return
    end
    for _, member in ipairs(scene.members) do
        local record = SC.Registry and SC.Registry.byId(member.actorId)
        if not record or not record.actor then
            member.departed = true
        elseif U().isDead(record.actor) then
            member.alive = false
        elseif record.personLeaving == true and member.banditLeaving ~= true then
            -- The add-on sent one of them away after the ending.
            member.banditLeaving = true
            if byPerson[member.key] == scene then byPerson[member.key] = nil end
        end
    end
    if not anyPresent(scene) then
        finish(scene, "interrupted", "people_gone")
        forget(scene)
        return
    end
    if not player or U().isDead(player) then
        finish(scene, "interrupted", "player_died")
        release(scene)
        return
    end
    if scene.outcome == nil and scene.bandit.engagement == "unaware"
        and now - (scene.startedAt or now) >= CONTACT_MS then
        finish(scene, "interrupted", "no_contact")
        release(scene)
        return
    end
    if scene.bandit.refund and SC.BanditToll then SC.BanditToll.resumeRefund(player, scene.bandit) end
end

function Standoff.pulse()
    if empty(scenes) then return true end
    local now, player = U().nowMs(), localPlayer()
    local list = {}
    for _, scene in pairs(scenes) do list[#list + 1] = scene end
    table.sort(list, function(left, right) return left.handle < right.handle end)
    for _, scene in ipairs(list) do
        if scenes[scene.handle] == scene then judge(scene, player, now) end
    end
    return true
end

-- A disabled add-on's standoffs end quietly; the people are released.
function Standoff.dropOwner(owner)
    for _, scene in pairs(scenes) do
        if scene.source == owner then
            finish(scene, "interrupted", "addon_disabled", true)
            release(scene)
        end
    end
end

function Standoff.bindOwnerCheck(check)
    ownerPresent = check
end

-- Save ----------------------------------------------------------------------

local function copyValue(value, depth)
    if type(value) ~= "table" then return value end
    if depth > 6 then return nil end
    local copy = {}
    for key, inner in pairs(value) do
        if type(key) == "string" or type(key) == "number" then copy[key] = copyValue(inner, depth + 1) end
    end
    return copy
end

local BANDIT_FIELDS = {
    "encounterSchema", "demandSerial", "engagement", "threatTier", "firearmKind", "challengeRemainingMs",
    "demand", "refund", "paidUntilHour", "grudgeUntilHour", "lastContactHour", "drop", "collectionReleased",
}

function Standoff.savedData(record)
    local scene = record and byPerson[record.id]
    if not scene then return nil end
    local bandit = {}
    for _, key in ipairs(BANDIT_FIELDS) do bandit[key] = copyValue(scene.bandit[key], 0) end
    local members = {}
    for index, member in ipairs(scene.members) do
        members[index] = { key = member.key, role = member.role, alive = member.alive == false and false or nil,
            departed = member.departed == true or nil, leaving = member.banditLeaving == true or nil }
    end
    return {
        handle = scene.handle, source = scene.source, members = members, bandit = bandit,
        anchor = { x = scene.house.anchor.x, y = scene.house.anchor.y, z = scene.house.anchor.z },
        take = copyValue(scene.take, 0), payMs = scene.payMs, after = scene.after,
        outcome = scene.outcome, reason = scene.reason, items = copyValue(scene.items, 0),
    }
end

local function savedItems(rows, maximum)
    if rows == nil then return true end
    if not plain(rows) or #rows > maximum then return false end
    local total = 0
    for key in pairs(rows) do
        if not whole(key, 1, #rows) then return false end
    end
    for _, row in ipairs(rows) do
        if not plain(row) or not text(row.type, 96) or not whole(row.count, 1, MAX_ITEMS) then return false end
        total = total + row.count
    end
    return total <= MAX_ITEMS
end

-- A saved standoff row for one robber, checked whole; nil when anything is
-- off (the person's saved row is then refused, as an escort's is).
function Standoff.copySaved(saved, source, id)
    if not plain(saved) or saved.source ~= source or not text(source, 64) or not text(saved.handle, 64)
        or string.sub(saved.handle, 1, #PREFIX) ~= PREFIX or not plain(saved.members)
        or #saved.members < 1 or #saved.members > MAX_PEOPLE or not plain(saved.bandit)
        or not whole(saved.payMs, PAY_MIN * 1000, PAY_MAX * 1000) or not AFTER[saved.after]
        or saved.outcome ~= nil and not SC.AddonEndings.isOutcome("standoff", saved.outcome)
        or saved.reason ~= nil and not text(saved.reason, 64)
        or saved.take ~= "toll" and not (plain(saved.take) and #saved.take >= 1 and savedItems(saved.take, MAX_ITEMS))
        or not savedItems(saved.items, MAX_ITEMS) or not plain(saved.anchor)
        or not whole(saved.anchor.x, -1000000, 1000000) or not whole(saved.anchor.y, -1000000, 1000000)
        or not whole(saved.anchor.z, -32, 31) then
        return nil
    end
    local members, mine = {}, false
    for index, member in ipairs(saved.members) do
        if not plain(member) or not text(member.key, 96) or string.sub(member.key, 1, 3) ~= "sc-"
            or (member.role ~= "leader" and member.role ~= "robber") then return nil end
        if member.key == id then mine = true end
        members[index] = { key = member.key, actorId = member.key, role = member.role,
            alive = member.alive == false and false or nil, departed = member.departed == true or nil,
            banditLeaving = member.leaving == true or nil }
    end
    if not mine then return nil end
    local bandit = {}
    for _, key in ipairs(BANDIT_FIELDS) do bandit[key] = copyValue(saved.bandit[key], 0) end
    local x, y, z = saved.anchor.x, saved.anchor.y, saved.anchor.z
    local scene = {
        handle = saved.handle, id = saved.handle, source = source, standoff = true, archetype = "addon_standoff",
        members = members, bandit = bandit,
        house = { anchor = { x = x, y = y, z = z }, bounds = { x1 = x, y1 = y, x2 = x, y2 = y } },
        take = copyValue(saved.take, 0), payMs = saved.payMs, after = saved.after,
        outcome = saved.outcome, reason = saved.reason, items = copyValue(saved.items, 0),
    }
    local encounter = SC.BanditEncounter
    if not encounter or not encounter.validate(scene) then return nil end
    local phase = scene.bandit.engagement
    -- Before the ending nobody has paid or fought yet.
    if scene.bandit.threatTier ~= "armed" and scene.bandit.threatTier ~= "melee"
        or scene.outcome == nil and (FIGHTING[phase] or phase == "paid") then
        return nil
    end
    return scene
end

-- Every robber carries the same scene; the first restored builds it and the
-- others join by handle.
function Standoff.bindRestored(record, saved)
    if type(record) ~= "table" or type(saved) ~= "table" or byPerson[record.id] then return false end
    local scene = scenes[saved.handle]
    if not scene then
        -- Stopped while they were loading: ordinary strangers again.
        if saved.outcome == nil and SC.AddonEndings.get(saved.source, saved.handle) then return false end
        scene = saved
        scene.startedAt = U().nowMs()
        scenes[scene.handle] = scene
    elseif scene.source ~= saved.source then
        return false
    end
    for _, member in ipairs(scene.members) do
        if member.key == record.id then
            if present(member) then byPerson[record.id] = scene end
            return true
        end
    end
    return false
end

function Standoff.reset()
    scenes, byPerson = {}, {}
    prefix, serial = nil, 0
end

function Standoff.activeCount()
    local count = 0
    for _ in pairs(scenes) do count = count + 1 end
    return count
end

return Standoff
