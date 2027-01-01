-- SPDX-License-Identifier: MIT

local SC = LivingFellows
SC.FactionLife = SC.FactionLife or {}

local Life = SC.FactionLife
local LIFE_SCHEMA = 1
local MAX_RUMOURS = 8
local BANDIT_REPORT_RANGE = 400
local SHELTER_REPLY_HOURS = 24
local ILLNESS_REST_DELAY_HOURS = 36
local actorStates = setmetatable({}, { __mode = "k" })
local resourceAudits = setmetatable({}, { __mode = "k" })
local groupPulses = setmetatable({}, { __mode = "k" })
local function budgetAvailable(remainingBudget)
    return type(remainingBudget) ~= "function" or (tonumber(remainingBudget()) or 0) > 0
end
local function countPhase(name)
    if SC.Performance and SC.Performance.count then SC.Performance.count(name) end
end

local personalityOrder = {
    "Paranoid", "Generous", "Militarized", "Desperate", "Isolationist", "Resourceful",
}

local personalityDefinitions = {
    Paranoid = { caution = 82, generosity = 25, discipline = 64, solidarity = 58, openness = 18 },
    Generous = { caution = 44, generosity = 84, discipline = 48, solidarity = 76, openness = 74 },
    Militarized = { caution = 68, generosity = 34, discipline = 88, solidarity = 70, openness = 30 },
    Desperate = { caution = 56, generosity = 18, discipline = 32, solidarity = 42, openness = 46 },
    Isolationist = { caution = 76, generosity = 28, discipline = 62, solidarity = 66, openness = 10 },
    Resourceful = { caution = 52, generosity = 54, discipline = 72, solidarity = 68, openness = 48 },
}

local relationKinds = { "Family", "Friends", "Partners", "Strangers", "Rivals" }
local crisisKinds = { supply_collapse = true, illness = true, internal_dispute = true }
local resourceKinds = { "food", "water", "medicine", "construction", "ammunition", "tools" }

local function U()
    return SC.GameplayUtil
end

local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, tonumber(value) or minimum))
end

local function worldHour()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime then
            local value, called = U().call(gameTime, "getWorldAgeHours")
            if called and tonumber(value) then return tonumber(value) end
        end
    end
    return U().nowMs() / 3600000
end

local function timeOfDay()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime then
            local value, called = U().call(gameTime, "getTimeOfDay")
            if called and tonumber(value) then return tonumber(value) % 24 end
        end
    end
    return worldHour() % 24
end

local function stringHash(value)
    local hash = 5381
    value = tostring(value or "")
    for index = 1, #value do hash = (hash * 33 + string.byte(value, index)) % 2147483647 end
    return hash
end

local function boundedAppend(list, value, maximum)
    list[#list + 1] = value
    while #list > maximum do table.remove(list, 1) end
end

local function shallowCopy(source)
    local result = {}
    for key, value in pairs(type(source) == "table" and source or {}) do result[key] = value end
    return result
end

local function memberPairKey(left, right)
    left, right = tostring(left or ""), tostring(right or "")
    if left > right then left, right = right, left end
    return left .. "|" .. right
end

local function livingMembers(group)
    local result = {}
    for _, member in ipairs(type(group) == "table" and group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            result[#result + 1] = member
        end
    end
    return result
end

local function memberForActor(group, actor)
    local id = actor and U().idOf(actor) or nil
    if not id then return nil, nil end
    for index, member in ipairs(group.members or {}) do
        if member.actorId == id then return member, index end
    end
    return nil, nil
end

local function recordForMember(member)
    return member and member.actorId and SC.Registry and SC.Registry.byId(member.actorId) or nil
end

local function activeActorCount(group)
    local count = 0
    for _, member in ipairs(livingMembers(group)) do
        local record = recordForMember(member)
        if record and record.actor and not U().isDead(record.actor) then count = count + 1 end
    end
    return count
end

local function personalityFor(group)
    local first = (stringHash(group.id) % #personalityOrder) + 1
    local second = ((first + 1 + stringHash(group.name) % (#personalityOrder - 1))
        % #personalityOrder) + 1
    if second == first then second = (second % #personalityOrder) + 1 end
    local primary, secondary = personalityOrder[first], personalityOrder[second]
    local left, right = personalityDefinitions[primary], personalityDefinitions[secondary]
    local values = {}
    for _, key in ipairs({ "caution", "generosity", "discipline", "solidarity", "openness" }) do
        values[key] = math.floor((left[key] * 0.7 + right[key] * 0.3) + 0.5)
    end
    return { primary = primary, secondary = secondary, values = values }
end

local function relationFor(group, left, right)
    local seed = stringHash(group.id .. ":" .. left.key .. ":" .. right.key)
    local kind = relationKinds[(seed % #relationKinds) + 1]
    local affinity = kind == "Family" and 58 or kind == "Partners" and 66
        or kind == "Friends" and 42 or kind == "Rivals" and -24 or 8
    local trust = kind == "Family" and 72 or kind == "Partners" and 78
        or kind == "Friends" and 55 or kind == "Rivals" and 18 or 32
    return {
        left = left.key, right = right.key, kind = kind,
        affinity = clamp(affinity + (seed % 17) - 8, -100, 100),
        trust = clamp(trust + (math.floor(seed / 17) % 17) - 8, 0, 100),
        tension = clamp(kind == "Rivals" and 58 or 8 + (seed % 23), 0, 100),
        lastChangeHour = worldHour(),
    }
end

local function initialResources(group)
    local size = math.max(1, #livingMembers(group))
    local counts = {
        food = size * 3, water = size * 3, medicine = math.max(1, size),
        construction = size * 6, ammunition = size * 4, tools = size,
    }
    local shortageMap = {
        food = "food", water = "water", medicine = "medicine",
        materials = "construction", ammunition = "ammunition", tools = "tools",
    }
    local shortage = shortageMap[group.shortageKind]
    if shortage then counts[shortage] = shortage == "tools" and 0 or math.max(0, size - 1) end
    return { counts = counts, thresholds = {}, level = "Unknown", shortage = shortage,
        lastAuditHour = nil, source = "seeded" }
end

local function ensureRelations(group, life)
    life.relationships = type(life.relationships) == "table" and life.relationships or {}
    local members = livingMembers(group)
    for left = 1, #members do
        for right = left + 1, #members do
            local key = memberPairKey(members[left].key, members[right].key)
            if type(life.relationships[key]) ~= "table" then
                life.relationships[key] = relationFor(group, members[left], members[right])
            end
        end
    end
end

function Life.initialize(group)
    if type(group) ~= "table" then return nil, "faction_unavailable" end
    local life = type(group.life) == "table" and group.life or {}
    group.life = life
    life.schema = LIFE_SCHEMA
    life.personality = type(life.personality) == "table" and life.personality
        or personalityFor(group)
    if not personalityDefinitions[life.personality.primary]
        or not personalityDefinitions[life.personality.secondary] then
        life.personality = personalityFor(group)
    end
    life.personality.values = type(life.personality.values) == "table"
        and life.personality.values or personalityFor(group).values
    ensureRelations(group, life)
    life.resources = type(life.resources) == "table" and life.resources
        or initialResources(group)
    life.resources.counts = type(life.resources.counts) == "table"
        and life.resources.counts or initialResources(group).counts
    life.resources.thresholds = type(life.resources.thresholds) == "table"
        and life.resources.thresholds or {}
    life.routines = type(life.routines) == "table" and life.routines or {}
    life.representative = type(life.representative) == "table" and life.representative
        or { state = "inside", memberKey = nil, requested = false }
    life.crisis = type(life.crisis) == "table" and life.crisis
        or { active = nil, history = {}, nextEligibleHour = worldHour() + 24,
            nextCheckHour = worldHour() + 6 }
    life.crisis.history = type(life.crisis.history) == "table" and life.crisis.history or {}
    life.rumours = type(life.rumours) == "table" and life.rumours or {}
    if SC.FactionRumours then SC.FactionRumours.initialize(life) end
    life.events = type(life.events) == "table" and life.events or {}
    if type(life.mourning) == "table" then
        life.mourning.subjectKey = tostring(life.mourning.subjectKey or "")
        life.mourning.subjectName = tostring(life.mourning.subjectName or "Survivor")
        life.mourning.startedHour = math.max(0, tonumber(life.mourning.startedHour) or 0)
        life.mourning.untilHour = math.max(life.mourning.startedHour,
            tonumber(life.mourning.untilHour) or life.mourning.startedHour)
    else
        life.mourning = nil
    end
    return life
end

local function resourceThresholds(group)
    local alive = math.max(1, #livingMembers(group))
    local jobs = 0
    for _, job in ipairs(group.jobs or {}) do
        if job.status ~= "completed" and job.status ~= "cancelled" then jobs = jobs + 1 end
    end
    return {
        food = alive * 2, water = alive * 2, medicine = math.max(1, math.ceil(alive / 2)),
        construction = math.max(1, jobs * 2), ammunition = alive * 2,
        tools = math.min(2, alive),
    }
end

local function resourceLevel(count, threshold)
    if threshold <= 0 then return "Stable", 1 end
    local ratio = count / threshold
    if ratio < 0.35 then return "Critical", ratio end
    if ratio < 0.9 then return "Low", ratio end
    if ratio < 2 then return "Stable", ratio end
    return "Well supplied", ratio
end

local function categoryForItem(item)
    if SC.Logistics and type(SC.Logistics.itemCategory) == "function" then
        local ok, category = pcall(SC.Logistics.itemCategory, item)
        if ok and type(category) == "string" then return category end
    end
    local itemType = string.lower(U().itemType(item))
    local category, categoryOk = U().call(item, "getCategory")
    category = categoryOk and string.lower(tostring(category or "")) or ""
    if category == "food" then return "food" end
    if string.find(itemType, "water", 1, true) then return "water" end
    if string.find(itemType, "bandage", 1, true) or string.find(itemType, "pill", 1, true) then
        return "medicine"
    end
    if string.find(itemType, "plank", 1, true) or string.find(itemType, "nail", 1, true) then
        return "construction"
    end
    if string.find(itemType, "bullet", 1, true) or string.find(itemType, "ammo", 1, true) then
        return "ammunition"
    end
    if string.find(itemType, "hammer", 1, true) or string.find(itemType, "saw", 1, true) then
        return "tools"
    end
    return nil
end

local function countResourceItems(container, counts, state, depth)
    if container == nil or state.remaining <= 0 or depth > 3 then return end
    for _, item in ipairs(U().inventoryItems(container, math.min(384, state.remaining))) do
        if state.remaining <= 0 then break end
        state.remaining = state.remaining - 1
        local category = categoryForItem(item)
        if counts[category] ~= nil then counts[category] = counts[category] + 1 end
        local nested, nestedOk = U().call(item, "getInventory")
        if nestedOk and nested ~= nil and nested ~= container then
            countResourceItems(nested, counts, state, depth + 1)
        end
    end
end

function Life.auditResources(group, force, remainingBudget)
    local life = Life.initialize(group)
    if not life then return false, "faction_unavailable" end
    local hour = worldHour()
    local interval = U().config("factionResourceAuditHours")
    if force ~= true and life.resources.lastAuditHour
        and hour - life.resources.lastAuditHour < interval then
        return true, life.resources
    end
    local alive = #livingMembers(group)
    if alive == 0 then resourceAudits[group] = nil return false, "household_destroyed" end
    if activeActorCount(group) < alive then
        resourceAudits[group] = nil
        return false, "household_not_fully_loaded"
    end
    local members = livingMembers(group)
    local signature = {}
    for _, member in ipairs(members) do signature[#signature + 1] = tostring(member.key) .. ":" .. tostring(member.actorId) end
    signature = table.concat(signature, "|")
    local stash = SC.HouseholdStash and SC.HouseholdStash.container(group)
    local audit = resourceAudits[group]
    if force == true and type(remainingBudget) ~= "function"
        or not audit or audit.life ~= life or audit.signature ~= signature or audit.stash ~= stash then
        audit = { life = life, signature = signature, memberIndex = 1, stash = stash,
            counts = { food = 0, water = 0, medicine = 0, construction = 0, ammunition = 0, tools = 0 } }
        resourceAudits[group] = audit
    end
    while audit.memberIndex <= #members + (stash and 1 or 0) do
        if not budgetAvailable(remainingBudget) then countPhase("faction_resources_yield") return false, "faction_resources_pending", true end
        if not audit.stack then
            local record = recordForMember(members[audit.memberIndex])
            local root = record and U().inventory(record.actor)
                or (audit.memberIndex > #members and stash or nil)
            audit.stack, audit.seen, audit.remaining = {}, {}, 512
            if root then
                audit.stack[1], audit.seen[root] = { container = root, depth = 0, index = 0 }, true
            end
        end
        while #audit.stack > 0 and audit.remaining > 0 do
            if not budgetAvailable(remainingBudget) then countPhase("faction_resources_yield") return false, "faction_resources_pending", true end
            local node = audit.stack[#audit.stack]
            if node.limit == nil then
                local items, read = U().call(node.container, "getItems")
                if not read then items = type(node.container) == "table" and (node.container.items or node.container) end
                local length = type(items) == "table" and #items
                    or SC.NativeList and select(1, SC.NativeList.size(items)) or 0
                node.items, node.limit = items, math.min(384, tonumber(length) or 0)
            end
            local items = node.items
            if node.index >= node.limit then
                table.remove(audit.stack)
            else
                local item = type(items) == "table" and items[node.index + 1]
                    or SC.NativeList and select(1, SC.NativeList.get(items, node.index))
                node.index, audit.remaining = node.index + 1, audit.remaining - 1
                countPhase("faction_resources_item")
                if item then
                    local category = categoryForItem(item)
                    if audit.counts[category] ~= nil then audit.counts[category] = audit.counts[category] + 1 end
                    local nested, nestedOk = U().call(item, "getInventory")
                    if nestedOk and nested and not audit.seen[nested] and node.depth < 3 then
                        audit.seen[nested] = true
                        audit.stack[#audit.stack + 1] = { container = nested, depth = node.depth + 1, index = 0 }
                    end
                end
            end
        end
        audit.memberIndex, audit.stack = audit.memberIndex + 1, nil
    end
    if not budgetAvailable(remainingBudget) then countPhase("faction_resources_yield") return false, "faction_resources_pending", true end
    local counts = audit.counts
    local thresholds, worstKind, worstRatio, worstLevel = resourceThresholds(group), nil, math.huge, "Stable"
    local levels = {}
    for _, kind in ipairs(resourceKinds) do
        local threshold = thresholds[kind]
        local level, ratio = resourceLevel(counts[kind] or 0, threshold)
        levels[kind] = level
        if ratio < worstRatio then worstKind, worstRatio, worstLevel = kind, ratio, level end
    end
    -- Extortion names what the bandits take as the shortage, but only while
    -- nothing real is worse. The levels stay as counted: a supply crisis
    -- recovers on them, and a real shortage must keep its own name.
    local pressure = SC.FactionExtortion and SC.FactionExtortion.resourcePressure(group)
    if pressure and worstLevel ~= "Low" and worstLevel ~= "Critical" then
        worstKind = pressure
    end
    local prior = life.resources.level
    life.resources = {
        counts = counts, thresholds = thresholds, levels = levels,
        level = worstLevel, shortage = worstKind, lastAuditHour = hour,
        source = stash and "inventory_and_stash" or "inventory",
    }
    if prior ~= nil and prior ~= "Unknown" and prior ~= worstLevel then
        boundedAppend(life.events, {
            hour = hour, kind = "resource_level_changed", from = prior, to = worstLevel,
            shortage = worstKind,
        }, 128)
    end
    resourceAudits[group] = nil
    countPhase("faction_resources_complete")
    return true, life.resources
end

local function isLaidUp(group, member)
    local illness = group.life and group.life.crisis and group.life.crisis.active
    return illness ~= nil and illness.kind == "illness" and illness.state == "laid_up"
        and member ~= nil and illness.target == member.key
end

local function watchMemberKey(group, hour)
    local members = {}
    for _, member in ipairs(livingMembers(group)) do
        if not member.householdLeaving and not isLaidUp(group, member) then
            members[#members + 1] = member
        end
    end
    if #members == 0 then return nil end
    local day = math.floor(hour / 24)
    return members[(day % #members) + 1].key
end

local function routineTarget(group, memberIndex, phase, block)
    local interior = group.house and group.house.interior or {}
    if #interior == 0 then return group.house and group.house.anchor or nil end
    local cursor = ((math.max(1, memberIndex) - 1 + stringHash(phase .. ":" .. tostring(block)))
        % #interior) + 1
    local position = interior[cursor]
    return { x = position.x, y = position.y, z = position.z or 0 }
end

local function routineFor(group, member, memberIndex, hour)
    local tod, block = timeOfDay(), math.floor(hour * 2) / 2
    local watchKey = watchMemberKey(group, hour)
    local primary = group.life.personality.primary
    local phase
    local mourning = type(group.life.mourning) == "table" and group.life.mourning or nil
    local griefBlock = mourning and hour < (tonumber(mourning.untilHour) or 0)
        and (hour - (tonumber(mourning.startedHour) or hour) < 6
            or (math.floor(hour * 2) + stringHash(member.key .. ":mourning")) % 8 == 0)
    if isLaidUp(group, member) then phase = "laid_up"
    elseif griefBlock and member.key ~= watchKey then phase = "mourning"
    elseif tod < 5.5 then phase = member.key == watchKey and "watch" or "sleep"
    elseif tod < 8.5 then phase = member.role == "watch" and "watch" or "meal"
    elseif tod < 17 then
        if member.role == "watch"
            or (primary == "Paranoid" or primary == "Militarized") and member.key == watchKey then
            phase = "watch"
        elseif member.role == "builder" then phase = "maintenance"
        elseif primary == "Desperate" then phase = "inventory_check"
        else phase = "organize" end
    elseif tod < 20 then phase = member.role == "watch" and "watch" or "socialize"
    elseif tod < 23 then
        phase = member.key == watchKey and "watch"
            or member.role == "builder" and "maintenance" or "read"
    else phase = member.key == watchKey and "watch" or "sleep" end
    return {
        phase = phase, block = block, sinceHour = hour,
        target = routineTarget(group, memberIndex, phase, block),
    }
end

local function updateRoutines(group, hour)
    local life = group.life
    local block = math.floor(timeOfDay() * 2) / 2
    if life.lastRoutineBlock == block and life.lastRoutineDay == math.floor(hour / 24) then return end
    life.lastRoutineBlock, life.lastRoutineDay = block, math.floor(hour / 24)
    for index, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            local nextRoutine = routineFor(group, member, index, hour)
            local prior = life.routines[member.key]
            if not prior or prior.phase ~= nextRoutine.phase then
                boundedAppend(life.events, {
                    hour = hour, kind = "routine_changed", member = member.key,
                    from = prior and prior.phase or nil, to = nextRoutine.phase,
                }, 128)
            end
            life.routines[member.key] = nextRoutine
        end
    end
end

local function relationForCrisis(group)
    local selected
    for _, relation in pairs(group.life.relationships or {}) do
        if not selected or (tonumber(relation.tension) or 0) > (tonumber(selected.tension) or 0) then
            selected = relation
        end
    end
    return selected
end

local function resolveCrisis(group, outcome)
    local crisisState = group.life.crisis
    local active = crisisState.active
    if not active then return false, "no_active_crisis" end
    active.resolvedHour, active.outcome = worldHour(), outcome or "resolved"
    boundedAppend(crisisState.history, shallowCopy(active), 32)
    boundedAppend(group.life.events, {
        hour = worldHour(), kind = "crisis_resolved", crisis = active.kind,
        outcome = active.outcome,
    }, 128)
    crisisState.active = nil
    group.life.lastRoutineBlock = nil
    crisisState.nextEligibleHour = worldHour()
        + (U().config("factionCrisisCooldownHours"))
    return true, active.outcome
end

function Life.resolveCrisis(groupOrId, outcome, expectedKind)
    local group = type(groupOrId) == "table" and groupOrId
        or SC.Factions and SC.Factions.group(groupOrId) or nil
    if not group then return false, "faction_unavailable" end
    local life = Life.initialize(group)
    local active = life.crisis and life.crisis.active or nil
    if not active then return false, "no_active_crisis" end
    if expectedKind and active.kind ~= expectedKind then
        return false, "different_crisis_active"
    end
    return resolveCrisis(group, outcome)
end

local function triggerCrisis(group, kind, forced)
    local life = Life.initialize(group)
    if life.crisis.active then return false, "crisis_already_active" end
    if not crisisKinds[kind] then return false, "invalid_crisis" end
    local hour, members = worldHour(), livingMembers(group)
    if forced ~= true and hour < (tonumber(life.crisis.nextEligibleHour) or 0) then
        return false, "crisis_cooldown"
    end
    local active = { kind = kind, state = "active", startedHour = hour, stage = 1 }
    if kind == "supply_collapse" then
        active.resource = life.resources.shortage or group.shortageKind or "food"
        if SC.Factions and type(SC.Factions.setNeed) == "function" then
            local requestKind = active.resource == "construction" and "materials" or active.resource
            if requestKind == "tools" then requestKind = "tools" end
            pcall(SC.Factions.setNeed, group.id, requestKind, "supply_crisis")
        end
    elseif kind == "illness" then
        if #members == 0 then return false, "no_living_members" end
        active.target = members[(stringHash(group.id .. ":illness:" .. tostring(math.floor(hour)))
            % #members) + 1].key
        active.severity = 35 + (stringHash(active.target .. tostring(hour)) % 46)
    elseif kind == "internal_dispute" then
        local relation = relationForCrisis(group)
        if not relation then return false, "not_enough_members_for_dispute" end
        active.left, active.right = relation.left, relation.right
        relation.tension = clamp((tonumber(relation.tension) or 0) + 28, 0, 100)
        relation.lastChangeHour = hour
    end
    life.crisis.active = active
    boundedAppend(life.events, { hour = hour, kind = "crisis_started", crisis = kind }, 128)
    return true, kind
end

local function householdCamp(group)
    if group.standing ~= "Tolerated" and group.standing ~= "Trusted" then return nil end
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
    return base and base.core and base or nil
end

-- A candidate may be across town. The departure queue validates it as it streams in.
local function campArrival(group, base)
    local anchor = group.house.anchor
    local best, bestDistance, alternate, alternateDistance, unloaded, unloadedDistance
    local function consider(x, y, nx, ny)
        local destination = { x = x, y = y, z = 0 }
        if SC.BaseLife.isInside and SC.BaseLife.isInside(destination) then return end
        local distance = U().distance(anchor, destination)
        local square = U().gridSquare(x, y, 0)
        if not square then
            if not unloadedDistance or distance < unloadedDistance then
                unloaded, unloadedDistance = destination, distance
            end
            return
        end
        if bestDistance and distance >= bestDistance then return end
        if U().roomName(square) or not U().isSquareFree(square) then return end
        local inside = U().gridSquare(nx, ny, 0)
        if inside and U().edgeBlocked and U().edgeBlocked(square, inside) then
            -- Residents wait on the public side even when the camp is locked.
            if not alternateDistance or distance < alternateDistance then
                alternate, alternateDistance = destination, distance
            end
            return
        end
        best, bestDistance = destination, distance
    end
    local hasGroundArea = false
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" and (zone.z or 0) == 0 then hasGroundArea = true break end
    end
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" and ((zone.z or 0) == 0 or not hasGroundArea) then
            local x, y = math.floor(clamp(anchor.x, zone.x1, zone.x2)),
                math.floor(clamp(anchor.y, zone.y1, zone.y2))
            for _, offset in ipairs({ 0, -1, 1, -2, 2, -3, 3 }) do
                local row, column = y + offset, x + offset
                if row >= zone.y1 and row <= zone.y2 then
                    consider(zone.x1 - 1, row, zone.x1, row)
                    consider(zone.x2 + 1, row, zone.x2, row)
                end
                if column >= zone.x1 and column <= zone.x2 then
                    consider(column, zone.y1 - 1, column, zone.y1)
                    consider(column, zone.y2 + 1, column, zone.y2)
                end
            end
        end
    end
    return best or alternate or unloaded
end

local function beginAbandonment(group, destination, outcome)
    local depart = SC.Factions and SC.Factions.beginHouseholdDeparture
    if not depart then return false, "household_departure_unavailable" end
    local started, reason = depart(group, destination)
    if not started then return false, reason end
    if SC.FactionContracts and SC.FactionContracts.onHouseholdDeparture then
        SC.FactionContracts.onHouseholdDeparture(group)
    end
    return resolveCrisis(group, outcome)
end

local function updateCrisis(group, hour)
    local active = group.life.crisis.active
    if not active then return end
    local age = hour - (tonumber(active.startedHour) or hour)
    if active.kind == "supply_collapse" then
        if age >= 6 and group.life.resources.level ~= "Critical"
            and group.life.resources.level ~= "Low" then
            resolveCrisis(group, "supplies_recovered")
        elseif age >= 48 then
            if not householdCamp(group) then
                beginAbandonment(group, nil, "household_left")
            elseif active.state ~= "awaiting_shelter" then
                active.state, active.replyUntilHour = "awaiting_shelter", hour + SHELTER_REPLY_HOURS
            elseif hour >= active.replyUntilHour then
                beginAbandonment(group, nil, "shelter_offer_expired")
            end
        end
    elseif active.kind == "illness" then
        local target
        for _, member in ipairs(livingMembers(group)) do
            if member.key == active.target and not member.householdLeaving then target = member break end
        end
        if not target then resolveCrisis(group, "patient_unavailable") return end
        local levels = group.life.resources.levels
        local medicine = levels and levels.medicine
        if age >= 12 and medicine and medicine ~= "Critical" then
            resolveCrisis(group, "resident_recovered")
        elseif age >= ILLNESS_REST_DELAY_HOURS and (tonumber(active.severity) or 0) < 60 then
            resolveCrisis(group, "illness_stabilized")
        elseif age >= ILLNESS_REST_DELAY_HOURS then
            if active.state ~= "laid_up" then
                local days = 2 + stringHash(group.id .. ":rest:" .. active.target
                    .. ":" .. tostring(active.startedHour)) % 3
                active.state = "laid_up"
                active.laidUpUntilHour = active.startedHour + ILLNESS_REST_DELAY_HOURS + days * 24
                group.life.lastRoutineBlock = nil
                boundedAppend(group.life.events, {
                    hour = hour, kind = "resident_laid_up", member = target.key,
                }, 128)
            end
            if hour >= active.laidUpUntilHour and SC.Factions and SC.Factions.beginResidentDeparture
                and SC.Factions.beginResidentDeparture(group, target) == true then
                if SC.FactionContracts and SC.FactionContracts.onResidentDeparture then
                    SC.FactionContracts.onResidentDeparture(group, target.key)
                end
                resolveCrisis(group, "patient_left")
            end
        end
    elseif active.kind == "internal_dispute" and age >= 2 then
        local relation = group.life.relationships[memberPairKey(active.left, active.right)]
        local discipline = tonumber(group.life.personality.values.discipline) or 50
        if relation then
            relation.tension = clamp((tonumber(relation.tension) or 0) - (discipline >= 60 and 32 or 18), 0, 100)
            relation.affinity = clamp((tonumber(relation.affinity) or 0) - (discipline >= 60 and 3 or 9), -100, 100)
            relation.lastChangeHour = hour
        end
        resolveCrisis(group, discipline >= 60 and "argument_deescalated" or "resentment_lingers")
    end
end

local function maybeStartCrisis(group, hour)
    local crisisState = group.life.crisis
    if group.lifecycle == "departed" or crisisState.active
        or hour < (tonumber(crisisState.nextEligibleHour) or 0)
        or hour < (tonumber(crisisState.nextCheckHour) or 0) then return end
    local interval = U().config("factionCrisisCheckHours")
    crisisState.nextCheckHour = hour + interval
    local chance = U().config("factionCrisisChancePercent")
    local primary = group.life.personality.primary
    if primary == "Desperate" then chance = chance + 3
    elseif primary == "Resourceful" then chance = math.max(1, chance - 2)
    elseif primary == "Paranoid" then chance = chance + 1 end
    local check = math.floor(hour / math.max(1, interval))
    if stringHash(group.id .. ":crisis:" .. tostring(check)) % 100 >= chance then return end
    local kind
    if group.life.resources.level == "Critical" then kind = "supply_collapse"
    elseif relationForCrisis(group) and (relationForCrisis(group).tension or 0) >= 55 then
        kind = "internal_dispute"
    else kind = (stringHash(group.id .. ":kind:" .. tostring(check)) % 2 == 0)
        and "illness" or "internal_dispute" end
    triggerCrisis(group, kind, false)
end

local function representativeMember(group)
    local fallback, patient
    for _, member in ipairs(livingMembers(group)) do
        local record = recordForMember(member)
        if record and record.actor and not member.householdLeaving then
            if isLaidUp(group, member) then
                patient = patient or member
            else
                if member.role == "leader" then return member end
                fallback = fallback or member
            end
        end
    end
    -- A lone sick resident can still receive help from the bedside.
    return fallback or patient
end

local function territoryDistance(group, value)
    local bounds = group.house and group.house.bounds
    local x, y = U().position(value)
    if not bounds or x == nil then return math.huge end
    local dx = x < bounds.x1 and bounds.x1 - x or x > bounds.x2 and x - bounds.x2 or 0
    local dy = y < bounds.y1 and bounds.y1 - y or y > bounds.y2 and y - bounds.y2 or 0
    return math.sqrt(dx * dx + dy * dy)
end

local function playerInside(group, player)
    local bounds = group.house and group.house.bounds
    local x, y, z = U().position(player)
    return bounds and x ~= nil and z ~= nil and z >= 0 and z <= 2
        and x >= bounds.x1 and x <= bounds.x2 and y >= bounds.y1 and y <= bounds.y2
end

local function updateRepresentative(group, player)
    local state = group.life.representative
    local outer = U().config("factionRepresentativeApproachRadius")
    local distance = territoryDistance(group, player)
    local aiming, aimingOk = U().call(player, "isAiming")
    -- Even cautious households need a reachable person at the door. Personality
    -- changes what that person says and what access they grant; it must not make
    -- the entire social system inaccessible behind a closed exterior door.
    local canMeet = group.discovered == true and group.standing ~= "Hostile"
        and group.lifecycle ~= "hostile" and not playerInside(group, player)
        and not (aimingOk and aiming == true)
        and not (SC.AddonGroups and SC.AddonGroups.visitors and SC.AddonGroups.visitors(group) == "ignore")
    if canMeet and distance <= outer then
        local member = representativeMember(group)
        if isLaidUp(group, member) then member = nil end
        state.memberKey = member and member.key or nil
        state.requested, state.state = member ~= nil, member and "approaching" or "unavailable"
    elseif distance > outer + 12 or not canMeet then
        state.requested, state.state, state.memberKey = false, "inside", nil
        state.greetedVisit = nil
    end
end

function Life.pulseGroup(group, player, current, remainingBudget)
    local life = Life.initialize(group)
    if not life then return false, "faction_unavailable" end
    current = tonumber(current) or U().nowMs()
    local pulse = groupPulses[group]
    if not pulse and current < (tonumber(life.nextPulseAt) or 0) then
        if SC.FactionRumours and budgetAvailable(remainingBudget) then
            SC.FactionRumours.pulseGroup(group, player, nil, current)
        end
        return true, "life_pulse_throttled"
    end
    if not pulse or pulse.life ~= life then
        pulse = { life = life, phase = 1 }
        groupPulses[group] = pulse
    end
    while pulse.phase <= 5 do
        if not budgetAvailable(remainingBudget) then countPhase("faction_life_yield") return false, "faction_life_pending", true end
        if pulse.phase == 1 then
            local _, _, pending = Life.auditResources(group, false, remainingBudget)
            if pending then return false, "faction_resources_pending", true end
        elseif pulse.phase == 2 then updateCrisis(group, worldHour())
        elseif pulse.phase == 3 then updateRoutines(group, worldHour())
        elseif pulse.phase == 4 then updateRepresentative(group, player)
        else maybeStartCrisis(group, worldHour()) end
        countPhase("faction_life_phase_" .. pulse.phase)
        pulse.phase = pulse.phase + 1
    end
    groupPulses[group] = nil
    if group.lifecycle ~= "departed" and SC.FactionRumours and budgetAvailable(remainingBudget) then
        SC.FactionRumours.pulseGroup(group, player, nil, current)
    end
    life.nextPulseAt = current + (U().config("factionLifePulseIntervalMs"))
    return true, "faction_life_updated"
end

local function actorState(actor)
    local state = actorStates[actor]
    if not state then
        state = { nextActionAt = 0, nextSpeechAt = 0, nextPoseAt = 0, lastMode = nil }
        actorStates[actor] = state
    end
    return state
end

local function entryPosition(group)
    local primary, interior = group.house and group.house.primaryEntry,
        group.house and group.house.interior or {}
    if not primary then return group.house and group.house.anchor end

    -- Exterior openings are recorded from their interior square. Resolve the
    -- live door's opposite square first so the representative walks through the
    -- door and waits where a visitor can see and reach them even after it closes.
    local entrySquare = U().gridSquare(primary.x, primary.y, primary.z or 0)
    if entrySquare and SC.NativeList then
        local objects = select(1, U().call(entrySquare, "getObjects"))
        local object = objects and select(1,
            SC.NativeList.get(objects, tonumber(primary.objectIndex) or 0)) or nil
        local opposite, oppositeOk = U().call(object, "getOppositeSquare")
        if oppositeOk and opposite then
            local x, y, z = U().position(opposite)
            if x ~= nil and U().isSquareFree(opposite) then
                return { x = x, y = y, z = z or 0 }
            end
        end
    end

    -- The object can be unavailable for one streaming frame. A deterministic
    -- outside-boundary fallback keeps the meeting point on the visitor's side
    -- instead of silently reverting to the former unreachable interior tile.
    local bounds = group.house and group.house.bounds
    if bounds then
        local candidates = {}
        if primary.x <= bounds.x1 then
            candidates[#candidates + 1] = { x = primary.x - 1, y = primary.y, z = primary.z or 0 }
        end
        if primary.x >= bounds.x2 then
            candidates[#candidates + 1] = { x = primary.x + 1, y = primary.y, z = primary.z or 0 }
        end
        if primary.y <= bounds.y1 then
            candidates[#candidates + 1] = { x = primary.x, y = primary.y - 1, z = primary.z or 0 }
        end
        if primary.y >= bounds.y2 then
            candidates[#candidates + 1] = { x = primary.x, y = primary.y + 1, z = primary.z or 0 }
        end
        for _, candidate in ipairs(candidates) do
            local square = U().gridSquare(candidate.x, candidate.y, candidate.z)
            if square and U().isSquareFree(square) then return candidate end
        end
    end

    local best, bestDistance
    for _, position in ipairs(interior) do
        local distance = math.abs(position.x - primary.x) + math.abs(position.y - primary.y)
        if distance >= 1 and (not bestDistance or distance < bestDistance) then
            best, bestDistance = position, distance
        end
    end
    return best or group.house.anchor
end

Life._entryPositionForTests = entryPosition

local function approach(actor, target, action, mode, group, near)
    if target == nil then return false, "life_target_unavailable" end
    if U().distance(actor, target) <= (near or 1.15) then return true, "life_target_reached" end
    local x, y, z = U().position(target)
    if x == nil then return false, "life_target_unavailable" end
    local square = U().gridSquare(math.floor(x), math.floor(y), z or 0)
    if not square or not U().isSquareFree(square) or not SC.Navigation then
        return false, "life_target_blocked"
    end
    local intent = {
        action = action, targetSquare = square, arrivalDistance = near and 0.35 or nil,
    }
    if SC.FactionBehavior and type(SC.FactionBehavior.navigationIntent) == "function" then
        intent = SC.FactionBehavior.navigationIntent(group, intent)
    end
    return SC.Navigation.request(actor, square, mode or "walk", intent)
end

local function visual(actor, action, state, cooldown, seated)
    if SC.NativeActions and type(SC.NativeActions.visualStatus) == "function" then
        local status = SC.NativeActions.visualStatus(actor)
        if status == "active" then return true, "life_visual_active" end
        if status == "completed" and type(SC.NativeActions.clearVisual) == "function" then
            SC.NativeActions.clearVisual(actor)
        end
    end
    local current = U().nowMs()
    if current < (tonumber(state.nextActionAt) or 0) then
        if not seated then U().stop(actor) end
        return true, "life_activity_idle"
    end
    state.nextActionAt = current + (cooldown or 14000)
    return U().move(actor, "walk", { action = action, seated = seated })
end

local function sayOnce(actor, state, topic, fallback, arguments, cooldown)
    local current = U().nowMs()
    if current < (tonumber(state.nextSpeechAt) or 0) then return false end
    state.nextSpeechAt = current + (cooldown or 18000)
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        local spoken = SC.Dialogue.say(actor, topic, nil, arguments, { fallback = fallback })
        return spoken == true
    end
    return U().say(actor, fallback)
end

local function conversationPose(actor, state, target, emote, cooldown)
    local current = U().nowMs()
    if current < (tonumber(state.nextPoseAt) or 0) then
        U().stop(actor)
        return true, "life_pose_held"
    end
    state.nextPoseAt = current + (cooldown or 9000)
    return U().move(actor, "walk", {
        action = "conversation_pose", target = target, targetPosition = target,
        emote = emote,
    })
end

local RESOURCE_LABELS = {
    food = "food",
    water = "clean water",
    medicine = "medical supplies",
    construction = "building supplies",
    ammunition = "ammunition",
    tools = "tools",
}

local function resourceLabel(resource)
    if type(resource) ~= "string" then return "supplies" end
    return RESOURCE_LABELS[resource] or "supplies"
end
Life._resourceLabelForTests = resourceLabel

-- A visit to a household entry, not a timer. Greeting used a 22-second speech
-- throttle, which is a minimum spacing guard and was never permission to say
-- hello again: a visitor standing at the entry was greeted afresh every 22
-- seconds, so "hello" never counted as a completed social act. These records
-- are runtime-only -- nothing here is persisted, and nothing depends on weak
-- tables for correctness.
local entryVisits = {}
local ENTRY_VISIT_LIMIT = 64
local ENTRY_VISIT_IDLE_MS = 900000

-- What an announcement is *about*. The same crisis polled again is not a new
-- event because its Lua table was rebuilt, so the signature is its kind and the
-- resource it names, and nothing else. A crisis that resolves and later returns
-- produces a different signature only if its subject changed; reappearance is
-- handled by clearing the mark when the crisis goes away.
local function crisisSignature(group)
    local active = type(group) == "table" and type(group.life) == "table"
        and type(group.life.crisis) == "table" and group.life.crisis.active or nil
    if type(active) ~= "table" or active.kind == nil then return nil end
    if active.kind == "supply_collapse" then
        if active.state == "awaiting_shelter" then return "shelter_request" end
        return "supply_collapse:" .. tostring(active.resource or "supplies")
    end
    return tostring(active.kind)
end

local function pruneEntryVisits(activeKey, now)
    local count, oldestKey, oldestAt = 0, nil, math.huge
    for key, visit in pairs(entryVisits) do
        count = count + 1
        if key ~= activeKey and now - (tonumber(visit.seenAt) or 0) > ENTRY_VISIT_IDLE_MS then
            entryVisits[key] = nil
            count = count - 1
        elseif key ~= activeKey and (tonumber(visit.seenAt) or 0) < oldestAt then
            oldestKey, oldestAt = key, tonumber(visit.seenAt) or 0
        end
    end
    -- The visit in progress is never evicted to make room for another one.
    if count > ENTRY_VISIT_LIMIT and oldestKey ~= nil then entryVisits[oldestKey] = nil end
end

-- The visit in progress, or a new one. A replacement character gets a new
-- identity from idOf and therefore a new visit; a representative swapped out
-- mid-visit shares the household's existing one, so the house does not say
-- hello twice.
local function entryVisitFor(group, player, now)
    local groupId = type(group) == "table" and tostring(group.id or "group") or "group"
    local playerId = tostring(U().idOf(player) or "player")
    local key = groupId .. "|" .. playerId
    local visit = entryVisits[key]
    if visit == nil then
        visit = { key = key, greeted = false, announced = nil,
            standing = nil, seenAt = now, awaySince = nil }
        entryVisits[key] = visit
    end
    visit.seenAt = now
    pruneEntryVisits(key, now)
    return visit
end
Life._entryVisitForTests = entryVisitFor
Life._crisisSignatureForTests = crisisSignature

-- What this household should say to this visitor right now, if anything, and
-- the bookkeeping that follows a line that was actually delivered. The caller
-- supplies `speak`, so the emission owner is unchanged.
local function announceAtEntry(group, player, now, snapshot, speak)
    local visit = entryVisitFor(group, player, now)
    local signature = crisisSignature(group)
    -- A crisis that has gone away releases its mark, so a genuinely new
    -- activation later can be announced once more.
    if signature == nil then visit.announced = nil end

    local topic, line, arguments
    if signature ~= nil and visit.announced ~= signature then
        local active = group.life.crisis.active
        if active.kind == "supply_collapse" then
            if active.state == "awaiting_shelter" then
                topic, line = "faction.life.shelter_request",
                    "We're leaving this house. Is there room at your camp?"
            else
                topic, line, arguments = "faction.life.supply_crisis",
                    "We are running out of %1.", { resourceLabel(active.resource) }
            end
        elseif active.kind == "illness" then
            topic, line = "faction.life.illness",
                "Someone inside is sick. Keep your distance."
        end
    elseif signature == nil
        and (visit.greeted ~= true or visit.standing ~= group.standing) then
        local open = SC.AddonGroups and SC.AddonGroups.visitors and SC.AddonGroups.visitors(group) == "welcome"
        topic = "faction.life.greeting." .. (open and "Welcome" or tostring(group.standing or "Wary"))
        line = open and "Come in. The door's open."
            or group.standing == "Trusted" and "Good to see a familiar face."
            or group.standing == "Tolerated" and "We can talk here. Do not enter the house."
            or "State your business from there."
    end
    if topic == nil then return false, "entry_conversation_complete" end
    -- Optional speech only. A fresh threat owning the actor is a reason to stay
    -- quiet, never a reason to change what the household does; the warning and
    -- dispute paths keep their own scheduling.
    if type(snapshot) == "table" and (tonumber(snapshot.immediateCount) or 0) > 0 then
        return false, "entry_speech_unsafe"
    end
    if speak(topic, line, arguments) ~= true then return false, "entry_speech_declined" end
    -- Marked only once the speech path actually spoke. The state above is
    -- re-read on every pass, so an announcement held back by the throttle can
    -- never describe a crisis that has since resolved.
    visit.greeted, visit.standing = true, group.standing
    if signature ~= nil then visit.announced = signature end
    return true, topic
end
Life._announceAtEntryForTests = announceAtEntry

local function updateRepresentativeActor(actor, player, group, state, intent)
    local reached, reason = approach(actor, entryPosition(group),
        "faction_representative_approach", "walk", group)
    if not reached or reason ~= "life_target_reached" then return reached, reason end
    group.life.representative.state = "at_entry"
    U().stop(actor)
    announceAtEntry(group, player, U().nowMs(),
        type(intent) == "table" and intent.snapshot or nil,
        function(topic, line, arguments)
            return sayOnce(actor, state, topic, line, arguments, 22000)
        end)
    return conversationPose(actor, state, player,
        group.standing == "Wary" and "undecided" or "yes", 12000)
end

local function updateDispute(actor, group, member, active, state)
    local otherKey = member.key == active.left and active.right or active.left
    local other
    for _, candidate in ipairs(group.members or {}) do
        if candidate.key == otherKey then other = recordForMember(candidate) break end
    end
    if not other or not other.actor then return visual(actor, "repair", state, 10000) end
    if U().distance(actor, other.actor) > 2.4 then
        return approach(actor, U().squareOf(other.actor),
            "faction_dispute_approach", "walk", group)
    end
    U().stop(actor)
    sayOnce(actor, state, "faction.life.dispute",
        "We cannot keep wasting supplies like this.", nil, 9000)
    return conversationPose(actor, state, other.actor, "shrug", 7000)
end

-- Real time at one spot before moving on, and the rooms people like for it.
local SPOT_TRIES = 16
local SPOTS = {
    sleep = { stay = 600000, seat = true, rooms = { bedroom = true, livingroom = true } },
    meal = { stay = 75000, seat = true, rooms = { kitchen = true, diningroom = true, livingroom = true } },
    read = { stay = 100000, seat = true, rooms = { livingroom = true, bedroom = true } },
    mourning = { stay = 120000, seat = true, rooms = { bedroom = true, livingroom = true } },
    socialize = { stay = 60000, seat = true, together = true },
    maintenance = { stay = 45000, working = true },
    organize = { stay = 45000, working = true },
    inventory_check = { stay = 40000, working = true, rooms = { kitchen = true, storage = true, closet = true } },
}
local DEFAULT_SPOT = { stay = 45000 }

local function roll(limit)
    return type(ZombRand) == "function" and math.floor(tonumber(ZombRand(limit)) or 0) or 0
end

-- The part of the house someone can walk to without going outside. A house can
-- hold a flat with its own street door, or a room that is locked.
local REACH_SLICE, REACH_LIMIT, REACH_MS = 60, 900, 180000
local WALK_LIMIT_MS = 45000

local function indoors(square, building)
    return square ~= nil and select(1, U().call(square, "getRoom")) ~= nil
        and select(1, U().call(square, "getBuilding")) == building
end

local function passable(actor, from, to)
    if not U().edgeBlocked(from, to) then return true end
    if select(1, U().call(from, "isDoorTo", to)) ~= true then return false end
    local door = SC.Topology.barrierBetween(from, to)
    return door ~= nil and not SC.Topology.objectBarricaded(door)
        and (not SC.Topology.objectLocked(door) or SC.Topology.doorOpensFromInside(actor, door, from))
end

local function reachStart(actor, group)
    local house = group.house or {}
    local here = U().squareOf(actor)
    -- The front door can be recorded on its outside tile, so start from inside.
    local home = U().loadedSquare(house.anchor)
    local building = home and select(1, U().call(home, "getBuilding"))
    if building == nil then return nil end
    return indoors(here, building) and here or home, building
end

-- A few tiles each time it is asked. Returns the finished list, or nil while
-- it is still looking.
local function homeReach(actor, group, state)
    local reach, now = state.reach, U().nowMs()
    if reach and reach.done and now < reach.untilMs then return reach.tiles end
    if not reach or reach.done then
        local start, building = reachStart(actor, group)
        if not start or not SC.Topology then return {} end
        reach = { tiles = { start }, seen = { [start] = true }, head = 1, building = building, chairs = {} }
        state.reach = reach
    end
    local function add(square)
        if square and not reach.seen[square] and #reach.tiles < REACH_LIMIT
            and indoors(square, reach.building) and not SC.Topology.squareHasStairs(square) then
            reach.seen[square] = true
            reach.tiles[#reach.tiles + 1] = square
            if SC.Downtime and SC.Downtime.hasChair and SC.Downtime.hasChair(square) then
                reach.chairs[#reach.chairs + 1] = square
            end
        end
    end
    local function flight(x, y, z, dx, dy)
        for step = 1, 3 do
            local stair = U().gridSquare(x + dx * step, y + dy * step, z)
            if not stair or not SC.Topology.squareHasStairs(stair) then return false end
        end
        return true
    end
    for _ = 1, REACH_SLICE do
        local square = reach.tiles[reach.head]
        if not square then
            reach.done, reach.untilMs = true, now + REACH_MS
            return reach.tiles
        end
        reach.head = reach.head + 1
        local x, y, z = U().position(square)
        for _, side in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local dx, dy = side[1], side[2]
            local beside = U().gridSquare(x + dx, y + dy, z)
            if beside and not reach.seen[beside] and passable(actor, square, beside) then
                if SC.Topology.squareHasStairs(beside) then
                    -- Up: three treads and then the landing.
                    if flight(x, y, z, dx, dy) then add(U().gridSquare(x + 4 * dx, y + 4 * dy, z + 1)) end
                else
                    add(beside)
                end
            end
            -- Down: the same three treads, one floor lower, from their landing.
            local tread = U().gridSquare(x + dx, y + dy, z - 1)
            if tread and SC.Topology.squareHasStairs(tread) and flight(x, y, z - 1, dx, dy) then
                add(U().gridSquare(x + 4 * dx, y + 4 * dy, z - 1))
            end
        end
    end
    return nil
end

-- Can this resident get to a square without leaving the house?
-- nil while that is still being looked up.
function Life.canReach(actor, group, square)
    local state = actorState(actor)
    local tiles = homeReach(actor, group, state)
    if tiles == nil then return nil end
    if #tiles == 0 then return true end
    return square ~= nil and state.reach.seen[square] == true
end

-- The best of a few free tiles in their part of the house for a guard's round,
-- a window if there is one, and where to look from it.
function Life.patrolSquare(actor, group)
    local tiles = homeReach(actor, group, actorState(actor))
    local best, bestScore, bestFace
    for _ = 1, tiles and #tiles > 0 and 6 or 0 do
        local square = tiles[roll(#tiles) + 1]
        if U().isSquareFree(square) then
            local score, face = SC.Idle.place(square)
            if best == nil or score > bestScore then best, bestScore, bestFace = square, score, face end
        end
    end
    return best, bestFace
end

-- Where everyone else in the house is, or is going.
local function othersAtHome(group, member)
    local others = {}
    for _, candidate in ipairs(livingMembers(group)) do
        local record = candidate.key ~= member.key and recordForMember(candidate) or nil
        if record and record.actor then
            local their = actorStates[record.actor]
            others[#others + 1] = their and their.spot and their.spot.position or record.actor
        end
    end
    return others
end

-- A free chair in their part of the house that nobody else is heading for.
local function chooseChair(actor, group, member, state)
    local chairs = state.reach and state.reach.chairs or {}
    if #chairs == 0 then return nil end
    local taken = {}
    for _, candidate in ipairs(livingMembers(group)) do
        local record = candidate.key ~= member.key and recordForMember(candidate) or nil
        local their = record and record.actor and actorStates[record.actor]
        if their and their.spot and their.spot.seat then taken[their.spot.seat] = true end
    end
    local first = roll(#chairs)
    for offset = 0, math.min(#chairs, SPOT_TRIES) - 1 do
        local square = chairs[(first + offset) % #chairs + 1]
        local seat, from = SC.Downtime.freeChair(actor, square, taken)
        local x, y, z = U().position(from)
        if seat and x ~= nil then
            return { position = { x = math.floor(x), y = math.floor(y), z = z or 0 }, seat = seat,
                room = select(1, U().call(square, "getRoom")) }
        end
    end
end

-- Somewhere in the house for this part of the day: away from the others, or
-- near one of them for a chat, and preferably in another room than last time.
local function chooseSpot(actor, group, member, routine, state, tiles)
    local rule = SPOTS[routine.phase] or DEFAULT_SPOT
    local others = othersAtHome(group, member)
    local prior, best, bestScore = state.spot, nil, nil
    if rule.seat then best = chooseChair(actor, group, member, state) end
    for _ = 1, best and 0 or math.min(SPOT_TRIES, #tiles) do
        local square = tiles[roll(#tiles) + 1]
        if U().isSquareFree(square) then
            local nearest = 7
            for _, other in ipairs(others) do
                if U().sameFloor(square, other) then nearest = math.min(nearest, U().distance(square, other)) end
            end
            local room = select(1, U().call(square, "getRoom"))
            local name = room and select(1, U().call(room, "getName"))
            local quality, face = SC.Idle.place(square, rule.working)
            local score = quality + nearest
            if rule.together and #others > 0 then score = quality - math.abs(nearest - 2) end
            -- Nobody eats, reads or sleeps in the bathroom if there is another room.
            if name and string.find(string.lower(tostring(name)), "bath", 1, true) then score = score - 20 end
            if rule.rooms and name and rule.rooms[string.lower(tostring(name))] then score = score + 5 end
            if prior and prior.room ~= room then score = score + 3 end
            if nearest >= 1.4 and (bestScore == nil or score > bestScore) then
                local x, y, z = U().position(square)
                -- The tile itself, not the one beside it: a step further is a doorway.
                best = { position = { x = math.floor(x) + 0.5, y = math.floor(y) + 0.5, z = z or 0 },
                    near = 0.45, room = room, face = face }
                bestScore = score
            end
        end
    end
    -- Nowhere better: stay here, never set out for a place out of reach.
    if not best then
        local x, y, z = U().position(actor)
        local outside = select(1, U().call(U().squareOf(actor), "getRoom")) == nil
        best = outside and routine.target and { position = routine.target } or { position = { x = math.floor(x), y = math.floor(y), z = z or 0 } }
    end
    best.phase = routine.phase
    state.nextActionAt = 0
    best.sinceMs = U().nowMs()
    best.untilMs = best.sinceMs + rule.stay + roll(math.floor(rule.stay / 2))
    return best
end

-- Sitting on the spot's chair: true while seated or on the way down.
local function takeSeat(actor, spot)
    local native = SC.NativeActions
    if not spot.seat or not native or not native.furnitureStatus then return false end
    local status = native.furnitureStatus(actor)
    if spot.seatTaken then
        if status == "entered" then return true, "seated" end
        if status == "entering" then return true, "life_taking_seat" end
        -- Up for a moment, for a bathroom break or a noise: sit down again.
        spot.seatTaken, spot.seatTries = nil, (spot.seatTries or 0) + 1
        if spot.seatTries >= 3 then spot.seat = nil end
        return true, "life_back_to_seat"
    end
    local taken, reason = U().move(actor, "walk", { action = "sit", object = spot.seat })
    if taken then spot.seatTaken = true return true, "life_taking_seat" end
    if type(reason) == "string" and reason:find("standing_from_", 1, true) then return true, reason end
    spot.seat = nil
    return false
end

local function updateRoutine(actor, group, member, routine, state)
    if not routine then return false, "routine_unavailable" end
    if routine.phase == "watch" then
        state.spot = nil
        return false, "delegate_guard"
    end
    local spot = state.spot
    if not spot or spot.phase ~= routine.phase or U().nowMs() >= spot.untilMs then
        local tiles = homeReach(actor, group, state)
        if tiles == nil then
            U().stop(actor)
            return true, "life_looking_around"
        end
        spot = chooseSpot(actor, group, member, routine, state, tiles)
        state.spot = spot
    end
    if not spot.seatTaken then
        local reached, reason = approach(actor, spot.position,
            "faction_routine_" .. routine.phase, "walk", group, spot.near)
        if not reached then
            -- No way there: try another place soon, not every tick.
            spot.untilMs = math.min(spot.untilMs, U().nowMs() + 4000)
            return reached, reason
        end
        if reason ~= "life_target_reached" and reason ~= "arrived" then
            if U().nowMs() - spot.sinceMs > WALK_LIMIT_MS then state.spot, state.reach = nil, nil end
            return reached, reason
        end
        U().stop(actor)
    end
    local seated, seatReason = takeSeat(actor, spot)
    if seated and seatReason ~= "seated" then return true, seatReason end
    if seated then
        if routine.phase == "meal" then
            return visual(actor, "ambient_eat", state, 16000, true)
        elseif routine.phase == "read" then
            return visual(actor, "read", state, 20000, true)
        end
        return true, "life_resting_seated"
    end
    -- Turn once on arrival: to the room, the view or the work.
    if spot.face then
        local face = spot.face
        spot.face = nil
        if U().move(actor, "walk", { action = "face_alert", stableFacing = true, targetPosition = face }) then
            return true, "life_facing"
        end
    end
    if routine.phase == "sleep" then return visual(actor, "sit_ground", state, 22000)
    elseif routine.phase == "meal" then return visual(actor, "ambient_eat", state, 16000)
    elseif routine.phase == "read" then return visual(actor, "read", state, 20000)
    elseif routine.phase == "mourning" then return visual(actor, "sit_ground", state, 18000)
    elseif routine.phase == "maintenance" then return visual(actor, "repair", state, 18000)
    elseif routine.phase == "inventory_check" then return visual(actor, "loot_container", state, 14000)
    elseif routine.phase == "organize" then return visual(actor, "craft_supply", state, 18000)
    elseif routine.phase == "socialize" then
        local target
        for _, candidate in ipairs(livingMembers(group)) do
            if candidate.key ~= member.key then
                local record = recordForMember(candidate)
                if record and record.actor then target = record.actor break end
            end
        end
        if target then
            sayOnce(actor, state, "faction.life.plan",
                "We should review tomorrow's plan.", nil, 30000)
            return conversationPose(actor, state, target, "yes", 12000)
        end
    end
    return true, "routine_idle"
end

local function routeBlocked(ok, reason)
    return not ok and type(reason) == "string"
        and (reason:find("path_blocked:", 1, true) == 1
            or reason:find("recovery_exhausted:", 1, true) == 1)
end

local function departureStep(actor, reference, toward, rejected)
    local x, y = U().position(actor)
    local rx, ry, rz = U().position(reference)
    local exitFloor = toward and (rz or 0) or 0
    if x == nil or rx == nil then return nil end
    local dx, dy = rx - x, ry - y
    if not toward then dx, dy = -dx, -dy end
    local angle = (dx ~= 0 or dy ~= 0) and math.atan2(dy, dx) or 0
    for _, turn in ipairs({ 0, -0.7, 0.7, -1.3, 1.3 }) do
        local stepX, stepY = math.cos(angle + turn), math.sin(angle + turn)
        local square = U().gridSquare(math.floor(x + 11 * stepX), math.floor(y + 11 * stepY), exitFloor)
        if square and U().squareKey(square) ~= rejected and U().isSquareFree(square) then
            return square
        end
    end
end

local function updateDeparture(actor, player, group, state)
    local navigation = SC.Navigation
    local destination = group.departure and group.departure.destination
    if destination and U().sameFloor(actor, destination) and U().distance(actor, destination) <= 1.6 then
        U().stop(actor)
        return true, "household_at_camp_gate"
    end
    if not navigation or not player then return false, "household_departure_unavailable" end
    local square = state.departureGoal
    if square and U().distance(actor, square) <= 1.2 then
        square, state.departureGoal = nil, nil
    end
    local now = U().nowMs()
    if not square and now >= (state.departureRetryAt or 0) then
        state.departureRetryAt = now + 1000
        square = destination and U().loadedSquare(destination)
        if not square or not U().isSquareFree(square) or U().squareKey(square) == state.departureRejected then
            square = departureStep(actor, destination or player, destination ~= nil, state.departureRejected)
        end
        state.departureGoal = square
    end
    if not square then U().stop(actor) return true, "household_departure_waiting" end
    local request = { action = "faction_leave_household", targetSquare = square, seekOpenEscape = true }
    if SC.FactionBehavior and SC.FactionBehavior.navigationIntent then
        request = SC.FactionBehavior.navigationIntent(group, request)
    end
    local moved, reason = navigation.request(actor, square, "walk", request)
    if routeBlocked(moved, reason) then
        state.departureRejected, state.departureGoal = U().squareKey(square), nil
    end
    return moved, reason
end

local function findIllnessBed(actor, group, state)
    local house, downtime, geometry = group.house, SC.Downtime, SC.BedGeometry
    local bounds = house and house.bounds
    if not bounds or not downtime or not downtime.sleepPriority then return nil end
    local anchor = U().loadedSquare(house.anchor)
    local building = U().call(anchor, "getBuilding")
    if building == nil then state.bedScan = nil return nil end
    local scan = state.bedScan
    if not scan or scan.building ~= building then
        local definition = U().call(building, "getDef")
        local firstFloor = math.floor(clamp(U().call(definition, "getMinLevel") or 0, -2, 0))
        local lastFloor = math.floor(clamp(U().call(definition, "getMaxLevel") or 2, 0, 7))
        scan = {
            building = building, x = bounds.x1, y = bounds.y1,
            z = firstFloor, lastFloor = lastFloor,
        }
        state.bedScan = scan
    end

    -- The saved interior contains spawnable floor tiles. Beds occupy tiles
    -- outside that list, and native bedrooms can be on another floor entirely.
    for _ = 1, 24 do
        local square = U().gridSquare(scan.x, scan.y, scan.z)
        if square and U().call(square, "getBuilding") == building then
            local distance = U().distance(actor, square)
            U().squareObjects(square, function(object)
                if state.rejectedBeds and state.rejectedBeds[object] then return end
                local rank = downtime.sleepPriority(object)
                if rank and rank < 3 and (not scan.rank or rank < scan.rank
                    or rank == scan.rank and distance < scan.distance)
                    and not (geometry and geometry.occupant and geometry.occupant(object, actor)) then
                    scan.object, scan.rank, scan.distance = object, rank, distance
                end
            end, 20)
        end
        scan.y = scan.y + 1
        if scan.y > bounds.y2 then
            scan.y, scan.x = bounds.y1, scan.x + 1
            if scan.x > bounds.x2 then
                scan.x, scan.z = bounds.x1, scan.z + 1
                if scan.z > scan.lastFloor then
                    state.bedScan = nil
                    return scan.object
                end
            end
        end
    end
    return nil, true
end

local function rejectIllnessBed(state, object)
    local geometry = SC.BedGeometry
    state.rejectedBeds = state.rejectedBeds or {}
    state.rejectedBeds[object] = true
    for _, segment in ipairs(geometry and geometry.segments and geometry.segments(object) or {}) do
        state.rejectedBeds[segment] = true
    end
end

local function updateLaidUp(actor, group, member, state)
    local native = SC.NativeActions
    if not native or not native.bedStatus then return false, "illness_bed_unavailable" end
    local now = U().nowMs()
    if state.illnessBed then
        local status = native.bedStatus(actor)
        if status == "entering" then return true, "illness_getting_into_bed" end
        if status == "entered" and U().call(actor, "isSitOnGround") ~= true then
            if U().call(actor, "isOnBed") == true then
                -- Render the stock sleep pose while keeping the resident awake
                -- for world time and emergency combat.
                U().call(actor, "setVariable", "OnBedAnim", "Asleep")
                if native.alignSleepingBedModel then native.alignSleepingBedModel(actor) end
            end
            return true, "resident_laid_up"
        end
        rejectIllnessBed(state, state.illnessBed)
        state.illnessBed = nil
        state.nextBedAt = now + 1000
    end
    if now >= (state.nextBedAt or 0) then
        local bed, pending = findIllnessBed(actor, group, state)
        if pending then return true, "illness_bed_searching" end
        if bed then
            local entered, reason = U().move(actor, "walk", { action = "rest_bed", object = bed })
            if entered then state.illnessBed = bed return true, reason end
            if reason ~= "standing_from_ground" and reason ~= "standing_from_bed" then
                rejectIllnessBed(state, bed)
            end
            state.nextBedAt = now + 1000
        else
            state.rejectedBeds = nil
            state.nextBedAt = now + 20000
        end
    end
    local routine = group.life.routines[member.key]
    local reached, reason = approach(actor, routine and routine.target,
        "faction_illness_shelter", "walk", group)
    if reason ~= "life_target_reached" then return reached, reason end
    return visual(actor, "sit_ground", state, 24000)
end

function Life.urgentIntent(actor, group)
    local member = memberForActor(group, actor)
    if not member then return nil end
    if member.householdLeaving then
        return { priority = 70, mode = "life_departure", memberKey = member.key }
    end
    if isLaidUp(group, member) then
        return { priority = 65, mode = "life_laid_up", memberKey = member.key }
    end
end

function Life.intentFor(actor, group, player, snapshot)
    if not actor or type(group) ~= "table" then return nil end
    if group.lifecycle ~= "departed" then Life.pulseGroup(group, player, U().nowMs()) end
    local urgent = Life.urgentIntent(actor, group)
    if urgent then return urgent end
    if group.lifecycle == "departed" then return nil end
    local member = memberForActor(group, actor)
    if not member then return nil end
    local representative = group.life.representative
    if representative.requested == true and representative.memberKey == member.key then
        return { priority = 62, mode = "life_representative", memberKey = member.key,
            snapshot = snapshot }
    end
    local crisis = group.life.crisis.active
    if crisis then
        if crisis.kind == "internal_dispute"
            and (member.key == crisis.left or member.key == crisis.right) then
            return { priority = 63, mode = "life_dispute", memberKey = member.key }
        elseif crisis.kind == "illness" and member.key == crisis.target then
            return { priority = 60, mode = "life_illness", memberKey = member.key }
        elseif crisis.kind == "supply_collapse" and member.role == "leader" then
            return { priority = 60, mode = "life_supply", memberKey = member.key }
        end
    end
    return { priority = 24, mode = "life_routine", memberKey = member.key,
        routine = group.life.routines[member.key] }
end

function Life.updateActor(actor, player, runtime, intent, group, affiliation)
    local member = memberForActor(group, actor)
    if not member then return false, "faction_life_member_unavailable" end
    local state = actorState(actor)
    local mode = type(intent) == "table" and intent.mode or "life_routine"
    state.lastMode = mode
    if mode ~= "life_laid_up" and state.illnessBed then
        local native = SC.NativeActions
        if native and native.leaveSeating and native.leaveSeating(actor) ~= true then
            return true, "illness_leaving_bed"
        end
        state.illnessBed, state.bedScan, state.rejectedBeds = nil, nil, nil
    end
    if mode == "life_departure" then
        return updateDeparture(actor, player, group, state)
    elseif mode == "life_laid_up" then
        return updateLaidUp(actor, group, member, state)
    elseif mode == "life_representative" then
        return updateRepresentativeActor(actor, player, group, state, intent)
    elseif mode == "life_dispute" then
        return updateDispute(actor, group, member, group.life.crisis.active, state)
    elseif mode == "life_illness" then
        sayOnce(actor, state, "faction.life.need_rest",
            "I need to sit down for a while.", nil, 30000)
        return visual(actor, "sit_ground", state, 24000)
    elseif mode == "life_supply" then
        sayOnce(actor, state, "faction.life.check_supplies",
            "Check every bag. We are short on supplies.", nil, 26000)
        return visual(actor, "loot_container", state, 16000)
    end
    local routine = group.life.routines[member.key]
    return updateRoutine(actor, group, member, routine, state)
end

local function mapSymbols()
    local mapType = type(_G) == "table" and rawget(_G, "MapItem") or nil
    if mapType == nil or type(mapType.getSingleton) ~= "function" then
        return nil, nil, "world_map_unavailable"
    end
    local ok, mapItem = pcall(mapType.getSingleton)
    if not ok or mapItem == nil then return nil, nil, "world_map_unavailable" end
    local symbols, called = U().call(mapItem, "getSymbols")
    if called and symbols ~= nil then return mapType, symbols end

    -- Build 42.20.4 keeps MapItem:getSymbols() out of Kahlua even though the
    -- Java method is public.  Vanilla edits annotations through UIWorldMapV3's
    -- symbols API, so use an existing map UI or create a tiny non-visible API
    -- bridge that points at the same singleton MapItem.
    local mapApi
    local existing = type(_G) == "table" and rawget(_G, "ISWorldMap_instance") or nil
    if existing and existing.mapAPI then mapApi = existing.mapAPI end
    if mapApi == nil and existing and existing.javaObject then
        mapApi, called = U().call(existing.javaObject, "getAPIv3")
        if not called then mapApi = nil end
    end
    local bridge
    if mapApi == nil then
        local uiType = type(_G) == "table" and rawget(_G, "UIWorldMap") or nil
        if uiType and type(uiType.new) == "function" then
            local owner = {}
            local created, value = pcall(uiType.new, owner)
            if created and value then
                bridge = { owner = owner, javaObject = value }
                mapApi, called = U().call(value, "getAPIv3")
                if not called then mapApi = nil end
            end
        end
    end
    if mapApi == nil then return nil, nil, "world_map_api_unavailable" end
    local _, assigned = U().call(mapApi, "setMapItem", mapItem)
    if not assigned then return nil, nil, "world_map_item_assignment_failed" end
    symbols, called = U().call(mapApi, "getSymbolsAPIv2")
    if not called or symbols == nil then return nil, nil, "world_map_symbols_unavailable" end
    return mapType, symbols, nil, bridge
end

local function findSymbol(symbols, text, x, y)
    local count, countOk = U().call(symbols, "getSymbolCount")
    if not countOk then return nil, nil end
    for index = 0, math.min(2047, math.max(0, tonumber(count) or 0) - 1) do
        local symbol, symbolOk = U().call(symbols, "getSymbolByIndex", index)
        if symbolOk and symbol then
            local translated, translatedOk = U().call(symbol, "getTranslatedText")
            local untranslated, untranslatedOk = U().call(symbol, "getUntranslatedText")
            if translatedOk and translated == text or untranslatedOk and untranslated == text then
                if x == nil then return symbol, index end
                local worldX, xOk = U().call(symbol, "getWorldX")
                local worldY, yOk = U().call(symbol, "getWorldY")
                if xOk and yOk and worldX == x and worldY == y then return symbol, index end
            end
        end
    end
    return nil, nil
end

function Life.addMapAnnotation(text, x, y, color, matchPosition)
    text = tostring(text or "")
    if text == "" then return false, "world_map_symbol_text_missing" end
    local mapType, symbols, failure, bridge = mapSymbols()
    if not symbols then return false, failure end
    if not findSymbol(symbols, text, matchPosition and x or nil, y) then
        local layer, layerOk
        local symbolsType = type(_G) == "table" and rawget(_G, "WorldMapSymbols") or nil
        if symbolsType and type(symbolsType.getDefaultTextLayerID) == "function" then
            local ok, value = pcall(symbolsType.getDefaultTextLayerID)
            if ok and value ~= nil then layer, layerOk = value, true end
        end
        if not layerOk then layer, layerOk = U().call(symbols, "getDefaultTextLayerID") end
        layer = layerOk and layer or "text"
        color = type(color) == "table" and color or { 0.95, 0.78, 0.25, 1.0 }
        local r, g, b, a = tonumber(color[1]) or 0.95, tonumber(color[2]) or 0.78,
            tonumber(color[3]) or 0.25, tonumber(color[4]) or 1.0
        local symbol, added = U().call(symbols, "addTranslatedText", text, layer,
            tonumber(x) or 0, tonumber(y) or 0)
        if not added or symbol == nil then
            symbol, added = U().call(symbols, "addTranslatedText", text, layer,
                tonumber(x) or 0, tonumber(y) or 0, r, g, b, a)
        end
        if not added or symbol == nil then return false, "world_map_symbol_add_failed" end
        U().call(symbol, "setRGBA", r, g, b, a)
        U().call(symbol, "setAnchor", 0.5, 0.5)
        U().call(symbol, "setScale", 0.8)
        U().call(symbol, "setCollide", true)
        U().call(symbol, "setUserDefined", true)
        U().call(symbol, "setPrivate")
    end
    if type(mapType.SaveWorldMap) == "function" then pcall(mapType.SaveWorldMap) end
    bridge = nil
    return true, text
end

function Life.removeMapAnnotation(text, x, y)
    text = tostring(text or "")
    if text == "" then return false, "world_map_symbol_text_missing" end
    local mapType, symbols, failure, bridge = mapSymbols()
    if not symbols then return false, failure end
    local symbol, index = findSymbol(symbols, text, x, y)
    if not symbol then return true, "world_map_symbol_absent" end
    local _, removed = U().call(symbols, "removeSymbol", symbol)
    if not removed then _, removed = U().call(symbols, "removeSymbolByIndex", index) end
    if not removed then return false, "world_map_symbol_remove_failed" end
    if type(mapType.SaveWorldMap) == "function" then pcall(mapType.SaveWorldMap) end
    bridge = nil
    return true, "world_map_symbol_removed"
end

local function pendingBanditCamp(group)
    local factions = SC.Factions
    local home = group.house and group.house.anchor
    if not home or group.archetype ~= "barricaded_household" or group.oddball
        or not factions or not factions.isActiveGroup or not factions.isActiveGroup(group) then
        return nil
    end
    local closest, bestDistance
    for _, camp in ipairs(factions.list(false)) do
        local anchor = camp.house and camp.house.anchor
        if camp.archetype == "bandit_camp" and anchor and factions.isActiveGroup(camp)
            and not (camp.life and camp.life.banditTipShared == true) then
            local dx, dy = anchor.x - home.x, anchor.y - home.y
            local distance = dx * dx + dy * dy
            if distance <= BANDIT_REPORT_RANGE * BANDIT_REPORT_RANGE
                and (bestDistance == nil or distance < bestDistance
                    or (distance == bestDistance and camp.id < closest.id)) then
                for _, member in ipairs(camp.members or {}) do
                    if factions.memberIsPresent(member) then
                        closest, bestDistance = camp, distance
                        break
                    end
                end
            end
        end
    end
    return closest
end

local function makeBanditRumour(group, camp)
    local anchor = camp.house.anchor
    local angle = (stringHash(group.id .. ":" .. camp.id) % 6283) / 1000
    -- Leave room for rounding the location to a tile while keeping 8 to 20 tiles of error.
    local offset = group.standing == "Trusted" and 9 or 19
    local x = math.floor(anchor.x + math.cos(angle) * offset + 0.5)
    local y = math.floor(anchor.y + math.sin(angle) * offset + 0.5)
    local dx, dy = x - anchor.x, y - anchor.y
    local uncertainty = math.ceil(math.sqrt(dx * dx + dy * dy))
    return {
        id = group.id .. ":camp_tip:" .. camp.id, kind = "bandit_camp",
        label = U().text("UI_SC_Faction_BanditRumour", "Bandit camp reported"),
        source = "camp", campId = camp.id, sourceX = anchor.x, sourceY = anchor.y,
        x = x, y = y,
        z = anchor.z, reportedDay = math.floor(worldHour() / 24),
        accuracy = uncertainty, uncertaintyRadius = uncertainty, precisionSource = "trust",
    }
end

local function rumourNoteText(group, rumour)
    local anchor = group.house and group.house.anchor
    local dx, dy = rumour.x - (anchor and anchor.x or rumour.x),
        rumour.y - (anchor and anchor.y or rumour.y)
    local distance = math.floor(math.sqrt(dx * dx + dy * dy) / 5 + 0.5) * 5
    local household = group.name or "the household"
    local day = tonumber(rumour.reportedDay) or 0
    local fallback = tostring(rumour.label) .. " (day " .. tostring(day)
        .. ", about " .. tostring(distance) .. " meters from " .. household .. ")"
    return U().text("UI_SC_Faction_RumourMapNote", fallback,
        rumour.label, day, distance, household)
end

local function writeRumourSymbol(group, rumour)
    return Life.addMapAnnotation(rumourNoteText(group, rumour), rumour.x, rumour.y,
        { 0.95, 0.78, 0.25, 1.0 }, true)
end

-- A camp that leaves before anyone finds it takes its tip-off note with it.
function Life.forgetBanditTip(camp)
    local life = type(camp) == "table" and camp.life or nil
    local note = type(life) == "table" and life.banditTipNote or nil
    if type(note) ~= "table" then return true, "bandit_tip_note_absent" end
    local removed, reason = Life.removeMapAnnotation(note.text, note.x, note.y)
    if removed then life.banditTipNote = nil end
    return removed, reason
end

local function confirmRumour(group, rumour, forced)
    local written, reason = writeRumourSymbol(group, rumour)
    if not written then return false, reason end
    local hour = worldHour()
    group.life.lastRumourUncertainty = rumour.uncertaintyRadius
    rumour.shared, rumour.mapSymbolAdded, rumour.sharedHour = true, true, hour
    rumour.sharedReason = forced == true and "debug" or "relationship"
    boundedAppend(group.life.events, {
        hour = hour, kind = "rumour_shared", rumour = rumour.id,
    }, 128)
    return true, rumour.label
end

function Life.canTrade(group, actor)
    if type(group) ~= "table" or group.lifecycle == "departed" then
        return false, "household_departed"
    end
    local member = memberForActor(group, actor)
    if member and member.householdLeaving then return false, "resident_leaving_household" end
    if isLaidUp(group, member) then return false, "resident_laid_up" end
    return true
end

function Life.canTalk(group, player)
    if type(group) ~= "table" or player == nil or group.lifecycle == "departed" then
        return false, "faction_unavailable"
    end
    if group.standing == "Hostile" or group.lifecycle == "hostile" then
        return false, "faction_hostile"
    end
    local representative = representativeMember(group)
    local record = recordForMember(representative)
    if not record or not record.actor then return false, "representative_unavailable" end
    local maximum = U().config("factionTradeDistance")
    if U().distance(player, record.actor) > maximum then return false, "too_far_to_talk" end
    if U().canSee and U().canSee(player, record.actor) ~= true then return false, "line_of_sight_lost" end
    return true, record.actor
end

function Life.shelterOffer(groupOrId, player)
    local group = type(groupOrId) == "table" and groupOrId
        or SC.Factions and SC.Factions.group(groupOrId) or nil
    local crisis = group and group.life and group.life.crisis and group.life.crisis.active
    if not crisis or crisis.kind ~= "supply_collapse" or crisis.state ~= "awaiting_shelter"
        or not householdCamp(group) or worldHour() >= crisis.replyUntilHour then
        return false, "shelter_offer_unavailable"
    end
    return Life.canTalk(group, player)
end

function Life.replyToShelterOffer(groupId, player, accepted)
    local ready, reason = Life.shelterOffer(groupId, player)
    if not ready then return false, reason end
    local group = SC.Factions.group(groupId)
    if accepted ~= true then return beginAbandonment(group, nil, "shelter_declined") end
    local destination = campArrival(group, householdCamp(group))
    if destination == nil then return false, "camp_gate_unavailable" end
    return beginAbandonment(group, destination, "shelter_accepted")
end

function Life.shareRumour(groupOrId, player, forced)
    local group = type(groupOrId) == "table" and groupOrId
        or SC.Factions and SC.Factions.group(groupOrId) or nil
    if not group then return false, "faction_unavailable" end
    Life.initialize(group)
    if forced ~= true then
        if group.standing ~= "Tolerated" and group.standing ~= "Trusted" then
            return false, "insufficient_trust_for_rumour"
        end
        local ready, reason = Life.canTalk(group, player)
        if not ready then return false, reason end
    end
    local camp = pendingBanditCamp(group)
    if camp then
        local tip = makeBanditRumour(group, camp)
        local shared, detail = confirmRumour(group, tip, forced)
        if not shared then return false, detail end
        -- Keep a single receipt on the camp so another household cannot mark it
        -- again, and remember the note so it can go if the camp leaves.
        local campLife = Life.initialize(camp)
        campLife.banditTipShared = true
        campLife.banditTipHour = tip.sharedHour
        campLife.banditTipNote = { text = rumourNoteText(group, tip), x = tip.x, y = tip.y }
        local rumours = group.life.rumours
        if #rumours >= MAX_RUMOURS then
            for index, previous in ipairs(rumours) do
                if previous.source == "camp" then
                    table.remove(rumours, index)
                    break
                end
            end
        end
        if #rumours < MAX_RUMOURS then rumours[#rumours + 1] = tip end
        return true, detail
    end
    local rumours = SC.FactionRumours
    if not rumours then return false, "no_unshared_rumours" end
    local selected, reason = rumours.next(group, player, worldHour())
    if not selected then return false, reason end
    local shared, detail = confirmRumour(group, selected, forced)
    if shared then rumours.remember(group.life, selected, MAX_RUMOURS) end
    return shared, detail
end

function Life.noteEvent(groupOrId, kind, detail)
    local group = type(groupOrId) == "table" and groupOrId
        or SC.Factions and SC.Factions.group(groupOrId) or nil
    if not group then return false, "faction_unavailable" end
    local life = Life.initialize(group)
    boundedAppend(life.events, {
        hour = worldHour(), kind = tostring(kind or "unknown"), detail = tostring(detail or ""),
    }, 128)
    if kind == "request_completed" then
        for _, relation in pairs(life.relationships or {}) do
            relation.trust = clamp((relation.trust or 0) + 3, 0, 100)
            relation.tension = clamp((relation.tension or 0) - 4, 0, 100)
        end
    elseif kind == "member_died" then
        for _, relation in pairs(life.relationships or {}) do
            relation.tension = clamp((relation.tension or 0) + 12, 0, 100)
        end
        local subjectName = "a household member"
        for _, member in ipairs(group.members or {}) do
            if member.key == detail or member.actorId == detail or member.departedActorId == detail then
                local identity = type(member.identity) == "table" and member.identity or {}
                subjectName = tostring(identity.forename or "Unknown") .. " "
                    .. tostring(identity.surname or "Survivor")
                break
            end
        end
        life.mourning = {
            subjectKey = tostring(detail or "unknown"), subjectName = subjectName,
            startedHour = worldHour(), untilHour = worldHour() + 72,
        }
    end
    return true, "event_recorded"
end

function Life.summary(groupOrId)
    local group = type(groupOrId) == "table" and groupOrId
        or SC.Factions and SC.Factions.group(groupOrId) or nil
    if not group then return nil end
    local life = Life.initialize(group)
    local names, members = {}, {}
    for _, member in ipairs(group.members or {}) do
        local identity = type(member.identity) == "table" and member.identity or {}
        local name = tostring(identity.forename or "Unknown") .. " "
            .. tostring(identity.surname or "Survivor")
        names[member.key] = name
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            members[#members + 1] = {
                key = member.key, name = name, role = member.role,
                routine = life.routines[member.key] and life.routines[member.key].phase or "settling",
            }
        end
    end
    local relations = {}
    for _, relation in pairs(life.relationships or {}) do
        relations[#relations + 1] = {
            left = relation.left, right = relation.right, kind = relation.kind,
            leftName = names[relation.left] or relation.left,
            rightName = names[relation.right] or relation.right,
            affinity = math.floor(tonumber(relation.affinity) or 0),
            trust = math.floor(tonumber(relation.trust) or 0),
            tension = math.floor(tonumber(relation.tension) or 0),
        }
    end
    table.sort(relations, function(a, b) return memberPairKey(a.left, a.right) < memberPairKey(b.left, b.right) end)
    local routines = {}
    for key, routine in pairs(life.routines or {}) do routines[key] = routine.phase end
    local shared, total = 0, pendingBanditCamp(group) and 1 or 0
    if SC.FactionRumours then
        total = total + SC.FactionRumours.pendingCount(group, worldHour())
    end
    local lastUncertainty, lastSharedHour = nil, -math.huge
    for _, rumour in ipairs(life.rumours) do
        if rumour.shared == true then
            total, shared = total + 1, shared + 1
            local hour = tonumber(rumour.sharedHour) or -math.huge
            if hour >= lastSharedHour then
                lastSharedHour = hour
                lastUncertainty = tonumber(rumour.uncertaintyRadius or rumour.accuracy)
                    or lastUncertainty
            end
        end
    end
    local mourning
    if type(life.mourning) == "table" and worldHour() < (life.mourning.untilHour or 0) then
        mourning = shallowCopy(life.mourning)
        mourning.hoursRemaining = math.max(0, (life.mourning.untilHour or worldHour()) - worldHour())
    end
    return {
        personality = life.personality.primary .. " / " .. life.personality.secondary,
        personalityPrimary = life.personality.primary,
        personalitySecondary = life.personality.secondary,
        values = shallowCopy(life.personality.values), members = members, relations = relations,
        resources = {
            level = life.resources.level, shortage = life.resources.shortage,
            levels = shallowCopy(life.resources.levels), source = life.resources.source,
        },
        routines = routines,
        representative = {
            state = life.representative.state, memberKey = life.representative.memberKey,
        },
        crisis = life.crisis.active and shallowCopy(life.crisis.active) or nil,
        mourning = mourning,
        crisisHistoryCount = #(life.crisis.history or {}),
        rumoursShared = shared, rumoursTotal = total,
        lastRumourUncertainty = tonumber(life.lastRumourUncertainty) or lastUncertainty,
    }
end

function Life.debugSetPersonality(id, primary)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = SC.Factions and SC.Factions.group(id) or nil
    if not group or not personalityDefinitions[primary] then return false, "invalid_personality" end
    local life = Life.initialize(group)
    local secondary = life.personality.secondary
    if secondary == primary then
        local index = (stringHash(id) % #personalityOrder) + 1
        secondary = personalityOrder[index]
        if secondary == primary then secondary = personalityOrder[(index % #personalityOrder) + 1] end
    end
    life.personality = { primary = primary, secondary = secondary, values = {} }
    local left, right = personalityDefinitions[primary], personalityDefinitions[secondary]
    for _, key in ipairs({ "caution", "generosity", "discipline", "solidarity", "openness" }) do
        life.personality.values[key] = math.floor(left[key] * 0.7 + right[key] * 0.3 + 0.5)
    end
    return true, primary
end

function Life.debugTriggerCrisis(id, kind)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = SC.Factions and SC.Factions.group(id) or nil
    if not group then return false, "faction_unavailable" end
    return triggerCrisis(group, kind, true)
end

function Life.debugResolveCrisis(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = SC.Factions and SC.Factions.group(id) or nil
    if not group then return false, "faction_unavailable" end
    Life.initialize(group)
    return resolveCrisis(group, "debug_resolved")
end

function Life.debugAdvanceRoutine(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = SC.Factions and SC.Factions.group(id) or nil
    if not group then return false, "faction_unavailable" end
    local life = Life.initialize(group)
    local phases = { "sleep", "meal", "organize", "maintenance", "inventory_check",
        "socialize", "read", "watch" }
    local phaseIndex = {}
    for index, phase in ipairs(phases) do phaseIndex[phase] = index end
    local hour, block = worldHour(), math.floor(timeOfDay() * 2) / 2
    life.lastRoutineBlock, life.lastRoutineDay = block, math.floor(hour / 24)
    for index, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.away == nil and member.departed ~= true then
            local current = life.routines[member.key]
            local cursor = ((phaseIndex[current and current.phase] or 0) % #phases) + 1
            life.routines[member.key] = {
                phase = phases[cursor], block = block, sinceHour = hour,
                target = routineTarget(group, index, phases[cursor], block),
            }
        end
    end
    return true, "routines_advanced"
end

function Life.debugAuditResources(id)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    local group = SC.Factions and SC.Factions.group(id) or nil
    if not group then return false, "faction_unavailable" end
    local audited, result = Life.auditResources(group, true)
    return audited, audited and tostring(result.level) or result
end

function Life.debugShareRumour(id, player)
    if U().config("debugSpawnEnabled") ~= true then return false, "debug_tools_disabled" end
    return Life.shareRumour(id, player, true)
end

function Life.validate(group)
    if type(group) ~= "table" then return false end
    local life = Life.initialize(group)
    if not life or life.schema ~= LIFE_SCHEMA
        or not personalityDefinitions[life.personality.primary]
        or not personalityDefinitions[life.personality.secondary]
        or type(life.relationships) ~= "table" or type(life.routines) ~= "table"
        or type(life.resources) ~= "table" or type(life.representative) ~= "table"
        or type(life.crisis) ~= "table" or type(life.rumours) ~= "table"
        or #life.rumours > MAX_RUMOURS or #(life.crisis.history or {}) > 32
        or #(life.events or {}) > 128 then return false end
    if SC.FactionRumours and not SC.FactionRumours.validate(life, group.id) then return false end
    local note = life.banditTipNote
    if (life.banditTipHour ~= nil and type(life.banditTipHour) ~= "number")
        or (note ~= nil and (type(note) ~= "table" or type(note.text) ~= "string"
            or type(note.x) ~= "number" or type(note.y) ~= "number")) then return false end
    local relationCount = 0
    for _, relation in pairs(life.relationships) do
        relationCount = relationCount + 1
        if relationCount > 12 or type(relation) ~= "table"
            or type(relation.left) ~= "string" or type(relation.right) ~= "string" then return false end
    end
    local active = life.crisis.active
    if active ~= nil then
        if type(active) ~= "table" or not crisisKinds[active.kind] then return false end
        if active.state == "laid_up" and (active.kind ~= "illness"
            or type(active.target) ~= "string" or type(active.laidUpUntilHour) ~= "number"
            or type(active.startedHour) ~= "number"
            or active.laidUpUntilHour < active.startedHour + 84
            or active.laidUpUntilHour > active.startedHour + 132) then return false end
        if active.state == "awaiting_shelter" and (active.kind ~= "supply_collapse"
            or type(active.replyUntilHour) ~= "number") then return false end
    end
    return true
end

function Life.reset(actor)
    if actor == nil then
        if SC.FactionRumours then SC.FactionRumours.reset() end
        entryVisits = {}
        resourceAudits, groupPulses = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
    end
    if actor then actorStates[actor] = nil
    else actorStates = setmetatable({}, { __mode = "k" }) end
end

return Life
