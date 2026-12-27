-- SPDX-License-Identifier: MIT
-- How add-on escorts and standoffs ended (API 1.4): the last 32 of each per
-- add-on, saved with the world, so escortStatus and standoffStatus answer
-- after a reload too. A saved field that can't be read is left alone.
local SC = LivingFellows
local Endings = {}
SC.AddonEndings = Endings

local PER_KIND, TOTAL = 32, 320
local OUTCOMES = {
    escort = { arrived = true, died = true, abandoned = true, timed_out = true, interrupted = true },
    standoff = { paid = true, refused = true, fought = true, fled = true, interrupted = true },
}
local FIELDS = { owner = true, handle = true, state = true, reason = true }
Endings.limits = { depth = 1, entries = 1 + TOTAL * 5, stringBytes = 64, arrayLength = TOTAL, rowEntries = 5 }

local rows, byHandle = {}, {}
local storage
local ready = false

local function log(message)
    print("[LivingFellows] add-on endings: " .. message)
end

local function short(value)
    return type(value) == "string" and #value >= 1 and #value <= 64
end

local function kindOf(handle)
    return short(handle) and string.match(handle, "^lf%-(%a+):.+") or nil
end

function Endings.isOutcome(kind, state)
    return OUTCOMES[kind] ~= nil and OUTCOMES[kind][state] == true
end

local function valid(row)
    if type(row) ~= "table" then return false end
    for key in pairs(row) do
        if not FIELDS[key] then return false end
    end
    return short(row.owner) and Endings.isOutcome(kindOf(row.handle), row.state)
        and byHandle[row.handle] == nil and (row.reason == nil or short(row.reason))
end

local function add(row)
    rows[#rows + 1], byHandle[row.handle] = row, row
    local kind, count, oldest = kindOf(row.handle), 0, nil
    for index, other in ipairs(rows) do
        if other.owner == row.owner and kindOf(other.handle) == kind then
            count, oldest = count + 1, oldest or index
        end
    end
    if count <= PER_KIND then
        if #rows <= TOTAL then return end
        oldest = 1
    end
    byHandle[table.remove(rows, oldest).handle] = nil
end

-- A clock value may recur after a reload. Skip handles still used in this
-- world, including other add-ons and actors waiting for restoration.
function Endings.nextSerial(kind, prefix, serial, active)
    local pending = SC.Persistence and SC.Persistence.pendingHold
    local handle
    repeat
        serial = serial + 1
        handle = prefix .. serial
    until not byHandle[handle] and not active[handle] and not (pending and pending(kind, nil, handle))
    return serial
end

function Endings.bindHost(field)
    storage = field
end

-- Before game.ready, so an add-on reads this world's endings there.
function Endings.start()
    if ready or not storage then return end
    local saved, reason = storage.read()
    if reason or saved ~= nil and type(saved) ~= "table" then
        log("could not read the saved list (" .. tostring(reason or "api_data_invalid") .. ")")
        return
    end
    for index, row in ipairs(saved or {}) do
        if valid(row) then add(row) else log("skipped damaged entry " .. index) end
    end
    ready = true
end

function Endings.remember(owner, handle, state, reason)
    local row = byHandle[handle]
    if row then
        if row.owner ~= owner then return end
        row.state, row.reason = state, reason
    else
        add({ owner = owner, handle = handle, state = state, reason = reason })
    end
    if ready then storage.write(rows) end
end

-- Returns the outcome and reason, or nil.
function Endings.get(owner, handle)
    local row = byHandle[handle]
    if row and row.owner == owner then return row.state, row.reason end
end

function Endings.reset()
    rows, byHandle, ready = {}, {}, false
end

return Endings
