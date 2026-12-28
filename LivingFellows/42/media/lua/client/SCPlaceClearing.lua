-- SPDX-License-Identifier: MIT
-- Zombie clearing for add-ons: a one-time clear at a spot, and the clear a
-- spawn request asks for. Each is one bounded pass of LF's arrival
-- preparation (SCSpawnSafety). Zombies the player can see, and zombies
-- chasing someone, are left where they are; every other zombie inside the
-- circle is removed. Nothing is saved and nothing lasts: a clear is never a
-- zone, and an add-on runs one at a time, at most ten a game day.
require "SCSpawnSafety"
local SC = LivingFellows
local Clearing = {}
SC.PlaceClearing = Clearing

local RADIUS_MAX, DAILY_LIMIT, HISTORY_PER_OWNER = 30, 10, 32
local STEPS_PER_PULSE = 4
local OPTIONS = { skip = true, anyFloor = true, middle = true }
local rules = {
    area = "must be a plain table with x, y, z and radius",
    coordinate = "must be a whole map coordinate",
    level = "must be a whole map level from -32 to 31",
    radius = "must be a number of meters from 1 to 30",
}
-- The preparation pass's failures, as add-ons see them.
local FAILURES = {
    spawn_safety_timed_out = "timed_out",
    spawn_safety_population_limit = "too_many_zombies",
    spawn_safety_removal_failed = "removal_failed",
}

local jobs, byHandle, journals, days = {}, {}, {}, {}
local prefix, serial, cursor = nil, 0, 0

local function U() return SC.GameplayUtil end

-- The runtime's place-clearing task sleeps while nothing is being cleared.
local function wake(on)
    local scheduler = SC.Scheduler
    if scheduler and type(scheduler.setEnabled) == "function" then scheduler.setEnabled("place-clearing", on) end
end

local function whole(value, lower, upper)
    return type(value) == "number" and value == value and value >= lower and value <= upper and value % 1 == 0
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

local function gameDay()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hours = time and time:getWorldAgeHours()
    if type(hours) ~= "number" or hours ~= hours then return nil end
    return math.floor(hours / 24)
end

-- Returns a copied circle { x, y, z, radius }.
local function checkArea(area)
    if not plain(area) then return nil, "area", rules.area end
    for key in pairs(area) do
        if key ~= "x" and key ~= "y" and key ~= "z" and key ~= "radius" then return nil, "area", rules.area end
    end
    if not whole(area.x, -1000000, 1000000) then return nil, "area.x", rules.coordinate end
    if not whole(area.y, -1000000, 1000000) then return nil, "area.y", rules.coordinate end
    if not whole(area.z, -32, 31) then return nil, "area.z", rules.level end
    local radius = area.radius
    if type(radius) ~= "number" or radius ~= radius or radius < 1 or radius > RADIUS_MAX then
        return nil, "area.radius", rules.radius
    end
    return { x = area.x, y = area.y, z = area.z, radius = radius }
end

-- A spawn request's clear: a whole number or not, 1 to 30 meters.
function Clearing.validRadius(value)
    return type(value) == "number" and value == value and value >= 1 and value <= RADIUS_MAX
end

local function open(area, player)
    local square = U().gridSquare(area.x, area.y, area.z)
    if not square then return nil, "area_unavailable" end
    local safety = SC.SpawnSafety.begin(square, player, area.radius, OPTIONS)
    if not safety then return nil, "area_unavailable" end
    local job = { safety = safety, phase = "clearing", removed = 0, left = 0 }
    jobs[#jobs + 1] = job
    wake(true)
    return job
end

local function remember(job)
    local journal = journals[job.owner]
    if not journal then
        journal = { order = {}, rows = {} }
        journals[job.owner] = journal
    end
    journal.order[#journal.order + 1] = job.handle
    journal.rows[job.handle] = { outcome = job.outcome, reason = job.reason }
    while #journal.order > HISTORY_PER_OWNER do
        journal.rows[table.remove(journal.order, 1)] = nil
    end
end

-- A quiet end (the add-on was disabled) sends no event or callback.
local function settle(job, outcome, reason, quiet)
    if job.phase ~= "clearing" then return end
    job.phase, job.outcome, job.reason = "done", outcome, reason
    for index = #jobs, 1, -1 do
        if jobs[index] == job then table.remove(jobs, index) end
    end
    if #jobs == 0 then wake(false) end
    if not job.handle then return end
    byHandle[job.handle] = nil
    remember(job)
    local callback = job.onFinished
    job.onFinished = nil
    if quiet then return end
    if SC.Lifecycle then
        SC.Lifecycle.publishClearFinished(job.owner, job.handle, outcome, reason, job.removed, job.left)
    end
    if callback then
        pcall(callback, { handle = job.handle, outcome = outcome, reason = reason,
            removed = job.removed, left = job.left })
    end
end

local function step(job, player)
    -- Without a living player nothing can tell a seen zombie from an unseen one.
    if not player or U().isDead(player) then return settle(job, "failed", "player_unavailable") end
    job.safety.player = player
    local status, detail = SC.SpawnSafety.step(job.safety)
    job.removed, job.left = job.safety.removed or 0, job.safety.left or 0
    if status == "pending" then return end
    if status == "ready" then return settle(job, "cleared", nil) end
    return settle(job, "failed", FAILURES[detail] or "area_unavailable")
end

-- The clear a spawn request asks for; the caller watches job.phase.
function Clearing.begin(area, player)
    if not player or U().isDead(player) then return nil, "player_unavailable" end
    return open(area, player)
end

-- A clear that teardown forgot counts as finished, so nothing waits on it.
function Clearing.finished(job)
    if type(job) ~= "table" or job.phase == "done" then return true end
    for _, running in ipairs(jobs) do
        if running == job then return false end
    end
    return true
end

function Clearing.cancel(job)
    settle(job, "failed", "cancelled", true)
end

function Clearing.start(owner, area, onFinished)
    local checked, path, rule = checkArea(area)
    if not checked then return nil, "clear_invalid", path, rule end
    if onFinished ~= nil and type(onFinished) ~= "function" then
        return nil, "clear_invalid", "onFinished", "must be a function"
    end
    local player = localPlayer()
    if not player or U().isDead(player) then return nil, "api_unavailable" end
    for _, job in ipairs(jobs) do
        if job.owner == owner then return nil, "clear_busy" end
    end
    local day = gameDay()
    if not day then return nil, "api_unavailable" end
    local used = days[owner]
    if used and used.day == day and used.count >= DAILY_LIMIT then return nil, "clear_limit_reached" end
    local job, reason = open(checked, player)
    if not job then return nil, reason end
    if not used or used.day ~= day then
        used = { day = day, count = 0 }
        days[owner] = used
    end
    used.count = used.count + 1
    if not prefix then prefix = "lf-clear:" .. tostring(math.floor(U().nowMs())) .. ":" end
    serial = serial + 1
    job.owner, job.handle, job.onFinished = owner, prefix .. serial, onFinished
    byHandle[job.handle] = job
    return job.handle
end

function Clearing.status(owner, handle)
    if type(handle) ~= "string" then return nil, "clear_not_found" end
    local job = byHandle[handle]
    if job and job.owner == owner then return "pending" end
    local journal = journals[owner]
    local known = journal and journal.rows[handle]
    if known then return known.outcome, known.reason end
    return nil, "clear_not_found"
end

-- Steps up to four clears a pulse, taking turns when there are more.
function Clearing.pulse()
    local count = #jobs
    if count == 0 then return true end
    local player = localPlayer()
    local due = {}
    for offset = 1, math.min(count, STEPS_PER_PULSE) do
        due[#due + 1] = jobs[(cursor + offset - 1) % count + 1]
    end
    cursor = (cursor + #due) % count
    for _, job in ipairs(due) do
        if job.phase == "clearing" then step(job, player) end
    end
    return true
end

-- A disabled add-on's clear ends quietly; what it already removed stays gone.
function Clearing.dropOwner(owner)
    for index = #jobs, 1, -1 do
        local job = jobs[index]
        if job and job.owner == owner then settle(job, "interrupted", "addon_disabled", true) end
    end
end

function Clearing.reset()
    jobs, byHandle, journals, days = {}, {}, {}, {}
    prefix, serial, cursor = nil, 0, 0
end

function Clearing.activeCount()
    return #jobs
end

return Clearing
