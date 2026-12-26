-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Host = SC.ApiHost
local Tasks = {}
Host.tasks = Tasks

local reportPerformance

local function log(record, task, message)
    local prefix = "[LivingFellows/api] " .. record.id .. " " .. record.version .. ": task " .. task.name .. " "
    if type(print) == "function" then pcall(print, prefix .. message) end
end

local function driver(record, task, scheduler, performance)
    return function(now, remaining)
        if task.scheduler ~= scheduler or not Host.isActive(record) then return end
        local started = performance.preciseNowMs()
        local ran, continuation = Host.guard(record, "tasks", "tasks." .. task.name, task.run, remaining)
        local elapsed = performance.preciseNowMs() - started
        if elapsed > remaining and (not task.lastOverrun or now - task.lastOverrun >= 60000) then
            task.lastOverrun = now
            log(record, task, string.format("overran %.3f ms remaining (%.3f ms)", remaining, elapsed))
        end
        return nil, nil, ran and continuation == "pending"
    end
end

local function bind(record, task, scheduler, performance, priority)
    task.scheduler = nil
    local called, accepted, reason = pcall(scheduler.register, task.schedulerName, task.intervalMs,
        priority, driver(record, task, scheduler, performance),
        { lane = task.lane, addon = true, continuations = true })
    if called and accepted == true then
        task.scheduler = scheduler
        task.bindFailed = false
        return true
    end
    reason = called and reason or accepted
    local detail = type(reason) == "string" and string.gsub(string.sub(reason, 1, 256), "%c", " ")
        or "scheduler refused registration"
    task.bindFailed = true
    log(record, task, "bind failed (" .. detail .. ")")
    return false
end

function Tasks.startRuntime(scheduler, performance)
    local priorityByLane
    local bound = false
    reportPerformance = performance
    for _, record in ipairs(Host.ordered()) do
        if record.bound and not Host.disabledReason(record, "tasks") then
            for _, task in ipairs(record.tasks or {}) do
                if not priorityByLane then
                    priorityByLane = {
                        normal = scheduler.lowestStockPriority("normal") - 1,
                        background = scheduler.lowestStockPriority("background") - 1,
                    }
                end
                bound = bind(record, task, scheduler, performance, priorityByLane[task.lane]) or bound
            end
        end
    end
    if bound then performance.startSystemMinuteRates() end
end

Host.onDisable("tasks", function(record)
    for _, task in ipairs(record.tasks or {}) do
        if task.scheduler then
            local scheduler = task.scheduler
            task.scheduler = nil
            scheduler.unregister(task.schedulerName)
        end
    end
end)

local function reportState(record)
    if record.disabled.all then return "disabled (" .. record.disabled.all .. ")" end
    if not record.bound then return "disabled (inactive)" end
    local disabled = {}
    for surface, reason in pairs(record.disabled) do
        disabled[#disabled + 1] = surface .. " disabled (" .. reason .. ")"
    end
    table.sort(disabled)
    if #disabled == 0 then return "bound" end
    return "bound, " .. table.concat(disabled, ", ")
end

function Host.appendSupportSummary(lines)
    lines[#lines + 1] = "Living Fellows API " .. SC.API.version
    local known = {}
    for _, record in ipairs(Host.ordered()) do
        known[record.id] = true
        lines[#lines + 1] = "API add-on " .. record.id .. " " .. record.version .. ": " .. reportState(record)
        local planRate = reportPerformance and reportPerformance.systemMinuteRate
            and reportPerformance.systemMinuteRate("api.jobs." .. record.id) or 0
        lines[#lines + 1] = string.format("API work %s: %d jobs, %d activities, plan %.3f ms/game minute",
            record.id, record.boundJobs or 0, record.boundActivities or 0, planRate)
        if SC.ApiHealth then lines[#lines + 1] = SC.ApiHealth.line(record) end
        if record.tripSearches then
            lines[#lines + 1] = string.format("API Search %s: %d bound of %d",
                record.id, record.boundSearches or 0, #record.tripSearches)
            for _, refusal in ipairs(record.tripSearchRefusals or {}) do
                lines[#lines + 1] = "API Search refused: " .. refusal
            end
        end
        if record.folkDefinitions then
            lines[#lines + 1] = string.format("API Folk %s: %d bound of %d",
                record.id, record.boundFolk or 0, #record.folkDefinitions)
            for _, refusal in ipairs(record.folkRefusals or {}) do
                lines[#lines + 1] = "API Folk refused: " .. refusal
            end
        end
        if record.groupDefinitions then
            lines[#lines + 1] = string.format("API groups %s: %d bound of %d",
                record.id, record.boundGroups or 0, #record.groupDefinitions)
            for _, refusal in ipairs(record.groupRefusals or {}) do
                lines[#lines + 1] = "API group refused: " .. refusal
            end
        end
        if record.npcDefinitions then
            lines[#lines + 1] = string.format("API NPC kinds %s: %d bound of %d",
                record.id, record.boundNpcs or 0, #record.npcDefinitions)
            for _, refusal in ipairs(record.npcRefusals or {}) do
                lines[#lines + 1] = "API NPC kind refused: " .. refusal
            end
        end
        if record.scenarioDefinitions then
            lines[#lines + 1] = string.format("API scenarios %s: %d bound of %d",
                record.id, record.boundScenarios or 0, #record.scenarioDefinitions)
            for _, refusal in ipairs(record.scenarioRefusals or {}) do
                lines[#lines + 1] = "API scenario refused: " .. refusal
            end
        end
        for _, task in ipairs(record.tasks or {}) do
            local metric = "scheduler." .. task.schedulerName
            local rate = reportPerformance and reportPerformance.systemMinuteRate(metric) or 0
            lines[#lines + 1] = string.format("API task %s: %.3f ms/game minute%s",
                task.schedulerName, rate, task.bindFailed and " (bind failed)" or "")
        end
    end
    local dropped = Host.events and Host.events.dropped() or 0
    lines[#lines + 1] = "API events.dropped: " .. tostring(dropped)
    if not Host.save then return end
    for _, section in ipairs(Host.save.sections()) do
        local version = section.version or "unknown version"
        if not known[section.id] then
            lines[#lines + 1] = "API add-on " .. section.id .. " " .. version .. ": kept data only"
        end
        local entries = section.entries == nil and "size unknown" or tostring(section.entries) .. " entries"
        lines[#lines + 1] = "API saved section " .. section.id .. ": " .. entries
            .. (section.quarantined and " (quarantined)" or "")
    end
end
