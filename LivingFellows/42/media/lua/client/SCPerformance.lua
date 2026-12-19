-- SPDX-License-Identifier: MIT

if type(require) == "function" then
    pcall(require, "SCNamespace")
    pcall(require, "SCCall")
    pcall(require, "SCConfig")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.Performance = SC.Performance or {}

local Performance = SC.Performance
local clockOverride = nil
local bridgeClockOwner = nil
local bridgeClockMethod = nil
local frame = nil
local frameSequence = 0
local unitClaims = setmetatable({}, { __mode = "k" })
local systems = {}
local minuteRateStarted
local actors = {}
local frameSamples = {}
local cache = {}
local cacheQueueHead = nil
local cacheQueueTail = nil
local cacheQueueCount = 0
local cacheSerial = 0
local cacheEntries = 0
local loadLevel = 0
local lastLoadChangeFrame = 0
local counters = {}
local scopeStack = {}
local currentScope = "unscoped"
local tracingEnabled = false
local followTraces = {}
local slowFollow = nil
local activeFollowTotals = nil
local followTotals = nil
local FOLLOW_SAMPLE_LIMIT = 512
local totals = {
    frames = 0,
    overBudgetFrames = 0,
    deferredFrames = 0,
    yieldedJobs = 0,
    cacheHits = 0,
    cacheMisses = 0,
    cacheEvictions = 0,
    cacheExpired = 0,
}

local quotaKeys = {
    perception = "performancePerceptionUnitsPerFrame",
    navigation = "performanceNavigationNodesPerFrame",
    scavengeSquares = "performanceScavengeSquaresPerFrame",
    scavengeContainers = "performanceScavengeContainersPerFrame",
    campSupplyItems = "performanceCampSupplyItemsPerFrame",
    campSupplyContainers = "performanceCampSupplyContainersPerFrame",
    factionSamples = "performanceFactionSamplesPerFrame",
}

local function nowMs()
    if clockOverride ~= nil then return tonumber(clockOverride()) or 0 end
    if type(getTimestampMs) == "function" then
        local ok, value = pcall(getTimestampMs)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    return math.floor((os.clock and os.clock() or 0) * 1000)
end

-- Use only for durations and in-frame deadlines. Cache expiry keeps the wall
-- clock above because nanoTime has an arbitrary origin.
function Performance.preciseNowMs()
    if clockOverride ~= nil then return tonumber(clockOverride()) or 0 end
    local bridge = type(_G) == "table" and rawget(_G, "SCBridge") or nil
    if bridge ~= bridgeClockOwner then
        bridgeClockOwner, bridgeClockMethod = bridge, nil
    end
    if bridge ~= nil and bridgeClockMethod == nil then
        local ok, callback = pcall(function() return bridge.nowMsPrecise end)
        if ok and type(callback) == "function" then bridgeClockMethod = callback end
    end
    if bridgeClockMethod ~= nil then
        local ok, value = pcall(bridgeClockMethod)
        local numeric = ok and tonumber(value) or nil
        if numeric ~= nil then return numeric end
    end
    return nowMs()
end

local function cacheBucket(name)
    local bucket = cache[name]
    if bucket == nil then
        bucket = { entries = {}, head = nil, tail = nil, count = 0 }
        cache[name] = bucket
    end
    return bucket
end

local function appendGlobalToken(token)
    token.globalPrev = cacheQueueTail
    token.globalNext = nil
    token.globalLinked = true
    if cacheQueueTail ~= nil then cacheQueueTail.globalNext = token
    else cacheQueueHead = token end
    cacheQueueTail = token
    cacheQueueCount = cacheQueueCount + 1
end

local function unlinkGlobalToken(token)
    if token == nil or token.globalLinked ~= true then return false end
    local previous, following = token.globalPrev, token.globalNext
    if previous ~= nil then previous.globalNext = following
    else cacheQueueHead = following end
    if following ~= nil then following.globalPrev = previous
    else cacheQueueTail = previous end
    token.globalPrev, token.globalNext, token.globalLinked = nil, nil, false
    cacheQueueCount = math.max(0, cacheQueueCount - 1)
    return true
end

local function appendBucketToken(bucket, token)
    token.bucketOwner = bucket
    token.bucketPrev = bucket.tail
    token.bucketNext = nil
    token.bucketLinked = true
    if bucket.tail ~= nil then bucket.tail.bucketNext = token
    else bucket.head = token end
    bucket.tail = token
end

local function unlinkBucketToken(token)
    if token == nil or token.bucketLinked ~= true then return false end
    local bucket = token.bucketOwner
    local previous, following = token.bucketPrev, token.bucketNext
    if previous ~= nil then previous.bucketNext = following
    elseif bucket ~= nil then bucket.head = following end
    if following ~= nil then following.bucketPrev = previous
    elseif bucket ~= nil then bucket.tail = previous end
    token.bucketOwner, token.bucketPrev, token.bucketNext = nil, nil, nil
    token.bucketLinked = false
    return true
end

local function removeCacheEntry(namespace, key, serial, expired)
    local bucket = cache[namespace]
    local entry = bucket and bucket.entries[key] or nil
    if entry == nil or entry.serial ~= serial then return false end
    local token = entry.token
    if token ~= nil then
        unlinkGlobalToken(token)
        unlinkBucketToken(token)
        entry.token = nil
    end
    bucket.entries[key] = nil
    bucket.count = math.max(0, bucket.count - 1)
    cacheEntries = math.max(0, cacheEntries - 1)
    if bucket.count == 0 then cache[namespace] = nil end
    if expired then totals.cacheExpired = totals.cacheExpired + 1
    else totals.cacheEvictions = totals.cacheEvictions + 1 end
    return true
end

local function cacheLimits()
    local namespaceLimit = math.max(1,
        math.floor(SC.Config.get("performanceCacheNamespaceLimit")))
    local totalLimit = math.max(namespaceLimit,
        math.floor(SC.Config.get("performanceCacheTotalLimit")))
    return namespaceLimit, totalLimit
end

local function moveGlobalTokenToTail(token)
    if token == nil or cacheQueueTail == token then return end
    if unlinkGlobalToken(token) then appendGlobalToken(token) end
end

local function sweepCache(current, maximum)
    maximum = math.max(0, math.floor(tonumber(maximum) or 0))
    for _ = 1, maximum do
        local token = cacheQueueHead
        if token == nil then break end
        local bucket = cache[token.namespace]
        local entry = bucket and bucket.entries[token.key] or nil
        if entry ~= nil and entry.serial == token.serial then
            if current > entry.expires then
                removeCacheEntry(token.namespace, token.key, token.serial, true)
            else
                moveGlobalTokenToTail(token)
            end
        else
            -- Normal removal unlinks both queues atomically. This branch only
            -- self-heals unexpected stale state without retaining a token.
            unlinkGlobalToken(token)
            unlinkBucketToken(token)
        end
    end
end

local function evictBucketOldest(namespace, bucket)
    while bucket.head ~= nil do
        local token = bucket.head
        local entry = token and bucket.entries[token.key] or nil
        if entry ~= nil and entry.serial == token.serial then
            return removeCacheEntry(namespace, token.key, token.serial, false)
        end
        unlinkBucketToken(token)
        unlinkGlobalToken(token)
    end
    return false
end

local function evictGlobalOldest()
    while true do
        local token = cacheQueueHead
        if token == nil then return false end
        if removeCacheEntry(token.namespace, token.key, token.serial, false) then return true end
        unlinkGlobalToken(token)
        unlinkBucketToken(token)
    end
end

local function sampleWindow()
    return math.max(16, math.floor(SC.Config.get("performanceSampleWindow")))
end

local function pushSample(list, value)
    local limit = sampleWindow()
    if list.limit ~= limit then
        for index = 1, list.count or #list do list[index] = nil end
        list.count, list.head, list.limit = 0, 0, limit
    end
    local head = (list.head % limit) + 1
    list[head] = math.max(0, tonumber(value) or 0)
    list.head = head
    if list.count < limit then list.count = list.count + 1 end
end

local function percentile(list, amount)
    if type(list) ~= "table" or #list == 0 then return 0 end
    local copy = {}
    for index, value in ipairs(list) do copy[index] = tonumber(value) or 0 end
    table.sort(copy)
    local index = math.max(1, math.min(#copy, math.ceil(#copy * amount)))
    return copy[index]
end

local function metricFor(store, key, label)
    local metric = store[key]
    if metric == nil then
        metric = {
            key = key,
            label = label or key,
            runs = 0,
            totalMs = 0,
            maxMs = 0,
            overBudget = 0,
            yielded = 0,
            units = 0,
            samples = {},
        }
        store[key] = metric
    end
    return metric
end

local function updateMetric(metric, elapsed, units, yielded)
    elapsed = math.max(0, tonumber(elapsed) or 0)
    metric.runs = metric.runs + 1
    metric.totalMs = metric.totalMs + elapsed
    metric.lastMs = elapsed
    metric.maxMs = math.max(metric.maxMs, elapsed)
    metric.units = metric.units + math.max(0, tonumber(units) or 0)
    if elapsed > SC.Config.get("frameBudgetMs") then
        metric.overBudget = metric.overBudget + 1
    end
    if yielded == true then
        metric.yielded = metric.yielded + 1
        totals.yieldedJobs = totals.yieldedJobs + 1
    end
    pushSample(metric.samples, elapsed)
end

local function metricSnapshot(metric)
    local average = metric.runs > 0 and metric.totalMs / metric.runs or 0
    return {
        key = metric.key,
        label = metric.label,
        runs = metric.runs,
        recentSamples = #metric.samples,
        averageMs = average,
        p50Ms = percentile(metric.samples, 0.50),
        p95Ms = percentile(metric.samples, 0.95),
        maxMs = metric.maxMs,
        lastMs = metric.lastMs or 0,
        overBudget = metric.overBudget,
        yielded = metric.yielded,
        units = metric.units,
    }
end

local function sortedMetrics(store, limit)
    local result = {}
    for _, metric in pairs(store) do result[#result + 1] = metricSnapshot(metric) end
    table.sort(result, function(left, right)
        if left.p95Ms == right.p95Ms then
            if left.maxMs == right.maxMs then return left.key < right.key end
            return left.maxMs > right.maxMs
        end
        return left.p95Ms > right.p95Ms
    end)
    while #result > limit do table.remove(result) end
    return result
end

local function loadScale()
    if loadLevel == 1 then return 0.75 end
    if loadLevel == 2 then return 0.50 end
    if loadLevel >= 3 then return 0.35 end
    return 1
end

local function updateLoadLevel()
    local evaluationFrames = math.max(15,
        math.floor(SC.Config.get("performanceLoadEvaluationFrames")))
    if totals.frames == 0 or totals.frames % evaluationFrames ~= 0 then return end
    local cooldown = math.max(evaluationFrames,
        math.floor(SC.Config.get("performanceLoadChangeCooldownFrames")))
    if totals.frames - lastLoadChangeFrame < cooldown then return end
    local over = 0
    local budget = SC.Config.get("frameBudgetMs")
    for _, sample in ipairs(frameSamples) do if sample > budget then over = over + 1 end end
    local ratio = #frameSamples > 0 and over / #frameSamples or 0
    local p95 = percentile(frameSamples, 0.95)
    local raiseRatio = SC.Config.get("performanceLoadRaiseRatio")
    local lowerRatio = SC.Config.get("performanceLoadLowerRatio")
    if (ratio >= raiseRatio or p95 > budget * 1.5) and loadLevel < 3 then
        loadLevel = loadLevel + 1
        lastLoadChangeFrame = totals.frames
    elseif ratio <= lowerRatio and p95 <= budget and loadLevel > 0 then
        loadLevel = loadLevel - 1
        lastLoadChangeFrame = totals.frames
    end
end

function Performance.beginFrame(budgetMs, startedAt)
    local current = tonumber(startedAt) or nowMs()
    sweepCache(current, SC.Config.get("performanceCacheSweepPerFrame"))
    frameSequence = frameSequence + 1
    frame = {
        id = frameSequence,
        startedAt = current,
        startedPrecise = Performance.preciseNowMs(),
        budgetMs = math.max(0.1, tonumber(budgetMs) or SC.Config.get("frameBudgetMs")),
        used = {},
        yielded = {},
    }
    return frame.id
end

function Performance.endFrame(elapsedMs, deferred)
    if frame == nil then return false end
    local elapsed = math.max(0, tonumber(elapsedMs) or (nowMs() - frame.startedAt))
    totals.frames = totals.frames + 1
    if elapsed > frame.budgetMs then totals.overBudgetFrames = totals.overBudgetFrames + 1 end
    if deferred == true then totals.deferredFrames = totals.deferredFrames + 1 end
    pushSample(frameSamples, elapsed)
    frame = nil
    updateLoadLevel()
    return true
end

function Performance.claimUnits(kind, requested, urgent, tracked)
    requested = math.max(0, math.floor(tonumber(requested) or 0))
    if requested == 0 or frame == nil then return requested end
    local configKey = quotaKeys[kind]
    if configKey == nil then return requested end
    local base = math.max(1, math.floor(SC.Config.get(configKey)))
    local limit = math.max(1, math.floor(base * loadScale()))
    if urgent == true then
        limit = math.max(limit, math.floor(SC.Config.get("performanceUrgentUnitFloor")))
    end
    local used = tonumber(frame.used[kind]) or 0
    local granted = math.max(0, math.min(requested, limit - used))
    frame.used[kind] = used + granted
    if tracked == true and granted > 0 then
        local receipt = {}
        unitClaims[receipt] = { frame = frame, kind = kind, granted = granted }
        return granted, receipt
    end
    return granted
end

-- A time slice often stops before using its reserved node quota. Return only
-- that claim's unused units, once, and only to the frame that issued it.
function Performance.settleUnits(receipt, consumed)
    local claim = type(receipt) == "table" and unitClaims[receipt] or nil
    if not claim then return false, "unit_claim_unavailable" end
    unitClaims[receipt] = nil
    if claim.frame ~= frame or frame == nil then return false, "unit_claim_expired" end
    consumed = tonumber(consumed) or 0
    if consumed ~= consumed then consumed = 0 end
    consumed = math.max(0, math.min(claim.granted, math.floor(consumed)))
    local unused = claim.granted - consumed
    frame.used[claim.kind] = math.max(0, (tonumber(frame.used[claim.kind]) or 0) - unused)
    return true, consumed
end

function Performance.markYield(system, companionId, units)
    if frame ~= nil then frame.yielded[tostring(system or "work")] = true end
    local systemKey = tostring(system or "unknown")
    local metric = metricFor(systems, systemKey, systemKey)
    metric.yielded = metric.yielded + 1
    if companionId ~= nil then
        local actorKey = tostring(companionId)
        local actorMetric = metricFor(actors, actorKey, actorKey)
        actorMetric.yielded = actorMetric.yielded + 1
    end
    totals.yieldedJobs = totals.yieldedJobs + 1
end

function Performance.record(system, companionId, elapsedMs, units, yielded)
    local systemKey = tostring(system or "unknown")
    updateMetric(metricFor(systems, systemKey, systemKey), elapsedMs, units, yielded)
    if companionId ~= nil then
        local actorKey = tostring(companionId)
        updateMetric(metricFor(actors, actorKey, actorKey),
            elapsedMs, units, yielded)
    end
end

function Performance.count(name, amount)
    local key = tostring(name or "unknown")
    counters[key] = (tonumber(counters[key]) or 0) + (tonumber(amount) or 1)
    return counters[key]
end

function Performance.beginScope(name)
    scopeStack[#scopeStack + 1] = currentScope
    currentScope = tostring(name or "unscoped")
    return #scopeStack
end

function Performance.endScope(token)
    if tonumber(token) ~= #scopeStack then return false end
    currentScope = scopeStack[#scopeStack] or "unscoped"
    scopeStack[#scopeStack] = nil
    return true
end

function Performance.traceNativeCall()
    Performance.count("nativeCalls." .. currentScope, 1)
end

function Performance.configureNativeCallTracing(enabled)
    tracingEnabled = enabled == true
    local gameplay = SC.GameplayUtil
    if type(gameplay) == "table" and type(gameplay.setNativeCallTracer) == "function" then
        gameplay.setNativeCallTracer(tracingEnabled and Performance.traceNativeCall or nil)
    end
    return tracingEnabled
end

function Performance.isTracing()
    return tracingEnabled
end

-- The two Follow modes share stage marks. Slow tracing prints diagnostics,
-- while totals records every completed interval in the current probe window.
function Performance.configureSlowFollowTracing(enabled, thresholdMs)
    slowFollow = enabled == true and {
        thresholdMs = math.max(1, tonumber(thresholdMs) or 50), windowReports = 0,
    } or nil
    if activeFollowTotals == nil then followTraces = {} end
    return slowFollow ~= nil
end

-- Starting opens a fresh window. Stopping leaves the completed window readable.
function Performance.configureFollowTotals(enabled)
    if enabled == true then
        followTotals = { stages = {} }
        activeFollowTotals = followTotals
    else
        activeFollowTotals = nil
    end
    return activeFollowTotals ~= nil
end

local function addFollowMeasurement(store, key, elapsed)
    local metric = store[key]
    if not metric then
        metric = { count = 0, sumMs = 0, maxMs = 0, samples = {} }
        store[key] = metric
    end
    -- Replace the oldest observation, regardless of its duration. The sample
    -- bounds percentile work while count, sum and max cover the entire run.
    metric.samples[metric.count % FOLLOW_SAMPLE_LIMIT + 1] = elapsed
    metric.count = metric.count + 1
    metric.sumMs = metric.sumMs + elapsed
    metric.maxMs = math.max(metric.maxMs, elapsed)
end

-- Stock Kahlua can exhaust its stack sorting an ordered window this size.
-- Partition a private copy in place to select the desired rank iteratively.
local function followSampleAt(samples, rank)
    local first, last = 1, #samples
    while first < last do
        local pivot = samples[math.floor((first + last) / 2)]
        local left, right = first, last
        while left <= right do
            while samples[left] < pivot do left = left + 1 end
            while samples[right] > pivot do right = right - 1 end
            if left <= right then
                samples[left], samples[right] = samples[right], samples[left]
                left, right = left + 1, right - 1
            end
        end
        if rank <= right then
            last = right
        elseif rank >= left then
            first = left
        else
            break
        end
    end
    return samples[rank] or 0
end

local function snapshotFollowMetric(metric)
    metric = metric or { count = 0, sumMs = 0, maxMs = 0, samples = {} }
    local samples = {}
    for index, elapsed in ipairs(metric.samples) do samples[index] = elapsed end
    local sampleCount = #samples
    return {
        count = metric.count,
        sumMs = metric.sumMs,
        maxMs = metric.maxMs,
        meanMs = metric.count > 0 and metric.sumMs / metric.count or 0,
        p50Ms = followSampleAt(samples, math.ceil(sampleCount * 0.50)),
        p95Ms = followSampleAt(samples, math.ceil(sampleCount * 0.95)),
        sampleCount = sampleCount,
    }
end

function Performance.followTotalsSnapshot()
    local stages = {}
    if followTotals then
        for name, metric in pairs(followTotals.stages) do
            stages[name] = snapshotFollowMetric(metric)
        end
    end
    local total = snapshotFollowMetric(followTotals and followTotals.total)
    return {
        enabled = activeFollowTotals ~= nil,
        calls = total.count,
        total = total,
        stages = stages,
    }
end

function Performance.slowFollowTraceFor(actor)
    return followTraces[actor]
end

local function followTraceStage(trace, nextStage, current)
    local steps = trace.steps
    local slot = #steps + 1
    steps[slot] = trace.stage
    steps[slot + 1] = math.max(0, current - trace.stageAt)
    trace.stage, trace.stageAt = nextStage, current
end

local function markFollowTrace(trace, nextStage)
    followTraceStage(trace, nextStage, Performance.preciseNowMs())
end

function Performance.beginSlowFollow(actor, startedAt)
    if (slowFollow == nil and activeFollowTotals == nil) or actor == nil then return nil end
    local started = startedAt or Performance.preciseNowMs()
    local trace = { actor = actor, started = started, frameId = frame and frame.id,
        previous = followTraces[actor], steps = {}, stage = "delegate.enter",
        stageAt = started, mark = markFollowTrace, slow = slowFollow, totals = activeFollowTotals }
    followTraces[actor] = trace
    return trace
end

function Performance.endSlowFollow(trace, handled, reason, expeditionMember, endedAt)
    if followTraces[trace.actor] ~= trace then return false end
    followTraces[trace.actor] = trace.previous
    local collection = trace.totals
    local collecting = collection ~= nil and collection == activeFollowTotals
    local diagnostic = trace.slow
    local logging = diagnostic ~= nil and diagnostic == slowFollow
    if not collecting and not logging then return false end

    local current = endedAt or Performance.preciseNowMs()
    local elapsed = current - trace.started
    if collecting then
        followTraceStage(trace, nil, current)
        addFollowMeasurement(collection, "total", math.max(0, elapsed))
        for index = 1, #trace.steps, 2 do
            addFollowMeasurement(collection.stages, trace.steps[index], trace.steps[index + 1])
        end
    end
    if not logging or elapsed < diagnostic.thresholdMs then return false end

    -- Limit the diagnostic itself during repeated stalls across a full roster.
    if not diagnostic.windowStart or current - diagnostic.windowStart >= 10000 then
        diagnostic.windowStart, diagnostic.windowReports = current, 0
    end
    if diagnostic.windowReports >= 4 then
        Performance.count("diagnostics.follow_slow.suppressed")
        return false
    end
    diagnostic.windowReports = diagnostic.windowReports + 1
    if not collecting then followTraceStage(trace, nil, current) end
    local rows = {}
    for index = 1, #trace.steps, 2 do
        rows[#rows + 1] = string.format("%s=%.3f",
            trace.steps[index], trace.steps[index + 1])
    end
    local utility = SC.GameplayUtil
    local id = utility and type(utility.idOf) == "function" and utility.idOf(trace.actor)
    local cleanReason = tostring(reason or "none"):gsub("[\r\n|]", " "):sub(1, 120)
    print(string.format("[LivingFellows][follow-slow] wall_ms=%.0f lf_frame=%s actor=%s"
        .. " expedition=%s total_ms=%.3f handled=%s reason=%s steps_ms=%s",
        nowMs(), tostring(trace.frameId or "none"), tostring(id or "unknown"),
        tostring(expeditionMember == true), elapsed, tostring(handled == true),
        cleanReason, table.concat(rows, ",")))
    Performance.count("diagnostics.follow_slow.logged")
    return true
end

function Performance.measure(system, companionId, callback, ...)
    if type(callback) ~= "function" then return false, "invalid callback" end
    local started = Performance.preciseNowMs()
    local values = SC.Call.pack(pcall(callback, ...))
    Performance.record(system, companionId, Performance.preciseNowMs() - started)
    if not values[1] then return false, values[2] end
    return true, SC.Call.unpack(values, 2, values.n)
end

function Performance.intervalScale(lane)
    lane = tostring(lane or "normal")
    if lane == "critical" then return 1 end
    if lane == "high" then return loadLevel >= 3 and 1.25 or 1 end
    if lane == "background" then
        if loadLevel == 1 then return 1.5 end
        if loadLevel == 2 then return 2 end
        if loadLevel >= 3 then return 3 end
        return 1
    end
    if loadLevel == 1 then return 1.15 end
    if loadLevel == 2 then return 1.5 end
    if loadLevel >= 3 then return 2 end
    return 1
end

function Performance.cacheGet(namespace, key, current)
    local name = tostring(namespace or "default")
    local textKey = tostring(key)
    local bucket = cache[name]
    local entry = bucket and bucket.entries[textKey] or nil
    current = tonumber(current) or nowMs()
    if entry and current <= entry.expires then
        totals.cacheHits = totals.cacheHits + 1
        return entry.value
    end
    if entry then removeCacheEntry(name, textKey, entry.serial, true) end
    totals.cacheMisses = totals.cacheMisses + 1
    return nil
end

function Performance.cachePut(namespace, key, value, ttlMs, current)
    local name = tostring(namespace or "default")
    local textKey = tostring(key)
    local bucket = cacheBucket(name)
    current = tonumber(current) or nowMs()
    local entry = bucket.entries[textKey]
    if entry == nil then
        cacheSerial = cacheSerial + 1
        entry = { serial = cacheSerial }
        bucket.entries[textKey] = entry
        bucket.count = bucket.count + 1
        cacheEntries = cacheEntries + 1
        local token = { namespace = name, key = textKey, serial = entry.serial }
        entry.token = token
        appendBucketToken(bucket, token)
        appendGlobalToken(token)
    end
    entry.value = value
    entry.expires = current + math.max(1, tonumber(ttlMs)
        or SC.Config.get("performanceCacheTtlMs"))
    local namespaceLimit, totalLimit = cacheLimits()
    while bucket.count > namespaceLimit do
        if not evictBucketOldest(name, bucket) then break end
    end
    while cacheEntries > totalLimit do
        if not evictGlobalOldest() then break end
    end
    return value
end

local function physicalQueueStats()
    local globalTokens, globalTombstones, globalCycle = 0, 0, false
    local seenGlobal = {}
    local token = cacheQueueHead
    while token ~= nil do
        if seenGlobal[token] then globalCycle = true break end
        seenGlobal[token] = true
        globalTokens = globalTokens + 1
        local bucket = cache[token.namespace]
        local entry = bucket and bucket.entries[token.key] or nil
        if entry == nil or entry.serial ~= token.serial or entry.token ~= token then
            globalTombstones = globalTombstones + 1
        end
        token = token.globalNext
    end

    local namespaceTokens, namespaceTombstones, namespaceCycle = 0, 0, false
    for name, bucket in pairs(cache) do
        local seenBucket, bucketToken = {}, bucket.head
        while bucketToken ~= nil do
            if seenBucket[bucketToken] then namespaceCycle = true break end
            seenBucket[bucketToken] = true
            namespaceTokens = namespaceTokens + 1
            local entry = bucket.entries[bucketToken.key]
            if bucketToken.namespace ~= name or entry == nil
                or entry.serial ~= bucketToken.serial or entry.token ~= bucketToken then
                namespaceTombstones = namespaceTombstones + 1
            end
            bucketToken = bucketToken.bucketNext
        end
    end
    return {
        global = globalTokens,
        globalTracked = cacheQueueCount,
        globalTombstones = globalTombstones,
        namespaces = namespaceTokens,
        namespaceTombstones = namespaceTombstones,
        cycle = globalCycle or namespaceCycle,
    }
end

function Performance.cacheStats()
    local namespaces = {}
    for name, bucket in pairs(cache) do namespaces[name] = bucket.count end
    local namespaceLimit, totalLimit = cacheLimits()
    local physical = physicalQueueStats()
    return {
        entries = cacheEntries,
        namespaceLimit = namespaceLimit,
        totalLimit = totalLimit,
        evictions = totals.cacheEvictions,
        expired = totals.cacheExpired,
        namespaces = namespaces,
        queueTokens = physical.global,
        trackedQueueTokens = physical.globalTracked,
        queueTombstones = physical.globalTombstones,
        namespaceQueueTokens = physical.namespaces,
        namespaceQueueTombstones = physical.namespaceTombstones,
        queueCycle = physical.cycle,
    }
end

-- Test/support hook: production sweeping remains bounded through beginFrame.
function Performance.sweepCache(current, maximum)
    sweepCache(tonumber(current) or nowMs(), maximum)
    return Performance.cacheStats()
end

function Performance.frameId()
    return frame and frame.id or nil
end

function Performance.remainingBudgetMs()
    if not frame then return nil end
    return math.max(0, frame.budgetMs - (Performance.preciseNowMs() - frame.startedPrecise))
end

function Performance.loadLevel()
    return loadLevel
end

function Performance.snapshot()
    local counterCopy = {}
    for key, value in pairs(counters) do counterCopy[key] = value end
    return {
        frames = totals.frames,
        frameSamples = #frameSamples,
        sampleWindow = sampleWindow(),
        frameBudgetMs = SC.Config.get("frameBudgetMs"),
        lastFrameMs = frameSamples[frameSamples.head or 0] or 0,
        p50FrameMs = percentile(frameSamples, 0.50),
        p95FrameMs = percentile(frameSamples, 0.95),
        maxFrameMs = percentile(frameSamples, 1),
        overBudgetFrames = totals.overBudgetFrames,
        deferredFrames = totals.deferredFrames,
        yieldedJobs = totals.yieldedJobs,
        cacheHits = totals.cacheHits,
        cacheMisses = totals.cacheMisses,
        cacheEntries = cacheEntries,
        cacheEvictions = totals.cacheEvictions,
        cacheExpired = totals.cacheExpired,
        loadLevel = loadLevel,
        wholeTick = systems["tick.total"]
            and metricSnapshot(systems["tick.total"]) or nil,
        preSchedulerTick = systems["tick.pre-scheduler"]
            and metricSnapshot(systems["tick.pre-scheduler"]) or nil,
        topSystems = sortedMetrics(systems, 12),
        topActors = sortedMetrics(actors, 12),
        counters = counterCopy,
        nativeCallTracing = tracingEnabled,
        activeFrame = frame ~= nil,
    }
end

function Performance.summary()
    local snapshot = Performance.snapshot()
    local lines = {
        "Living Fellows AI performance report",
        "Frames: " .. tostring(snapshot.frames),
        "Budget: " .. tostring(snapshot.frameBudgetMs) .. " ms",
        "Percentiles use the latest up to " .. tostring(snapshot.sampleWindow)
            .. " samples per metric; per-system maxima and run counts are since reset.",
        string.format("Frame p50 / p95 / max: %.2f / %.2f / %.2f ms",
            snapshot.p50FrameMs, snapshot.p95FrameMs, snapshot.maxFrameMs),
        "Load level: " .. tostring(snapshot.loadLevel),
        "Over-budget frames: " .. tostring(snapshot.overBudgetFrames),
        "Deferred frames: " .. tostring(snapshot.deferredFrames),
        "Yielded jobs: " .. tostring(snapshot.yieldedJobs),
        "Cache hits / misses: " .. tostring(snapshot.cacheHits) .. " / "
            .. tostring(snapshot.cacheMisses),
    }
    if snapshot.wholeTick ~= nil then
        lines[#lines + 1] = string.format(
            "Whole mod tick p50 / p95 / max: %.3f / %.3f / %.3f ms",
            snapshot.wholeTick.p50Ms, snapshot.wholeTick.p95Ms,
            snapshot.wholeTick.maxMs)
    end
    if snapshot.preSchedulerTick ~= nil then
        lines[#lines + 1] = string.format(
            "Pre-scheduler p50 / p95 / max: %.3f / %.3f / %.3f ms",
            snapshot.preSchedulerTick.p50Ms, snapshot.preSchedulerTick.p95Ms,
            snapshot.preSchedulerTick.maxMs)
    end
    lines[#lines + 1] = "Top systems:"
    for _, metric in ipairs(snapshot.topSystems) do
        lines[#lines + 1] = string.format("  %s: p95 %.2f ms, max %.2f ms, runs %d, yields %d",
            metric.label, metric.p95Ms, metric.maxMs, metric.runs, metric.yielded)
    end
    lines[#lines + 1] = "Focused decision, combat and UI systems:"
    for _, key in ipairs({
        "decision.evaluate", "decision.targeting", "decision.delegate",
        "decision.rescue", "medical.assess", "ui.describe-entry",
        "ui.inventory-summary", "ui.logistics-audit", "ui.relationship-summary",
        "ui.detail-rebuild", "ui.roster-refresh",
        "scheduler.computer-services",
        "scheduler.base-maintenance",
        "base.sort-select",
    }) do
        local source = systems[key]
        if source then
            local metric = metricSnapshot(source)
            lines[#lines + 1] = string.format(
                "  %s: p95 %.3f ms, max %.3f ms, runs %d",
                key, metric.p95Ms, metric.maxMs, metric.runs)
        end
    end
    local delegateKeys = {}
    for key in pairs(systems) do
        if string.sub(key, 1, 18) == "decision.delegate."
            or string.sub(key, 1, 7) == "combat."
            or string.sub(key, 1, 18) == "perception.reflex."
            or string.sub(key, 1, 18) == "perception.escape." then
            delegateKeys[#delegateKeys + 1] = key
        end
    end
    table.sort(delegateKeys)
    for _, key in ipairs(delegateKeys) do
        local metric = metricSnapshot(systems[key])
        lines[#lines + 1] = string.format(
            "  %s: p95 %.3f ms, max %.3f ms, runs %d",
            key, metric.p95Ms, metric.maxMs, metric.runs)
    end
    lines[#lines + 1] = "Top companions:"
    for _, metric in ipairs(snapshot.topActors) do
        lines[#lines + 1] = string.format("  %s: p95 %.2f ms, max %.2f ms, runs %d, yields %d",
            metric.label, metric.p95Ms, metric.maxMs, metric.runs, metric.yielded)
    end
    local counterKeys = {}
    for key in pairs(snapshot.counters or {}) do counterKeys[#counterKeys + 1] = key end
    table.sort(counterKeys)
    if #counterKeys > 0 then lines[#lines + 1] = "Counters:" end
    for _, key in ipairs(counterKeys) do
        lines[#lines + 1] = "  " .. key .. ": " .. tostring(snapshot.counters[key])
    end
    return table.concat(lines, "\n"), snapshot
end

local function gameMinutes()
    local time = type(getGameTime) == "function" and getGameTime()
    local hours = time and type(time.getWorldAgeHours) == "function" and time:getWorldAgeHours()
    return (tonumber(hours) or 0) * 60
end

-- Set when Runtime binds an add-on task. The normal metric recorder stays unchanged.
function Performance.startSystemMinuteRates()
    minuteRateStarted = gameMinutes()
end

function Performance.systemMinuteRate(system)
    if minuteRateStarted == nil then return 0 end
    local minutes = gameMinutes() - minuteRateStarted
    local metric = systems[system]
    return minutes > 0 and metric and metric.totalMs / minutes or 0
end

function Performance.reset()
    if minuteRateStarted ~= nil then minuteRateStarted = gameMinutes() end
    frame = nil
    unitClaims = setmetatable({}, { __mode = "k" })
    systems = {}
    actors = {}
    frameSamples = {}
    cache = {}
    cacheQueueHead = nil
    cacheQueueTail = nil
    cacheQueueCount = 0
    cacheSerial = 0
    cacheEntries = 0
    loadLevel = 0
    lastLoadChangeFrame = 0
    counters = {}
    scopeStack = {}
    currentScope = "unscoped"
    followTraces = {}
    if slowFollow then slowFollow.windowStart, slowFollow.windowReports = nil, 0 end
    followTotals = nil
    Performance.configureFollowTotals(activeFollowTotals ~= nil)
    totals = {
        frames = 0, overBudgetFrames = 0, deferredFrames = 0,
        yieldedJobs = 0, cacheHits = 0, cacheMisses = 0,
        cacheEvictions = 0, cacheExpired = 0,
    }
    return true
end

function Performance._setClock(callback)
    clockOverride = callback
end

return Performance
