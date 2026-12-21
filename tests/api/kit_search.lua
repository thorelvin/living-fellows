-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local World = SC_ADDON_KIT_WORLD_TOOLS
local Search = {}
SC_ADDON_KIT_SEARCH = Search

local checkpoint, crewId = "SC_ADDON_KIT_SEARCH_WORLD", "sc-kit-search"
local expedition, supply = SC.Expedition, SC.SupplyCategories

local function bootWorld()
    local world = World.open()
    local crew = world.actor(crewId, true)
    local camp, shelf = { id = "camp:1" }, { id = "kit-marked-storage", container = world.container() }
    world.replace(SC.BaseLife, "active", function() return camp end)
    world.replace(SC.BaseLife, "isInside", function() return true end)
    world.replace(SC.BaseLife, "depositStorageRows", function() return { shelf } end)
    world.replace(SC.BaseLife, "resolveContainer", function(row) return row.container end)
    world.replace(SC.BaseLife, "resolveObject", nil)
    world.replace(SC.BaseLife, "storageAcceptsDeposit", function() return true end)
    world.replace(SC.BaseWork, "classifyItem", function() return "general", false end)
    world.replace(SC.BaseWork, "depositToStorage", function(actor, _, row, container, item)
        assert(row == shelf and container == shelf.container)
        local accepted, reason = SC.WorkTransport.transferVerified(actor.inventory, container, item, actor)
        return accepted, accepted and "base_supply_returned" or reason
    end)

    local function release()
        world.slot = nil
        return true
    end
    world.replace(SC, "ViewSession", {
        owner = function() return world.slot and "expedition" or nil end,
        slotSqlId = function() return world.slot and 2 or nil end,
        rememberSlotSqlId = function(id) assert(id == 2) end,
        claim = function(owner, actor)
            assert(owner == "expedition" and not world.slot)
            world.slot = actor
            return true
        end,
        adopt = function(owner, actor, sqlId)
            return owner == "expedition" and world.slot == actor and sqlId == 2
        end,
        released = function() return true end,
    })
    world.replace(_G, "SCSplitScreenProbe", {
        isLeader = function(actor) return actor ~= nil and world.slot == actor end,
        leaderSqlId = function() return 2 end,
        canReleaseJoinedLeader = function() return world.slot == crew.actor end,
        persistJoinedLeaderSlotForReuse = function() return 2 end,
        releaseJoinedLeader = release,
        releaseForWorldExit = release,
    })
    world.replace(_G, "destroyPlayerData", function() end)
    return world, crew, shelf.container
end

local function launch(crew, id)
    local accepted, trip = expedition.start({ crew }, {
        kind = "search", travelMode = "straight",
        destination = { x = 145, y = 100, z = 0 }, request = { category = id, quantity = 1 },
    })
    assert(accepted and trip.scout.search.request.category == id,
        "named kit Search did not depart: " .. tostring(trip))
    return trip
end

local function pick(category)
    for _, kind in ipairs(category.items) do
        if string.sub(kind, 1, 4) ~= "tag:" then return kind end
    end
    for tag in pairs(category.itemTags or {}) do return "Base.Pencil", tag end
    error("registered Search category did not resolve a matching item")
end

local function collect(world, crew, trip, category)
    local kind, tag = pick(category)
    local item, distractor = world.item(kind, tag), world.item("Base.KitUnmatched")
    local source = world.container()
    source:AddItem(item)
    source:AddItem(distractor)
    assert(not supply.matchesAdded(category.id, distractor)
        and supply.matchesAdded(category.id, item), "registered Search match changed")
    assert(SC.WorkTransport.transferVerified(source, crew.actor.inventory, item, crew.actor))
    SC.ExpeditionPhases.restore(trip.scout, "searching")
    local id = assert(SC.GameplayUtil.itemStableId(item, true))
    assert(expedition.noteVerifiedSearchLoot(crew.actor, {
        verified = true, missionId = trip.radioSession, requestedCategory = category.id,
        stableId = id, type = kind,
    }), "verified named Search pickup did not produce a cargo receipt")
    assert(#trip.scout.search.acquisitions == 1 and distractor.container == source,
        "Search kit moved an unmatched item")
    return item, { id = id, kind = kind, tag = tag, data = item.data }
end

local function arrive(world, crew, item, storage)
    SC.ExpeditionPhases.restore(expedition.current().scout, "awaiting_player")
    local accepted, reason = expedition.finishAtPlayer(world.player)
    assert(accepted and reason == "returned" and expedition.current() == nil,
        "kit Search did not return: " .. tostring(reason))
    local handled, detail = expedition.updateIntegration(crew.actor, world.player, {})
    assert(handled and detail == "expedition_supply_stored" and item.container == storage,
        "the exact Search item did not reach marked storage: " .. tostring(detail))
end

local function openTrip(saved, world, crew)
    assert(expedition.restore(saved.mission))
    local trip = assert(expedition.current())
    world.slot = crew.actor
    local accepted, reason = expedition.pulse()
    assert(accepted and reason == "expedition_resumed", tostring(reason))
    return trip
end

function Search.installed(records)
    local order = {}
    for _, record in pairs(records) do
        for id in pairs(record.searches) do order[#order + 1] = id end
    end
    if #order == 0 then return end
    table.sort(order)
    local world, crew, storage = bootWorld()
    for _, id in ipairs(order) do
        local category = assert(supply.byId(id))
        assert(SC.UIExpeditions.searchCategoryLabel(id) == SC.AddonText.resolve(category.label, 48),
            "named Search does not appear in the expedition planner")
        local trip = launch(crew, id)
        local item = collect(world, crew, trip, category)
        arrive(world, crew, item, storage)
        world.hour = world.hour + 1
    end
    assert(#storage.items == #order, "Search kit delivery count changed")
    local open = launch(crew, order[1])
    local _, cargo = collect(world, crew, open, supply.byId(order[1]))
    local mission = assert(expedition.export())
    assert(expedition.prepareReset() and expedition.reset())
    ModData.add(checkpoint, { definitions = order, mission = mission, cargo = cargo })
    world.close()
    return "ADDON_KIT_SEARCH_WORKFLOW_PASS categories=" .. #order .. " delivered=" .. #storage.items
end

function Search.removed(seedWorld)
    local saved = seedWorld[checkpoint]
    if not saved then return end
    for _, id in ipairs(saved.definitions) do
        assert(supply.isMissingAddon(id) and not SC.UIExpeditions.searchCategoryLabel(id),
            "removed Search still appears in the planner")
    end
    local world, crew, storage = bootWorld()
    local trip = openTrip(saved, world, crew)
    local id = saved.definitions[1]
    assert(trip.scout.kind == "scout" and trip.orphanedTrip.id == id
        and #trip.orphanedTrip.cargo == 1 and trip.orphanedTrip.cargo[1].id == saved.cargo.id,
        "removing a named Search did not preserve exact cargo for ordinary return")
    local item = world.item(saved.cargo.kind, saved.cargo.tag)
    item.data = saved.cargo.data
    assert(SC.GameplayUtil.itemStableId(item, false) == saved.cargo.id, "orphan cargo identity was not restored")
    crew.actor.inventory:AddItem(item)
    arrive(world, crew, item, storage)
    ModData.add(checkpoint, { definitions = saved.definitions, returned = true })
    expedition.reset()
    world.close()
    return "ADDON_KIT_SEARCH_REMOVAL_PASS"
end

function Search.restored(seedWorld)
    local saved = seedWorld[checkpoint]
    if not saved then return end
    assert(saved.returned == true and saved.mission == nil and not expedition.current(),
        "reinstall revived a completed orphan Search")
    for _, id in ipairs(saved.definitions) do
        assert(supply.byId(id) and SC.UIExpeditions.searchCategoryLabel(id),
            "reinstalled Search is missing from the planner")
    end
    return "ADDON_KIT_SEARCH_REINSTALL_PASS"
end
