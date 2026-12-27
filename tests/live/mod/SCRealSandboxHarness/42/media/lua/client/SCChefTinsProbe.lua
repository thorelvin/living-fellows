-- SPDX-License-Identifier: MIT
-- Disposable camp clone. The probe leaves one Chef on duty, one marked food
-- shelf with a bowl and a tin of corn, and an opener on a marked Tools shelf.
-- After the player's ordinary meal request it only watches.
local Probe = {}

local function find(container, fullType, U)
    for _, item in ipairs(U.inventoryItems(container, 500)) do
        if U.itemType(item) == fullType then return item end
    end
end

local function clear(container, U)
    local items = container:getItems()
    for index = items:size() - 1, 0, -1 do
        local item = items:get(index)
        local bag = select(1, U.call(item, "getInventory"))
        if bag then clear(bag, U) end
        if U.instanceOf(item, "Food") or U.itemType(item) == "Base.Bowl"
            or U.itemHasTag(item, "base:canopener") or U.itemHasTag(item, "base:sharpknife") then
            container:Remove(item)
        end
    end
end

-- Empties every cupboard in the camp and returns the ones someone can stand
-- beside, nearest to the player first.
local function cupboards(base, player, SC, U)
    local found, seen = {}, {}
    for _, zone in ipairs(base.zones or {}) do
        if zone.kind == "area" then
            for x = zone.x1, zone.x2 do
                for y = zone.y1, zone.y2 do
                    local square = U.gridSquare(x, y, zone.z)
                    local objects = square and square:getObjects()
                    for index = 0, (objects and objects:size() or 0) - 1 do
                        local object = objects:get(index)
                        local container = object:getContainer()
                        if container and not seen[container] then
                            seen[container] = true
                            clear(container, U)
                            for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                                local stand = U.gridSquare(x + offset[1], y + offset[2], zone.z)
                                if stand and U.isSquareFree(stand) and SC.BaseLife.isInside(stand)
                                    and not square:isBlockedTo(stand)
                                    and container:getEffectiveCapacity(player)
                                        - container:getCapacityWeight() > 4 then
                                    found[#found + 1] = { object = object, container = container,
                                        stand = stand, far = U.distance(player, object) }
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.far < b.far end)
    return found
end

local function mark(rows, from, category, SC)
    for index = from, #rows do
        local marked, row = SC.BaseLife.registerStorage(rows[index].object, category, rows[index].container)
        if marked then return index, row end
    end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local fixture = H.chefTinFixture
    local elapsed = current - H.phaseStartedAt
    local function fail(name, why)
        result("FAIL", name, tostring(why))
        setPhase("finish", current)
    end
    if H.phase == "chef_tins_setup" then
        local base = SC.BaseLife.active()
        if not base or not SC.BaseLife.isInside(H.player) then
            if elapsed > 20000 then fail("chef_tins_fixture", "the player is not in a camp") end
            return
        end
        base.storages = {}
        local rows = cupboards(base, H.player, SC, U)
        local food = mark(rows, 1, "food", SC)
        local tools = food and mark(rows, food + 1, "tools", SC)
        if not tools then return fail("chef_tins_fixture", "two usable cupboards needed, found " .. #rows) end
        for _, actor in ipairs(SC.Registry.living()) do SC.Actor.remove(actor) end
        clear(H.player:getInventory(), U)
        fixture = { source = rows[food].container, home = rows[tools].container }
        fixture.ticket = SC.Actor.beginSpawn(rows[food].stand, { recruited = true,
            identity = { forename = "Robin", surname = "Tester", gender = "woman", outfit = "Generic01" } })
        if not fixture.ticket then return fail("chef_tins_fixture", "the Chef could not be placed") end
        fixture.source:AddItem("Base.Bowl")
        fixture.tin = fixture.source:AddItem("Base.CannedCorn")
        fixture.opener = fixture.home:AddItem("Base.P38")
        H.chefTinFixture = fixture
        setPhase("chef_tins_order", current)
        return
    end

    -- The camp's own residents load in over the first seconds.
    for _, other in ipairs(SC.Registry.living()) do
        if fixture.actor and other ~= fixture.actor then SC.Actor.remove(other) end
    end
    if H.phase == "chef_tins_order" then
        if not fixture.actor then
            local actor, why = SC.Actor.pollSpawn(fixture.ticket)
            if not actor then
                if why ~= "spawn_pending" or elapsed > 12000 then fail("chef_tins_fixture", why) end
                return
            end
            fixture.actor, fixture.id = actor, SC.Registry.idOf(actor)
            actor:getStats():set(CharacterStat.HUNGER, 0)
            actor:getStats():set(CharacterStat.THIRST, 0)
            clear(actor:getInventory(), U)
        end
        local assigned, why = SC.BaseLife.assign(fixture.id, "chef", true)
        local accepted, job
        if assigned then accepted, job = SC.ChefWork.requestMeal(fixture.actor, H.player) end
        if not accepted then
            if elapsed > 20000 then fail("chef_tins_order", assigned and job or why) end
            return
        end
        SC.Commands.issue(fixture.id, "base_duty", nil, H.player)
        check("chef_tins_order", true, "job " .. tostring(job.id))
        fixture.job = job.id
        setPhase("chef_tins_watch", current)
        return
    end

    local job = SC.BaseLife.job(fixture.job)
    local carried = U.inventoryContains(U.inventory(fixture.actor), fixture.opener)
    local line = "phase=" .. tostring(job and job.target.cookPhase) .. " state=" .. tostring(job and job.state)
        .. " recipe=" .. tostring(job and job.target.recipe) .. " why=" .. tostring(job and job.blocker)
        .. " opener=" .. (carried and "carried" or fixture.home:contains(fixture.opener) and "shelf" or "gone")
        .. " tin=" .. (fixture.source:contains(fixture.tin) and "shelf" or "out")
    if line ~= fixture.line then
        print("SC_REAL_SANDBOX|CHEF_TINS|" .. elapsed .. "ms " .. line)
        fixture.line = line
    end
    fixture.borrowed = fixture.borrowed or carried
    for _, row in ipairs(SC.BaseLife.active().completed or {}) do
        if row.id == fixture.job then fixture.completed = row end
    end
    local meal = find(U.inventory(H.player), "Base.Salad", U)
    if fixture.borrowed and meal and fixture.completed and fixture.home:contains(fixture.opener) then
        local extras = U.call(meal, "getExtraItems")
        local used = {}
        for index = 0, U.listSize(extras) - 1 do used[#used + 1] = tostring(U.listGet(extras, index)) end
        local names = table.concat(used, ",")
        check("chef_tins_opened_and_used", string.find(names, "Corn", 1, true) ~= nil
            and SC.ChefWork.isPrepared(meal) and not fixture.source:contains(fixture.tin),
            "served after " .. elapsed .. "ms with " .. names)
        check("chef_tins_exact_opener_return", not carried and not U.modData(fixture.opener).SC_ChefSupplyReceipt,
            "the same opener is back on its shelf and free")
        setPhase("finish", current)
    elseif elapsed > 240000 then
        fail("chef_tins_completion", line .. " borrowed=" .. tostring(fixture.borrowed)
            .. " completed=" .. tostring(fixture.completed ~= nil) .. " served=" .. tostring(meal ~= nil))
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCChefTinsProbe = Probe
