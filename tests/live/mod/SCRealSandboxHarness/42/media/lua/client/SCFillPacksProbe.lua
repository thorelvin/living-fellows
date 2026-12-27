-- SPDX-License-Identifier: MIT
-- Disposable camp clone. The probe picks a loaded building near the camp (or
-- takes the one it is given), puts tins and nails in its cupboards, keeps
-- zombies away and sends two companions for one tin. After that it only
-- watches: they should go on until their packs are full and bring it all home.
local Probe = {}
local STOCK = { "Base.TinnedBeans", "Base.CannedCorn", "Base.NailsBox", "Base.TinnedBeans", "Base.TinnedSoup" }

local function quiet(H, U, record)
    local list = getCell():getZombieList()
    for index = list:size() - 1, 0, -1 do
        local zombie = list:get(index)
        local near = U.distance(H.player, zombie) < 90
        for _, member in ipairs(record or {}) do
            if member.actor and U.distance(member.actor, zombie) < 60 then near = true end
        end
        if near then zombie:removeFromWorld(); zombie:removeFromSquare() end
    end
end

local function cupboards(bounds, U)
    local found = {}
    for x = bounds.x, bounds.x2 do
        for y = bounds.y, bounds.y2 do
            local square = U.gridSquare(x, y, 0)
            local objects = square and square:getObjects()
            for index = 0, (objects and objects:size() or 0) - 1 do
                local object = objects:get(index)
                local container = object:getContainer()
                if container and not U.instanceOf(object, "IsoDeadBody") and square:getRoom() then
                    for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                        local stand = U.gridSquare(x + offset[1], y + offset[2], 0)
                        if stand and U.isSquareFree(stand) and not square:isBlockedTo(stand) then
                            found[#found + 1] = { object = object, container = container }
                            break
                        end
                    end
                end
            end
        end
    end
    return found
end

local function choosePlace(H, SC, U)
    local x, y = U.position(H.player)
    local given = H.config.fill_packs_place
    local best
    for _, place in ipairs(SC.ExpeditionPlaces.nearby(math.floor(x), math.floor(y), 90, 256, true) or {}) do
        local b = place.bounds
        local own = SC.BaseLife.isInside({ x = math.floor((b.x + b.x2) / 2), y = math.floor((b.y + b.y2) / 2), z = 0 })
            or SC.BaseLife.isInside({ x = b.x, y = b.y, z = 0 }) or SC.BaseLife.isInside({ x = b.x2, y = b.y2, z = 0 })
        if place.groundFloor and not own and (given == "near" or given == place.id) then
            local rows = cupboards(b, U)
            if #rows >= 4 and (not best or place.distanceSq < best.place.distanceSq) then
                best = { place = place, rows = rows }
            end
        end
    end
    return best
end

local function shelves(H, SC, U)
    local free, base = {}, SC.BaseLife.active()
    base.storages = {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" then
            for _, row in ipairs(cupboards({ x = zone.x1, y = zone.y1, x2 = zone.x2, y2 = zone.y2 }, U)) do
                local container = row.container
                if #free < 6 and zone.z == 0
                    and container:getEffectiveCapacity(H.player) - container:getCapacityWeight() > 12 then
                    free[#free + 1] = row
                end
            end
        end
    end
    -- A camp with a shelf for everything a search crew may bring.
    local kinds = { "food", "construction", "tools", "general", "clothing", "food" }
    for index, row in ipairs(free) do
        local category = kinds[index]
        local marked, storage = SC.BaseLife.registerStorage(row.object, category, row.container)
        print("SC_REAL_SANDBOX|FILL_PACKS|shelf category=" .. category .. " marked=" .. tostring(marked)
            .. " id=" .. tostring(type(storage) == "table" and storage.id or storage))
    end
    return #free
end

local function watchDelivery(SC, fixture)
    local I = SC.ExpeditionIntegration
    local wants, update = I.wants, I.update
    local trace = {}
    for _, member in ipairs(fixture.crew) do trace[member.id] = {} end
    local function observation(record, actor)
        if record and record.tripId == fixture.trip and actor then
            return trace[SC.GameplayUtil.idOf(actor)]
        end
    end
    I.wants = function(record, actor, recovery)
        local ready = wants(record, actor, recovery)
        local row = observation(record, actor)
        if row then row.ready, row.polledAt = ready, SC.GameplayUtil.nowMs() end
        return ready
    end
    I.update = function(record, actor)
        local handled, reason, extra = update(record, actor)
        local row = observation(record, actor)
        if row then row.handled, row.reason, row.updatedAt = handled, reason, SC.GameplayUtil.nowMs() end
        return handled, reason, extra
    end
    fixture.trace = trace
    fixture.stopTrace = function() I.wants, I.update = wants, update end
end

local function logDelivery(SC, U, fixture, delivery, elapsed)
    local pending, unresolved = {}, {}
    for _, row in ipairs(delivery and delivery.items or {}) do
        if not row.stored then
            pending[row.id] = row
            if row.reason then unresolved[#unresolved + 1] = row.id .. ":" .. row.itemType .. ":" .. row.reason end
        end
    end
    local commandSerials = {}
    for _, member in ipairs(delivery and delivery.members or {}) do commandSerials[member.id] = member.commandSerial end
    local crew = {}
    for _, member in ipairs(fixture.crew) do
        local actor = member.actor
        local trace = fixture.trace[member.id]
        local command = actor and SC.Commands.peek(actor) or {}
        local decision = actor and SC.Decision.peek(actor) or {}
        local senses = actor and SC.Senses.cached(actor) or {}
        local carried, returned = 0, 0
        for _, item in ipairs(actor and U.inventoryItemsDeep(U.inventory(actor), 2048, 64) or {}) do
            local row = pending[U.itemStableId(item, false)]
            if row and row.itemType == U.itemType(item) then
                carried = carried + 1
                if row.returned then returned = returned + 1 end
            end
        end
        local camp = actor and (SC.BaseLife.isInside(actor) or SC.BaseLife.isInside(actor, "parking")) or false
        local reach = actor and SC.BaseLife.withinWorkReach(actor) or false
        crew[#crew + 1] = string.format(
            "%s order=%s serial=%s/%s camp=%s reach=%s carried=%d returned=%d threats=%s decision=%s/%s ready=%s pollAt=%s update=%s/%s updateAt=%s",
            member.id, tostring(command.order), tostring(command.commandSerial), tostring(commandSerials[member.id]),
            tostring(camp), tostring(reach), carried, returned, tostring(senses.threatCount),
            tostring(decision.current), tostring(decision.intent), tostring(trace.ready), tostring(trace.polledAt),
            tostring(trace.handled), tostring(trace.reason), tostring(trace.updatedAt))
    end
    print("SC_REAL_SANDBOX|FILL_PACKS|" .. elapsed .. "ms delivery=" .. tostring(delivery ~= nil)
        .. " " .. table.concat(crew, " | ") .. " receiptReasons=" .. table.concat(unresolved, ","))
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local E = SC.Expedition
    local elapsed = current - H.phaseStartedAt
    local fixture = H.fillPacksFixture
    if H.phase == "fill_packs_setup" then
        -- The test saves have a mod with no weight limit, so the player may be far too loaded.
        H.player:getInventory():clear()
        local crew = {}
        for _, record in ipairs(SC.Registry.records()) do
            local state = record.actor and SC.Commands.peek(record.actor)
            if state and state.recruited and SC.BaseLife.isInside(record.actor)
                and not record.actor:isDead() then
                crew[#crew + 1] = record
                if #crew == 2 then break end
            end
        end
        if #crew < 2 and elapsed < 25000 then return end
        local site = #crew == 2 and choosePlace(H, SC, U)
        if not site then
            result("FAIL", "fill_packs_fixture", "crew=" .. #crew .. " and no loaded building with four cupboards")
            setPhase("finish", current)
            return
        end
        quiet(H, U, crew)
        local shelfCount = shelves(H, SC, U)
        for index, row in ipairs(site.rows) do
            for _ = 1, 6 do row.container:AddItem(STOCK[(index - 1) % #STOCK + 1]) end
            row.container:setExplored(true)
        end
        for _, member in ipairs(crew) do
            local stats = member.actor:getStats()
            stats:set(CharacterStat.HUNGER, 0); stats:set(CharacterStat.THIRST, 0); stats:set(CharacterStat.FATIGUE, 0)
        end
        local accepted, mission = E.startAtPlace(crew, site.place.id, "search", {
            travelMode = "straight", turnHomeAfterHours = 3,
            request = { category = "food", quantity = 1, fillPacks = H.config.fill_packs_off ~= "true" or nil },
        })
        if not check("fill_packs_dispatch", accepted == true and type(mission) == "table",
            "building " .. site.place.id .. " at " .. math.floor(math.sqrt(site.place.distanceSq)) .. " m, "
            .. #site.rows .. " cupboards, " .. shelfCount .. " camp shelves: " .. tostring(mission)) then
            setPhase("finish", current)
            return
        end
        H.fillPacksFixture = { trip = mission.radioSession, crew = crew }
        watchDelivery(SC, H.fillPacksFixture)
        setPhase("fill_packs_watch", current)
        return
    end

    if current - (fixture.nextAt or 0) < 500 then return end
    fixture.nextAt = current
    quiet(H, U, fixture.crew)
    local loads = {}
    for _, member in ipairs(fixture.crew) do
        if member.actor then
            local weight, capacity = U.inventoryLoad(member.actor)
            loads[#loads + 1] = string.format("%.1f/%.1f%s", weight, capacity,
                SC.Logistics.expeditionPackFull(member.actor) and " full" or "")
        end
    end
    local active = E.current()
    local scout = active and active.scout
    local search = scout and scout.search
    local debrief = not active and E.lastDebrief() or nil
    local delivery = debrief and debrief.integration
    local issued = delivery and delivery.tripId == fixture.trip
    local stored = 0
    for _, item in ipairs(issued and delivery.items or {}) do if item.stored then stored = stored + 1 end end
    local line = "phase=" .. tostring(scout and scout.phase or active and "manual" or "home")
        .. " acquired=" .. tostring(search and #search.acquisitions) .. " end=" .. tostring(search and search.endReason
            or debrief and debrief.endReason) .. " stored=" .. stored .. " loads=" .. table.concat(loads, ", ")
    if line ~= fixture.line then
        print("SC_REAL_SANDBOX|FILL_PACKS|" .. elapsed .. "ms " .. line)
        fixture.line = line
    end
    if search and #search.acquisitions > (fixture.most or 0) then fixture.most = #search.acquisitions end
    if not active then
        local receipts = debrief and debrief.acquisitions or {}
        local home = issued and #receipts > 0 and stored == #delivery.items and #delivery.items == #receipts
        if line ~= fixture.deliveryLine or elapsed >= (fixture.nextDeliveryLog or 0) then
            logDelivery(SC, U, fixture, issued and delivery or nil, elapsed)
            fixture.deliveryLine, fixture.nextDeliveryLog = line, elapsed + 5000
        end
        if not home and elapsed <= 720000 then return end
        local cargoDetail = stored .. " of " .. #receipts .. " items on camp shelves after " .. elapsed .. "ms"
        local endDetail = "ended with " .. tostring(debrief and debrief.endReason) .. " after " .. #receipts .. " items"
        if H.config.fill_packs_off == "true" then
            check("fill_packs_stopped_at_quantity", #receipts == 1 and debrief.endReason == "quantity_met", endDetail)
            check("fill_packs_requested_cargo_returned", home and #receipts == 1, cargoDetail)
        else
            check("fill_packs_kept_going", (fixture.most or 0) > 1 and #receipts > 1
                and (debrief.endReason == "capacity_full" or debrief.endReason == "search_deadline"), endDetail)
            check("fill_packs_extra_cargo_returned", home and #receipts > 1, cargoDetail)
        end
        fixture.stopTrace()
        setPhase("finish", current)
    elseif elapsed > 720000 then
        result("FAIL", "fill_packs_completion", line)
        fixture.stopTrace()
        setPhase("finish", current)
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCFillPacksProbe = Probe
