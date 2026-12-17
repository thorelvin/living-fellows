-- SPDX-License-Identifier: MIT
-- Saved receipt shapes from the owner harnesses. The matrix invokes the real
-- controllers; these cases only supply world objects, inventory and save data.
local F, SC = CampJobSettlement, LivingFellows
local Life, U = SC.BaseLife, SC.GameplayUtil

local function where(object)
    local x, y, z = U.position(U.squareOf(object))
    assert(x and y and z, "fixture object has no position")
    return { x = x, y = y, z = z }
end

local function unload(ctx, row)
    local gridSquare = U.gridSquare
    ctx.override(U, "gridSquare", function(x, y, z)
        if x == row.x and y == row.y and z == row.z then return nil end
        return gridSquare(x, y, z)
    end)
end

local function farm(ctx, cargo)
    -- cattle_receipt_harness: urgent milking retains the exact bucket loan,
    -- or its result after the game has filled that same container.
    local target = ctx.job.target
    target.operation, target.animal, target.cattle = "animal_milk", true, true
    target.urgent, target.cowId, target.nativeZoneId = true, 42, "10"
    if not cargo then return end
    local source = ctx.storage("farming")
    local bucket = ctx.item("Base.Bucket", {}, ctx.inventory(ctx.worker))
    local hasMilk = cargo == "milk"
    local okay, receipt = Life.allocateFarmReceipt({
        jobId = ctx.job.id, actorId = ctx.worker,
        kind = hasMilk and "output" or "borrowed",
        phase = hasMilk and "carried" or "borrowed",
        nativeId = tostring(bucket:getID()), itemType = "Base.Bucket",
        sourceStorageId = source.id, destinationCategory = hasMilk and "fresh_food" or nil,
        milk = hasMilk and {
            version = 1, cowId = 42, day = 4, zoneId = "10",
            fluid = "CowMilk", before = 0, after = 1.7, litres = 1.7,
        } or nil,
    })
    assert(okay, receipt)
    target.milkReceiptId = receipt.id
    bucket:getModData().LF_FarmReceiptId = receipt.id
    ctx.afterRestore = function(restored)
        local saved = assert(Life.farmReceipt(receipt.id), "farm receipt did not survive reload")
        assert(restored.job.target.milkReceiptId == saved.id
            and saved.nativeId == tostring(bucket:getID()) and saved.actorId == ctx.worker
            and saved.phase == receipt.phase, "farm receipt changed during reload")
    end
    ctx.markHolder(bucket, "LF_FarmReceiptId", function(value)
        return Life.farmReceiptLive(value) == true
    end)
end

F.case("farm", "milk-queued", { role = "farmer" }, function(ctx)
    farm(ctx)
end)
F.case("farm", "borrowed-bucket", { role = "farmer", assigned = true, leased = true }, function(ctx)
    farm(ctx, "bucket")
end)
F.case("farm", "milk-carried", { role = "farmer", assigned = true, blocked = "base_storage_unloaded" }, function(ctx)
    farm(ctx, "milk")
end)

local function craft(ctx, recipe, fullType, camp, phase)
    -- camp_craft_runner_harness stages inputs on the worker and leaves the
    -- original job ID on each loan through cancellation and put-away.
    ctx.job.recipeId = recipe
    if phase == nil then return end
    local row = ctx.storage(camp and "crafting" or "construction")
    local target = ctx.job.target
    target.started = true
    if phase == "output" then target.crafted, target.settle = true, true end
    local item = ctx.item(fullType, {
        LF_TrapSupply = {
            base = ctx.base.id, job = ctx.job.id, source = phase == "input" and row.id or nil,
            category = "crafting", camp = camp or nil,
            owner = camp and ctx.worker or nil, role = camp and "forager" or nil,
        },
    }, ctx.inventory(ctx.worker))
    ctx.markHolder(item, "LF_TrapSupply", function(value)
        return SC.TrapCraftWork.reserved(value) == true
            and SC.PersonalItems.heldByCampRole(item, value.role or "trapper", value.owner)
    end)
    ctx.markProbe = function(candidate, mark)
        if mark == "LF_TrapSupply" then
            return SC.PersonalItems.isProtected(candidate, nil, "camp_sort") ~= true
        end
    end
end

F.case("camp_craft", "twine-queued", { role = "forager", assigned = true }, function(ctx)
    craft(ctx, "CraftTwine", "Base.Dogbane", true)
end)
F.case("camp_craft", "twine-input-carried", { role = "forager", assigned = true, leased = true }, function(ctx)
    craft(ctx, "CraftTwine", "Base.Dogbane", true, "input")
end)
F.case("trap_supply", "cage-queued", { role = "trapper", assigned = true }, function(ctx)
    craft(ctx, "MakeCageTrap", "Base.Wire", false)
end)
F.case("trap_supply", "cage-output-carried", { role = "trapper", assigned = true, leased = true }, function(ctx)
    craft(ctx, "MakeCageTrap", "Base.TrapCage", false, "output")
end)

local function forage(ctx, carrying)
    -- The save deliberately drops Forager appointments, keeping the finds.
    -- Replan the appointment through the normal queue after that cold reset.
    ctx.replan = function(snapshot)
        local queued, job = Life.enqueueJob({
            type = "forage", assignedId = ctx.worker, priority = snapshot.priority,
            target = snapshot.target,
        })
        assert(queued, job)
        return job
    end
    -- forager_work_harness: a delivery pass uses the store-only target and
    -- the find's two-field owner mark, which is independent of a job ID.
    local target = ctx.job.target
    if not carrying then
        target.zone, target.spot = "woodland", "spot:1"
        return
    end
    target.store = true
    local item = ctx.item("Base.Dogbane", {
        LF_ForageFind = { base = ctx.base.id, owner = ctx.worker },
    }, ctx.inventory(ctx.worker))
    ctx.markHolder(item, "LF_ForageFind", function(value)
        return SC.ForagerWork.reserved(item, item:getModData()) == true
            and SC.PersonalItems.heldByCampRole(item, "forager", value.owner)
    end)
    ctx.markProbe = function(candidate, mark)
        if mark == "LF_ForageFind" then
            return SC.PersonalItems.isProtected(candidate, nil, "camp_sort") ~= true
        end
    end
end

F.case("forage", "pick-queued", { role = "forager", assigned = true, replanned = true }, function(ctx)
    forage(ctx, false)
end)
F.case("forage", "find-carried", { role = "forager", assigned = true, leased = true, replanned = true }, function(ctx)
    forage(ctx, true)
end)

local function trap(ctx, armed, carrying)
    local object = ctx.object("TrapCage")
    local site = where(object)
    assert(Life.setTrapSites({ site }))
    ctx.job.target = site
    if armed then
        -- trapper_work_harness: the native row points to the marked cage.
        object:getModData().LF_TrapperSite = ctx.base.id
        local row = { trapType = "Base.TrapCage", player = "lf:" .. ctx.worker, bait = "Base.Carrots" }
        function row:getIsoObject() return object end
        ctx.override(_G, "STrapSystem", {
            instance = { getLuaObjectAt = function(_, x, y, z)
                if x == site.x and y == site.y and z == site.z then return row end
            end },
        })
    end
    if carrying then
        local source = ctx.storage("food")
        local bait = ctx.item("Base.Carrots", {
            LF_TrapperCarry = {
                base = ctx.base.id, x = site.x, y = site.y, z = site.z,
                kind = "bait", source = source.id,
            },
        }, ctx.inventory(ctx.worker))
        ctx.markHolder(bait, "LF_TrapperCarry", function()
            return SC.TrapperWork.reserved(bait, bait:getModData()) == true
                and SC.PersonalItems.heldByCampRole(bait, "trapper")
        end)
        ctx.markProbe = function(candidate, mark)
            if mark == "LF_TrapperCarry" then
                return SC.PersonalItems.isProtected(candidate, nil, "camp_sort") ~= true
            end
        end
    end
end

F.case("trap", "new-site", { role = "trapper", assigned = true }, function(ctx)
    trap(ctx, false, false)
end)
F.case("trap", "armed-cage-bait-carried", { role = "trapper", assigned = true, leased = true }, function(ctx)
    trap(ctx, true, true)
end)
F.case("trap", "site-unloaded", { role = "trapper", assigned = true, blocked = "trapper_site_unloaded" }, function(ctx)
    trap(ctx, true, false)
    unload(ctx, ctx.job.target)
end)

local function dressing(ctx, phase, flags)
    -- dressing_job_harness: the native wash records source, identity and
    -- phase. The review case puts the marked original outside the worker.
    local source = ctx.storage("general")
    ctx.storage("medical")
    local holder = flags.review and ctx.successor or ctx.worker
    local dirty = ctx.item("Base.BandageDirty", {
        LF_DressingWashJob = ctx.job.id,
    }, ctx.inventory(holder))
    local target = ctx.job.target
    target.dressingBatch = {
        owner = ctx.worker, sourceId = source.id, ids = { dirty:getID() },
        types = { "Base.BandageDirty" }, washed = { false }, phase = phase, index = 1,
    }
    if flags.review then target.dressingReview = true end
    if flags.unloaded then unload(ctx, source) end
    ctx.afterRestore = function(restored)
        local batch = restored.job.target.dressingBatch
        assert(batch and batch.sourceId == source.id and batch.ids[1] == dirty:getID()
            and batch.phase == phase, "washing receipt changed during reload")
    end
    ctx.markHolder(dirty, "LF_DressingWashJob", function(value)
        local job = Life.job(value)
        local batch = job and job.target.dressingBatch
        for _, id in ipairs(batch and batch.ids or {}) do
            if id == dirty:getID() then return true end
        end
        return false
    end)
    ctx.markProbe = function(item, mark)
        if mark == "LF_DressingWashJob" then
            return SC.BandageWashing.reserved(item) ~= true
        end
    end
end

F.case("wash_dressings", "washing", { role = "medic", assigned = true, leased = true }, function(ctx)
    dressing(ctx, "washing", {})
end)
F.case("wash_dressings", "source-unloaded", { role = "medic", assigned = true, blocked = "base_storage_unloaded" }, function(ctx)
    dressing(ctx, "returning", { unloaded = true })
end)
F.case("wash_dressings", "review", { role = "medic", assigned = true, blocked = "dressing_wash_uncertain" }, function(ctx)
    dressing(ctx, "washing", { review = true })
end)

F.case("replace_bandage", "legacy-patient", { role = "medic", assigned = true })
F.case("replace_bandage", "awaiting-visit", { role = "medic", assigned = true, leased = true }, function(ctx)
    -- medical_visits_harness: the saved lease identifies the exact patient
    -- and names the helper independently from the scheduler fields.
    ctx.job.target.patientId = ctx.successor
    ctx.job.target.medicalVisit = {
        baseId = ctx.base.id, medicId = ctx.worker, owner = ctx.worker, phase = "waiting",
        waitUntil = U.nowMs() + 20000,
    }
end)

local function clean(ctx, unloaded)
    local source = ctx.storage("tools")
    local mop = ctx.item("Base.Mop", {
        LF_CleanToolJobId = ctx.job.id,
    }, ctx.inventory(ctx.worker))
    ctx.job.target.cleanLoans = {
        tool = { sourceStorageId = source.id, itemId = mop:getID() },
    }
    if unloaded then unload(ctx, source) end
    ctx.afterRestore = function(restored)
        local picked = restored.job.target.cleanLoans and restored.job.target.cleanLoans.tool
        assert(picked and picked.itemId == mop:getID()
            and picked.sourceStorageId == source.id, "cleaning receipt changed during reload")
    end
end

F.case("clean", "tool-carried", { role = "maintainer", assigned = true, leased = true }, function(ctx)
    clean(ctx, false)
end)
F.case("clean", "tool-return-unloaded", { role = "maintainer", assigned = true, blocked = "base_storage_unloaded" }, function(ctx)
    clean(ctx, true)
end)

local function radio(ctx, status, outcome)
    -- radio_work_harness: keyboard ownership is runtime-only. Save the
    -- portable radio record and progress that survive closing the game.
    local pc = ctx.object("DesktopComputer")
    local receipt, why = Life.describeObject(pc, true)
    assert(receipt, why)
    receipt.radioHours, receipt.radioGoal, receipt.radioResult = .85, SC.RadioWork.HOURS, outcome
    ctx.job.target = receipt
    ctx.afterRestore = function(restored)
        local target = restored.job.target
        assert(target.objectId == receipt.objectId and target.radioHours == receipt.radioHours
            and target.radioResult == outcome, "radio checkpoint changed during reload")
    end
    pc:getModData().movableData = {
        [SC.RadioWork.KEY] = {
            version = 1, serial = 0, operatorId = ctx.worker, jobId = ctx.job.id,
            progress = receipt.radioHours, goal = receipt.radioGoal,
            status = status,
        },
    }
end

F.case("radio_work", "listening-checkpoint", { role = "quartermaster", assigned = true, leased = true }, function(ctx)
    radio(ctx, "working")
end)
F.case("radio_work", "lost-power", { role = "quartermaster", assigned = true, blocked = "radio_work_no_power" }, function(ctx)
    radio(ctx, "paused")
end)
F.case("radio_work", "saved-quiet-result", { role = "quartermaster", assigned = true }, function(ctx)
    radio(ctx, "finishing", "quiet")
end)
