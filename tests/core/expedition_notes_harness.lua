-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local notes, expedition = SC.ExpeditionNotes, SC.ExpeditionPrototype
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "expedition notes: " .. message)
end

local function site(task, siteId, x, status, facts)
    return { task = task, siteId = siteId, at = { x = x, y = 300.9, z = 0 },
        status = status, facts = facts, worldHour = 49.25 }
end

local active = {}
check(notes.makeReceipt("unvisited", active) == nil, "a plan has no report without observed work")
check(not notes.record(active, site("home", "camp", 200, "worked")), "transport has no field note")
check(not notes.record(active, site("scout", "invalid", math.huge, "observed")), "invalid position rejected")
check(notes.record(active, site("scout", "crossroads", 200.8, "observed", { danger = 2 })), "scout observation")
local search = site("search", "building-1", 201, "partial", { searched = 1 })
search.evidenceKeys = { searched = { "container-a", "container-a" }, unrelated = { "bad" } }
check(notes.record(active, search), "partial search")
local recovered = { mapObservations = notes.copyObservations(active.mapObservations) }
check(#notes.pending(recovered, "search", "building-1").evidenceKeys.searched == 1,
    "active reload carries each completed native action once")
search = site("search", "building-1", 201, "searched", { searched = 2, remaining = 0 })
search.evidenceKeys = { searched = { "container-b" } }
check(notes.record(recovered, search), "completed building search")
check(notes.record(recovered, site("search", "building-1", 201, "partial", { danger = 3 })), "late partial update")
local building = notes.pending(recovered, "search", "building-1")
check(building.status == "searched" and building.facts.searched == 2 and building.facts.danger == 3
    and #building.evidenceKeys.searched == 2 and not building.evidenceKeys.unrelated,
    "partial reports retain settled completion and exact facts")
local jobs = {
    { "fish", "river", 201, "worked", { fish = 1 } },
    { "wood", "grove", 203, "worked", { logs = 4 } },
    { "fuel", "station", 204, "blocked", { fuelLitres = 0 } },
    { "trap_set", "line", 205, "worked", { set = 3 } },
    { "trap_check", "line", 205, "worked", { checked = 3, caught = 1 } },
}
for _, job in ipairs(jobs) do
    check(notes.record(recovered, site(job[1], job[2], job[3], job[4], job[5])), job[1] .. " site")
end
check(#notes.query(190, 290, 220, 310) == 0, "active expedition has reported nothing to camp yet")
local report = notes.makeReceipt("field-trip-1", recovered, "Rikki")
check(#report.observations == 6 and report.observations[2].evidenceKeys == nil,
    "seven actions use six distinct sites and finished receipts omit internal proof")
local idle = { schema = 2, state = "idle", slotSqlId = 2, debrief = {
    kind = "scout", destination = { x = 200, y = 300, z = 0 },
    returnPoint = { x = 180, y = 300, z = 0 }, endReason = "returned",
    notesReceipt = report,
} }
check(expedition.restore(idle), "cold return restores finished expedition")
local summary = expedition.lastDebrief(true)
check(summary.notesTripId == report.tripId and not summary.notesReceipt
    and expedition.lastDebrief().notesReceipt.tripId == report.tripId,
    "planner's summary skips receipt copies and keeps its map link")
local first = notes.firstForTrip("field-trip-1")
check(first and first.id == "scout:crossroads" and first.at.x == 200 and first.leader == "Rikki",
    "report points to the actual stop and team leader")
check(#notes.query(190, 290, 220, 310) == 6, "all six sites on the full map")
check(#notes.query(201, 300, 201, 300) == 2, "different work at the same position remains available")
check(notes.get("trap:line").facts.set == 3 and notes.get("trap:line").facts.checked == 3,
    "set and check share the line and preserve in-trip facts")
local saved = notes.export()
check(notes.restore(saved), "restore the save-owned report")
check(expedition.restore(idle) and notes.get("search:building-1").visitCount == 1,
    "cold reload after journal write does not replay the report")
check(not notes.publishReceipt(report), "duplicate publish is harmless")
check(notes.setPinned("search:building-1", true) and notes.setComment("search:building-1", "Try the shed"),
    "pin and comment")
check(not saved.rows["search:building-1"].comment, "in-progress save snapshot stays stable")
local edited, editReason = notes.setComment("search:building-1", "Invalid\nmultiline")
check(not edited and editReason == "map_notes_invalid_comment"
    and notes.get("search:building-1").comment == "Try the shed",
    "invalid edits preserve the previous comment")
check(notes.hide("search:building-1") and #notes.query(201, 300, 201, 300) == 1, "hide one location")
check(notes.setVisible(false) and #notes.query(190, 290, 220, 310) == 0, "hide whole layer")
check(notes.restore(notes.export()) and not notes.visible() and notes.get("search:building-1").hidden,
    "visibility and personal edits survive reload")
check(notes.setVisible(true), "show layer again")
local revisit = {}
notes.record(revisit, site("search", "building-1", 202, "partial", { searched = 1 }))
check(notes.publishReceipt(notes.makeReceipt("field-trip-2", revisit, "Bill")), "revisit delivered")
local row = notes.get("search:building-1")
check(row.at.x == 202 and row.visitCount == 2 and row.pinned and not row.hidden
    and row.status == "partial" and row.comment == "Try the shed", "a real revisit restores the marker and preserves personal edits")
check(#notes.query(201, 300, 201, 300) == 1 and notes.query(220, 310, 190, 290, 1)[1] == row,
    "updated stop reindexes and pinned marker wins small result window")
check(notes.restore(nil) and notes.visible() and notes.export() == nil, "older or different save clears all notes")
local function publishSite(index)
    local outing = {}
    local siteId = "capacity-" .. index
    assert(notes.record(outing, site("scout", siteId, 500 + index, "observed")))
    assert(notes.publishReceipt(notes.makeReceipt(siteId, outing, "Rikki")))
    return "scout:" .. siteId
end

for index = 1, 512 do assert(notes.setPinned(publishSite(index), true)) end
check(notes.restore(notes.export()), "a full set of pins survives restart")
local firstUnpinned = publishSite(513)
local pinned, pinReason = notes.setPinned(firstUnpinned, true)
check(not pinned and pinReason == "map_notes_pin_limit", "pinning leaves room for new field reports")
for index = 514, 536 do publishSite(index) end
local latest = publishSite(537)
check(notes.get("scout:capacity-1").pinned and not notes.get(firstUnpinned) and notes.get(latest),
    "new reports evict the oldest unpinned entry at capacity")
check(notes.setPinned("scout:capacity-1", false) and notes.setPinned(latest, true),
    "unpinning makes space for another pin")
print("EXPEDITION_NOTES_PASS checks=" .. checks)
