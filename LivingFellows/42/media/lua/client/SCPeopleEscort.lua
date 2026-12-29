-- SPDX-License-Identifier: MIT
-- Escorts. An add-on's own stranger follows the player as a companion
-- on trial, so they ride along and fight with the squad, but the player and
-- other add-ons cannot order, dismiss, equip or send them anywhere. The
-- escort ends when both reach the spot (arrived), when the person dies, when
-- the player dies or stays more than 100 m away for two minutes (abandoned),
-- or when the optional game-hour limit runs out (timed_out). Then the person
-- is a stranger again, holding the spot where they stand, with a fresh stay.
-- An arrived escort may end with a line (say) or one of the add-on's
-- conversations (dialogue), once the person is a stranger again.
-- The escort is saved with the person, and how it ended by SCAddonEndings;
-- callbacks last one session.
local SC = LivingFellows
local Escort = {}
SC.PeopleEscort = Escort

local RADIUS_MAX, HOURS_MAX, STAY_DEFAULT = 100, 72, 24
local FAR_M, FAR_MS = 100, 120000
local RELEASE_RETRY_MS = 5000
local LINE_BYTES = 189
local PHASES = { escort = true, release = true }
local rules = {
    target = "must be a plain table with at, radius and optional hours, stayGameHours, and say or dialogue",
    talk = "may have say or dialogue, not both",
    dialogue = "must name one of the add-on's conversations",
    at = "must be a plain table with whole-number x and y and an optional z",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    radius = "must be a number of meters from 1 to 100",
    hours = "must be a number of game hours from 1 to 72",
}
local rows, byHandle = {}, {}
local prefix, serial = nil, 0
local ownerPresent, stopTalk

local function U() return SC.GameplayUtil end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function within(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper
end

local function worldHour()
    local time = type(getGameTime) == "function" and getGameTime()
    local valid, hour = SC.Call.method(time, "getWorldAgeHours")
    if valid and SC.StableValue.isFinite(hour) and hour >= 0 then return hour end
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function inVehicle(actor)
    local valid, vehicle = SC.Call.method(actor, "getVehicle")
    return valid and vehicle ~= nil
end

local function checkAt(at)
    if not plain(at) then return nil, "target.at", rules.at end
    for key in pairs(at) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil, "target.at", rules.at end
    end
    if not whole(at.x, -1000000, 1000000) then return nil, "target.at.x", rules.coordinate end
    if not whole(at.y, -1000000, 1000000) then return nil, "target.at.y", rules.coordinate end
    if at.z ~= nil and not whole(at.z, -32, 31) then return nil, "target.at.z", rules.level end
    return { x = at.x, y = at.y, z = at.z }
end

local TARGET_FIELDS = { at = true, radius = true, hours = true, stayGameHours = true, say = true, dialogue = true }

-- Returns a detached { at, radius, hours, stayHours, say, dialogue } or nil,
-- path, rule.
local function checkTarget(target, owner)
    if not plain(target) then return nil, "target", rules.target end
    for key in pairs(target) do
        if not TARGET_FIELDS[key] then return nil, "target", rules.target end
    end
    local at, path, rule = checkAt(target.at)
    if not at then return nil, path, rule end
    if not within(target.radius, 1, RADIUS_MAX) then return nil, "target.radius", rules.radius end
    if target.hours ~= nil and not within(target.hours, 1, HOURS_MAX) then
        return nil, "target.hours", rules.hours
    end
    if target.stayGameHours ~= nil and not within(target.stayGameHours, 1, HOURS_MAX) then
        return nil, "target.stayGameHours", rules.hours
    end
    local say, dialogue = target.say, target.dialogue
    if say ~= nil and dialogue ~= nil then return nil, "target", rules.talk end
    if say ~= nil then
        local copied, _, sayRule = SC.AddonText.copy(say, LINE_BYTES)
        if copied == nil then return nil, "target.say", sayRule end
        say = copied
    end
    if dialogue ~= nil and not (SC.AddonDialogue and SC.AddonDialogue.has(owner, dialogue)) then
        return nil, "target.dialogue", rules.dialogue
    end
    return { at = at, radius = target.radius, hours = target.hours, stayHours = target.stayGameHours or STAY_DEFAULT,
        say = say, dialogue = dialogue }
end

local function matches(row, record)
    return row ~= nil and type(record) == "table" and row.source == record.source and row.key == record.key
        and (row.actor == nil or record.actor == nil or row.actor == record.actor)
end

local function recordFor(row)
    local record = SC.Registry and SC.Registry.byId(row.id)
    if matches(row, record) then return record end
end

-- The person stays out of every companion list, order and job while an
-- escort holds them, including the wait for their release after it ends.
function Escort.isEscorted(record)
    return type(record) == "table" and matches(rows[record.id], record)
end

function Escort.isEscortedId(id)
    if type(id) ~= "string" or not rows[id] then return false end
    return recordFor(rows[id]) ~= nil
end

local function placeWords(row)
    if row.words ~= nil then return row.words or nil end
    local described = SC.Places and SC.Places.describe(row.at)
    local words = false
    if type(described) == "table" then
        if described.kind ~= "outdoors" then
            words = described.text or false
        elseif described.street and type(described.meters) == "number" and described.meters <= 20 then
            words = described.street
        elseif described.street and described.text then
            words = "a spot " .. described.text
        end
    end
    row.words = words
    return words or nil
end

-- Returns the reason key and argument shown on every closed option.
function Escort.lockFor(id)
    if not Escort.isEscortedId(id) then return nil end
    local words = placeWords(rows[id])
    if words then return "UI_SC_Escort_Locked", words end
    return "UI_SC_Escort_LockedSomewhere"
end

local function drop(row)
    if rows[row.id] == row then rows[row.id] = nil end
    if byHandle[row.handle] == row then byHandle[row.handle] = nil end
end

-- The person becomes a stranger again where they stand, with a fresh stay.
-- A seated passenger waits until they are on foot; the release is saved and
-- retried until it holds.
local function release(row, now)
    local record = recordFor(row)
    if not record then
        drop(row)
        return true
    end
    -- A body keeps its hold until the vitals task retires it, so the death
    -- is told as a person's and never as a companion's.
    local actor = record.actor
    if not actor or U().isDead(actor) then return false end
    if now < (row.retryAt or 0) or inVehicle(actor) then return false end
    local hour = worldHour()
    local commands = SC.Commands
    local ended = hour and commands and commands.endEscort and commands.endEscort(actor)
    if ended ~= true then
        row.retryAt = now + RELEASE_RETRY_MS
        return false
    end
    record.personStayUntil = hour + row.stayHours
    drop(row)
    return true
end

-- The end's line or conversation: only an arrived escort runs it, once the
-- person is a stranger again; any other end is skipped with its outcome.
local function endTalk(row, outcome, released)
    if row.say == nil and row.dialogue == nil then return nil, nil end
    if outcome ~= "arrived" then return "skipped", outcome end
    if not released then return "skipped", "person_unavailable" end
    if not stopTalk then return "skipped", "api_unavailable" end
    return stopTalk(row.source, row.id, row.say, row.dialogue)
end

-- A quiet finish (the add-on is gone or disabled) sends no event or callback.
-- The person is released first, so an arrival's conversation opens with a
-- stranger.
local function finish(row, outcome, reason, now, quiet)
    if row.phase ~= "escort" then return end
    row.phase, row.outcome, row.reason = "release", outcome, reason
    SC.AddonEndings.remember(row.source, row.handle, outcome, reason)
    local callback = row.onFinished
    row.onFinished = nil
    local released = release(row, now)
    if quiet then return end
    local talk, talkReason = endTalk(row, outcome, released)
    if SC.Lifecycle then
        SC.Lifecycle.publishEscortFinished(row.source, row.id, row.handle, outcome, reason, talk, talkReason)
    end
    if callback then
        pcall(callback, { id = row.id, handle = row.handle, outcome = outcome, reason = reason,
            talk = talk, talkReason = talkReason })
    end
end

local function inside(row, actor)
    local x, y, z = U().position(actor)
    if not x then return false end
    if row.at.z ~= nil and math.floor(z or 0) ~= row.at.z then return false end
    local dx, dy = x - (row.at.x + 0.5), y - (row.at.y + 0.5)
    return dx * dx + dy * dy <= row.radius * row.radius
end

function Escort.start(owner, id, target, onFinished)
    local checked, path, rule = checkTarget(target, owner)
    if not checked then return nil, "escort_invalid", path, rule end
    if onFinished ~= nil and type(onFinished) ~= "function" then
        return nil, "escort_invalid", "onFinished", "must be a function"
    end
    local record = type(id) == "string" and SC.Registry and SC.Registry.byId(id) or nil
    if not record or record.source ~= owner then return nil, "person_not_found" end
    if Escort.isEscorted(record) or SC.AddonStandoff and SC.AddonStandoff.holds(record)
        or SC.CompanionControl and SC.CompanionControl.movingPerson and SC.CompanionControl.movingPerson(id)
        or SC.AddonScenes and SC.AddonScenes.hasPerson(id) then
        return nil, "person_busy"
    end
    local strangers = SC.PeopleStrangers
    if not strangers or not strangers.is(record) then return nil, "person_not_found" end
    local actor = record.actor
    if not actor or U().isDead(actor) then return nil, "person_not_found" end
    local life = SC.CompanionLife
    if record.runtime and record.runtime.removalPending or U().squareOf(actor) == nil or inVehicle(actor)
        or life and (life.ownsDeparture(record) or life.ownsTurning(record)) then
        return nil, "person_unavailable"
    end
    local player = localPlayer()
    if not player or U().isDead(player) then return nil, "api_unavailable" end
    local hour = worldHour()
    if not hour then return nil, "escort_refused" end
    local commands = SC.Commands
    if not commands or not commands.beginEscort or commands.beginEscort(actor, player) ~= true then
        return nil, "escort_refused"
    end
    record.personPost = nil
    if not prefix then prefix = "lf-escort:" .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = SC.AddonEndings.nextSerial("escort", prefix, serial, byHandle)
    local row = {
        id = record.id, source = record.source, key = record.key, actor = actor, handle = prefix .. serial,
        at = checked.at, radius = checked.radius, stayHours = checked.stayHours,
        untilHour = checked.hours and hour + checked.hours or nil, phase = "escort", onFinished = onFinished,
        say = checked.say, dialogue = checked.dialogue,
    }
    rows[row.id], byHandle[row.handle] = row, row
    return row.handle
end

-- A saved escort whose person hasn't loaded yet.
local function loading(owner, handle)
    local pending = SC.Persistence and SC.Persistence.pendingHold
    if pending then return pending("escort", owner, handle) end
end

function Escort.stop(owner, handle)
    local row = type(handle) == "string" and byHandle[handle] or nil
    if row and row.source == owner and row.phase == "escort" then
        finish(row, "interrupted", "escort_stopped", U().playMs())
        return true
    end
    if Escort.status(owner, handle) ~= "pending" then return false, "escort_not_found" end
    -- They are released once they've loaded (bindRestored).
    local _, id = loading(owner, handle)
    if SC.Persistence.releasePendingHold then SC.Persistence.releasePendingHold("escort", owner, handle) end
    SC.AddonEndings.remember(owner, handle, "interrupted", "escort_stopped")
    if SC.Lifecycle then
        SC.Lifecycle.publishEscortFinished(owner, id, handle, "interrupted", "escort_stopped")
    end
    return true
end

function Escort.status(owner, handle)
    if type(handle) ~= "string" or string.sub(handle, 1, 10) ~= "lf-escort:" then return nil, "escort_not_found" end
    local row = byHandle[handle]
    if not row or row.source ~= owner then
        local outcome, reason = SC.AddonEndings.get(owner, handle)
        if outcome then return outcome, reason end
        row = loading(owner, handle)
        if not row then return nil, "escort_not_found" end
    end
    if row.phase == "escort" then return "pending" end
    return row.outcome, row.reason
end

local function judge(row, player, now)
    if ownerPresent and ownerPresent(row.source) == false then
        return finish(row, "interrupted", "addon_missing", now, true)
    end
    local actor = row.actor
    if not actor or U().isDead(actor) then return finish(row, "died", "person_died", now) end
    if not recordFor(row) then return finish(row, "interrupted", "person_gone", now) end
    if not player or U().isDead(player) then return finish(row, "abandoned", "player_died", now) end
    local hour = worldHour()
    if row.untilHour and hour and hour >= row.untilHour then
        return finish(row, "timed_out", "time_limit", now)
    end
    if inside(row, actor) and inside(row, player) and not inVehicle(actor) and not inVehicle(player) then
        -- A scene at the spot plays out first: the arrival brings its own line or conversation.
        if SC.AddonScenes and SC.AddonScenes.hasPerson(row.id) then return end
        return finish(row, "arrived", nil, now)
    end
    if U().distance(actor, player) > FAR_M then
        row.farSince = row.farSince or now
        if now - row.farSince >= FAR_MS then return finish(row, "abandoned", "player_far", now) end
    else
        row.farSince = nil
    end
end

function Escort.pulse()
    local now = U().playMs()
    local player = localPlayer()
    local list = {}
    for _, row in pairs(rows) do list[#list + 1] = row end
    table.sort(list, function(left, right) return left.handle < right.handle end)
    for _, row in ipairs(list) do
        if rows[row.id] == row then
            if row.phase == "escort" then judge(row, player, now) else release(row, now) end
        end
    end
    return true
end

-- A disabled add-on's escorts end quietly; the people are released.
function Escort.dropOwner(owner)
    local now = U().playMs()
    for _, row in pairs(rows) do
        if row.source == owner then finish(row, "interrupted", "addon_disabled", now, true) end
    end
end

function Escort.bindOwnerCheck(check)
    ownerPresent = check
end

-- SCApiDialogue.atStop, bound by the bootstrap after the add-ons seal.
function Escort.bindStopTalk(run)
    stopTalk = run
end

-- Save --------------------------------------------------------------------

-- A stop before activation must survive the ending history rolling over.
-- Keep the saved escort until the person can be released on foot.
function Escort.stoppedCopy(saved)
    local row = U().copyShallow(saved)
    row.phase, row.outcome, row.reason = "release", "interrupted", "escort_stopped"
    return row
end

function Escort.savedData(record)
    local row = record and rows[record.id]
    if not matches(row, record) or row.outcome == "died" then return nil end
    return {
        source = row.source, key = row.key, handle = row.handle,
        at = { x = row.at.x, y = row.at.y, z = row.at.z }, radius = row.radius,
        untilHour = row.untilHour, stayHours = row.stayHours, phase = row.phase,
        outcome = row.outcome, reason = row.reason,
        say = type(row.say) == "table" and { translate = row.say.translate } or row.say, dialogue = row.dialogue,
    }
end

-- A saved line: printable text, or a table with one translate key.
local function savedLine(value)
    local stable = SC.StableValue
    if value == nil then return true, nil end
    if type(value) == "string" then return stable.isAddonText(value, LINE_BYTES), value end
    local key = stable.addonTextKey(value)
    return key ~= nil, key and { translate = key }
end

local function savedText(value, limit)
    return type(value) == "string" and #value >= 1 and #value <= limit
end

function Escort.copySaved(saved, source, key)
    if not plain(saved) or saved.source ~= source or saved.key ~= key or not savedText(source, 64)
        or not savedText(key, 64) or not savedText(saved.handle, 64)
        or string.sub(saved.handle, 1, 10) ~= "lf-escort:" or not PHASES[saved.phase]
        or not within(saved.radius, 1, RADIUS_MAX) or not within(saved.stayHours, 1, HOURS_MAX)
        or saved.untilHour ~= nil and not within(saved.untilHour, 0, 1e9) then
        return nil
    end
    local at = checkAt(saved.at)
    if not at then return nil end
    local lineOkay, say = savedLine(saved.say)
    if not lineOkay or saved.dialogue ~= nil and not SC.StableValue.isAddonName(saved.dialogue)
        or say ~= nil and saved.dialogue ~= nil then
        return nil
    end
    if saved.phase == "escort" and (saved.outcome ~= nil or saved.reason ~= nil)
        or saved.phase == "release" and (not SC.AddonEndings.isOutcome("escort", saved.outcome) or saved.outcome == "died"
            or saved.reason ~= nil and not savedText(saved.reason, 64)) then
        return nil
    end
    return {
        source = source, key = key, handle = saved.handle, at = at, radius = saved.radius,
        untilHour = saved.untilHour, stayHours = saved.stayHours, phase = saved.phase,
        outcome = saved.outcome, reason = saved.reason, say = say, dialogue = saved.dialogue,
    }
end

function Escort.bindRestored(record, saved)
    if type(record) ~= "table" or type(saved) ~= "table" or byHandle[saved.handle] or rows[record.id] then
        return false
    end
    local row = {
        id = record.id, source = saved.source, key = saved.key, actor = record.actor, handle = saved.handle,
        at = saved.at, radius = saved.radius, stayHours = saved.stayHours, untilHour = saved.untilHour,
        phase = saved.phase, outcome = saved.outcome, reason = saved.reason,
        say = saved.say, dialogue = saved.dialogue,
    }
    local outcome, reason = SC.AddonEndings.get(row.source, row.handle)
    if outcome and row.phase == "escort" then
        row.phase, row.outcome, row.reason = "release", outcome, reason
    end
    rows[row.id], byHandle[row.handle] = row, row
    return true
end

function Escort.reset()
    rows, byHandle = {}, {}
    prefix, serial = nil, 0
end

function Escort.activeCount()
    local count = 0
    for _ in pairs(rows) do count = count + 1 end
    return count
end

return Escort
