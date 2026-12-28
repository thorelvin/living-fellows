-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.Custody then return SC.Custody end

local Custody = {}
SC.Custody = Custody

local claims, ownersByMark = {}, {}
local views, stepsByName = {}, {}
local loggedConflicts = {}
local deathMarks = {}
local deathMarksDirty = false
local frames, depth = {}, 0
local empty = {}

local function bind(step, spec)
    step.jobClaim = spec and spec.jobId and spec or nil
    if step.check then
        step.callback = step.check
    elseif spec and step.variant then
        step.callback = spec.variants[step.variant]
    elseif spec then
        step.callback = spec.check
    else
        step.callback = step.fallback
    end
end

local function conflict(kind, key, existingOwner, incomingOwner)
    local id = kind .. ":" .. key
    if not loggedConflicts[id] then
        loggedConflicts[id] = true
        print("[LivingFellows][custody] duplicate " .. kind .. " " .. key
            .. " (" .. existingOwner .. ", " .. incomingOwner .. ")")
    end
    return false
end

function Custody.registered(name, owner)
    local spec = claims[name]
    return spec ~= nil and spec.owner == owner
end

function Custody.claim(spec)
    local current = claims[spec.name]
    if current then return conflict("claim", spec.name, current.owner, spec.owner) end
    for _, mark in ipairs(spec.marks) do
        local existing = ownersByMark[mark]
        if existing then return conflict("mark", mark, existing.owner, spec.owner) end
    end
    claims[spec.name] = spec
    for _, mark in ipairs(spec.marks) do
        ownersByMark[mark] = spec
    end
    if spec.clearOnHolderGone then deathMarksDirty = true end
    for _, step in ipairs(stepsByName[spec.name] or empty) do
        bind(step, spec)
    end
    return true
end

local function markData(item)
    local util = SC.GameplayUtil
    local data = item and util and util.modData(item)
    return type(data) == "table" and data or nil
end

-- Only the owning claim declares the link. For example, farm and production
-- receipts have their own recovery ledgers and outlive a particular job.
local function jobMarkState(owner, item, data, mark)
    local field = data[mark]
    if field == nil or not owner or not owner.jobId then return end
    local id
    if owner.jobId == true then id = field else id = owner.jobId(item, data, mark) end
    if type(id) ~= "string" then return end
    local life = SC.BaseLife
    if not life then return nil, true end
    local state = life.jobCustodyState
    if not state then return end
    local live, active = state(id)
    if live == false then data[mark] = nil end
    if live and not active then return nil, true end
    return live, true
end

local function waitingForJobRestore(owner, item, data)
    if type(data) ~= "table" then return false end
    for _, mark in ipairs(owner.marks) do
        local live, linked = jobMarkState(owner, item, data, mark)
        if linked and live == nil then return true end
    end
    return false
end

local function holderLive(item, data, mark, unregisteredCheck)
    local owner = ownersByMark[mark]
    local live, linked = jobMarkState(owner, item, data, mark)
    if linked and live ~= true then return live ~= false end
    local check = owner and owner.live or not owner and unregisteredCheck
    -- Without a liveness rule, an occupied slot stays with its holder.
    return not check or check(item, data, mark) == true
end

function Custody.live(item, mark)
    local data = markData(item)
    return data ~= nil and type(mark) == "string" and data[mark] ~= nil
        and holderLive(item, data, mark)
end

-- True when any registered owner's mark on the item is live. Reads only the
-- item's own keys, so a plain item costs one empty walk.
function Custody.anyLive(item, excludedMark)
    local data = markData(item)
    if not data then return false end
    for mark in pairs(data) do
        if mark ~= excludedMark and ownersByMark[mark] and holderLive(item, data, mark) then return true end
    end
    return false
end

-- unregisteredCheck preserves the Fuel API's support for callers with their
-- own marker. A registered mark always uses its declared owner's rule.
function Custody.mark(item, mark, value, unregisteredCheck)
    local data = markData(item)
    if not data or type(mark) ~= "string" then return false end
    local holder = data[mark]
    if holder ~= nil and holder ~= value and holderLive(item, data, mark, unregisteredCheck) then return false end
    data[mark] = value
    return data[mark] == value
end

function Custody.unmark(item, mark, value)
    local data = markData(item)
    if not data or type(mark) ~= "string" or data[mark] ~= value then return false end
    data[mark] = nil
    return data[mark] == nil
end

function Custody.define(name, phases)
    -- Some test groups deliberately load the same owner again. Unlink its old
    -- steps so subsequent registrations touch only active views.
    for _, phase in ipairs(views[name] or empty) do
        for _, step in ipairs(phase.steps) do
            local bound = step.name and stepsByName[step.name]
            if bound then
                for index = #bound, 1, -1 do
                    if bound[index] == step then table.remove(bound, index) end
                end
            end
        end
    end
    for _, phase in ipairs(phases) do
        for index, step in ipairs(phase.steps) do
            if type(step) == "string" then
                step = { name = step }
                phase.steps[index] = step
            end
            bind(step, claims[step.name])
            if step.name then
                local bound = stepsByName[step.name]
                if not bound then
                    bound = {}
                    stepsByName[step.name] = bound
                end
                bound[#bound + 1] = step
            end
        end
    end
    views[name] = phases
end

local function run(phases, item, data, ctx)
    local earlyJobData
    for phaseIndex = 1, #phases do
        local phase = phases[phaseIndex]
        if phase.read then
            data = phase.read(item, ctx)
            if data == nil and phase.missing ~= nil then
                return phase.missing, phase.missingReason
            end
        end
        local steps = phase.steps
        for stepIndex = 1, #steps do
            local step = steps[stepIndex]
            local check = step.callback
            if check then
                if step.jobClaim then
                    if not data and earlyJobData == nil then
                        earlyJobData = markData(item) or false
                    end
                    if waitingForJobRestore(step.jobClaim, item, data or earlyJobData) then
                        return true, "item_owner_unavailable"
                    end
                end
                local held, reason = check(item, data, ctx)
                if held then
                    return true, reason or step.reason
                end
            end
        end
    end
    return false
end

function Custody.check(view, item, actor, operation, exceptWashJobId, chefFireJobId,
    keptHarvestDeposit, baseReturnDeposit, allowHeld, initialData)
    -- Policy callbacks can reenter via the public checks. Reuse one frame per
    -- active call and release it even if an owner raises inside a caller's pcall.
    depth = depth + 1
    local ctx = frames[depth]
    if not ctx then
        ctx = {}
        frames[depth] = ctx
    end
    ctx.actor = actor
    ctx.operation = operation
    ctx.exceptWashJobId = exceptWashJobId
    ctx.chefFireJobId = chefFireJobId
    ctx.keptHarvestDeposit = keptHarvestDeposit
    ctx.baseReturnDeposit = baseReturnDeposit
    ctx.allowHeld = allowHeld
    local okay, held, reason = pcall(run, views[view], item, initialData, ctx)
    ctx.actor = nil
    depth = depth - 1
    if not okay then error(held, 0) end
    if reason ~= nil then return held, reason end
    return held
end

local PREPARED = "LF_PreparedPlace"
local preparedPlaceHolds

local function preparedLive(_, data)
    return preparedPlaceHolds and preparedPlaceHolds(data[PREPARED]) == true
end

function Custody.bindPreparedPlaces(check) preparedPlaceHolds = check end

Custody.claim {
    name = "prepared-place", owner = "SCCustody", marks = { "LF_PreparedPlace" },
    live = preparedLive, check = preparedLive,
}

Custody.define("authored-note", {
    { steps = { "prepared-place", "authored-note" } },
})

function Custody.preparedProtected(value)
    return preparedPlaceHolds ~= nil and Custody.live(value, PREPARED)
end

function Custody.noteProtected(item, operation, noteKey)
    local claim = claims["authored-note"]
    if not claim and not preparedPlaceHolds then return false end
    local data = markData(item)
    if not data or data[PREPARED] == nil and (not claim or data[claim.marks[1]] == nil) then return false end
    return Custody.check("authored-note", item, nil, operation, nil, nil, nil, nil, noteKey, data)
end

local function priority(first, second)
    return first.order < second.order
end

function Custody.holderGoneMarks()
    if deathMarksDirty then
        local ordered = {}
        for mark, spec in pairs(ownersByMark) do
            if spec.clearOnHolderGone then
                local order = type(spec.deathOrder) == "table" and spec.deathOrder[mark] or spec.deathOrder
                ordered[#ordered + 1] = { mark = mark, order = order }
            end
        end
        table.sort(ordered, priority)
        deathMarks = {}
        for index, entry in ipairs(ordered) do
            deathMarks[index] = entry.mark
        end
        deathMarksDirty = false
    end
    return deathMarks
end

return Custody
