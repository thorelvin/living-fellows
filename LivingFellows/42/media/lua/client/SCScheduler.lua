-- SPDX-License-Identifier: MIT

require "SCNamespace"
require "SCConfig"
require "SCDiagnostics"
require "SCPerformance"

local SC = LivingFellows
SC.Scheduler = SC.Scheduler or {}

local scheduler = SC.Scheduler
local tasksByName = {}
local ordered = {}
local actorClocks = {}
local clockOverride = nil
local laneRank = { critical = 4, high = 3, normal = 2, background = 1 }
local runnableBuffer = {}
local runnableSortNow = 0
local hasAddonTasks = false
local stats = {
    frames = 0,
    callbacks = 0,
    deferredFrames = 0,
    exceptions = 0,
    circuitSkips = 0,
    reportedFailures = 0,
    lastFrameMs = 0,
    overBudgetFrames = 0,
}

local function nowMs()
    if clockOverride ~= nil then
        return clockOverride()
    end
    if getTimestampMs ~= nil then
        local ok, value = pcall(getTimestampMs)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    return math.floor(os.clock() * 1000)
end

local function preciseNowMs()
    if SC.Performance and type(SC.Performance.preciseNowMs) == "function" then
        return SC.Performance.preciseNowMs()
    end
    return nowMs()
end

local function rebuildOrder()
    ordered = {}
    hasAddonTasks = false
    for _, task in pairs(tasksByName) do
        ordered[#ordered + 1] = task
        hasAddonTasks = hasAddonTasks or task.addon
    end
    table.sort(ordered, function(a, b)
        if a.priority == b.priority then
            return a.name < b.name
        end
        return a.priority > b.priority
    end)
end

local function stableHash(text)
    local hash = 2166136261
    for index = 1, #text do
        hash = (hash * 16777619 + string.byte(text, index)) % 2147483647
    end
    return hash
end

local function inferredLane(priority)
    if priority >= 80 then return "critical" end
    if priority >= 50 then return "high" end
    if priority < 20 then return "background" end
    return "normal"
end

local function runnableBefore(left, right)
    local leftOverdue = runnableSortNow - (left.nextDue or runnableSortNow)
    local rightOverdue = runnableSortNow - (right.nextDue or runnableSortNow)
    local leftRank = left.maxDelayMs and leftOverdue >= left.maxDelayMs
        and 5 or laneRank[left.lane] or 2
    local rightRank = right.maxDelayMs and rightOverdue >= right.maxDelayMs
        and 5 or laneRank[right.lane] or 2
    if leftRank ~= rightRank then return leftRank > rightRank end
    if leftOverdue ~= rightOverdue then return leftOverdue > rightOverdue end
    if left.priority ~= right.priority then return left.priority > right.priority end
    return left.name < right.name
end

local function addonRunnableBefore(left, right)
    if left.lane == right.lane and left.addon ~= right.addon then return not left.addon end
    return runnableBefore(left, right)
end

-- Runtime registers LF's tasks before the add-on bind.
function scheduler.lowestStockPriority(lane)
    for index = #ordered, 1, -1 do
        local task = ordered[index]
        if task.lane == lane and not task.addon then return task.priority end
    end
    return 0
end

function scheduler.register(name, interval, priority, callback, options)
    if type(name) ~= "string" or name == "" then
        return false, "scheduler name is required"
    end
    if type(interval) ~= "number" or interval < 1 then
        return false, "scheduler interval must be at least one millisecond"
    end
    if type(priority) ~= "number" then
        return false, "scheduler priority must be numeric"
    end
    if type(callback) ~= "function" then
        return false, "scheduler callback is required"
    end

    options = type(options) == "table" and options or {}
    local existing = tasksByName[name]
    local addon = options.addon == true
    if existing and addon ~= existing.addon then
        return false, "scheduler task owner differs"
    end
    local lane = options.lane or (existing and existing.lane) or inferredLane(priority)
    local validLanes = { critical = true, high = true, normal = true, background = true }
    if validLanes[lane] ~= true then
        return false, "scheduler lane must be critical, high, normal, or background"
    end
    local maxDelayMs = options.maxDelayMs and tonumber(options.maxDelayMs) or nil
    if options.maxDelayMs ~= nil and (maxDelayMs == nil or maxDelayMs < 1) then
        return false, "scheduler max delay must be at least one millisecond"
    end
    if maxDelayMs then maxDelayMs = math.floor(maxDelayMs) end
    local initialDelayMs = tonumber(options.initialDelayMs)
    if options.initialDelayMs ~= nil and (not initialDelayMs or initialDelayMs < 1
        or initialDelayMs > interval) then
        return false, "scheduler initial delay must fit within its interval"
    end
    initialDelayMs = math.floor(initialDelayMs or interval)
    local enabled = options.enabled ~= false
    if existing and options.enabled == nil then enabled = existing.enabled end
    local unchanged = existing ~= nil and existing.interval == math.floor(interval)
        and existing.priority == priority and existing.callback == callback
        and existing.lane == lane
        and existing.maxDelayMs == maxDelayMs
        and existing.initialDelayMs == initialDelayMs
        and existing.continuations == (options.continuations == true)
        and existing.fixedInterval == (options.fixedInterval == true)
    local keepSchedule = existing ~= nil
        and (options.preserveSchedule == true or unchanged)
    tasksByName[name] = {
        name = name,
        addon = addon,
        metricName = "scheduler." .. name,
        interval = math.floor(interval),
        initialDelayMs = initialDelayMs,
        priority = priority,
        callback = callback,
        nextDue = enabled and keepSchedule and existing.nextDue or nil,
        enabled = enabled,
        runs = existing and existing.runs or 0,
        lane = lane,
        maxDelayMs = maxDelayMs,
        fixedInterval = options.fixedInterval == true,
        continuations = options.continuations == true,
        reportFailure = options.reportFailure == nil and existing ~= nil
            and existing.reportFailure == true or options.reportFailure == true,
    }
    rebuildOrder()
    return true
end

-- Visibility changes discard missed deadlines. Waking a task creates a new
-- scheduling turn without running the callback inside the UI event.
function scheduler.setEnabled(name, enabled)
    local task = tasksByName[name]
    if task == nil then return false end
    enabled = enabled == true
    if task.enabled ~= enabled then
        task.enabled = enabled
        task.nextDue = enabled and nowMs() or nil
    end
    return true
end

-- A temporary deadline leaves the registered lane and cadence intact.
function scheduler.setMaxDelay(name, maxDelayMs)
    local task = tasksByName[name]
    if not task then return false, "scheduler task is not registered" end
    if maxDelayMs ~= nil and (type(maxDelayMs) ~= "number" or maxDelayMs < 1
        or maxDelayMs ~= maxDelayMs or maxDelayMs == math.huge) then
        return false, "scheduler max delay must be at least one millisecond"
    end
    task.maxDelayMs = maxDelayMs and math.floor(maxDelayMs) or nil
    return true
end

function scheduler.unregister(name)
    local task = tasksByName[name]
    if task == nil then return false end
    -- An add-on can be disabled while this frame still has tasks for it.
    if task.addon then task.enabled = false end
    tasksByName[name] = nil
    rebuildOrder()
    return true
end

function scheduler.dueFor(companionId, lane, interval, current)
    if type(companionId) ~= "string" or type(lane) ~= "string" then
        return false
    end
    if type(interval) ~= "number" or interval < 1 then
        return false
    end

    current = current or nowMs()
    local key = companionId .. ":" .. lane
    local due = actorClocks[key]
    if due == nil then
        due = current + (stableHash(key) % math.floor(interval))
        actorClocks[key] = due
    end
    if current < due then
        return false
    end

    actorClocks[key] = current + math.floor(interval)
    return true
end

function scheduler.tick()
    stats.frames = stats.frames + 1
    if #ordered == 0 then
        stats.lastFrameMs = 0
        return
    end

    local started = nowMs()
    local startedPrecise = preciseNowMs()
    local budget = SC.Config.get("frameBudgetMs")
    if SC.Performance and type(SC.Performance.beginFrame) == "function" then
        SC.Performance.beginFrame(budget, started)
    end
    local current = started
    local deferred = false
    local runnable = runnableBuffer
    for index = #runnable, 1, -1 do runnable[index] = nil end
    for _, task in ipairs(ordered) do
        if task.enabled then
            if task.nextDue == nil then
                task.nextDue = current + task.initialDelayMs
            elseif current >= task.nextDue then
                runnable[#runnable + 1] = task
            end
        end
    end
    runnableSortNow = current
    table.sort(runnable, hasAddonTasks and addonRunnableBefore or runnableBefore)

    for _, task in ipairs(runnable) do
        if task.enabled then
            local elapsed = preciseNowMs() - startedPrecise
            if elapsed >= budget then
                stats.deferredFrames = stats.deferredFrames + 1
                deferred = true
                break
            end
            local callbackStarted = preciseNowMs()
            local ok, result, detail, pending = SC.Diagnostics.guard(task.name, nil,
                task.callback, current, budget - elapsed)
            local continuing = ok and task.continuations and pending == true
            local callbackElapsed = math.max(0, preciseNowMs() - callbackStarted)
            if SC.Performance and type(SC.Performance.record) == "function" then
                SC.Performance.record(task.metricName, nil, callbackElapsed)
            end
            task.runs = task.runs + 1
            stats.callbacks = stats.callbacks + 1
            if not ok then
                if detail == "circuit_skip" then
                    stats.circuitSkips = stats.circuitSkips + 1
                else
                    stats.exceptions = stats.exceptions + 1
                end
            elseif task.reportFailure and result == false and not continuing then
                stats.reportedFailures = stats.reportedFailures + 1
                SC.Diagnostics.report(task.name, nil,
                    "scheduled callback reported failure", detail)
            end
            current = nowMs()
            local scale = not task.fixedInterval and SC.Performance
                and type(SC.Performance.intervalScale) == "function"
                and SC.Performance.intervalScale(task.lane) or 1
            -- Resumable audits explicitly opt in. A pending callback gets a new
            -- fair scheduling turn next frame; completed phases are not replayed.
            if task.enabled then
                task.nextDue = current + (continuing and 1
                    or math.max(1, math.floor(task.interval * scale)))
            end
        end
    end
    stats.lastFrameMs = math.max(0, preciseNowMs() - startedPrecise)
    if stats.lastFrameMs > budget then stats.overBudgetFrames = stats.overBudgetFrames + 1 end
    if SC.Performance and type(SC.Performance.endFrame) == "function" then
        SC.Performance.endFrame(stats.lastFrameMs, deferred)
    end
end

function scheduler.reset(clearTasks)
    actorClocks = {}
    stats.frames = 0
    stats.callbacks = 0
    stats.deferredFrames = 0
    stats.exceptions = 0
    stats.circuitSkips = 0
    stats.reportedFailures = 0
    stats.lastFrameMs = 0
    stats.overBudgetFrames = 0
    if clearTasks then
        tasksByName = {}
        ordered = {}
        hasAddonTasks = false
    else
        for _, task in pairs(tasksByName) do
            task.nextDue = nil
            task.runs = 0
        end
    end
    if clearTasks and SC.Performance and type(SC.Performance.reset) == "function" then
        SC.Performance.reset()
    end
end

function scheduler.getStats()
    local taskStats = {}
    for _, task in ipairs(ordered) do
        taskStats[#taskStats + 1] = {
            name = task.name,
            lane = task.lane,
            interval = task.interval,
            fixedInterval = task.fixedInterval == true,
            enabled = task.enabled,
            runs = task.runs,
            nextDue = task.nextDue,
        }
    end
    return {
        frames = stats.frames,
        callbacks = stats.callbacks,
        deferredFrames = stats.deferredFrames,
        exceptions = stats.exceptions,
        circuitSkips = stats.circuitSkips,
        reportedFailures = stats.reportedFailures,
        lastFrameMs = stats.lastFrameMs,
        overBudgetFrames = stats.overBudgetFrames,
        taskCount = #ordered,
        tasks = taskStats,
        loadLevel = SC.Performance and type(SC.Performance.loadLevel) == "function"
            and SC.Performance.loadLevel() or 0,
    }
end

function scheduler._setClock(callback)
    clockOverride = callback
end

return scheduler
