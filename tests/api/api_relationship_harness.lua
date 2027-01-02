-- SPDX-License-Identifier: MIT
-- API 1.0 step Q2 through the public facade, with all calls available: trust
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

local new = assert(API.addon({ id = "rel.new", name = "Relationship new", version = "1", api = "1.0" }))
local heard = {}
check(new.events.on("relationship.changed", function(data) heard[#heard + 1] = data end),
    "a 1.0 add-on can listen to relationship.changed")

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

-- adjust: measured, budgeted, one event with a detached copy.
local measured = new.companions.adjust(record.id, { trust = 4, bond = 2 })
check(measured and measured.trust == 4 and measured.bond == 2, "a 1.0 add-on gets the measured change")
drain()
local expectedTier = SC.Relationship.tier({ trust = 44, bond = 12 })
check(#heard == 1 and count(heard[1]) == 4 and heard[1].id == record.id and heard[1].trust == 44
    and heard[1].bond == 12 and heard[1].tier == expectedTier, "relationship.changed carries id, trust, bond and tier")
heard[1].trust = 0
check(SC.Commands.peek(actor).trust == 44, "the event payload is a copy")
local _, limit, limitPath = new.companions.adjust(record.id, { trust = 7 })
check(limit == "relationship_limit_reached" and limitPath == "trust", "the facade reports the daily limit")

-- get: the block for 1.0 callers on recruited companions, read from the
-- live state, or the saved record when the actor is not loaded.
local seen = assert(new.companions.get(record.id), "a 1.0 get returns the companion")
local block = seen.relationship
check(block and count(block) == 4 and block.trust == 44 and block.bond == 12
    and block.score == SC.Relationship.score({ trust = 44, bond = 12 }) and block.tier == expectedTier,
    "a 1.0 get adds trust, bond, score and tier")
check(SC.Relationship.tier(SC.Commands.peek(actor)) == block.tier, "the tier matches the one the player sees")
check(new.people.get(record.id).relationship.trust == 44, "a 1.0 people.get adds the same block")
visible = false
local away = assert(new.companions.get(record.id))
check(away.relationship and away.relationship.trust == 44 and away.relationship.bond == 12,
    "an unloaded companion reports the saved values")
visible = true
record.recruited = false
check(SC.CompanionView.snapshot(record.id, nil, false, true, true).relationship == nil,
    "someone not recruited has no relationship block")
record.recruited = true

-- A malformed internal payload never reaches an add-on.
SC.Lifecycle.notify("relationship.changed", { id = "bad", trust = 5, bond = 5, tier = "ally" })
SC.Lifecycle.notify("relationship.changed", { id = record.id, trust = 5, bond = 5, tier = "friend" })
SC.Lifecycle.notify("relationship.changed", { id = record.id, trust = 101, bond = 5, tier = "ally" })
drain()
check(#heard == 1, "malformed relationship payloads are dropped")

-- spawn: the starting relationship is a 1.0 field.
local priorPeople, captured = SC.People, nil
SC.People = { spawn = function(request) captured = request; return 77 end }
local request = { how = "appear", identity = { gender = "female" }, relationship = { trust = 10, bond = 5 } }
check(new.people.spawn(request) == 77 and captured.owner == "rel.new" and captured.relationship.trust == 10
    and captured.relationship.bond == 5, "a 1.0 request passes the starting relationship on")
-- spawn: the clear around the spot is a 1.0 field too.
captured = nil
local clearRequest = { how = "appear", identity = { gender = "female" }, clear = 12 }
check(new.people.spawn(clearRequest) == 77 and captured.clear == 12, "a 1.0 request passes its clear on")
SC.People = priorPeople

-- health.changed (API 1.2): one event for each lasting change of band.
local bands, health, dead = {}, 95, false
local function look(...)
    bands = {}
    for _, value in ipairs({ ... }) do
        health, now = value, now + 1
        SC.CompanionView.pulseHealth(now * 1000)
    end
    drain()
    return table.concat(bands, "|")
end
local snapshot, deadWas = SC.Registry.snapshot, SC.GameplayUtil.isDead
local people = { record }
SC.Registry.snapshot = function() return people end
SC.GameplayUtil.isDead = function(target) return target == actor and dead end
function actor:getBodyDamage() return { getHealth = function() return health end } end
check(look(95, 20, 20) == "", "nobody listening: nothing is watched")
check(new.events.on("health.changed", function(data)
    bands[#bands + 1] = data.id .. " " .. data.previous .. ">" .. data.health
end), "an add-on can listen to health.changed")
check(look(20, 20, 20) == "", "the first look is silent")
check(look(95, 95, 95, 95) == "sc-rel-api critical>fine", "a recovery is told once")
check(look(86) == "sc-rel-api fine>hurt" and look(92) == "" and look(94) == "sc-rel-api hurt>fine",
    "a change clear of the edge is told at the first look")
check(look(89, 91, 88, 91, 89) == "", "a value on the edge tells nothing")
check(look(70) == "sc-rel-api fine>hurt" and look(40, 40) == "sc-rel-api hurt>badly_hurt"
    and look(10, 10) == "sc-rel-api badly_hurt>critical", "each band is told")
SC.CompanionView.pulseHealth(now * 1000 + 500)
health = 95
SC.CompanionView.pulseHealth(now * 1000 + 600)
SC.CompanionView.pulseHealth(now * 1000 + 700)
drain()
check(#bands == 1, "and nobody is looked at more than once a second")
dead = true
check(look(95, 95) == "", "a death is not a health change")
dead = false
record.actor = nil
check(look(95, 95) == "", "nobody can see somebody who is away")
record.actor = actor
check(look(95, 95) == "sc-rel-api critical>fine", "and the change is told when they are back")
record.recruited = false
check(look(10, 10, 10) == "", "somebody else's stranger is not watched")
local sourceWas = SC.PeopleStrangers
SC.PeopleStrangers = { source = function() return "rel.new" end }
check(look(95, 95, 10, 10) == "sc-rel-api fine>critical", "an add-on's own person is")
SC.PeopleStrangers, record.recruited = sourceWas, true
bands = {}
SC.Lifecycle.notify("health.changed", { id = record.id, health = "poorly", previous = "fine" })
SC.Lifecycle.notify("health.changed", { id = "bad", health = "hurt", previous = "fine" })
drain()
check(#bands == 0 and new.events.off("health.changed"), "malformed health payloads are dropped")
SC.Registry.snapshot, SC.GameplayUtil.isDead = snapshot, deadWas

SC_TEST_REPORT = "API_RELATIONSHIP_PASS checks=" .. checks
