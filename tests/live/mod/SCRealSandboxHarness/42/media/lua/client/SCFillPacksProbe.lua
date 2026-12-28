-- SPDX-License-Identifier: MIT
-- Disposable camp clone. The probe picks a loaded building near the camp (or
-- takes the one it is given), puts tins and nails in its cupboards, keeps
-- zombies away and sends two companions for one tin. After that it only
-- watches: they should go on until their packs are full and bring it all home.
local Probe = {}
local STOCK = { "Base.TinnedBeans", "Base.CannedCorn", "Base.NailsBox", "Base.TinnedBeans", "Base.TinnedSoup" }
local OVERFLOW_STOCK = { "Base.TinnedBeans", "Base.NailsBox", "Base.Hammer",
    "Base.Screwdriver", "Base.Rope", "Base.WeldingMask" }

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
    local free, seen, base = {}, {}, SC.BaseLife.active()
    local overflow = H.config.fill_packs_overflow == "true"
    base.storages = {}
    if overflow then
        for index = #base.zones, 1, -1 do
            local zone = base.zones[index]
            if zone.kind == "sorting_floor" then
                local removed, why = SC.BaseLife.removeZone(zone.id)
                if not removed then return nil, why end
            end
        end
    end
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" then
            for _, row in ipairs(cupboards({ x = zone.x1, y = zone.y1, x2 = zone.x2, y2 = zone.y2 }, U)) do
                local container = row.container
                if #free < 6 and zone.z == 0 and not seen[container]
                    and container:getEffectiveCapacity(H.player) - container:getCapacityWeight() > 12 then
                    seen[container] = true
                    free[#free + 1] = row
                end
            end
        end
    end
    -- A camp with a shelf for everything a search crew may bring.
    local kinds = overflow and { "food", "construction", "food", "construction", "food", "construction" }
        or { "food", "construction", "tools", "general", "clothing", "food" }
    local markedKinds, count = {}, 0
    for index, row in ipairs(free) do
        local category = kinds[index]
        local marked, storage = SC.BaseLife.registerStorage(row.object, category, row.container)
        if marked then markedKinds[category], count = true, count + 1 end
        print("SC_REAL_SANDBOX|FILL_PACKS|shelf category=" .. category .. " marked=" .. tostring(marked)
            .. " id=" .. tostring(type(storage) == "table" and storage.id or storage))
    end
    if overflow and not (markedKinds.food and markedKinds.construction) then
        return nil, "fixture needs both Food and Construction storage"
    end
    return count
end

local function exactOverflowDelivery(SC, U, fixture, delivery, receipts)
    local seen, pending, packed = {}, {}, 0
    local base = SC.BaseLife.active()
    for _, row in ipairs(delivery.items) do pending[row.id] = row end
    local valid = true
    for _, receipt in ipairs(receipts) do
        local row = pending[receipt.id]
        if not row or row.itemType ~= receipt.itemType then valid = false end
    end
    local function record(item, storageId, overflow)
        local id = U.itemStableId(item, false)
        local row = pending[id]
        if not row then return true end
        if seen[id] or U.itemType(item) ~= row.itemType then return false end
        seen[id] = true
        local destination = row.destination
        if overflow then
            return row.released and not row.stored and destination and destination.kind == "sorting_floor"
                and destination.zoneId == overflow.id and destination.x == overflow.x1
                and destination.y == overflow.y1 and destination.z == overflow.z
        end
        return row.stored and row.storageId == storageId
    end
    for _, member in ipairs(fixture.crew) do
        for _, item in ipairs(U.inventoryItemsDeep(U.inventory(member.actor), 2048, 64)) do
            if pending[U.itemStableId(item, false)] then packed = packed + 1 end
        end
    end
    for _, storage in ipairs(SC.BaseLife.storageRows()) do
        local container = SC.BaseLife.resolveContainer(storage)
        for _, item in ipairs(U.inventoryItems(container, 2048)) do
            if not record(item, storage.id) then valid = false end
        end
    end
    for _, overflow in ipairs(base and base.zones or {}) do
        if overflow.lootOverflow then
            local square = U.gridSquare(overflow.x1, overflow.y1, overflow.z)
            local objects = square and square:getWorldObjects()
            local size = objects and objects:size()
            if not size or size > 4096 then return false, packed end
            for index = 0, size - 1 do
                local wrapper = objects:get(index)
                local item = wrapper and wrapper:getItem()
                if not item or not record(item, nil, overflow) then valid = false end
            end
        end
    end
    local found = 0
    for _ in pairs(seen) do found = found + 1 end
    return valid and packed == 0 and found == #delivery.items, packed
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
    local previousRouteTrace = I.traceStorageRoutes
    I.traceStorageRoutes = true
    fixture.stopTrace = function()
        I.wants, I.update, I.traceStorageRoutes = wants, update, previousRouteTrace
    end
end

local function logStorageRoute(integration, delivery, member, elapsed)
    if not integration.storageRouteProgress then return end
    local route, receipt = integration.storageRouteProgress(delivery, member.actor)
    if not route then return end
    local shelves, rejections = {}, {}
    for _, shelf in ipairs(route.shelves or {}) do
        local sides = {}
        for _, side in ipairs(shelf.sides) do
            sides[#sides + 1] = string.format("%d,%d,%d:%s%s", side.x, side.y, side.z,
                side.access, side.blocker and "/" .. side.blocker or "")
        end
        shelves[#shelves + 1] = string.format("%s@%s targets=%d sides=[%s]",
            shelf.id, shelf.square, shelf.targets, table.concat(sides, " "))
    end
    for reason, count in pairs(route.rejections or {}) do
        rejections[#rejections + 1] = tostring(reason) .. "=" .. tostring(count)
    end
    table.sort(rejections)
    print(string.format("SC_REAL_SANDBOX|FILL_PACKS|%dms delivery=true storageRoute carrier=%s receipt=%s"
        .. " origin=%s starts=%d restarts=%d candidates=%d batch=%s receiptMs=%s surveyMs=%s idleMs=%s nodes=%d/1800"
        .. " progress=%d sliceMs=%s yield=%s search=%s result=%s rejections=[%s] shelves=[%s]",
        elapsed, member.id, receipt, tostring(route.origin), route.starts or 0, route.restarts or 0,
        route.candidates or 0, tostring(route.batch), tostring(route.receiptAge), tostring(route.age),
        tostring(route.idle), route.expanded or 0,
        route.progress or 0, tostring(route.sliceMs), tostring(route.yield), tostring(route.searchReason), tostring(route.result),
        table.concat(rejections, " "), table.concat(shelves, " | ")))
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
        if delivery then logStorageRoute(SC.ExpeditionIntegration, delivery, member, elapsed) end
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
        local shelfCount, why = shelves(H, SC, U)
        if not shelfCount then
            result("FAIL", "fill_packs_fixture", tostring(why))
            setPhase("finish", current)
            return
        end
        local overflow = H.config.fill_packs_overflow == "true"
        for index, row in ipairs(site.rows) do
            for n = 1, 6 do
                local item = overflow and OVERFLOW_STOCK[n] or STOCK[(index - 1) % #STOCK + 1]
                row.container:AddItem(item)
            end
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
    local stored, dropped = 0, 0
    local overflow = H.config.fill_packs_overflow == "true" and H.config.fill_packs_off ~= "true"
    for _, item in ipairs(issued and delivery.items or {}) do
        if item.stored then stored = stored + 1
        elseif item.released and item.destination then dropped = dropped + 1 end
    end
    local line = "phase=" .. tostring(scout and scout.phase or active and "manual" or "home")
        .. " acquired=" .. tostring(search and #search.acquisitions) .. " end=" .. tostring(search and search.endReason
            or debrief and debrief.endReason) .. " stored=" .. stored .. " floor=" .. dropped
        .. " loads=" .. table.concat(loads, ", ")
    if line ~= fixture.line then
        print("SC_REAL_SANDBOX|FILL_PACKS|" .. elapsed .. "ms " .. line)
        fixture.line = line
    end
    if search and #search.acquisitions > (fixture.most or 0) then fixture.most = #search.acquisitions end
    if not active then
        local receipts = debrief and debrief.acquisitions or {}
        local home = issued and #receipts > 0 and stored + (overflow and dropped or 0) == #delivery.items
            and #delivery.items == #receipts
        local packed
        if overflow and issued and (home or elapsed > 720000) then
            local exact
            exact, packed = exactOverflowDelivery(SC, U, fixture, delivery, receipts)
            home = home and exact and dropped > 0 and stored > 0
        end
        if line ~= fixture.deliveryLine or elapsed >= (fixture.nextDeliveryLog or 0) then
            logDelivery(SC, U, fixture, issued and delivery or nil, elapsed)
            fixture.deliveryLine, fixture.nextDeliveryLog = line, elapsed + 5000
        end
        if not home and elapsed <= 720000 then return end
        local cargoDetail = stored .. " shelved, " .. dropped .. " dropped, " .. #receipts
            .. " acquired after " .. elapsed .. "ms"
        if overflow then cargoDetail = cargoDetail .. ", " .. tostring(packed) .. " receipts in packs" end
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
