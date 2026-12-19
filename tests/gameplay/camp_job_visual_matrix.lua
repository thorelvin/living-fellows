-- SPDX-License-Identifier: MIT
local F = CampJobRestoreFixture
local Life = LivingFellows.BaseLife
local rows = {}

local function observe(name, ids)
    local saved = F.encode(Life.export())
    local visual = Life.visualRows()
    assert(F.encode(Life.export()) == saved, "visual read changed camp data")
    F.record(rows, name, "camp", F.encode(visual.configured), F.encode(visual.blueprints),
        F.encode(visual.zoneRows), F.encode(visual.storageRows), F.encode(visual.trapSiteRows))
    local byId, order = {}, {}
    for index, row in ipairs(visual.constructionRows) do
        assert(not byId[row.id], "duplicate construction row in fixture")
        byId[row.id], order[index] = row, row.id
    end
    F.record(rows, name, "sequence", F.encode(order))
    for _, kind in ipairs(F.kinds) do
        F.record(rows, name, kind, F.encode(byId[ids[kind]]))
    end
end

Life.reset()
observe("no-base", {})
local _, base = F.setup()
local ids = F.allJobs()
local zone = F.zone("sorting_floor", F.point, { x = 102, y = 101, z = 0 })
zone.roomGroupId, zone.roomKey = "room:fixture", "fixtures:room"
base.storages[1] = { id = "storage:fixture", category = "tools", x = 100, y = 101,
    z = 0, objectIndex = 2, objectId = "object:17", objectSignature = "fixture-crate",
    containerIndex = 3, containerType = "crate" }

observe("all-job-kinds", ids)
assert(Life.setBlueprintsVisible(false))
observe("blueprints-hidden", ids)

local build, barricade = Life.job(ids.build), Life.job(ids.barricade)
build.state, build.blocker, build.stageIndex = "active", nil, 1
build.target.north, build.face = true, 3
barricade.state, barricade.blocker, barricade.face = "blocked", "a blocked action", 2
barricade.target.barricadeSide, barricade.target.north = "inside", true
observe("construction-state", ids)
build.target, barricade.target = nil, 7
observe("missing-construction-target", ids)

F.publish("CAMP_JOB_VISUAL_MATRIX_PASS", rows)
