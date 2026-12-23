-- SPDX-License-Identifier: MIT
-- API 1.4 step Q2 through the public facade, before 1.4 is published: trust
-- and bond on companions.adjust, the relationship block on get, the
-- relationship.changed event and the starting relationship on people.spawn.
local SC = LivingFellows
local f, API, Host = SC.TestFixture, SC.API, SC.ApiHost
local now, checks = 24 * 5, 0
function getGameTime() return { getWorldAgeHours = function() return now end } end
function getCell() return f.cell end
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api relationship check " .. checks .. ": " .. message)
end

local function count(value)
    local total = 0
    for _ in pairs(value) do total = total + 1 end
    return total
end

check(Host.preview("1.4"), "the preview hook opens 1.4 before any add-on")
local new = assert(API.addon({ id = "rel.new", name = "Relationship new", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "rel.old", name = "Relationship old", version = "1", api = "1.3" }))
local heard = {}
check(new.events.on("relationship.changed", function(data) heard[#heard + 1] = data end),
    "a 1.4 add-on can listen to relationship.changed")
local oldListens, oldReason = old.events.on("relationship.changed", function() error("1.3 heard 1.4") end)
check(not oldListens and oldReason == "event_not_public", "a 1.3 add-on cannot listen to a 1.4 event")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
local delivered
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(_, _, _, callback) delivered = callback; return true end,
    unregister = function() delivered = nil; return true end,
}, { preciseNowMs = function() return 0 end })
local function drain()
    for _ = 1, 20 do
        if not delivered then return end
        local _, _, more = delivered(nil, 1000)
        if not more then return end
    end
end

local actor = f.actor("sc-rel-api", 0, 0)
local stats = { get = function() return 0.1 end }
function actor:getStats() return stats end
local record = { id = "sc-rel-api", actor = actor, recruited = true, state = {}, runtime = {} }
f.registry[record.id] = record
local live = SC.Commands.peek(actor)
live.recruited, live.trust, live.bond = true, 40, 10

local visible = true
SC.UI = SC.UI or {}
SC.UI.describeSnapshotEntry = function(target)
    return { id = record.id, name = "Ada Moss", alive = true, actor = visible and target == actor and actor or nil,
        order = "follow", activity = "idle", health = 95 }, false
end

-- adjust: 1.4 only, measured, budgeted, one event with a detached copy.
local _, oldAdjust, oldPath = old.companions.adjust(record.id, { trust = 2 })
check(oldAdjust == "adjustment_invalid" and oldPath == "trust" and SC.Commands.peek(actor).trust == 40,
    "a 1.3 add-on cannot change trust")
local measured = new.companions.adjust(record.id, { trust = 4, bond = 2 })
check(measured and measured.trust == 4 and measured.bond == 2, "a 1.4 add-on gets the measured change")
drain()
local expectedTier = SC.Relationship.tier({ trust = 44, bond = 12 })
check(#heard == 1 and count(heard[1]) == 4 and heard[1].id == record.id and heard[1].trust == 44
    and heard[1].bond == 12 and heard[1].tier == expectedTier, "relationship.changed carries id, trust, bond and tier")
heard[1].trust = 0
check(SC.Commands.peek(actor).trust == 44, "the event payload is a copy")
local _, limit, limitPath = new.companions.adjust(record.id, { trust = 7 })
check(limit == "relationship_limit_reached" and limitPath == "trust", "the facade reports the daily limit")

-- get: the block for 1.4 callers on recruited companions, read from the
-- live state, or the saved record when the actor is not loaded.
local seen = assert(new.companions.get(record.id), "a 1.4 get returns the companion")
local block = seen.relationship
check(block and count(block) == 4 and block.trust == 44 and block.bond == 12
    and block.score == SC.Relationship.score({ trust = 44, bond = 12 }) and block.tier == expectedTier,
    "a 1.4 get adds trust, bond, score and tier")
check(SC.Relationship.tier(SC.Commands.peek(actor)) == block.tier, "the tier matches the one the player sees")
check(assert(old.companions.get(record.id)).relationship == nil, "a 1.3 get has no relationship block")
check(new.people.get(record.id).relationship.trust == 44, "a 1.4 people.get adds the same block")
visible = false
local away = assert(new.companions.get(record.id))
check(away.relationship and away.relationship.trust == 44 and away.relationship.bond == 12,
    "an unloaded companion reports the saved values")
visible = true
record.recruited = false
check(SC.CompanionView.snapshot(record.id, nil, false, true, true, true).relationship == nil,
    "someone not recruited has no relationship block")
record.recruited = true

-- A malformed internal payload never reaches an add-on.
SC.Lifecycle.notify("relationship.changed", { id = "bad", trust = 5, bond = 5, tier = "ally" })
SC.Lifecycle.notify("relationship.changed", { id = record.id, trust = 5, bond = 5, tier = "friend" })
SC.Lifecycle.notify("relationship.changed", { id = record.id, trust = 101, bond = 5, tier = "ally" })
drain()
check(#heard == 1, "malformed relationship payloads are dropped")

-- spawn: the starting relationship is a 1.4 field.
local priorPeople, captured = SC.People, nil
SC.People = { spawn = function(request) captured = request; return 77 end }
local request = { how = "appear", identity = { gender = "female" }, relationship = { trust = 10, bond = 5 } }
local _, oldSpawn, oldSpawnPath = old.people.spawn(request)
check(oldSpawn == "spawn_invalid" and oldSpawnPath == "relationship" and captured == nil,
    "a 1.3 add-on cannot send a starting relationship")
check(new.people.spawn(request) == 77 and captured.owner == "rel.new" and captured.relationship.trust == 10
    and captured.relationship.bond == 5, "a 1.4 request passes the starting relationship on")
-- spawn: the clear around the spot is a 1.4 field too.
captured = nil
local clearRequest = { how = "appear", identity = { gender = "female" }, clear = 12 }
local _, oldClear, oldClearPath = old.people.spawn(clearRequest)
check(oldClear == "spawn_invalid" and oldClearPath == "clear" and captured == nil,
    "a 1.3 add-on cannot ask for a clear")
check(new.people.spawn(clearRequest) == 77 and captured.clear == 12, "a 1.4 request passes its clear on")
SC.People = priorPeople

SC_TEST_REPORT = "API_RELATIONSHIP_PASS checks=" .. checks
