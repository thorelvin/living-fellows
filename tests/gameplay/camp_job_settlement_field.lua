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

local function verifyDepartedPatientSweep()
    local ctx = F.new({ options = { role = "medic" } })
    local visits, host = SC.MedicalVisits, SC.ApiHost
    local function verify()
        local function medicId(oldId, id)
            local byId = SC.Registry.byId
            local record = assert(byId(oldId))
            local resident = assert(Life.resident(oldId))
            assert(Life.restoreResident(id, { present = true, value = resident }))
            assert(Life.restoreResident(oldId, { present = false }))
            record.id, record.actor.id, record.actor.data.SC_Id = id, id, id
            ctx.override(SC.Registry, "byId", function(candidate)
                if candidate == id then return record end
                return byId(candidate)
            end)
            return id, record.actor
        end
        local assigned, assignee = medicId(ctx.worker, "sc-visit-assigned")
        local pinned, helper = medicId(ctx.successor, "sc-visit-pinned")
        ctx.override(SC, "State", { active = true })
        ctx.override(SC.Commands, "peek", function(actor)
            local record = SC.Registry.byId(U.idOf(actor))
            return record and { recruited = record.recruited, order = "base_duty" }
        end)

        local finished, delivery = {}, nil
        local addon = assert(SC.API.addon {
            id = "fixture.departing-patients", name = "Departing patients fixture", version = "1.0.0", api = "1.1",
        })
        local function finishedJob(event)
            finished[#finished + 1] = { payload = event, removed = Life.job(event.job) == nil }
        end
        assert(addon.events.on("job.finished", finishedJob))
        assert(host.seal())
        host.startRuntime({
            lowestStockPriority = function() return 2 end,
            register = function(name, _, _, callback)
                assert(name == "api.events")
                delivery = callback
                return true
            end,
            unregister = function(name)
                assert(name == "api.events")
                delivery = nil
                return true
            end,
        }, { preciseNowMs = function() return 0 end })

        local function claim(job, worker)
            local claimed, reason = Life.claimJob(worker, function(candidate) return candidate == job end)
            assert(claimed == job, "medical job claim failed: " .. tostring(reason))
            assert(Life.touchJob(job.id, worker, "active"))
        end
        local careKey = "ForeArm_L:bandage"
        local function enqueue(patient, worker, owner)
            local queued, job = Life.enqueueJob {
                type = "replace_bandage", priority = 5, assignedId = worker,
                target = {
                    patientId = patient, x = 100, y = 100, z = 0,
                    medicalVisit = {
                        baseId = ctx.base.id, medicId = worker, owner = owner,
                        phase = "recovery", waitUntil = U.nowMs() + 20000,
                        careKind = "replace_bandage", careKey = careKey, woundIndex = 0,
                    },
                },
            }
            assert(queued, job)
            claim(job, worker)
            return job
        end

        local first = enqueue("guard", assigned, pinned)
        local second = enqueue("chef", pinned, assigned)
        assert(ctx.base.jobs[1] == first and ctx.base.jobs[2] == second)
        ctx.actors.guard.square, ctx.actors.chef.square = ctx.square(500, 500), ctx.square(501, 500)
        local blocker, refusal = "medical_visit_owner_busy", "medical_visit_recovery_pending"
        first.blocker = blocker
        local dressing = ctx.item("Base.Bandage", {}, helper:getInventory())
        local medicine = ctx.item("Base.Pills", {}, assignee:getInventory())

        local refused, attempts, cancellations = true, {}, {}
        local cancelJob, settle, cancelVisit = Life.cancelJob, SC.CampJobs.runSettlement, visits.cancel
        ctx.override(Life, "cancelJob", function(id, ...)
            attempts[#attempts + 1] = id
            return cancelJob(id, ...)
        end)
        ctx.override(SC.CampJobs, "runSettlement", function(hook, job, ...)
            -- The real queue declines final removal before the owning medic runs.
            if job.id == first.id and refused then return false, refusal end
            return settle(hook, job, ...)
        end)
        ctx.override(visits, "cancel", function(medic, job, reason)
            cancellations[#cancellations + 1] = { medic = medic, job = job, reason = reason }
            return cancelVisit(medic, job, reason)
        end)

        local function sweep(base)
            SC_TEST_CLOCK = SC_TEST_CLOCK + 1000
            return visits.auditOpenJobs(base, nil, {})
        end
        local function expectEvent(index, job, companion)
            local event = assert(finished[index], "missing public job.finished for " .. job.id)
            local payload = event.payload
            assert(#finished == index and event.removed and payload.job == job.id and payload.companion == companion
                and payload.kind == "replace_bandage" and payload.outcome == "cancelled",
                "job.finished must publish once, with the claimed medic, after the removal commits")
        end
        local function expectPin(job)
            local visit = assert(job.target.medicalVisit)
            assert(job.assignedId == assigned and job.blocker == blocker
                and visit.owner == pinned and visit.medicId == assigned and visit.baseId == ctx.base.id
                and visit.phase == "recovery" and visit.careKind == "replace_bandage"
                and visit.careKey == careKey and visit.woundIndex == 0,
                "refused cancellation must preserve the assigned and pinned medics, blocker, and care receipt")
        end

        assert(sweep(ctx.base))
        assert(attempts[1] == first.id and #attempts == 1 and Life.job(first.id) == first and Life.job(second.id) == second)
        assert(delivery)(U.nowMs(), 100)
        assert(#finished == 0, "a refused removal emitted job.finished")

        assert(sweep(ctx.base))
        assert(Life.job(second.id) == nil, "a refused first visit starved the next departed patient's cancellation")
        assert(attempts[2] == second.id and #attempts == 2 and Life.job(first.id) == first)
        assert(first.state == "active" and first.reservedBy == assigned and first.leaseUntil > U.nowMs())
        expectPin(first)
        assert(#cancellations == 1 and cancellations[1].job == second and cancellations[1].medic == assignee
            and cancellations[1].reason == "medical_visit_patient_left",
            "the removed visit must settle once with its exact pinned medic and departure reason")
        assert(#finished == 0, "job.finished ran inline")
        assert(delivery)(U.nowMs(), 100)
        expectEvent(1, second, pinned)

        local saved = assert(Life.export())
        -- A cold process has no active event attempts. Attach a fresh observer
        -- after import so it records only the new lease.
        assert(addon.events.off("job.finished"))
        Life.reset()
        assert(Life.restore(saved))
        ctx.base = assert(Life.active())
        local restored = assert(Life.job(first.id))
        assert(restored ~= first and restored.state == "pending" and restored.reservedBy == nil and restored.leaseUntil == 0
            and #ctx.base.jobs == 1 and not Life.job(second.id), "reload should restore only the refused visit without its lease")
        expectPin(restored)

        assert(addon.events.on("job.finished", finishedJob))
        claim(restored, assigned)
        refused = false
        assert(sweep(ctx.base))
        assert(not Life.job(first.id) and attempts[3] == first.id and #attempts == 3)
        assert(#cancellations == 2 and cancellations[2].job == restored and cancellations[2].medic == helper
            and cancellations[2].reason == "medical_visit_patient_left",
            "the retry must settle the restored visit once through the original pinned medic")
        assert(#finished == 1, "the retry published job.finished before deferred delivery")
        assert(delivery)(U.nowMs(), 100)
        expectEvent(2, restored, assigned)
        sweep(ctx.base)
        assert(delivery)(U.nowMs(), 100)
        assert(#attempts == 3 and #cancellations == 2 and #finished == 2, "later sweeps repeated a settled visit")
        assert(U.inventoryContains(helper:getInventory(), dressing)
            and U.inventoryContains(assignee:getInventory(), medicine)
            and #helper:getInventory():getItems() == 1 and #assignee:getInventory():getItems() == 1,
            "visit settlement moved or duplicated the medics' exact supplies")
        assert(addon.events.off("job.finished") and not delivery)
    end
    local okay, problem = pcall(verify)
    ctx.cleanup()
    assert(okay, problem)
end

verifyDepartedPatientSweep()
