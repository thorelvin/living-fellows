-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Lifecycle = SC.Lifecycle
local Events = {}
Host.events = Events

local capacity, frameLimit = 256, 16
local listeners = {}
local ring, head, count = {}, 1, 0
local sequence, dropped, attached, privateCount = 0, 0, 0, 0
local scheduler, preciseNow, deliveringPrivate
local timerQueued = false

local hooks = {
    ["companion.recruited"] = function(fn)
        if fn then Lifecycle.on("companion.recruited", "api", fn)
        else Lifecycle.off("companion.recruited", "api") end
    end,
    ["companion.died"] = function(fn)
        if fn then Lifecycle.on("companion.died", "api", fn)
        else Lifecycle.off("companion.died", "api") end
    end,
    ["companion.left"] = function(fn)
        if fn then Lifecycle.on("companion.left", "api", fn)
        else Lifecycle.off("companion.left", "api") end
    end,
    ["order.changed"] = function(fn)
        if fn then Lifecycle.on("order.changed", "api", fn)
        else Lifecycle.off("order.changed", "api") end
    end,
    ["trip.departed"] = function(fn)
        if fn then Lifecycle.on("trip.departed", "api", fn)
        else Lifecycle.off("trip.departed", "api") end
    end,
    ["trip.returned"] = function(fn)
        if fn then Lifecycle.on("trip.returned", "api", fn)
        else Lifecycle.off("trip.returned", "api") end
    end,
    ["job.started"] = function(fn)
        if fn then Lifecycle.on("job.started", "api", fn)
        else Lifecycle.off("job.started", "api") end
    end,
    ["job.finished"] = function(fn)
        if fn then Lifecycle.on("job.finished", "api", fn)
        else Lifecycle.off("job.finished", "api") end
    end,
    ["activity.started"] = function(fn)
        if fn then Lifecycle.on("activity.started", "api", fn)
        else Lifecycle.off("activity.started", "api") end
    end,
    ["activity.finished"] = function(fn)
        if fn then Lifecycle.on("activity.finished", "api", fn)
        else Lifecycle.off("activity.finished", "api") end
    end,
    ["folk.met"] = function(fn)
        if fn then Lifecycle.on("folk.met", "api", fn)
        else Lifecycle.off("folk.met", "api") end
    end,
    ["folk.recruited"] = function(fn)
        if fn then Lifecycle.on("folk.recruited", "api", fn)
        else Lifecycle.off("folk.recruited", "api") end
    end,
    ["spawn.finished"] = function(fn)
        if fn then Lifecycle.on("spawn.finished", "api", fn)
        else Lifecycle.off("spawn.finished", "api") end
    end,
    ["person.left"] = function(fn)
        if fn then Lifecycle.on("person.left", "api", fn)
        else Lifecycle.off("person.left", "api") end
    end,
    ["person.died"] = function(fn)
        if fn then Lifecycle.on("person.died", "api", fn)
        else Lifecycle.off("person.died", "api") end
    end,
    ["game.ready"] = function(fn)
        if fn then Lifecycle.on("game.ready", "api", fn)
        else Lifecycle.off("game.ready", "api") end
    end,
    ["rescue.changed"] = function(fn)
        if fn then Lifecycle.on("rescue.changed", "api", fn)
        else Lifecycle.off("rescue.changed", "api") end
    end,
    ["timer.finished"] = function(fn)
        if fn then Lifecycle.on("timer.finished", "api", fn)
        else Lifecycle.off("timer.finished", "api") end
    end,
    ["health.changed"] = function(fn)
        if fn then Lifecycle.on("health.changed", "api", fn)
        else Lifecycle.off("health.changed", "api") end
    end,
    ["relationship.changed"] = function(fn)
        if fn then Lifecycle.on("relationship.changed", "api", fn)
        else Lifecycle.off("relationship.changed", "api") end
    end,
    ["note.read"] = function(fn)
        if fn then Lifecycle.on("note.read", "api", fn)
        else Lifecycle.off("note.read", "api") end
    end,
    ["inventory.transferred"] = function(fn)
        if fn then Lifecycle.on("inventory.transferred", "api", fn)
        else Lifecycle.off("inventory.transferred", "api") end
    end,
    ["place.entered"] = function(fn)
        if fn then Lifecycle.on("place.entered", "api", fn)
        else Lifecycle.off("place.entered", "api") end
    end,
    ["place.left"] = function(fn)
        if fn then Lifecycle.on("place.left", "api", fn)
        else Lifecycle.off("place.left", "api") end
    end,
    ["place.found"] = function(fn)
        if fn then Lifecycle.on("place.found", "api", fn)
        else Lifecycle.off("place.found", "api") end
    end,
    ["escort.finished"] = function(fn)
        if fn then Lifecycle.on("escort.finished", "api", fn)
        else Lifecycle.off("escort.finished", "api") end
    end,
    ["scene.finished"] = function(fn)
        if fn then Lifecycle.on("scene.finished", "api", fn)
        else Lifecycle.off("scene.finished", "api") end
    end,
    ["standoff.finished"] = function(fn)
        if fn then Lifecycle.on("standoff.finished", "api", fn)
        else Lifecycle.off("standoff.finished", "api") end
    end,
    ["scenario.started"] = function(fn)
        if fn then Lifecycle.on("scenario.started", "api", fn)
        else Lifecycle.off("scenario.started", "api") end
    end,
    ["quest.dropped"] = function(fn)
        if fn then Lifecycle.on("quest.dropped", "api", fn)
        else Lifecycle.off("quest.dropped", "api") end
    end,
    ["group.appeared"] = function(fn)
        if fn then Lifecycle.on("group.appeared", "api", fn)
        else Lifecycle.off("group.appeared", "api") end
    end,
    ["group.met"] = function(fn)
        if fn then Lifecycle.on("group.met", "api", fn)
        else Lifecycle.off("group.met", "api") end
    end,
    ["group.changed"] = function(fn)
        if fn then Lifecycle.on("group.changed", "api", fn)
        else Lifecycle.off("group.changed", "api") end
    end,
    ["group.gone"] = function(fn)
        if fn then Lifecycle.on("group.gone", "api", fn)
        else Lifecycle.off("group.gone", "api") end
    end,
    ["clear.finished"] = function(fn)
        if fn then Lifecycle.on("clear.finished", "api", fn)
        else Lifecycle.off("clear.finished", "api") end
    end,
    ["dialogue.closed"] = function(fn)
        if fn then Lifecycle.on("dialogue.closed", "api", fn)
        else Lifecycle.off("dialogue.closed", "api") end
    end,
    ["move.reached"] = function(fn)
        if fn then Lifecycle.on("move.reached", "api", fn)
        else Lifecycle.off("move.reached", "api") end
    end,
    ["move.finished"] = function(fn)
        if fn then Lifecycle.on("move.finished", "api", fn)
        else Lifecycle.off("move.finished", "api") end
    end,
}

local function id(value)
    return type(value) == "string" and #value <= 96 and string.sub(value, 1, 3) == "sc-"
end

local Work = {
    kindByEvent = {
        ["job.started"] = "jobKinds", ["job.finished"] = "jobKinds",
        ["activity.started"] = "activityIds", ["activity.finished"] = "activityIds",
    },
    jobEvents = {}, activityEvents = {}, jobSerial = 0,
}

function Work.jobId(value)
    return type(value) == "string" and #value >= 5 and #value <= 96
        and string.sub(value, 1, 4) == "job:"
end

function Work.validPayload(name, source, category)
    local values = Host.eventValues
    if not values then return false end
    if category == "jobKinds" and not Work.jobId(source.job) then return false end
    if (name == "job.finished" or name == "activity.finished") and not values.outcomes[source.outcome] then
        return false
    end
    local kind = source.kind
    return type(kind) == "string" and (values[category][kind] == true or SC.StableValue.isAddonKind(kind))
end

local function membersCopy(source)
    if type(source) ~= "table" or getmetatable(source) ~= nil or #source > 4 then return end
    local copy, seen = {}, 0
    for index, value in pairs(source) do
        if type(index) ~= "number" or index < 1 or index > #source or index % 1 ~= 0
            or not id(value) then return end
        copy[index] = value
        seen = seen + 1
    end
    if seen == #source then return copy end
end

local personEvents = { ["person.left"] = true, ["person.died"] = true, ["spawn.finished"] = true }
-- addon_leave: the add-on sent its stranger away (lf.people.leave);
-- captured, departed: an add-on group's member was taken prisoner or sent
-- away by LF's story (0.27.470).
local LEFT_REASONS = { stay_ended = true, addon_missing = true, addon_leave = true, captured = true, departed = true }
local tiers = { cautious = true, ally = true, trusted = true, close = true, family = true }

local function copyRelationship(source)
    local trust, bond = source.trust, source.bond
    if not id(source.id) or not tiers[source.tier]
        or not SC.StableValue.isFinite(trust) or trust < 0 or trust > 100
        or not SC.StableValue.isFinite(bond) or bond < 0 or bond > 100 then return end
    return { id = source.id, trust = trust, bond = bond, tier = source.tier }
end

local healthBands = { fine = true, hurt = true, badly_hurt = true, critical = true }
local function copyHealth(source)
    if not id(source.id) or not healthBands[source.health] or not healthBands[source.previous] then return end
    return { id = source.id, health = source.health, previous = source.previous }
end

local function addonSource(value)
    return type(value) == "string" and value ~= "builtin"
        and SC.StableValue.isAddonKind(value .. ":event")
end

local function copyPersonPayload(name, source)
    if not addonSource(source.source) or source.key ~= nil and not SC.StableValue.isAddonName(source.key) then return end
    if name == "spawn.finished" then
        local request, how, outcome = source.request, source.how, source.outcome
        if not SC.StableValue.isFinite(request) or request < 1 or request > 10000000 or request % 1 ~= 0
            or (how ~= "appear" and how ~= "walk_in") or type(source.recruited) ~= "boolean" then return end
        if outcome == "spawned" then
            if not id(source.id) or source.reason ~= nil then return end
        elseif outcome == "failed" then
            if source.id ~= nil or not SC.People or not SC.People.isSpawnFailure(source.reason) then return end
        else
            return
        end
        return { request = request, key = source.key, source = source.source, how = how, recruited = source.recruited,
            outcome = outcome, id = source.id, reason = source.reason }
    end
    if not id(source.id) or not SC.StableValue.isFinite(source.at) or source.at < 0 then return end
    if name == "person.left" and not LEFT_REASONS[source.reason] then return end
    return { id = source.id, key = source.key, source = source.source, at = source.at,
        reason = name == "person.left" and source.reason or nil }
end

local function copyAdditions(name, payload, source)
    if type(source) ~= "table" or getmetatable(source) ~= nil then source = nil end
    if name == "companion.recruited" or name == "companion.left" then
        local owner = source and source.source
        local key = source and source.key
        local addon = addonSource(owner)
        return { source = addon and owner or "builtin",
            key = name == "companion.recruited" and addon and SC.StableValue.isAddonName(key) and key or nil }
    elseif name == "companion.died" and source and source.cause == "zombified" then
        return { cause = source.cause }
    elseif name == "folk.met" and payload.folk ~= "builtin" and source and id(source.person) then
        return { person = source.person }
    end
end

local function itemTypes(source, allowNotes)
    if type(source) ~= "table" or getmetatable(source) ~= nil or #source > 20 then return end
    local copy, seen = {}, 0
    for index, value in pairs(source) do
        if type(index) ~= "number" or index < 1 or index > #source or index % 1 ~= 0 then return end
        if type(value) == "string" and #value <= 160 and value:match("^[%w_%-]+%.[%w_%-]+$") then
            copy[index] = value
        else
            local note = allowNotes and SC.FolkDefinition and SC.FolkDefinition.noteName(value)
            if not note then return end
            copy[index] = { note = note }
        end
        seen = seen + 1
    end
    if seen == #source then return copy end
end

local function copyTransfer(source)
    local toPerson, toPlayer = itemTypes(source.toPerson), itemTypes(source.toPlayer, true)
    if not id(source.id) or not SC.StableValue.isAddonName(source.receipt) or not toPerson or not toPlayer
        or #toPerson + #toPlayer == 0 then return end
    return { id = source.id, receipt = source.receipt, toPerson = toPerson, toPlayer = toPlayer }
end

local moveOutcomes = { arrived = true, interrupted = true, failed = true }

local function copyMove(source)
    local handle, reason = source.handle, source.reason
    if not id(source.id) or type(handle) ~= "string" or #handle == 0 or #handle > 64
        or not moveOutcomes[source.outcome] then return end
    if reason ~= nil and (type(reason) ~= "string" or #reason == 0 or #reason > 64) then return end
    return { id = source.id, handle = handle, outcome = source.outcome, reason = reason }
end

local clearOutcomes = { cleared = true, failed = true, interrupted = true }

local function copyClear(source)
    local handle, reason, removed, left = source.handle, source.reason, source.removed, source.left
    if type(handle) ~= "string" or #handle == 0 or #handle > 64 or not clearOutcomes[source.outcome] then return end
    if reason ~= nil and (type(reason) ~= "string" or #reason == 0 or #reason > 64) then return end
    for _, count in ipairs({ removed, left }) do
        if type(count) ~= "number" or count % 1 ~= 0 or count < 0 or count > 100000 then return end
    end
    return { handle = handle, outcome = source.outcome, reason = reason, removed = removed, left = left }
end

local dialogueReasons = { finished = true, player = true, danger = true, distance = true, departed = true,
    died = true, disabled = true, error = true }

local function copyDialogue(source)
    if not id(source.id) or not SC.StableValue.isAddonName(source.name) or not dialogueReasons[source.reason] then
        return
    end
    return { id = source.id, name = source.name, reason = source.reason }
end

local escortOutcomes = { arrived = true, died = true, abandoned = true, timed_out = true, interrupted = true }

-- A stop's line or conversation: both absent, or talk with a
-- reason only when it was skipped.
local TALK = { said = true, opened = true, skipped = true }
local function talkFields(source, copy)
    local talk, reason = source.talk, source.talkReason
    if talk == nil and reason == nil then return copy end
    if not TALK[talk] then return end
    if (talk == "skipped") ~= (reason ~= nil) then return end
    if reason ~= nil and (type(reason) ~= "string" or #reason == 0 or #reason > 64) then return end
    copy.talk, copy.talkReason = talk, reason
    return copy
end

local function copyEscort(source)
    local handle, reason = source.handle, source.reason
    if not id(source.id) or type(handle) ~= "string" or #handle == 0 or #handle > 64
        or not escortOutcomes[source.outcome] then return end
    if reason ~= nil and (type(reason) ~= "string" or #reason == 0 or #reason > 64) then return end
    return talkFields(source, { id = source.id, handle = handle, outcome = source.outcome, reason = reason })
end

local sceneReasons = { danger_nearby = true, person_unavailable = true, person_busy = true,
    person_too_far = true, player_too_far = true, player_unavailable = true, order_changed = true, scene_stopped = true }

local function copyScene(source)
    local handle, outcome, reason, beat = source.handle, source.outcome, source.reason, source.beat
    if type(handle) ~= "string" or #handle == 0 or #handle > 64
        or type(beat) ~= "number" or beat % 1 ~= 0 or beat < 0 or beat > 32 then return end
    if outcome == "finished" and reason == nil or outcome == "interrupted" and sceneReasons[reason] then
        return { handle = handle, outcome = outcome, reason = reason, beat = beat }
    end
end

local standoffOutcomes = { paid = true, refused = true, fought = true, fled = true, interrupted = true }

-- standoff.finished: the robbers' ids and what was set down as { type, count }.
local function copyStandoff(source)
    local handle, reason, people, items = source.handle, source.reason, source.people, source.items
    if type(handle) ~= "string" or #handle == 0 or #handle > 64 or not standoffOutcomes[source.outcome] then return end
    if reason ~= nil and (type(reason) ~= "string" or #reason == 0 or #reason > 64) then return end
    if type(people) ~= "table" or #people < 1 or #people > 4 or type(items) ~= "table" or #items > 7 then return end
    local copy = { handle = handle, outcome = source.outcome, reason = reason, people = {}, items = {} }
    for index, value in ipairs(people) do
        if not id(value) then return end
        copy.people[index] = value
    end
    for index, row in ipairs(items) do
        if type(row) ~= "table" or type(row.type) ~= "string" or #row.type == 0 or #row.type > 96
            or type(row.count) ~= "number" or row.count % 1 ~= 0 or row.count < 1 or row.count > 7 then return end
        copy.items[index] = { type = row.type, count = row.count }
    end
    return copy
end

-- scenario.started: how each of the story's people settled, in the order the
-- scenario lists them.
local function copyScenario(source)
    local people = source.people
    if not SC.StableValue.isAddonName(source.name) or type(people) ~= "table" or #people > 4 then return end
    local copy = { name = source.name, people = {} }
    for index, row in ipairs(people) do
        if type(row) ~= "table" or not SC.StableValue.isAddonName(row.key) then return end
        if row.outcome == "spawned" then
            if not id(row.id) or row.reason ~= nil then return end
        elseif row.outcome ~= "failed" or row.id ~= nil or type(row.reason) ~= "string"
            or #row.reason == 0 or #row.reason > 64 then return end
        copy.people[index] = { key = row.key, outcome = row.outcome, id = row.id, reason = row.reason }
    end
    return copy
end

local groupFacts = {
    kind = { household = true, bandits = true },
    standing = { wary = true, tolerated = true, trusted = true, hostile = true },
    cause = { weapon = true, trespass = true, theft = true, violence = true, murder = true, story = true, other = true },
    outcome = { destroyed = true, dispersed = true },
}

-- group.appeared, group.met, group.changed and group.gone.
local function copyGroup(name, source)
    if not SC.StableValue.isAddonName(source.name) then return end
    local copy = { name = source.name }
    for _, field in ipairs(Lifecycle.contracts[name].payload) do
        local value = source[field]
        if field ~= "name" and (value ~= nil or field ~= "cause") then
            if not groupFacts[field == "previous" and "standing" or field][value] then return end
            copy[field] = value
        end
    end
    return copy
end
local groupEvents = { ["group.appeared"] = true, ["group.met"] = true, ["group.changed"] = true, ["group.gone"] = true }

local function copyPlace(source, found)
    local x, y, z = source.x, source.y, source.z
    if not SC.StableValue.isFinite(x) or x % 1 ~= 0 or math.abs(x) > 1000000 then return end
    if not SC.StableValue.isFinite(y) or y % 1 ~= 0 or math.abs(y) > 1000000 then return end
    if type(z) ~= "number" or z % 1 ~= 0 or z < -32 or z > 31 then return end
    if found then
        if not SC.StableValue.isAddonName(source.name) or not SC.StableValue.isFinite(source.gameHour) or source.gameHour < 0 then return end
        return { name = source.name, x = x, y = y, z = z, gameHour = source.gameHour }
    end
    local handle = source.handle
    if type(handle) ~= "string" or #handle == 0 or #handle > 64 then return end
    local who = source.who
    if who == "player" then
        if source.id ~= nil then return end
    elseif (who ~= "companion" and who ~= "person") or not id(source.id) then
        return
    end
    return { handle = handle, x = x, y = y, z = z, who = who, id = source.id }
end

local function copyReached(source)
    local handle, point, round = source.handle, source.point, source.round
    if not id(source.id) or type(handle) ~= "string" or #handle == 0 or #handle > 64 then return end
    if type(point) ~= "number" or point % 1 ~= 0 or point < 1 or point > 16 then return end
    if type(round) ~= "number" or round % 1 ~= 0 or round < 1 or round > 1000000000 then return end
    return talkFields(source, { id = source.id, handle = handle, point = point, round = round })
end

local function copyRescue(source)
    local action, state = source.action, source.state
    local lift = action == "carry" or action == "assist"
    if not id(source.id) or not (lift or action == "walkWith" or action == "setDown") then return end
    if state == "started" or state == "changed" or state == "expired" or state == "declined"
        or state == "interrupted" or (state == "ready" and lift)
        or (state == "arrived" and action == "walkWith")
        or (state == "released" and (lift or action == "setDown")) then
        return { id = source.id, action = action, state = state }
    end
end

local function copyPayload(name, source)
    if type(source) ~= "table" or getmetatable(source) ~= nil then return end
    if personEvents[name] then return copyPersonPayload(name, source) end
    if groupEvents[name] then return copyGroup(name, source) end
    if name == "relationship.changed" then return copyRelationship(source) end
    if name == "health.changed" then return copyHealth(source) end
    if name == "rescue.changed" then return copyRescue(source) end
    if name == "timer.finished" then
        if SC.StableValue.isAddonName(source.name) and SC.StableValue.isFinite(source.hoursLate)
            and source.hoursLate >= 0 then return { name = source.name, hoursLate = source.hoursLate } end
        return nil
    end
    if name == "note.read" then
        if SC.StableValue.isAddonName(source.name) and SC.StableValue.isFinite(source.gameHour)
            and source.gameHour >= 0 then return { name = source.name, gameHour = source.gameHour } end
        return nil
    end
    if name == "inventory.transferred" then return copyTransfer(source) end
    if name == "move.finished" then return copyMove(source) end
    if name == "move.reached" then return copyReached(source) end
    if name == "place.entered" or name == "place.left" then return copyPlace(source) end
    if name == "place.found" then return copyPlace(source, true) end
    if name == "escort.finished" then return copyEscort(source) end
    if name == "scene.finished" then return copyScene(source) end
    if name == "standoff.finished" then return copyStandoff(source) end
    if name == "scenario.started" then return copyScenario(source) end
    if name == "quest.dropped" then
        if SC.StableValue.isAddonName(source.name) then return { name = source.name } end
        return nil
    end
    if name == "clear.finished" then return copyClear(source) end
    if name == "dialogue.closed" then return copyDialogue(source) end
    local category = Work.kindByEvent[name]
    if category and not Work.validPayload(name, source, category) then return end
    local copy = {}
    for _, field in ipairs(Lifecycle.contracts[name].payload) do
        local value = source[field]
        if field == "members" then
            value = membersCopy(value)
            if not value then return end
        elseif field == "companion" then
            if not id(value) then return end
        elseif field == "at" or field == "serial" then
            if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then return end
        elseif field == "folk" then
            if value ~= "builtin" and not SC.StableValue.isAddonKind(value) then return end
        elseif field == "category" then
            if value ~= nil and (source.kind ~= "search" or not SC.StableValue.isAddonKind(value)) then return end
        elseif field ~= "previous" or value ~= nil then
            if type(value) ~= "string" or #value == 0 or #value > 96 then return end
        end
        copy[field] = value
    end
    return copy
end

local function worldAgeHours()
    if type(getGameTime) ~= "function" then return nil end
    local okay, hours = pcall(function() return getGameTime():getWorldAgeHours() end)
    if okay and SC.StableValue.isFinite(hours) and hours >= 0 then return hours end
end
Events.worldAgeHours = worldAgeHours

-- Each listener gets the first-load flag for its own add-on.
local function addReadyFacts(data, entry, record)
    data.firstLoad = entry.ready ~= nil and entry.ready[record.id] == true
    data.worldAgeHours = worldAgeHours()
end

local function pop()
    local entry = ring[head]
    ring[head], head, count = nil, head % capacity + 1, count - 1
    if entry.record then privateCount = privateCount - 1 end
    if entry.timer then timerQueued = false end
    return entry
end

-- Every add-on starts from game.ready, and its firstLoad fact is given once
-- per world. A full queue drops the oldest other entry instead.
local function dropOldest()
    local kept = {}
    while ring[head].name == "game.ready" and #kept < capacity - 1 do kept[#kept + 1] = pop() end
    pop()
    dropped = dropped + 1
    for index = #kept, 1, -1 do
        head = head == 1 and capacity or head - 1
        ring[head], count = kept[index], count + 1
    end
end

-- A location-dependent start leaves the player at the ordinary spawn
-- through the last game.ready delivery, including a split delivery.
function Events.readyPending()
    for offset = 0, count - 1 do
        if ring[(head + offset - 1) % capacity + 1].name == "game.ready" then return true end
    end
    return false
end

-- A watch can resume on another frame. Leave a delivery slice of spare
-- capacity and never make a callback without an event listener wait for it.
function Events.canQueuePlace(owner, entering)
    if count < capacity - frameLimit then return true end
    local channel = listeners[entering and "place.entered" or "place.left"]
    return not channel or not channel.byId[owner]
end

local function push(entry)
    if count == capacity then dropOldest() end
    sequence = sequence + 1
    local index = (head + count - 1) % capacity + 1
    entry.sequence = sequence
    ring[index], count = entry, count + 1
    if entry.record then privateCount = privateCount + 1 end
end

local function enqueue(name, source, additions)
    -- Runtime also notifies its internal listeners on a bridge-disabled commit.
    if name == "game.ready" and (not SC.State or SC.State.active ~= true) then return end
    local channel = listeners[name]
    if not channel then return end
    local targets = channel.ordered
    -- An owner-only event reaches the add-on its sender names, if it listens.
    if Lifecycle.contracts[name].audience == "owner" then
        local owner = type(additions) == "table" and getmetatable(additions) == nil and additions.owner
        local target = type(owner) == "string" and channel.byId[owner]
        if not target then return end
        targets, additions = { target }, nil
    end
    local payload = copyPayload(name, source)
    if not payload then return end
    local timer
    if name == "timer.finished" then
        timer = SC.ApiTimers and SC.ApiTimers.pending(targets[1].record, payload.name)
        if not timer or timerQueued then return end
        timerQueued = true
    end
    push({ channel = channel, targets = targets, cursor = 1, name = name, data = payload,
        timer = timer,
        additions = copyAdditions(name, payload, additions),
        ready = name == "game.ready" and Host.save and Host.save.readyFacts() or nil })
end

local adjustSchedule
local function deliver(_, remaining)
    local hadPrivate = privateCount > 0
    local started = preciseNow and preciseNow()
    local timers = listeners["timer.finished"]
    if timers and SC.ApiTimers and not timerQueued and count < capacity and (not started or remaining > 0) then
        SC.ApiTimers.poll(timers.ordered)
    end
    local through = sequence
    for _ = 1, frameLimit do
        local entry = ring[head]
        if not entry or entry.sequence > through
            or started and preciseNow() - started >= remaining then break end
        if entry.record then
            local enabled = not Host.disabledReason(entry.record, entry.surface)
            if enabled and not Host.isActive(entry.record) then break end
            pop()
            if enabled then
                deliveringPrivate = true
                Host.guard(entry.record, entry.surface, entry.name, entry.callback, entry.data, entry.outcome)
                deliveringPrivate = false
            end
        else
            local target = entry.targets[entry.cursor]
            entry.cursor = entry.cursor + 1
            if entry.cursor > #entry.targets then pop() end
            if entry.channel.byId[target.record.id] == target and Host.isActive(target.record) then
                local data = copyPayload(entry.name, entry.data)
                if entry.additions then
                    for field, value in pairs(entry.additions) do data[field] = value end
                end
                if entry.name == "game.ready" then addReadyFacts(data, entry, target.record) end
                if entry.timer then data.hoursLate = SC.ApiTimers.consume(target.record, entry.timer) end
                if not entry.timer or data.hoursLate then
                    Host.guard(target.record, "events", entry.name, target.callback, data)
                end
            end
        end
    end
    if hadPrivate and attached == 0 and privateCount == 0 then
        ring, head, count, timerQueued = {}, 1, 0, false
        adjustSchedule()
    end
    return true, nil, count > 0
end

adjustSchedule = function()
    if not scheduler then return end
    if attached > 0 or privateCount > 0 then
        local priority = scheduler.lowestStockPriority("background") - 1
        scheduler.register("api.events", 1, priority, deliver, {
            lane = "background", addon = true, continuations = true, fixedInterval = true,
        })
    else
        scheduler.unregister("api.events")
    end
end

function Events.startRuntime(tasks, clock)
    scheduler, preciseNow = tasks, clock
    if attached > 0 or privateCount > 0 then adjustSchedule() end
end

-- Only the job and downtime adapters enqueue their own finish callbacks.
-- A bound add-on can stage delivery while the runtime is being restored.
function Events.defer(record, surface, kind, callback, first, outcome)
    if surface ~= "jobs" and surface ~= "downtime" then return false, "finish_surface_invalid" end
    local registered = false
    for _, candidate in ipairs(Host.ordered()) do
        if candidate == record then
            registered = candidate.bound == true
            break
        end
    end
    if not registered or Host.disabledReason(record, surface) then return false, "addon_disabled" end
    local prefix = record.id .. ":"
    if type(kind) ~= "string" or #kind > 96 or string.sub(kind, 1, #prefix) ~= prefix
        or not string.match(string.sub(kind, #prefix + 1), "^[a-z0-9][a-z0-9_%-]*$")
        or type(callback) ~= "function" then
        return false, "finish_callback_invalid"
    end
    if outcome ~= "completed" and outcome ~= "cancelled" and outcome ~= "failed" then
        return false, "finish_outcome_invalid"
    end
    local payload = first
    if surface == "jobs" then
        if type(first) ~= "table" or getmetatable(first) ~= nil
            or not Work.jobId(first.id) or first.kind ~= kind
            or first.companion ~= nil and not id(first.companion)
            or first.target ~= nil and type(first.target) ~= "table" then
            return false, "finish_payload_invalid"
        end
        local target, reason = Host.copyData(first.target, { entries = 256 })
        if reason then return false, reason end
        payload = { id = first.id, kind = kind, companion = first.companion, target = target }
    elseif not id(first) then
        return false, "finish_payload_invalid"
    end
    local wake = attached == 0 and privateCount == 0 and not deliveringPrivate
    push({ record = record, surface = surface, name = kind,
        callback = callback, data = payload, outcome = outcome })
    if wake then adjustSchedule() end
    return true
end

-- Stock code sees a nil adapter when neither event in its pair is watched.
-- Attempts are session-local and retain only the exact active row or token.
function Work.jobEvents.beginJob(job, companion)
    if Work.jobAttempts[job] or not id(companion) or not Work.jobId(job.id) then return end
    Work.jobSerial = Work.jobSerial + 1
    Work.jobAttempts[job] = { companion = companion, kind = job.type, job = job.id, serial = Work.jobSerial }
    Lifecycle.publishJobStarted(companion, job.type, job.id)
end

function Work.jobEvents.endJob(job, outcome)
    local attempt = Work.jobAttempts[job]
    if not attempt then return end
    Work.jobAttempts[job] = nil
    Lifecycle.publishJobFinished(attempt.companion, attempt.kind, attempt.job, outcome)
end

function Work.jobEvents.endAllJobs()
    local ordered = {}
    for _, attempt in pairs(Work.jobAttempts) do ordered[#ordered + 1] = attempt end
    Work.jobAttempts, Work.jobSerial = {}, 0
    table.sort(ordered, function(a, b) return a.serial < b.serial end)
    for _, attempt in ipairs(ordered) do
        Lifecycle.publishJobFinished(attempt.companion, attempt.kind, attempt.job, "cancelled")
    end
end

function Work.activityEvents.beginActivity(npc, kind, token)
    if not token or Work.activityAttempts[token] then return end
    local companion = SC.Registry.idOf(npc)
    if not id(companion) then return end
    if not SC.StableValue.isAddonKind(kind) then kind = SC.CompanionView.activityId(kind) end
    Work.activityAttempts[token] = { actor = npc, companion = companion, kind = kind }
    Lifecycle.publishActivityStarted(companion, kind)
end

function Work.activityEvents.endActivity(npc, token, outcome)
    local attempt = Work.activityAttempts[token]
    if not attempt or attempt.actor ~= npc then return end
    Work.activityAttempts[token] = nil
    Lifecycle.publishActivityFinished(attempt.companion, attempt.kind, outcome)
end

function Work.updateAdapter(name)
    local category = Work.kindByEvent[name]
    if category == "jobKinds" then
        if listeners["job.started"] or listeners["job.finished"] then
            if not Work.jobAttempts then Work.jobAttempts = {} end
            Lifecycle.jobEvents = Work.jobEvents
        else
            Lifecycle.jobEvents, Work.jobAttempts, Work.jobSerial = nil, nil, 0
        end
    elseif category == "activityIds" then
        if listeners["activity.started"] or listeners["activity.finished"] then
            if not Work.activityAttempts then Work.activityAttempts = {} end
            Lifecycle.activityEvents = Work.activityEvents
        else
            Lifecycle.activityEvents, Work.activityAttempts = nil, nil
        end
    end
end

local function attach(record, name, callback)
    local channel = listeners[name]
    local opening = channel == nil
    if opening then
        if not callback then return end
        channel = { byId = {} }
        listeners[name] = channel
    end
    if callback then
        channel.byId[record.id] = { record = record, callback = callback }
    else
        channel.byId[record.id] = nil
    end
    local ordered = {}
    for _, subscription in pairs(channel.byId) do ordered[#ordered + 1] = subscription end
    table.sort(ordered, function(a, b) return a.record.id < b.record.id end)
    channel.ordered = ordered
    if #ordered == 0 then
        hooks[name](nil)
        listeners[name] = nil
        Work.updateAdapter(name)
        attached = attached - 1
        if attached == 0 and privateCount == 0 and not deliveringPrivate then
            ring, head, count, timerQueued = {}, 1, 0, false
            adjustSchedule()
        end
    elseif opening then
        hooks[name](function(payload, additions) enqueue(name, payload, additions) end)
        Work.updateAdapter(name)
        attached = attached + 1
        if attached == 1 and privateCount == 0 and not deliveringPrivate then adjustSchedule() end
    end
end

function Events.set(record, name, callback)
    record.eventListeners = record.eventListeners or {}
    record.eventListeners[name] = callback
    if record.bound and not Host.disabledReason(record, "events") then attach(record, name, callback) end
    return true
end

function Events.dropped()
    return dropped
end

Host.bindAtSeal("events", function(record, summary)
    for name, callback in pairs(record.eventListeners or {}) do
        attach(record, name, callback)
        summary.listeners = summary.listeners + 1
    end
end)

Host.onDisable("events", function(record)
    for name in pairs(record.eventListeners or {}) do attach(record, name, nil) end
end)

return Events
