-- SPDX-License-Identifier: MIT
-- The Forager role inside the real camp: orders, job admission, reach,
-- night and Base Watch rules, ownership, the put-away exception, cold
-- restore (forage jobs are planned, never restored) and find protection.
local SC, fixture = LivingFellows, LivingFellows.TestFixture
local baseLife = SC.BaseLife
SC.ForagerWork = { cancel = function() error("unexpected cancel before a lease") end }
local nowHour = 12
getGameTime = function()
    return { getTimeOfDay = function() return nowHour end,
        getWorldAgeHours = function() return 240 + nowHour end }
end
Perks.PlantScavenging = "PlantScavenging"

local function companion(id, profession, foraging)
    local actor = fixture.actor(id, 30, 30, {})
    function actor:getPerkLevel(perk) return perk == Perks.PlantScavenging and foraging or 0 end
    local record = { id = id, actor = actor, recruited = true, background = { profession = profession } }
    fixture.registry[id] = record
    return record
end

local ranger = companion("sc-test-ranger", "parkranger", 0)
local picker = companion("sc-test-picker", "unemployed", 4)
local novice = companion("sc-test-novice", "unemployed", 2)
SC.Registry.records = function() return { novice, picker, ranger } end

assert(baseLife.create({ x = 30, y = 30, z = 0 }, "Forager integration"))
assert(baseLife.suggestedForager() == ranger, "a Park Ranger is the suggested Forager")
ranger.recruited = false
assert(baseLife.suggestedForager() == picker, "Foraging 3 and up is suggested next")
picker.recruited = false
assert(baseLife.suggestedForager() == nil, "a novice is never suggested")
ranger.recruited, picker.recruited = true, true

assert(SC.Commands.issue(ranger.id, "set_base_role", { role = "forager" }))
assert(baseLife.resident(ranger.id).role == "forager" and baseLife.resident(ranger.id).duty,
    "the normal Orders command assigns the Forager role")
assert(baseLife.assign(picker.id, "forager", true))
assert(baseLife.assign(novice.id, "angler", true))

local spot = { x = 43, y = 30, z = 0, spot = "spot-1", zone = "zone-1" }
local function queue(record, target)
    return baseLife.enqueueJob({ type = "forage", assignedId = record.id, target = target, priority = 2 })
end
assert(not queue(novice, spot), "foraging is reserved for on-duty Foragers")
assert(not queue(ranger, { x = 200, y = 200, z = 0, spot = "x", zone = "zone-1" }),
    "a spot outside the camp's work reach is refused")
assert(not queue(ranger, { x = 35, y = 30, z = 1, spot = "x", zone = "zone-1" }), "foraging stays on the ground floor")
local queued, job = queue(ranger, spot)
assert(queued and baseLife.foragerJobFor(ranger.id) == job, "a Forager's spot visit is queued")
assert(not queue(ranger, { x = 44, y = 30, z = 0, spot = "spot-2", zone = "zone-1" }), "one forage job per Forager")
assert(baseLife.jobAllowsWorkReach(job) and baseLife.outdoorJob(job), "the pick is outdoor work inside reach")
assert(not baseLife.claimJob(picker.id), "another Forager cannot take over the visit")

nowHour = 23
assert(not baseLife.claimJob(ranger.id), "the camp night restriction holds the pick")
nowHour = 12
SC.BaseWatch = { isLeaderId = function(id) return id == ranger.id end }
assert(not baseLife.claimJob(ranger.id), "Base Watch stays indoors")
assert(baseLife.suggestedForager() == picker, "the indoor Base Watch leader is not suggested")
SC.BaseWatch = nil
assert(baseLife.setRestriction(ranger.id, "watch"))
assert(not baseLife.claimJob(ranger.id), "infection Watch cannot go foraging")
assert(baseLife.suggestedForager() == picker, "a restricted Ranger does not outrank an available worker")
assert(baseLife.setRestriction(ranger.id, nil))
assert(baseLife.priorityWorkFor(ranger.id) == job and baseLife.claimJob(ranger.id) == job,
    "the assigned Forager claims its own visit")

local cancellations = 0
SC.ForagerWork = { cancel = function(actor, _, target)
    assert(actor == ranger.actor and target == job)
    cancellations = cancellations + 1
    return cancellations > 1
end }
assert(not baseLife.setDuty(ranger.id, false), "a refused native cancel keeps the assignment")
assert(baseLife.resident(ranger.id).duty and job.reservedBy == ranger.id)
assert(baseLife.setDuty(ranger.id, false) and cancellations == 2 and not baseLife.foragerJobFor(ranger.id),
    "the exact cancel retires the visit before leaving duty")
assert(baseLife.resident(ranger.id).role == "forager", "going off duty keeps the role preference")
assert(baseLife.setDuty(ranger.id, true))

-- Putting finds away is storage work, so it is not held back at night.
local stored, storeJob = queue(picker, { x = 31, y = 30, z = 0, store = true })
assert(stored and not baseLife.outdoorJob(storeJob), "putting finds away is not outdoor work")
nowHour = 23
assert(baseLife.claimJob(picker.id) == storeJob, "a Forager can put finds away after dark")
nowHour = 12

-- A put-away already in hand reaches the storage worker after dark. If it
-- becomes blocked, the worker is free to shelter while waiting for retry.
local originalOutside, originalShelter = baseLife.isOutdoorSquare, SC.BaseWork.approachCampShelter
baseLife.isOutdoorSquare = function(subject)
    if subject == picker.actor then return true end
    return originalOutside(subject)
end
local sheltered, attempted = false, false
SC.BaseWork.approachCampShelter = function(actor)
    assert(actor == picker.actor)
    sheltered = true
    return true, "test_shelter"
end
SC.ForagerWork = {
    update = function(actor, _, target)
        assert(actor == picker.actor and target == storeJob)
        attempted = true
        return false, "forager_storage_full_or_unavailable", true
    end,
    cancel = function(actor) return actor == picker.actor end,
}
nowHour = 23
SC.BaseWork.update(picker.actor, nil, {})
assert(attempted and not sheltered, "an outdoor Forager carries on with a valid store job at night")
assert(storeJob.state == "blocked" and storeJob.blocker == "forager_storage_full_or_unavailable"
    and not baseLife.claimJob(picker.id), "full storage blocks the put-away for a delayed retry")
SC.BaseWork.update(picker.actor, nil, {})
assert(sheltered and not baseLife.jobParked(storeJob), "the worker shelters between put-away attempts")
nowHour = 12
baseLife.isOutdoorSquare, SC.BaseWork.approachCampShelter = originalOutside, originalShelter

-- Forage jobs are planned, never restored; the roles survive.
assert(queue(ranger, spot))
local saved = baseLife.export()
assert(baseLife.restore(saved), "the camp round trips")
assert(baseLife.resident(ranger.id).role == "forager" and baseLife.resident(picker.id).role == "forager",
    "Forager roles survive a cold restore")
assert(not baseLife.foragerJobFor(ranger.id) and not baseLife.foragerJobFor(picker.id),
    "forage jobs are not restored; the Forager plans afresh")

-- Sleep or fast-forward can take an assigned pick straight past dusk.
local waiting, latePick = queue(ranger, spot)
assert(waiting and latePick.state == "pending")
local putAwayStarted = false
SC.ForagerWork = {
    cancel = function(actor, _, target)
        return actor == ranger.actor and target == latePick
    end,
    ensureAutomaticJob = function(actor, _, storeOnly)
        assert(actor == ranger.actor and storeOnly and not baseLife.foragerJobFor(ranger.id),
            "the missed pick is retired before planning night storage")
        return queue(ranger, { x = 30, y = 30, z = 0, store = true })
    end,
    update = function(actor, _, target)
        assert(actor == ranger.actor and target.target.store)
        putAwayStarted = true
        return true, "forager_finds_stored", false, true
    end,
}
nowHour = 22
assert(SC.BaseWork.update(ranger.actor, nil, {}))
assert(putAwayStarted and not baseLife.job(latePick.id) and not baseLife.foragerJobFor(ranger.id),
    "skipping dusk retires the stale field visit and puts the existing bag away")
nowHour = 12

-- Removing a real Area preserves jobs still in reach and retires a removed
-- visit through its exact cancellation path. If that path is busy, the
-- worker finishes the cancellation before planning a replacement.
local camp = baseLife.active()
local main = camp.zones[1]
assert(baseLife.beginZone("area", { x = main.x2 + 1, y = main.y1, z = 0 }))
local marked, extension = baseLife.finishZone({ x = main.x2 + 9, y = main.y2, z = 0 }, "Forage extension")
assert(marked)
local pickedRemote, remote = queue(ranger, { x = main.x2 + 32, y = main.y1, z = 0, spot = "far", zone = "forest" })
local pickedNear, nearby = queue(picker, spot)
assert(pickedRemote and pickedNear)
local releases, invalidations = 0, 0
SC.ForagerWork = {
    invalidateSurvey = function(document)
        assert(document == camp)
        invalidations = invalidations + 1
    end,
    cancel = function(actor, _, target)
        if actor == picker.actor then return target == nearby end
        assert(actor == ranger.actor and target == remote)
        releases = releases + 1
        return releases ~= 1
    end,
}
assert(baseLife.removeZone(extension.id))
assert(invalidations == 1 and releases == 1 and baseLife.job(remote.id) == remote
    and baseLife.job(nearby.id) == nearby, "a refused cancellation keeps only the exact outstanding state")
SC.BaseWork.update(ranger.actor, nil, {})
assert(releases == 2 and not baseLife.job(remote.id) and baseLife.job(nearby.id) == nearby,
    "retry clears a visit outside the new reach without touching a nearby worker's visit")
assert(baseLife.cancelJob(nearby.id))

-- A role change cancels the Forager's visit.
assert(queue(ranger, spot))
SC.ForagerWork = { cancel = function(actor) return actor == ranger.actor end }
assert(baseLife.assign(ranger.id, "angler", true))
assert(not baseLife.foragerJobFor(ranger.id), "leaving the role cancels the forage visit")

-- Finds on an on-duty Forager are kept for camp storage; a former Forager
-- may use them like any of its own items.
SC.ForagerWork = { reserved = function(_, data) return data.LF_ForageFind.base == baseLife.active().id end }
local find = { data = { LF_ForageFind = { owner = picker.id, base = baseLife.active().id } } }
function find:getModData() return self.data end
function find:getContainer() return picker.actor:getInventory() end
-- A real inventory's getParent() is its character.
picker.actor:getInventory().owner = picker.actor
assert(SC.PersonalItems.isProtected(find, picker.actor, "eat"), "a Forager's find is not eaten on the way home")
find.data.LF_ForageFind.owner = ranger.id
assert(not SC.PersonalItems.isProtected(find, picker.actor, "eat"),
    "another Forager's receipt does not strand a manually transferred item")
find.data.LF_ForageFind.owner = picker.id
assert(baseLife.assign(picker.id, "angler", true))
assert(not SC.PersonalItems.isProtected(find, picker.actor, "eat"), "a former Forager's finds are its own")
SC_TEST_REPORT = "FORAGER_ROLE_PASS orders, admission, reach, night, ownership, restore, protection"
