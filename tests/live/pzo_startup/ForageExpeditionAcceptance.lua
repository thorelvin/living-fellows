-- SPDX-License-Identifier: MIT
-- Disposable two-person outing. The real planner, travel, shared stock,
-- timed picks and camp delivery provide the evidence.
local s = { phase = "menu", dialogs = {}, count = -1, modes = {} }
local function ms() return getTimestampMs() end
local function write(name, value, append)
    local file = assert(getFileWriter(name, true, append == true))
    file:write(value .. "\n")
    file:close()
end
local function trace(...)
    local parts = { tostring(ms() - s.started) }
    for index = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(index, ...)):gsub("[\t\r\n]", " ")
    end
    local line = table.concat(parts, "\t")
    write("forage-expedition-trace.txt", line, true)
    print("LF_FORAGE169 " .. line)
end
local function finish(ok, reason)
    trace(ok and "PASS" or "FAIL", reason)
    write("forage-expedition-result.txt", "result=" .. (ok and "PASS" or "FAIL")
        .. "\nmode=" .. s.mode .. "\nfocus=" .. s.focus .. "\nreason=" .. tostring(reason))
    s.phase = "done"
end
local function screenshot(label)
    local name = "lf169-" .. label .. "-" .. tostring(ms()) .. ".png"
    local ok, why = pcall(function() getCore():TakeFullScreenshot(name) end)
    trace("screenshot", label, ok, name, why)
end
local function crew(SC)
    local result = {}
    for _, record in ipairs(SC.Registry.records()) do
        local actor = record.actor
        local order = actor and SC.Commands.peek(actor)
        if actor and order and order.recruited and not SC.GameplayUtil.isDead(actor)
            and SC.BaseLife.isInside(actor) then
            result[#result + 1] = { id = record.id, actor = actor }
        end
    end
    table.sort(result, function(a, b) return a.id < b.id end)
    return result[1] and result[2] and { result[1], result[2] } or nil
end
local function tryDispatch(SC)
    local base = SC.BaseLife.active()
    if not base then return end
    if s.birch then
        assert(ms() - s.started < 50000, "no legal drive stop found near the productive Oak St birch cluster")
    end
    s.crew = s.crew or crew(SC)
    if not s.crew then return end
    local turnHome = s.long and 3 or 9
    if s.timed then
        local clock = getGameTime()
        -- Load an ordinary itinerary timer that leaves time for the travel
        -- and two genuine picks. The production controller orders return.
        local elapsed = s.stockShort and 124 or s.travelMode == "drive" and 155 or 160
        turnHome = elapsed * 24 / (clock:getMinutesPerDay() * 60)
    end
    local options = { travelMode = s.travelMode, focus = s.focus, turnHomeAfterHours = turnHome,
        doctrine = "stealth", restockBaseDuty = false }
    local parkedCar
    if s.travelMode == "drive" then
        local parking = SC.ExpeditionCar.parkedCars(nil, true)
        local available, fingerprints = nil, {}
        for _, row in ipairs(parking or {}) do
            fingerprints[#fingerprints + 1] = table.concat({ row.sqlId, row.script,
                row.seats, tostring(row.fuel), tostring(row.unavailableReason), row.zone.id }, "/")
            if row.zone and row.seats >= #s.crew and not row.unavailableReason
                and (row.fuel or 0) > 0 and (not available or row.sqlId == 11) then
                available = row
            end
        end
        local fingerprint = table.concat(fingerprints, ";")
        if s.parkingFingerprint ~= fingerprint then
            trace("saved_camp_parking", fingerprint, available and available.sqlId)
            s.parkingFingerprint = fingerprint
        end
        if not available then
            assert(ms() - s.started < 23000, "fixture has no loaded, working two-seat car in a camp bay")
            return
        end
        options.vehicleSqlId, options.parkingZoneId = available.sqlId, available.zone.id
        parkedCar = available.vehicle
    end
    local preview, reason = SC.ExpeditionPrototype.previewForage(s.crew, options)
    if not preview then
        if s.previewReason ~= reason then trace("preview_pending", reason); s.previewReason = reason end
        if reason == "forest_scan_pending" or reason == "DATA_NOT_READY"
            or reason == "road_graph_unavailable" then return end
        if reason == "driver_needs_key_from_player" and parkedCar and not s.gaveKey then
            local U, player = SC.GameplayUtil, getSpecificPlayer(0)
            local keyId = (U.call(parkedCar, "getKeyId"))
            for _, item in ipairs(U.inventoryItemsDeep(U.inventory(player), 360, 12)) do
                local itemId = (U.call(item, "getKeyId"))
                if keyId ~= nil and itemId == keyId then
                    local target = U.inventory(s.crew[1].actor)
                    local moved, detail = U.transferItemVerified(item:getContainer(), target, item)
                    assert(moved == true and U.inventoryContains(target, item)
                        and SC.Driving.hasKey(s.crew[1].actor, parkedCar), tostring(detail or "exact key transfer failed"))
                    s.gaveKey = true
                    trace("gave_exact_saved_key", parkedCar:getSqlId(), s.crew[1].id, keyId)
                    return
                end
            end
        end
        error("forage preview: " .. tostring(reason))
    end
    if s.alternative and preview.workStop then
        local function nearKnownContact(at)
            return (at.x - 11941)^2 + (at.y - 6935)^2 <= 64^2
        end
        local knownContact = nearKnownContact(preview.site.anchor) or nearKnownContact(preview.workStop)
        local anchor = preview.site.anchor
        local oakBirch = preview.site.type == "BirchMixForest"
            and (anchor.x - 12071)^2 + (anchor.y - 6719)^2 <= 104^2
        if knownContact or s.birch and not oakBirch then
            -- The real survey retains control of route geometry and preflight.
            -- This fixture neither spawns nor interferes with any zombies.
            local x, y = SC.GameplayUtil.position(parkedCar)
            local parts = { options.parkingZoneId, tostring(options.vehicleSqlId) }
            for _, row in ipairs(s.crew) do parts[#parts + 1] = row.id end
            parts[#parts + 1] = options.vehicleSqlId .. "@" .. tostring(x) .. "," .. tostring(y)
            assert(SC.ExpeditionForests.reject(s.crew[1].actor, "forage_drive", preview.site.id,
                table.concat(parts, "|")), "preferred forage cluster unavailable after native preflight")
            trace(knownContact and "skipped_known_contact" or "different_birch_cluster",
                preview.site.id, preview.workStop.x, preview.workStop.y)
            return
        end
    end
    s.site = preview.site
    if s.seedNativeStock then
        assert(s.site.id == "forest:11695:6719:FarmForest", "quiet native stock fixture did not select Cabin Road")
    end
    assert(SC.ExpeditionForests.forageOutsideCamp(base, s.site.anchor.x, s.site.anchor.y), "site too close to camp")
    trace("site", s.site.id, s.site.type, s.site.label, s.site.distance,
        preview.workStop and preview.workStop.x, preview.workStop and preview.workStop.y)
    options.expectedSiteId = s.site.id
    local started, failure = SC.ExpeditionPrototype.startForage(s.crew, options)
    assert(started == true, "forage dispatch: " .. tostring(failure))
    trace("departed", s.crew[1].id, s.crew[2].id, "turnHomeAfterHours=" .. turnHome)
    if SC.UI and SC.UI.instance then SC.UI.instance:setCollapsed(true) end
    if ISUIHandler and ISUIHandler.setVisibleAllUI then ISUIHandler.setVisibleAllUI(false) end
    trace("screenshot_ui_hidden")
    s.phase, s.initial = "outing", {}
    for _, row in ipairs(s.crew) do s.initial[row.id] = row.actor:getXp():getXP(Perks.PlantScavenging) end
end
local function seedQuietStock(SC, mission)
    local scout = mission.scout
    local center = assert(scout.vehicle.sitePoint or scout.vehicle.siteStop)
    local manager = assert(ISSearchManager.getManager(getSpecificPlayer(0)))
    local used, seeded = {}, {}
    local pockets = { { x = 11694, y = 6718 } }
    if not s.stockShort then pockets[2] = { x = 11714, y = 6738 } end
    for _, pocket in ipairs(pockets) do
        local added
        for dx = -2, 2 do
            for dy = -2, 2 do
                local x, y = pocket.x + dx, pocket.y + dy
                local square = SC.GameplayUtil.gridSquare(x, y, 0)
                local zone = square and square:isOutside() and SC.Forage.zoneAt(x, y) or nil
                if not added and zone and zone.name == "FarmForest" and not used[zone.id]
                    and SC.ForageExpedition.inRange(center, { x = x, y = y, z = 0 }) then
                    for _, itemType in ipairs({ "Base.TreeBranch2", "Base.Twigs", "Base.Stone2" }) do
                        local def = forageSystem.itemDefs[itemType]
                        local category = def and def.categories[1]
                        local item = { itemType = itemType, catName = category }
                        if def and forageSystem.isValidSquare(square, def, forageSystem.catDefs[category])
                            and SC.Forage.canTake(s.crew[1].actor, zone, item)
                            and SC.Forage.canTake(s.crew[2].actor, zone, item) then
                            local previous, before = {}, SC.Forage.stock(zone)
                            for id in pairs(zone.forageIcons) do previous[id] = true end
                            for _ = 1, 64 do
                                if SC.Forage.stock(zone) > 0 then break end
                                forageSystem.fillZone(zone)
                            end
                            if SC.Forage.stock(zone) > 0 then
                                manager:createSpecificIcon(square, itemType, zone, false, false, 1)
                                for id, icon in pairs(zone.forageIcons) do
                                    if not previous[id] and icon.itemType == itemType then
                                        trace("scripted_native_forage_icon", zone.id, id, itemType, x, y,
                                            before, SC.Forage.stock(zone))
                                        seeded[#seeded + 1] = { zone = zone, id = id }
                                        used[zone.id], added = true, true
                                        break
                                    end
                                end
                            end
                            if added then break end
                        end
                    end
                end
            end
            if added then break end
        end
        assert(added, "could not place a valid stock icon in each loaded FarmForest pocket")
    end
    s.seededIcons = seeded
end

local function outing(SC, mission)
    local scout = mission.scout
    assert(scout and scout.forage and scout.search.request.category == "forage", "active forage plan missing")
    if s.seedNativeStock and not s.seededIcons and scout.vehicle.state == "parked_at_site"
        and scout.phase == "outbound" then
        seedQuietStock(SC, mission)
    end
    local phase = scout.vehicle and scout.vehicle.leg .. ":" .. scout.vehicle.state .. ":" .. scout.phase or scout.phase
    if phase ~= s.priorPhase then
        trace("phase", phase, scout.vehicle and scout.vehicle.blocker, scout.search.endReason)
        s.priorPhase = phase
    end
    if scout.phase == "searching" and not s.pickingScreenshot then
        local status = SC.NativeActions.workActionStatus(mission.leader.actor, "forage:" .. mission.radioSession)
        if status == "active" then
            screenshot("native-pick")
            s.pickingScreenshot = true
        end
    end
    local count = #scout.search.acquisitions
    if count ~= s.count then
        for index = math.max(1, s.count + 1), count do
            local row = scout.search.acquisitions[index]
            trace("find", row.memberId, row.itemType, row.source.x, row.source.y, row.id)
        end
        s.count = count
    end
    if s.alternative and scout.phase == "searching" and not s.recallChecked and count >= 2 then
        local finders = {}
        for _, row in ipairs(scout.search.acquisitions) do finders[row.memberId] = true end
        if finders[s.crew[1].id] and finders[s.crew[2].id] then
            s.recallChecked = true
            local player = getSpecificPlayer(0)
            local reader, receiver = player:getEquipedRadio(), mission.leader.actor:getEquipedRadio()
            local readerData, receiverData = reader and reader:getDeviceData(), receiver and receiver:getDeviceData()
            if readerData and receiverData and readerData:getChannel() == receiverData:getChannel()
                and readerData:getIsTurnedOn() and receiverData:getIsTurnedOn() then
                local sent, reason = SC.ExpeditionPrototype.sendRadioOrder(player, "return_now", "now")
                trace("existing_radio_recall", sent, reason)
            else
                trace("continue_natural_return", "fixture has no ready pair of radios")
            end
        end
    end
    if s.travelMode == "drive" and scout.vehicle and scout.vehicle.leg == "home"
        and not s.trunkReceipt then
        local car = SC.Vehicle.loadedBySqlId(scout.vehicle.sqlId)
        local _, trunk
        if car then _, trunk = SC.Vehicle.cargoPart(car) end
        if trunk then
            local items = trunk:getItems()
            local wanted = {}
            for _, row in ipairs(scout.search.acquisitions) do wanted[row.id] = true end
            for index = 0, math.min(items:size(), 128) - 1 do
                local exact = SC.GameplayUtil.itemStableId(items:get(index), false)
                if exact and wanted[exact] then
                    s.trunkReceipt = exact
                    trace("exact_in_trunk", exact)
                    break
                end
            end
        end
    end
    if ms() >= (s.nextTripStatus or 0) then
        s.nextTripStatus = ms() + 10000
        local leader = mission.leader.actor
        local peer = s.crew[2].actor
        local first, second = SC.Navigation.status(leader), SC.Navigation.status(peer)
        trace("crew", leader:getX(), leader:getY(), peer:getX(), peer:getY(),
            first and first.pathReason, second and second.pathReason,
            mission.technicalIssue and mission.technicalIssue.reason, getGameTime():getTimeOfDay())
    end
end
local function settled(SC)
    local debrief = SC.ExpeditionPrototype.lastDebrief()
    if not debrief or not debrief.forage then return end
    local counts, members, names = {}, {}, {}
    for _, row in ipairs(debrief.acquisitions) do
        counts[row.itemType] = (counts[row.itemType] or 0) + 1
        members[row.memberId] = true
    end
    for kind, count in pairs(counts) do names[#names + 1] = kind .. "=" .. count end
    table.sort(names)
    local delivered = debrief.integration and SC.ExpeditionIntegration.summary(debrief.integration)
    if s.priorStored ~= (delivered and delivered.stored) then
        trace("camp", delivered and delivered.stored, delivered and delivered.carried, delivered and delivered.trunkPending)
        s.priorStored = delivered and delivered.stored
    end
    if not delivered or delivered.pending > 0 then return end
    if not s.reportOpenedAt then
        -- Re-enable the renderer and open only the report. The stock handler
        -- already hid each unrelated panel individually for the pick shot.
        if UIManager and UIManager.setVisibleAllUI then UIManager.setVisibleAllUI(true) end
        local root = SC.UI.open("expeditions", s.crew[1].id)
        local detail = assert(root and root.detail, "expedition report panel unavailable")
        local toggle
        for _, child in ipairs(detail.content and detail.content.childrenInOrder or {}) do
            if child.scExpeditionAction == "toggle_reports" then toggle = child; break end
        end
        local reportY = toggle and toggle:getY()
        if not detail.expeditionDraft.showReports then
            SC.UIExpeditions.onButton(detail, toggle or { scExpeditionAction = "toggle_reports" })
        end
        if reportY and detail.content then
            local maximum = math.max(0, detail.lastContentHeight - detail.content:getHeight())
            detail.content:setYScroll(-math.min(maximum, math.max(0, reportY - 12)))
        end
        s.reportOpenedAt = ms()
        return
    elseif ms() < s.reportOpenedAt + 500 then return end
    screenshot("camp-report")
    trace("report", debrief.endReason, debrief.forage.discarded, #debrief.returnedIds,
        delivered.stored, table.concat(names, ";"), debrief.notesTripId)
    assert(debrief.integration.kind == "forage", "report lost forage kind")
    assert(debrief.forage.focus == s.focus and debrief.forage.site.id == s.site.id, "report lost focus or site")
    assert(debrief.notesTripId, "report did not publish map receipts")
    if s.travelMode == "drive" then assert(s.trunkReceipt, "found no exact forage receipt in the return trunk") end
    if s.seedNativeStock then
        assert(s.seededIcons and #s.seededIcons == (s.stockShort and 1 or 2), "expected native fixture icons were not created")
        for _, icon in ipairs(s.seededIcons) do
            assert(icon.zone.forageIcons[icon.id] == nil, "a seeded native icon remained after the expedition")
        end
    end
    if s.stockShort then
        assert(#debrief.acquisitions >= 1, "no real native find was acquired before the timed return")
    else
        assert(members[s.crew[1].id] and members[s.crew[2].id], "did not obtain real finds from both companions")
    end
    assert(#debrief.returnedIds == #debrief.acquisitions and delivered.stored == #debrief.acquisitions,
        "not all exact finds credited and stored")
    for _, row in ipairs(s.crew) do
        local xp = row.actor:getXp():getXP(Perks.PlantScavenging) - s.initial[row.id]
        trace("forage_xp", row.id, xp)
        if members[row.id] then assert(xp > 0, "native forage XP did not increase for the finder") end
    end
    finish(true, s.stockShort and "native pick, exact trunk load and camp delivery" or
        "both companions gathered, returned and stored the exact finds")
end
local function tick()
    local SC = LivingFellows
    if not SC or not SC.ExpeditionPrototype or not SC.ForageExpedition or ms() < s.started + 2500 then return end
    assert(ms() < s.started + s.duration * 1000, "timeout in " .. s.phase .. ":" .. tostring(s.priorPhase))
    if s.phase == "load" then return tryDispatch(SC) end
    local mission = SC.ExpeditionPrototype.current()
    if mission then return outing(SC, mission) end
    return settled(SC)
end
Events.OnMainMenuEnter.Add(function()
    MainScreen.continueLatestSave("Rising", "2026-12-03_16-34-32")
end)
Events.OnGameStart.Add(function()
    local mode = getFileReader("foraging-mode.txt", false)
    s.mode = mode and mode:readLine() or "straight"
    s.stockShort = s.mode == "drive-stock-short"
    s.timed = s.mode:sub(-6) == "-timed" or s.stockShort
    s.birch = s.mode == "drive-birch"
    s.seedNativeStock = s.mode == "drive-stock" or s.stockShort
    s.alternative = s.mode == "drive-alt" or s.birch or s.seedNativeStock
    s.long = s.mode:sub(-5) == "-long" or s.alternative
    s.travelMode = s.alternative and "drive" or s.timed and s.mode:sub(1, -7)
        or s.long and s.mode:sub(1, -6) or s.mode
    local focus = mode and mode:readLine()
    s.focus = focus and focus ~= "" and focus or "anything"
    s.duration = tonumber(mode and mode:readLine()) or 350
    if mode then mode:close() end
    s.started, s.phase = ms(), "load"
    setGameSpeed(1)
    getGameTime():setTimeOfDay(12)
    trace("world", getGameTime():getTimeOfDay(), getGameTime():getMonth())
end)
Events.OnRenderTick.Add(function()
    local menu = MainScreen and MainScreen.instance
    local dialog = menu and menu.checkSavefileModal
    if dialog and dialog.yes and not s.dialogs[dialog] then
        s.dialogs[dialog] = true
        dialog:onClick(dialog.yes)
    end
    if s.phase == "menu" or s.phase == "done" then return end
    local now = ms()
    if now < (s.nextTick or 0) then return end
    s.nextTick = now + 180
    local ok, why = pcall(tick)
    if not ok then finish(false, why) end
end)
