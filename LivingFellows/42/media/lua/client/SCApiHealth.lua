-- SPDX-License-Identifier: MIT
-- What each add-on's callbacks did this session (runs, errors, slow ones and
-- the worst time) for the copied support report, and what LF's own tools show
-- of the add-ons: the Support page's list (SCUIAddonList) and the debug menu
-- (SCAddonDebug). Nothing here is saved.
require "SCUIAddonList"
require "SCAddonDebug"

local SC = LivingFellows
local Host = SC.ApiHost
local Health = {}
SC.ApiHealth = Health

-- A callback over this many milliseconds of wall clock is slow. The game's
-- own hiccups make a fast one slow now and then (2 of 4,100 in a live run),
-- so the console names a callback the third time.
local SLOW_MS, SLOW_TIMES = 2, 3

function Health.clock()
    local performance = SC.Performance
    return performance and performance.preciseNowMs and performance.preciseNowMs() or 0
end

local function log(record, message)
    if type(print) == "function" then
        pcall(print, "[LivingFellows/api] " .. record.id .. " " .. record.version .. ": " .. message)
    end
end

-- Called after every add-on callback. startedAt: nil when LF refused what a
-- callback returned; the run itself is already counted.
function Health.finish(record, surface, name, startedAt, okay)
    local tally = record.health
    if not tally then
        tally = { calls = 0, errors = 0, slow = 0, worstMs = 0, slowNames = {} }
        record.health = tally
    end
    if not okay then tally.errors = tally.errors + 1 end
    if not startedAt then return end
    tally.calls = tally.calls + 1
    -- Restore and capture run while the game itself loads or saves, and an
    -- error's time is mostly the game writing its trace.
    if surface == "save" or not okay then return end
    local took = Health.clock() - startedAt
    if took > tally.worstMs then tally.worstMs, tally.worstName = took, name end
    if took <= SLOW_MS then return end
    tally.slow = tally.slow + 1
    local times = (tally.slowNames[name] or 0) + 1
    tally.slowNames[name] = times
    if times == SLOW_TIMES and not tally.warned then
        tally.warned = true
        log(record, string.format("%s was slow %d times, now %.1f ms. Over %d ms can make the game stutter. "
            .. "Later slow callbacks are only counted in the support report.", name, times, took, SLOW_MS))
    end
end

local function fileName(path)
    return type(path) == "string" and string.match(path, "([^/\\]+)$") or nil
end

-- Where a callback failed, from the trace the VM hands pcall. Its lines read
-- "at <function or file>:<line>". The VM calls a function without a name
-- "null", or after the text before it: on("folk.met", function() end).
-- The callback's own file comes from the game (getFilenameOfClosure), and
-- only the file's name is used: a full path can hold the player's name.
function Health.place(trace, callback)
    local where
    if type(trace) == "string" then
        local name, line = string.match(trace, "at ([^\n]-):(%d+)")
        if name and string.find(name, "%.lua$") then
            where = fileName(name) .. ", line " .. line
        elseif name then
            where = (name ~= "null" and string.find(name, "^[%a_][%w_]*$") and name .. ", " or "") .. "line " .. line
        end
    end
    local file
    if type(getFilenameOfClosure) == "function" and type(callback) == "function" then
        local okay, path = pcall(getFilenameOfClosure, callback)
        file = okay and fileName(path) or nil
    end
    if file and where and string.find(where, file, 1, true) then file = nil end
    if file then where = (where and where .. "; " or "") .. "callback in " .. file end
    return where and " at " .. where or ""
end

function Health.line(record)
    local tally = record.health
    if not tally then return "API health " .. record.id .. ": no callbacks yet" end
    return string.format("API health %s: %d callbacks, %d errors, %d over %d ms, worst %.2f ms%s",
        record.id, tally.calls, tally.errors, tally.slow, SLOW_MS, tally.worstMs,
        tally.worstName and " (" .. tally.worstName .. ")" or "")
end

-- The player's list: add-ons in load order, those LF turned away, then those
-- whose saved data LF keeps while they aren't installed. state: working,
-- partly (with the parts that are off), off, newer (needs a later API) or
-- missing.
function Health.addons()
    local rows, known = {}, {}
    for _, record in ipairs(Host.ordered()) do
        known[record.id] = true
        local parts = {}
        for surface in pairs(record.disabled) do parts[#parts + 1] = surface end
        table.sort(parts)
        rows[#rows + 1] = {
            id = record.id, name = Host.addonName(record), version = record.version, api = record.api,
            state = (record.disabled.all or not record.bound) and "off" or #parts > 0 and "partly" or "working",
            parts = parts,
        }
    end
    local refused = {}
    for _, record in pairs(Host.refusedAddons) do refused[#refused + 1] = record end
    table.sort(refused, function(a, b) return a.id < b.id end)
    for _, record in ipairs(refused) do
        known[record.id] = true
        rows[#rows + 1] = { id = record.id, name = Host.addonName(record), version = record.version,
            api = record.api, state = record.newer and "newer" or "off" }
    end
    for _, section in ipairs(Host.save and Host.save.sections() or {}) do
        if not known[section.id] then
            rows[#rows + 1] = { id = section.id, name = section.id, version = section.version, state = "missing" }
        end
    end
    return rows
end

local function ids(definitions)
    local list = {}
    for index, definition in ipairs(definitions or {}) do list[index] = definition.id end
    return list
end

-- The debug menu's add-ons, in load order, with their Folk and groups.
function Health.people()
    local rows = {}
    for _, record in ipairs(Host.ordered()) do
        rows[#rows + 1] = { id = record.id, name = Host.addonName(record),
            folk = ids(record.folkDefinitions), groups = ids(record.groupDefinitions) }
    end
    return rows
end

Host.bindMeter(Health)
SC.UIAddonList.bindRows(Health.addons)
SC.AddonDebug.bindRows(Health.people)

return Health
