-- SPDX-License-Identifier: MIT

if type(require) == "function" then pcall(require, "SCNamespace") end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.StableValue = SC.StableValue or {}

local StableValue = SC.StableValue

-- A completed walk keeps only its final tile. Session handles, routes and
-- callbacks never become part of an actor or Folk save.
function StableValue.copyMovePost(post)
    if type(post) ~= "table" then return nil end
    for key in pairs(post) do
        if key ~= "x" and key ~= "y" and key ~= "z" then return nil end
    end
    local function coordinate(value, lower, upper)
        return type(value) == "number" and value >= lower and value <= upper and value % 1 == 0
    end
    if coordinate(post.x, -1000000, 1000000) and coordinate(post.y, -1000000, 1000000)
        and coordinate(post.z, -32, 31) then
        return { x = post.x, y = post.y, z = post.z }
    end
end

function StableValue.isAddonKind(value)
    if type(value) ~= "string" or #value < 5 or #value > 96 then return false end
    local separator = string.find(value, ":", 1, true)
    return separator ~= nil and separator >= 4 and separator <= 49 and #value - separator <= 47
        and string.match(value, "^[a-z0-9.%-]+:[a-z0-9][a-z0-9_%-]*$") ~= nil
end

function StableValue.isAddonName(value)
    return type(value) == "string" and #value <= 47
        and value:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil
end

local function unicodeSpace(unit)
    return unit == 0x20 or unit == 0xA0 or unit == 0x1680
        or unit >= 0x2000 and unit <= 0x200A or unit == 0x202F
        or unit == 0x205F or unit == 0x3000
end

-- Stock Kahlua exposes a Java string as UTF-16 units. Authored text limits
-- count UTF-8 bytes while allowing script-specific combining marks and joiners.
function StableValue.isAddonText(value, maximumBytes, lineBreaks)
    if type(value) ~= "string" or #value == 0 or #value > maximumBytes then return false end
    local index, bytes, hasText = 1, 0, false
    while index <= #value do
        local unit = string.byte(value, index)
        local lineBreak = lineBreaks and (unit == 10 or unit == 13 and string.byte(value, index + 1) == 10)
        if unit < 0x20 and not lineBreak or unit >= 0x7F and unit <= 0x9F or unit == 0x2028 or unit == 0x2029 then
            return false
        elseif unit < 0x80 then
            bytes = bytes + 1
        elseif unit < 0x800 then
            bytes = bytes + 2
        elseif unit < 0xD800 or unit > 0xDFFF then
            bytes = bytes + 3
        elseif unit < 0xDC00 and index < #value then
            local low = string.byte(value, index + 1)
            if low < 0xDC00 or low > 0xDFFF then return false end
            bytes, index = bytes + 4, index + 1
        else
            return false
        end
        if bytes > maximumBytes then return false end
        hasText = hasText or not lineBreak and not unicodeSpace(unit)
        index = index + 1
    end
    return hasText
end

-- Translation boxes are also saved display metadata. This check deliberately
-- avoids a catalog lookup so a save stays readable without its original add-on.
function StableValue.addonTextKey(value)
    if type(value) ~= "table" or getmetatable(value) ~= nil
        or not StableValue.isAddonText(value.translate, 160) then return nil end
    for field in pairs(value) do
        if field ~= "translate" then return nil end
    end
    return value.translate
end

local function finite(value)
    return value == value and value ~= math.huge and value ~= -math.huge
end

local function copyFailure(job, reason)
    job.status = "failed"
    job.reason = tostring(reason)
    return job.status, nil, job.reason, job.count
end

function StableValue.beginCopy(value, options)
    options = type(options) == "table" and options or {}
    return {
        status = "pending",
        maximumDepth = math.max(0, math.floor(tonumber(options.maxDepth) or 8)),
        maximumValues = math.max(1,
            math.floor(tonumber(options.maxEntries or options.maxValues) or 1024)),
        seen = {}, count = 0, result = nil, reason = nil,
        foreignScalars = options.foreignScalars == true, skipped = 0,
        stack = {{
            phase = "value", value = value, depth = 0,
            path = options.path or "$", parent = nil, key = nil,
        }},
    }
end

local function assign(frame, value, job)
    if frame.parent == nil then job.result = value
    else frame.parent[frame.key] = value end
end

local function resumeSlice(job, maximumUnits, deadline, clock, minimumUnits)
    local units = 0
    while #job.stack > 0 and units < maximumUnits do
        if units >= minimumUnits and deadline ~= nil and clock() >= deadline then break end
        local frame = job.stack[#job.stack]
        if frame.phase == "iterate" then
            local key, child = frame.iterator(frame.state, frame.lastKey)
            units = units + 1
            if key == nil then
                job.seen[frame.source] = nil
                job.stack[#job.stack] = nil
            else
                frame.lastKey = key
                local keyType = type(key)
                if keyType ~= "string" and keyType ~= "number" then
                    error("unsupported " .. keyType .. " key at " .. frame.path)
                end
                if keyType == "number" and not finite(key) then
                    error("non-finite key at " .. frame.path)
                end
                job.stack[#job.stack + 1] = {
                    phase = "value", value = child, depth = frame.depth + 1,
                    path = frame.path .. "[" .. tostring(key) .. "]",
                    parent = frame.result, key = key,
                }
            end
        else
            job.stack[#job.stack] = nil
            local current = frame.value
            local kind = type(current)
            units = units + 1
            if kind == "nil" then
                assign(frame, nil, job)
            else
                job.count = job.count + 1
                if job.count > job.maximumValues then
                    error("stable value limit exceeded at " .. frame.path)
                end
                if kind == "string" or kind == "boolean" then
                    assign(frame, current, job)
                elseif kind == "number" then
                    if not finite(current) then error("non-finite number at " .. frame.path) end
                    assign(frame, current, job)
                elseif kind == "userdata" and job.foreignScalars then
                    -- A boxed Java Float or Integer that game code wrote into
                    -- a table becomes a plain number. Any other Java object is
                    -- left out instead of failing the whole copy.
                    local number = tonumber(tostring(current))
                    if number ~= nil and finite(number) then
                        assign(frame, number, job)
                    else
                        job.skipped = job.skipped + 1
                    end
                elseif kind ~= "table" then
                    error("unsupported " .. kind .. " at " .. frame.path)
                else
                    if frame.depth > job.maximumDepth then
                        error("stable value depth exceeded at " .. frame.path)
                    end
                    if job.seen[current] ~= nil then
                        error("cyclic or repeated table at " .. frame.path .. " (first seen at "
                            .. job.seen[current] .. ")")
                    end
                    job.seen[current] = frame.path
                    local result = {}
                    assign(frame, result, job)
                    local iterator, state, first = pairs(current)
                    job.stack[#job.stack + 1] = {
                        phase = "iterate", source = current, result = result,
                        depth = frame.depth, path = frame.path,
                        iterator = iterator, state = state, lastKey = first,
                    }
                end
            end
        end
    end
    return units
end

function StableValue.resumeCopy(job, options)
    if type(job) ~= "table" then return "failed", nil, "invalid copy job", 0 end
    if job.status == "complete" then return "complete", job.result, nil, job.count end
    if job.status == "failed" then return "failed", nil, job.reason, job.count end
    options = type(options) == "table" and options or { maxUnits = options }
    local maximumUnits = math.max(1, math.floor(tonumber(options.maxUnits) or 128))
    local minimumUnits = math.max(1, math.min(maximumUnits,
        math.floor(tonumber(options.minUnits) or 1)))
    local clock = type(options.clock) == "function" and options.clock
        or function() return math.floor((os.clock and os.clock() or 0) * 1000) end
    local ok, unitsOrReason = pcall(resumeSlice, job, maximumUnits,
        tonumber(options.deadline), clock, minimumUnits)
    if not ok then return copyFailure(job, unitsOrReason) end
    job.lastUnits = unitsOrReason
    if #job.stack == 0 then
        job.status = "complete"
        return "complete", job.result, nil, job.count
    end
    job.status = "yielded"
    return "yielded", nil, nil, job.count
end

function StableValue.copyStrict(value, options)
    local job = StableValue.beginCopy(value, options)
    while true do
        local status, copied, reason, count = StableValue.resumeCopy(job, {
            maxUnits = math.max(1024, job.maximumValues * 2 + 2),
        })
        if status == "complete" then return copied, nil, count end
        if status == "failed" then return nil, reason, count end
    end
end

-- Checks shared by the saved-document restores. Each restore keeps its own
-- failure wording, so denseArray reports through the caller's
-- fail(path, detail); without one it returns false, detail.
function StableValue.isFinite(value)
    return type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge
end

local function rejected(_, detail) return false, detail end

-- true, n when the keys are exactly 1..n and n is within the bounds.
function StableValue.denseArray(value, path, fail, maximum, minimum)
    fail = fail or rejected
    if type(value) ~= "table" then return fail(path, "expected dense array") end
    local count, highest = 0, 0
    for key in pairs(value) do
        if not StableValue.isFinite(key) or key < 1 or key ~= math.floor(key) then
            -- A draft can supply a key with its own __tostring callback.
            if type(key) == "table" or type(key) == "userdata" then return fail(path, "non-array key") end
            return fail(tostring(path) .. "[" .. tostring(key) .. "]", "non-array key")
        end
        count, highest = count + 1, math.max(highest, key)
    end
    if highest ~= count then return fail(path, "sparse array") end
    if minimum ~= nil and count < minimum then return fail(path, "too few entries") end
    if maximum ~= nil and count > maximum then return fail(path, "too many entries") end
    return true, count
end

-- A configured size limit: a whole number of zero or more, else the fallback.
function StableValue.limit(raw, fallback)
    if raw ~= nil then raw = tonumber(raw) end
    if raw == nil or raw ~= raw or raw < 0 or raw == math.huge or raw == -math.huge then
        return fallback
    end
    return math.floor(raw)
end

return StableValue
