-- SPDX-License-Identifier: MIT
local SC, fixture = LivingFellows, LivingFellows.TestFixture
local baseLife = SC.BaseLife
SC.TrapperWork = { cancel = function() error("unexpected cancel before a lease") end }
local nowHour = 12
getGameTime = function()
    return { getTimeOfDay = function() return nowHour end,
        getWorldAgeHours = function() return 240 + nowHour end }
end
Perks.Trapping = "Trapping"

local function companion(id, profession, aptitude, trapping)
    local actor = fixture.actor(id, 30, 30, {})
    function actor:getPerkLevel(perk) return perk == Perks.Trapping and trapping or 0 end
    local record = { id = id, actor = actor, recruited = true,
        background = { profession = profession, aptitude = aptitude } }
    fixture.registry[id] = record
    return record
end

local ranger = companion("sc-test-ranger", "parkranger", "brave", 1)
local hunter = companion("sc-test-hunter", "unemployed", "brave", 2)
local angler = companion("sc-test-angler", "fisherman", "patient", 8)
function hunter.actor:getCharacterTraits()
    return { getKnownTraits = function()
        return { { getName = function() return "base:hunter" end } }
    end }
end
SC.Registry.records = function() return { angler, hunter, ranger } end

assert(baseLife.create({ x = 30, y = 30, z = 0 }, "Trapper integration"))
assert(baseLife.suggestedTrapper() == ranger, "profession leads over a trait and higher skill")
ranger.recruited = false
assert(baseLife.suggestedTrapper() == hunter, "the live Hunter trait leads over raw skill")
hunter.recruited = false
assert(baseLife.suggestedTrapper() == angler, "trained park skills break preference ties")
ranger.recruited, hunter.recruited = true, true
assert(baseLife.resident(ranger.id) == nil, "a recommendation cannot assign camp duty")

assert(SC.Commands.issue(ranger.id, "set_base_role", { role = "trapper" }))
assert(baseLife.resident(ranger.id).role == "trapper" and baseLife.resident(ranger.id).duty,
    "normal Orders command assigns and enables the new role")
assert(baseLife.assign(hunter.id, "trapper", true))
assert(baseLife.assign(angler.id, "angler", true))
local outside = { x = 43, y = 30, z = 0 }
local inside = { x = 35, y = 30, z = 0 }
assert(baseLife.setTrapSites({ outside, inside }))
assert(not baseLife.isInside(outside) and baseLife.withinWorkReach(outside), "fixture needs an exterior site")
assert(not baseLife.setTrapSites({ outside, outside }))
assert(not baseLife.setTrapSites({ { x = 200, y = 200, z = 0 } }))
assert(#baseLife.trapSites() == 2 and baseLife.isTrapSite(outside))
local visuals = baseLife.visualRows()
assert(#visuals.trapSiteRows == 2 and visuals.trapSiteRows[1].kind == "trap_site"
    and #visuals.zoneRows == 1, "trap markers do not create editable camp zones")

local function queue(record, site)
    return baseLife.enqueueJob({ type = "trap", assignedId = record.id, target = site, priority = 2 })
end
local queued, job = queue(ranger, outside)
assert(queued and baseLife.trapJobAt(outside.x, outside.y, outside.z) == job)
assert(not queue(ranger, inside), "one trap visit at a time per worker")
assert(not queue(hunter, outside), "no overlapping trap appointments")
assert(not queue(angler, inside), "trapping is reserved for on-duty Trappers")
assert(baseLife.jobAllowsWorkReach(job) and baseLife.outdoorJob(job), "exterior trap reach and safety")
assert(not baseLife.claimJob(hunter.id), "another Trapper cannot take over native ownership")

nowHour = 23
assert(not baseLife.claimJob(ranger.id), "ordinary camp night restriction applies")
nowHour = 12
SC.BaseWatch = { isLeaderId = function(id) return id == ranger.id end }
assert(not baseLife.claimJob(ranger.id), "Base Watch stays indoors")
SC.BaseWatch = nil
assert(baseLife.setRestriction(ranger.id, "watch"))
assert(not baseLife.claimJob(ranger.id), "infection Watch cannot go to the trap line")
assert(baseLife.setRestriction(ranger.id, nil))
assert(baseLife.priorityWorkFor(ranger.id) == job and baseLife.claimJob(ranger.id) == job)

local cancellations = 0
SC.TrapperWork = { cancel = function(actor)
    assert(actor == ranger.actor)
    cancellations = cancellations + 1
    return cancellations > 1
end }
assert(not baseLife.setDuty(ranger.id, false), "a refused native cancel preserves the assignment")
assert(baseLife.resident(ranger.id).duty and job.reservedBy == ranger.id)
local offDuty, cancelReason = baseLife.setDuty(ranger.id, false)
assert(offDuty and cancellations == 2 and not baseLife.trapJobFor(ranger.id),
    "exact cancel retires the job before leaving duty: " .. tostring(cancelReason) .. ", " .. cancellations)
assert(baseLife.resident(ranger.id).role == "trapper", "going off duty keeps the saved role preference")

SC.TrapCraftWork = { isRecipe = function(name) return name == "MakeSnareTrap" end,
    cancel = function(actor) return actor == ranger.actor end }
assert(baseLife.setDuty(ranger.id, true))
local scheduled, restock = baseLife.enqueueJob({ type = "trap_supply", assignedId = ranger.id,
    recipeId = "MakeSnareTrap", target = inside, priority = 2 })
assert(scheduled and baseLife.claimJob(ranger.id) == restock)
assert(baseLife.blockJob(restock.id, ranger.id, "trap_craft_storage_unavailable", 60000))
assert(baseLife.trapSupplyJob() == restock and queue(ranger, inside),
    "retained material delivery stays queued without blocking a visit to a live trap")

-- Camp crafting: one queued job per recipe and one per worker, and never
-- alongside the same worker's trap restock.
SC.CampCraft = { allows = function(_, name) return name == "CraftTwine" or name == "CraftRope" end }
local function craft(record, recipe)
    return baseLife.enqueueJob({ type = "camp_craft", assignedId = record.id, recipeId = recipe,
        target = inside, priority = 2 })
end
local twineQueued, twineJob = craft(hunter, "CraftTwine")
assert(twineQueued and baseLife.campCraftJob(hunter.id) == twineJob
    and baseLife.campCraftJob(nil, "CraftTwine") == twineJob, "a camp craft job is queued for its worker")
local duplicate, duplicateReason = craft(angler, "CraftTwine")
assert(not duplicate and duplicateReason == "camp_craft_already_queued",
    "a second worker cannot queue the same recipe")
assert(not craft(hunter, "CraftRope"), "one camp craft job at a time per worker")
assert(not craft(ranger, "CraftRope"), "a worker with a trap restock queued does not also craft for camp")
local ropeQueued, ropeJob = craft(angler, "CraftRope")
assert(ropeQueued and baseLife.campCraftJob(angler.id) == ropeJob, "another recipe for another worker is fine")
local trapCancel = SC.TrapCraftWork.cancel
SC.TrapCraftWork.cancel = function() return true end
assert(baseLife.cancelJob(twineJob.id) and baseLife.cancelJob(ropeJob.id)
    and not baseLife.campCraftJob(nil, "CraftTwine"), "cancelled camp craft jobs free their recipes")
SC.TrapCraftWork.cancel = trapCancel
SC.CampCraft = nil

assert(queue(hunter, outside))
local line = { id = "base:1:trapline:500:600", anchor = { x = 500, y = 600, z = 0 },
    sites = { { x = 501, y = 600, z = 0, trapType = "Base.TrapSnare" } } }
assert(baseLife.setTrapLine(line))
line.sites[1].x = 999
assert(not baseLife.setTrapLine(line) and baseLife.trapLine().sites[1].x == 501,
    "remote trap sites are bounded and no caller shares the stored tables")
local saved = baseLife.export()
assert(baseLife.restore(saved), "trap site and queued work round trip")
local restoredLine = baseLife.trapLine()
assert(restoredLine.id == line.id and restoredLine.sites[1].trapType == "Base.TrapSnare"
    and not baseLife.isTrapSite(restoredLine.sites[1]), "remote line survives a cold camp restore outside camp work sites")
assert(baseLife.resident(hunter.id).role == "trapper" and baseLife.trapJobFor(hunter.id)
    and baseLife.trapJobAt(outside.x, outside.y, outside.z).assignedId == hunter.id)
local resumed = assert(baseLife.claimJob(hunter.id))
SC.TrapperWork = {
    update = function(actor, _, target)
        assert(actor == hunter.actor and target == resumed)
        return false, "trapper_storage_full_or_unavailable"
    end,
    cancel = function(actor) return actor == hunter.actor end,
}
SC.BaseWork.update(hunter.actor, nil, {})
assert(resumed.state == "blocked" and resumed.blocker == "trapper_storage_full_or_unavailable"
    and resumed.attempts == 0 and not baseLife.claimJob(hunter.id),
    "a full kitchen releases native work and leaves the visit ready for a delayed retry")
local current = saved.bases[saved.activeBaseId]
current.trapSites, current.trapLine = nil, nil
assert(baseLife.restore(saved) and #baseLife.trapSites() == 0 and baseLife.trapLine() == nil,
    "old camps default to no camp or remote trap sites")
SC_TEST_REPORT = "TRAPPER_ROLE_PASS rankings, orders, reach, restriction, ownership, cold restore"
