-- SPDX-License-Identifier: MIT
-- World notebook for add-ons. An entry changes only after its replacement saves.
local SC = LivingFellows
local Quests = {}
SC.Quests = Quests

local OPEN_MAX, ENDED_MAX, BOOK_MAX = 10, 20, 300
local STEP_MAX, NOTICE_MS = 8, 60000
local stateKeys = { open = true, done = true, failed = true, dropped = true }
local lengths = { title = 64, text = 400, giver = 96, place = 96 }
local boolFields = { "canDrop", "quiet" }
local fields = { title = true, text = true, giver = true, place = true,
    at = true, steps = true, canDrop = true, quiet = true }
local stepFields = { text = true, done = true }
local pointFields = { x = true, y = true, z = true }
local savedFields = { owner = true, name = true, state = true, created = true, ended = true, data = true }
local noticeKeys = { new = "New", done = "DoneThought", failed = "FailedThought" }
local noticeOwner = {}

local storage, ownerStatus
local entries, notices, serial, revision, ready = {}, {}, 0, 0, false
local started = false

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function whole(value, lower, upper)
    return type(value) == "number" and value >= lower and value <= upper and value % 1 == 0
end

local function invalid(path, rule)
    return nil, "quest_invalid", path, rule
end

local function shape(value, allowed, path)
    if not plain(value) then return invalid(path, "must be a plain table") end
    for key in pairs(value) do
        if not allowed[key] then
            local field = type(key) == "string" and key or "?"
            return invalid(path .. "." .. field, "is not a supported field")
        end
    end
    return true
end

local function copyText(value, limit, saved)
    -- The owner or its translation may be absent when the world loads.
    if saved then
        local key = SC.StableValue.addonTextKey(value)
        if key then return { translate = key } end
        if SC.StableValue.isAddonText(value, limit) then return value end
        return nil
    end
    return SC.AddonText.copy(value, limit)
end

local function copyPoint(value)
    local ok, reason, path, rule = shape(value, pointFields, "entry.at")
    if not ok then return ok, reason, path, rule end
    for _, axis in ipairs({ "x", "y" }) do
        if not whole(value[axis], -1000000, 1000000) then
            return invalid("entry.at." .. axis, "must be a whole map coordinate")
        end
    end
    if value.z ~= nil and not whole(value.z, -32, 31) then
        return invalid("entry.at.z", "must be a whole map level from -32 to 31")
    end
    return { x = value.x, y = value.y, z = value.z }
end

local function copySteps(value, saved)
    local base = "entry.steps"
    if not plain(value) then return invalid(base, "must be a dense array of up to 8 steps") end
    local dense, count = SC.StableValue.denseArray(value, base, nil, STEP_MAX, 0)
    if not dense then return invalid(base, "must be a dense array of up to 8 steps") end
    local steps = {}
    for index = 1, count do
        local step, prefix = value[index], base .. "[" .. index .. "]"
        local ok, reason, path, rule = shape(step, stepFields, prefix)
        if not ok then return ok, reason, path, rule end
        local text, _, textRule = copyText(step.text, 120, saved)
        if not text then return invalid(prefix .. ".text", textRule) end
        if step.done ~= nil and type(step.done) ~= "boolean" then
            return invalid(prefix .. ".done", "must be a boolean")
        end
        steps[index] = { text = text, done = step.done }
    end
    return steps
end

local function copyEntry(value, saved)
    local ok, reason, path, rule = shape(value, fields, "entry")
    if not ok then return ok, reason, path, rule end
    local data = {}
    for _, field in ipairs({ "title", "text", "giver", "place" }) do
        if field == "title" or value[field] ~= nil then
            local text, _, textRule = copyText(value[field], lengths[field], saved)
            if not text then return invalid("entry." .. field, textRule) end
            data[field] = text
        end
    end
    for _, field in ipairs(boolFields) do
        if value[field] ~= nil and type(value[field]) ~= "boolean" then
            return invalid("entry." .. field, "must be a boolean")
        end
        data[field] = value[field]
    end
    if value.at ~= nil then
        data.at, reason, path, rule = copyPoint(value.at)
        if not data.at then return nil, reason, path, rule end
    end
    if value.steps ~= nil then
        data.steps, reason, path, rule = copySteps(value.steps, saved)
        if not data.steps then return nil, reason, path, rule end
    end
    return data
end

-- Values have already been copied and validated, and contain no cycles.
local function equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not equal(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

local function find(owner, name)
    for index, row in ipairs(entries) do
        if row.owner == owner and row.name == name then return row, index end
    end
end

local function count(owner, open)
    local total = 0
    for _, row in ipairs(entries) do
        if row.owner == owner and (row.state == "open") == open then total = total + 1 end
    end
    return total
end

local function oldestEnded(owner)
    local index, sequence, missing
    for i, row in ipairs(entries) do
        if row.ended and (not owner or row.owner == owner) then
            local loaded = ownerStatus(row.owner)
            local absent = not owner and not loaded
            if not index or (absent and not missing) or absent == missing and row.ended < sequence then
                index, sequence, missing = i, row.ended, absent
            end
        end
    end
    return index
end

local function log(message)
    print("[LivingFellows/quests] " .. message)
end

local function restoreRow(row, used)
    if not shape(row, savedFields, "row") or type(row.owner) ~= "string"
        or not SC.StableValue.isAddonName(row.name) or not SC.StableValue.isAddonKind(row.owner .. ":" .. row.name)
        or type(row.state) ~= "string" or not stateKeys[row.state]
        or not whole(row.created, 1, 9007199254740991) or used[row.created]
        or find(row.owner, row.name) then return end
    local open = row.state == "open"
    if open then
        if row.ended ~= nil or count(row.owner, true) >= OPEN_MAX then return end
    elseif not whole(row.ended, row.created + 1, 9007199254740991)
        or used[row.ended] or count(row.owner, false) >= ENDED_MAX then return end
    local data = copyEntry(row.data, true)
    if not data then return end
    row.data = data
    used[row.created] = true
    if row.ended then used[row.ended] = true end
    serial = math.max(serial, row.ended or row.created)
    entries[#entries + 1] = row
    return true
end

function Quests.bindHost(field, status)
    storage, ownerStatus = field, status
end

function Quests.start()
    if started or not storage then return end
    started = true
    local rows, reason = storage.read()
    if reason or rows ~= nil and (not plain(rows)
        or not SC.StableValue.denseArray(rows, "quests", nil, BOOK_MAX, 0)) then
        log("could not read the notebook (" .. (reason or "api_data_invalid") .. ")")
        return
    end
    local used = {}
    for index, row in ipairs(rows or {}) do
        if not restoreRow(row, used) then log("skipped damaged entry " .. index) end
    end
    table.sort(entries, function(a, b) return a.created < b.created end)
    ready = true
    revision = revision + 1
end

function Quests.reset()
    entries, notices, serial, ready, started = {}, {}, 0, false, false
    revision = revision + 1
end

function Quests.ownerChanged()
    revision = revision + 1
end

function Quests.revision()
    return revision
end

function Quests.available()
    return ready
end

local function commit(index, row, evict, newSerial)
    local replacement = {}
    for i, prior in ipairs(entries) do
        if i ~= evict then
            local value = prior
            if i == index then value = row end
            if value then replacement[#replacement + 1] = value end
        end
    end
    if index == nil then replacement[#replacement + 1] = row end
    if not storage.write(replacement) then return false, "api_unavailable" end
    entries = replacement
    serial = newSerial or serial
    revision = revision + 1
    return true
end

function Quests.pulse()
    if #notices == 0 then return end
    local now = SC.GameplayUtil.nowMs()
    for index = #notices, 1, -1 do
        local notice = notices[index]
        local _, active = ownerStatus(notice.owner)
        if not active or now >= notice.expires then table.remove(notices, index) end
    end
    local notice = notices[1]
    if notice and SC.AddonPlayer and type(getText) == "function"
        and SC.AddonPlayer.think(noticeOwner, getText("UI_SC_Notebook_" .. noticeKeys[notice.kind])) then
        table.remove(notices, 1)
    end
end

local function announce(owner, kind)
    for _, notice in ipairs(notices) do
        if notice.kind == kind then return end
    end
    notices[#notices + 1] = { owner = owner, kind = kind, expires = SC.GameplayUtil.nowMs() + NOTICE_MS }
    Quests.pulse()
end

local function checkName(name)
    if not SC.StableValue.isAddonName(name) then return invalid("name", "must use the add-on Name format") end
    return true
end

function Quests.set(owner, name, value)
    local ok, reason, path, rule = checkName(name)
    if not ok then return ok, reason, path, rule end
    local old, index = find(owner, name)
    if old and old.state ~= "open" then return false, "quest_finished" end
    local data
    data, reason, path, rule = copyEntry(value)
    if not data then return nil, reason, path, rule end
    if old and equal(old.data, data) then return true end
    local evict
    if not old then
        if count(owner, true) >= OPEN_MAX then return false, "quest_limit_reached" end
        if #entries >= BOOK_MAX then
            evict = oldestEnded()
            if not evict then return false, "quest_limit_reached" end
        end
    end
    local created = old and old.created or serial + 1
    ok, reason = commit(index, { owner = owner, name = name, state = "open", data = data, created = created },
        evict, not old and created or nil)
    if ok and not old and not data.quiet then announce(owner, "new") end
    return ok, reason
end

local function finish(row, index, outcome)
    if row.state == outcome then return true end
    if row.state ~= "open" then return false, "quest_finished" end
    local evict = count(row.owner, false) >= ENDED_MAX and oldestEnded(row.owner) or nil
    local ended = serial + 1
    local ok, reason = commit(index, { owner = row.owner, name = row.name, data = row.data,
        state = outcome, created = row.created, ended = ended }, evict, ended)
    if ok then
        if outcome == "dropped" then
            SC.Lifecycle.publishQuestDropped(row.owner, row.name)
        elseif not row.data.quiet then
            announce(row.owner, outcome)
        end
    end
    return ok, reason
end

function Quests.finish(owner, name, outcome)
    local ok, reason, path, rule = checkName(name)
    if not ok then return ok, reason, path, rule end
    if outcome == nil then outcome = "done" end
    if outcome ~= "done" and outcome ~= "failed" then
        return invalid("outcome", "must be done or failed")
    end
    local row, index = find(owner, name)
    if not row then return false, "quest_not_found" end
    return finish(row, index, outcome)
end

function Quests.remove(owner, name)
    local ok, reason, path, rule = checkName(name)
    if not ok then return ok, reason, path, rule end
    local _, index = find(owner, name)
    if not index then return false, "quest_not_found" end
    return commit(index)
end

local function publicRow(row)
    local result = copyEntry(row.data, true)
    result.name, result.state = row.name, row.state
    return result
end

function Quests.get(owner, name)
    local ok, reason, path, rule = checkName(name)
    if not ok then return ok, reason, path, rule end
    local row = find(owner, name)
    if not row then return nil, "quest_not_found" end
    return publicRow(row)
end

function Quests.list(owner)
    local names = {}
    for _, row in ipairs(entries) do
        if row.owner == owner then names[#names + 1] = row.name end
    end
    return names
end

function Quests.hasVisible()
    for _, row in ipairs(entries) do
        local _, name = ownerStatus(row.owner)
        if name then return true end
    end
    return false
end

function Quests.visible()
    local open, ended = {}, {}
    for _, row in ipairs(entries) do
        local _, displayName = ownerStatus(row.owner)
        if displayName then
            local entry = publicRow(row)
            entry.owner, entry.displayName, entry.created, entry.ended = row.owner, displayName, row.created, row.ended
            local section = row.state == "open" and open or ended
            section[#section + 1] = entry
        end
    end
    table.sort(open, function(a, b) return a.created > b.created end)
    table.sort(ended, function(a, b) return a.ended > b.ended end)
    return open, ended
end

function Quests.drop(owner, name, created)
    if not ready then return false end
    local _, active = ownerStatus(owner)
    local row, index = find(owner, name)
    if not active or not row or row.created ~= created or row.state ~= "open" or not row.data.canDrop then
        return false
    end
    return finish(row, index, "dropped")
end

return Quests
