-- SPDX-License-Identifier: MIT
-- Camp Forager. In daylight, out of heavy rain, the forager walks to the
-- nearest stock forage spot inside the camp's work reach, picks it with a
-- verified action (SCForage takes the spot exactly once) and carries the finds
-- home when the bag holds 8 kg or nothing is left nearby. Finds carry the
-- LF_ForageFind receipt until they reach marked camp storage, so a reload or a
-- refused shelf never loses track of them. Jobs are planned, never saved:
-- receipts and the stock's own saved spots carry everything across a reload.
local SC = LivingFellows
local Forager = {}
SC.ForagerWork = Forager

local BAG_LIMIT_KG = 8
local SURVEY_STEP = 8
local SURVEY_PER_PULSE = 12
local SURVEY_REFRESH_MS = 600000
local MAX_ZONES = 16
local PLAN_MS = 2500
local IDLE_MS = 60000
local VISIT_MS = 90000
local STORE_MS = 300000
local STORE_APPROACH_MS = 90000
local STORE_CANDIDATES_PER_STEP = 12
local CARRY_SCAN_LIMIT = 160
-- The day ends an hour before the camp's outdoor night rule (21:00). From
-- then on a worker outdoors is sent to shelter before any job planning, so
-- the last bag must be put away while outdoor storage is still in reach.
local DAY_START, DAY_END = 6, 20
local HEAVY_RAIN = 0.3
local TIRED = 0.5
local SPEECH_MS = 180000
local SPEECH_RANGE = 15
local STAND = { { 0, 0 }, { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }
local HERB = { MedicinalPlants = true, WildHerbs = true }
local FOOD = { Berries = true, Fruits = true, Vegetables = true, Mushrooms = true, Animals = true,
    Insects = true, Crops = true, JunkFood = true }
local SKIPPED = { Trash = true, Junk = true }

local visits = setmetatable({}, { __mode = "k" })
local nextPlanAt = setmetatable({}, { __mode = "k" })
local planCargo = setmetatable({}, { __mode = "k" })
local storeMode = setmetatable({}, { __mode = "k" })
local lastPick = setmetatable({}, { __mode = "k" })
local spokeAt = setmetatable({}, { __mode = "k" })
local surveys = setmetatable({}, { __mode = "k" })
local idleGround = setmetatable({}, { __mode = "k" })
local statuses = {}

local function U() return SC.GameplayUtil end
local function Life() return SC.BaseLife end
local function F() return SC.Forage end
local function read(object, method, ...) return (U().call(object, method, ...)) end

local function setStatus(actorId, key)
    if actorId then statuses[actorId] = key end
end

function Forager.status(actorId)
    return statuses[actorId]
end

local function gameHour()
    if type(getGameTime) ~= "function" then return nil end
    local ok, clock = pcall(getGameTime)
    return ok and clock and tonumber(read(clock, "getTimeOfDay")) or nil
end

local function heavyRain()
    local rain = rawget(_G, "RainManager")
    if type(rain) ~= "table" or type(rain.isRaining) ~= "function" then return false end
    local ok, raining = pcall(rain.isRaining)
    if not ok or raining ~= true then return false end
    if type(getClimateManager) ~= "function" then return true end
    local climateOk, climate = pcall(getClimateManager)
    local intensity = climateOk and tonumber(read(climate, "getPrecipitationIntensity")) or nil
    return intensity == nil or intensity > HEAVY_RAIN
end

-- Daylight only, no heavier than a drizzle, and not worn out.
local function fieldOpen(actor)
    local hour = gameHour()
    if hour and (hour % 24 < DAY_START or hour % 24 >= DAY_END) then return false, "forager_needs_daylight" end
    if heavyRain() then return false, "forager_rain" end
    if U().characterStatValue(actor, "ENDURANCE", 1) < TIRED then return false, "forager_tired" end
    return true
end
Forager.fieldOpen = fieldOpen
Forager.DAY_START, Forager.DAY_END, Forager.gameHour = DAY_START, DAY_END, gameHour

local function belongsToCampFind(item, id, baseId)
    local receipt = F().receipt(item)
    return receipt ~= nil and receipt.owner == id and receipt.base == baseId
end

local function carriedFinds(actor, base, scan)
    if not scan or scan.base ~= base then
        scan = { base = base, finds = {}, seen = {}, weight = 0, cursor = 0 }
    end
    local id = U().idOf(actor)
    local _, complete = SC.PersonalItems.walkActorInventory(actor, function(item)
        if not scan.seen[item] and belongsToCampFind(item, id, base.id) then
            scan.seen[item] = true
            scan.finds[#scan.finds + 1] = item
            scan.weight = scan.weight + (tonumber(U().itemWeight(item)) or 0)
        end
    end, { budget = CARRY_SCAN_LIMIT, skip = scan.cursor })
    if not complete then scan.cursor = scan.cursor + CARRY_SCAN_LIMIT end
    return scan, complete
end

local function reach()
    local value = U().config("productionLumberReach")
    if value == nil or value ~= value then value = 30 end
    return math.max(0, math.min(64, math.floor(value)))
end

-- A number that changes whenever the ground floor camp areas or the work
-- reach change, so a survey and an idle wait can tell they are out of date.
-- Allocation-free: the planner asks it on every pulse.
local function groundFingerprint(base)
    local hash = reach()
    for _, zone in ipairs(base.zones) do
        if zone.kind == "area" and zone.z == 0 then
            hash = (hash * 131 + zone.x1) % 2147483629
            hash = (hash * 131 + zone.y1) % 2147483629
            hash = (hash * 131 + zone.x2) % 2147483629
            hash = (hash * 131 + zone.y2) % 2147483629
        end
    end
    return hash
end

-- The forage zones touching the camp's work reach, sampled on a coarse grid a
-- few squares per pulse. Zones too small to hold stock are skipped: a 9x9
-- Forest patch holds nothing (stock = size / 2000 x density).
local function newSurvey(base)
    local cells, span = {}, reach()
    for _, zone in ipairs(base.zones) do
        if zone.kind == "area" and zone.z == 0 then
            for x = zone.x1 - span, zone.x2 + span, SURVEY_STEP do
                for y = zone.y1 - span, zone.y2 + span, SURVEY_STEP do
                    cells[#cells + 1] = { x = x, y = y }
                end
            end
        end
    end
    return { cells = cells, index = 1, zones = {}, order = {}, fingerprint = groundFingerprint(base) }
end

function Forager.invalidateSurvey(base)
    if base then surveys[base] = nil end
end

-- A changed ground floor camp area or work reach starts a new survey at once.
local function survey(base, current)
    local state = surveys[base]
    if state and (state.fingerprint ~= groundFingerprint(base)
        or state.doneAt and current - state.doneAt > SURVEY_REFRESH_MS) then state = nil end
    if not state then state = newSurvey(base); surveys[base] = state end
    if state.doneAt then return state, false end
    for _ = 1, SURVEY_PER_PULSE do
        local cell = state.cells[state.index]
        if not cell or #state.order >= MAX_ZONES then
            state.doneAt = current
            return state, false
        end
        state.index = state.index + 1
        local at = { x = cell.x, y = cell.y, z = 0 }
        if Life().withinWorkReach(at) then
            local zoneData = F().zoneAt(cell.x, cell.y)
            if zoneData and not state.zones[zoneData.id] then
                state.zones[zoneData.id] = true
                state.order[#state.order + 1] = zoneData.id
            end
        end
    end
    return state, true
end

local function standable(tile)
    return tile ~= nil and read(tile, "isOutside") == true and read(tile, "HasStairs") ~= true
        and U().squareStaticBlocker(tile) == nil
end

-- A spot is worth the walk when its square is loaded, outdoors and within
-- the camp's work reach. Town trash and junk stay for the player to sift.
local function spotAllowed(spot)
    if SKIPPED[spot.catName] then return false end
    local tile = U().gridSquare(spot.x, spot.y, 0)
    return tile ~= nil and read(tile, "isOutside") == true
        and Life().withinWorkReach({ x = spot.x, y = spot.y, z = 0 }) == true
end

local function nearestSpot(actor, state, current)
    local x, y = U().position(U().squareOf(actor))
    if not x then return nil end
    local from = { x = x, y = y }
    local best, bestZone, bestDistance
    for _, zoneId in ipairs(state.order) do
        local zoneData = F().zoneById(zoneId)
        if zoneData and F().stock(zoneData) > 0 then
            F().topUp(zoneData, current)
            local spot, distance = F().nearest(actor, zoneData, from, spotAllowed, current)
            if spot and (not bestDistance or distance < bestDistance) then
                best, bestZone, bestDistance = spot, zoneData, distance
            end
        end
    end
    return best, bestZone
end

local function schedule(actor, target)
    return Life().enqueueJob({ type = "forage", assignedId = U().idOf(actor), priority = 2, target = target })
end

local function scheduleStore(actor, base)
    local x, y, z = U().position(base.core or U().squareOf(actor))
    if not x then return false end
    setStatus(U().idOf(actor), "forager_storing")
    return schedule(actor, { x = math.floor(x), y = math.floor(y), z = z, store = true })
end

function Forager.ensureAutomaticJob(actor, resident, storeOnly)
    if not resident or resident.role ~= "forager" or not F() then return false end
    local id = U().idOf(actor)
    if not id or Life().foragerJobFor(id) then return false end
    if storeOnly == true and not storeMode[actor] then nextPlanAt[actor] = nil end
    storeMode[actor] = storeOnly == true or nil
    local base = Life().active()
    if not base then return false end
    -- New camp ground ends the wait for regrowth on the next pulse.
    if idleGround[actor] ~= nil and idleGround[actor] ~= groundFingerprint(base) then
        nextPlanAt[actor] = nil
    end
    local current = U().nowMs()
    if current < (nextPlanAt[actor] or 0) then return false end
    nextPlanAt[actor] = current + PLAN_MS
    idleGround[actor] = nil
    local scan, complete = carriedFinds(actor, base, planCargo[actor])
    if not complete then
        planCargo[actor], nextPlanAt[actor] = scan, current + 250
        return false, "forager_cargo_scanning"
    end
    planCargo[actor] = nil
    local hasFinds = #scan.finds > 0
    local open, closed = fieldOpen(actor)
    if hasFinds and (storeOnly or scan.weight >= BAG_LIMIT_KG or not open or not F().available()) then
        return scheduleStore(actor, base)
    end
    if storeOnly or not open then setStatus(id, closed or "forager_needs_daylight"); return false end
    if not F().available() then return false end
    local state, pending = survey(base, current)
    if pending then
        nextPlanAt[actor] = current + 250
        setStatus(id, "forager_surveying")
        return false
    end
    local spot, zoneData = nearestSpot(actor, state, current)
    if spot and F().claim(spot.id, id, current) then
        setStatus(id, "forager_foraging")
        local queued, job = schedule(actor, { x = spot.x, y = spot.y, z = 0, spot = spot.id, zone = zoneData.id })
        if not queued then F().release(spot.id, id) end
        return queued, job
    end
    if hasFinds then return scheduleStore(actor, base) end
    setStatus(id, #state.order == 0 and "forager_no_ground" or "forager_nothing_left")
    if #state.order > 0 and SC.Dialogue and SC.Dialogue.sayNearPlayer then
        pcall(SC.Dialogue.sayNearPlayer, actor, "forage.empty")
    end
    nextPlanAt[actor], idleGround[actor] = current + IDLE_MS, state.fingerprint
    return false
end

local function besideSpot(actor, tile)
    local here = U().squareOf(actor)
    local x, y, z = U().position(here)
    local sx, sy = U().position(tile)
    return x ~= nil and sx ~= nil and z == 0 and math.max(math.abs(x - sx), math.abs(y - sy)) <= 1
        and (here == tile or U().edgeBlocked(here, tile) ~= true)
end

local function standSquares(tile)
    local x, y = U().position(tile)
    local result = {}
    for _, offset in ipairs(STAND) do
        local candidate = U().gridSquare(x + offset[1], y + offset[2], 0)
        if standable(candidate) and (candidate == tile or U().edgeBlocked(candidate, tile) ~= true) then
            result[#result + 1] = candidate
        end
    end
    return result
end

Forager.besideSpot = besideSpot
Forager.standSquares = standSquares

local function walkedSince(actor, at)
    local previous = lastPick[actor]
    if not previous then return 1 end
    local dx, dy = at.x - previous.x, at.y - previous.y
    return math.sqrt(dx * dx + dy * dy)
end

local function nearPlayer(actor, player)
    if not player or U().sameFloor(actor, player) ~= true then return false end
    local distance = U().distance(actor, player)
    return distance ~= nil and distance <= SPEECH_RANGE
end

-- A line only when the player stands close enough to see the find, at most
-- one every three minutes per forager; a thrown-away poisoned find is always
-- worth a word.
local function speakFind(actor, player, report)
    local dialogue = SC.Dialogue
    if type(report) ~= "table" or not dialogue or type(dialogue.say) ~= "function"
        or not nearPlayer(actor, player) then return false end
    local current = U().nowMs()
    if current < (spokeAt[actor] or -math.huge) then return false end
    local topic, argument
    if report.empty == true then
        topic = "forage.empty"
    elseif report.discarded > 0 then
        topic = "forage.poison.discard"
    elseif report.kept > 0 then
        topic = HERB[report.catName] and "forage.found.herb" or FOOD[report.catName] and "forage.found.food"
            or "forage.found"
        argument = U().itemPhrase(report.items[1])
    end
    if not topic then return false end
    spokeAt[actor] = current + SPEECH_MS
    return pcall(dialogue.say, actor, topic, nil, argument and { argument } or nil)
end

Forager.speakFind = speakFind

local function release(job, id)
    if type(job.target) == "table" and job.target.spot then F().release(job.target.spot, id) end
end

-- Food goes to the kitchen shelves, everything else to the shelf the camp
-- sorter would choose (medicinal plants to Medical, dogbane and stones to
-- Crafting, seeds to Farming), then to General storage.
local function depositRows(item)
    local category = "general"
    if SC.BaseWork and type(SC.BaseWork.classifyItem) == "function" then
        local ok, value = pcall(SC.BaseWork.classifyItem, item)
        if ok and type(value) == "string" then category = value end
    end
    local rows, seen = {}, {}
    local function add(list)
        for _, row in ipairs(list) do
            if not seen[row] then seen[row], rows[#rows + 1] = true, row end
        end
    end
    if category == "food" or category == "fresh_food" then
        local preferred = Life().foodStorageCategory(item)
        add(Life().depositStorageRows(preferred))
        add(Life().depositStorageRows(preferred == "fresh_food" and "food" or "fresh_food"))
    else
        add(Life().depositStorageRows(category))
    end
    add(Life().depositStorageRows("general"))
    return rows
end

Forager.depositRows = depositRows

local function cancelStorageVisual(actor, state, reason)
    if state.storageVisual then
        local cancelled, detail = SC.NativeActions.cancelVisualOwned(actor, state.storageVisual, reason)
        if not cancelled then return false, detail end
    elseif state.visualAt then
        return false, "forager_storage_visual_unverified"
    end
    state.visualAt, state.storageVisual = nil, nil
    return true
end

local function nextFind(state)
    state.findIndex = state.findIndex + 1
    state.rows, state.deposit = nil, nil
end

local function findSource(actor, item, base)
    if not belongsToCampFind(item, U().idOf(actor), base.id)
        or SC.PersonalItems.ownedBy(item, actor) ~= true then return nil end
    return read(item, "getContainer")
end

local function storageContainer(actor, row, item)
    local container = Life().resolveContainer(row)
    if container and Life().storageAcceptsDeposit(row, container) == true
        and U().containerHasRoom(container, actor, item) == true then return container end
end

local function storeOne(actor, state, base, now)
    local deposit = state.deposit
    local item, row = deposit.item, deposit.row
    local source = findSource(actor, item, base)
    local reason
    if source ~= deposit.source then
        reason = "forager_cargo_changed"
    elseif row.category ~= deposit.category or storageContainer(actor, row, item) ~= deposit.container then
        reason = "base_storage_changed"
    elseif not state.visualAt and now - deposit.startedAt > STORE_APPROACH_MS then
        reason = "approach_timeout"
    else
        local working
        working, reason = SC.BaseWork.depositToStorage(actor, state, row, deposit.container, item,
            { storageCategory = deposit.category, source = source })
        state.storageVisual = state.visualAt and SC.NativeActions.visualToken(actor, "loot_container") or nil
        if working then
            if U().inventoryContains(deposit.container, item) then
                F().clearReceipt(item)
                state.visualAt, state.storageVisual = nil, nil
                nextFind(state)
            end
            return true, reason
        end
    end

    local cancelled, detail = cancelStorageVisual(actor, state, reason)
    if not cancelled then return true, detail end
    state.deposit = nil
    if source == nil then
        nextFind(state)
    elseif source ~= deposit.source then
        -- The player moved the find to a different carried bag. Re-select the
        -- destination with the new exact source after cancelling the old pose.
        state.rows = nil
    elseif Life().navigationFailure(reason) then
        -- The same route would fail for every other item headed to this shelf.
        state.unreachable[row] = true
    end
    return true, reason or "forager_storage_reselecting"
end

local function updateStore(actor, state, base)
    local current, id = U().nowMs(), U().idOf(actor)
    if current - state.startedAt > STORE_MS then return false, "forager_storage_unreachable", true end
    if not state.finds then
        local scan, complete = carriedFinds(actor, base, state.scan)
        if not complete then
            state.scan = scan
            return true, "forager_cargo_scanning"
        end
        state.finds, state.findIndex, state.unreachable, state.scan = scan.finds, 1, {}, nil
    end
    if state.deposit then return storeOne(actor, state, base, current) end

    -- Keep the candidate cursor between updates. One inaccessible shelf or
    -- unplaceable find must not hide other shelves and finds in this same bag.
    for _ = 1, STORE_CANDIDATES_PER_STEP do
        local item = state.finds[state.findIndex]
        if not item then
            if state.skippedFind then
                setStatus(id, "forager_storage_full")
                return false, "forager_storage_full_or_unavailable", true
            end
            setStatus(id, "forager_stored")
            return true, "forager_finds_stored", false, true
        end
        local source = findSource(actor, item, base)
        if not source then
            nextFind(state)
        else
            if not state.rows then state.rows, state.rowIndex = depositRows(item), 1 end
            local row = state.rows[state.rowIndex]
            if not row then
                state.skippedFind = true
                nextFind(state)
            else
                state.rowIndex = state.rowIndex + 1
                local container = not state.unreachable[row] and storageContainer(actor, row, item)
                if container then
                    state.deposit = { item = item, row = row, category = row.category,
                        source = source, container = container, startedAt = current }
                    return storeOne(actor, state, base, current)
                end
            end
        end
    end
    return true, "forager_storage_selecting"
end

local function finishVisit(actor, job, id, reason, failedSpot)
    if failedSpot then F().markFailed(job.target.spot, U().nowMs()) end
    release(job, id)
    visits[actor] = nil
    return true, reason, false, true
end

local function updatePick(actor, state, base, job)
    local at, id, current = job.target, U().idOf(actor), U().nowMs()
    local zoneData = F().zoneById(at.zone)
    local spot = zoneData and zoneData.forageIcons[at.spot]
    if type(spot) ~= "table" or spot.x ~= at.x or spot.y ~= at.y then
        return finishVisit(actor, job, id, "forager_spot_gone")
    end
    local open, closed = fieldOpen(actor)
    if not open then return finishVisit(actor, job, id, closed) end
    if not Life().withinWorkReach(at) then return finishVisit(actor, job, id, "forager_spot_outside_reach") end
    if not F().claim(spot.id, id, current) then return finishVisit(actor, job, id, "forager_spot_claimed") end
    if current - state.startedAt > VISIT_MS then
        return finishVisit(actor, job, id, "forager_spot_unreachable", true)
    end
    local tile = U().gridSquare(at.x, at.y, 0)
    if not tile then return finishVisit(actor, job, id, "forager_spot_unloaded", true) end
    if not besideSpot(actor, tile) then
        local stands = standSquares(tile)
        if #stands == 0 then return finishVisit(actor, job, id, "forager_spot_unreachable", true) end
        local moving, reason = SC.Navigation.requestAny(actor, stands, "walk", {
            action = "approach_forage", workCampOnly = true, workReach = true, arrivalDistance = 0.45,
        })
        if moving ~= true then return finishVisit(actor, job, id, "forager_spot_unreachable", true) end
        if reason ~= "arrived" or not besideSpot(actor, tile) then return true, "forager_approaching" end
    end
    local started, why = SC.NativeActions.startForaging(actor, {
        jobId = job.id, square = tile,
        validate = function()
            return Life().active() == base and Life().job(job.id) == job and job.reservedBy == id
                and (job.state == "reserved" or job.state == "active")
                and Life().withinWorkReach(at) and F().spotPresent(zoneData, spot)
                and besideSpot(actor, tile) and fieldOpen(actor) == true
        end,
        effect = function()
            local report, failure = F().take(actor, zoneData, spot, { owner = id, base = base.id },
                walkedSince(actor, at))
            if not report then return false, failure end
            state.report = report
            lastPick[actor] = { x = at.x, y = at.y }
            return true
        end,
    })
    if not started then
        return finishVisit(actor, job, id, why or "forager_pick_refused", why ~= "forage_player_pickup_pending")
    end
    return true, "forager_picking"
end

function Forager.update(actor, _, job, player)
    local base = Life().active()
    if not base or type(job) ~= "table" or type(job.target) ~= "table" then
        return false, "forager_job_invalid", true
    end
    local id = U().idOf(actor)
    local state = visits[actor]
    if not state or state.job ~= job then
        state = { job = job, startedAt = U().nowMs() }
        visits[actor] = state
    end
    local status, reason = SC.NativeActions.workActionStatus(actor, job.id)
    if status == "active" then return true, "forager_native_action" end
    if status == "different" then return false, "forager_worker_busy", true end
    if status == "completed" or status == "failed" then
        local okay, detail = SC.NativeActions.finishWork(actor)
        if not okay then return false, detail end
        if status == "failed" then
            return finishVisit(actor, job, id, reason or "forager_pick_failed", reason ~= "forage_player_pickup_pending")
        end
        setStatus(id, "forager_foraging")
        speakFind(actor, player, state.report)
        return finishVisit(actor, job, id, "forager_found")
    end
    if job.target.store then return updateStore(actor, state, base) end
    return updatePick(actor, state, base, job)
end

function Forager.cancel(actor, reason, job)
    local state = visits[actor]
    local jobId = job and job.id or state and state.job.id
    if not jobId then return true end
    local status = SC.NativeActions.workActionStatus(actor, jobId)
    if status == "active" or status == "completed" or status == "failed" then
        local cancelled, detail = SC.NativeActions.cancelWork(actor, reason)
        if not cancelled then return false, detail end
    end
    if state and state.job.id == jobId then
        local cancelled, detail = cancelStorageVisual(actor, state, reason)
        if not cancelled then return false, detail end
        visits[actor] = nil
    end
    local owned = job or state and state.job
    if owned then release(owned, U().idOf(actor)) end
    return true
end

-- Finds on a companion who no longer forages for this camp are its own again.
function Forager.reserved(item, data)
    local row = type(data) == "table" and data[F() and F().RECEIPT or "LF_ForageFind"] or nil
    local base = Life() and Life().active()
    return type(row) == "table" and base ~= nil and row.base == base.id
end

function Forager._resetForTests()
    visits = setmetatable({}, { __mode = "k" })
    nextPlanAt = setmetatable({}, { __mode = "k" })
    planCargo = setmetatable({}, { __mode = "k" })
    storeMode = setmetatable({}, { __mode = "k" })
    lastPick = setmetatable({}, { __mode = "k" })
    spokeAt = setmetatable({}, { __mode = "k" })
    surveys = setmetatable({}, { __mode = "k" })
    idleGround = setmetatable({}, { __mode = "k" })
    statuses = {}
end

if SC.CampJobs and SC.CampJobs.registerRolePlanner then
    SC.CampJobs.registerRolePlanner {
        name = "forager", role = "forager", rank = 40, owner = "ForagerWork",
        method = "ensureAutomaticJob", earlierAdmission = true,
    }
end

return Forager
