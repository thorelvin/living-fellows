-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local status = { checks = 0 }
local function check(value, detail)
    status.checks = status.checks + 1
    assert(value, "Folk recruitment " .. status.checks .. ": " .. detail)
end

local actor = { id = "sc-folk" }
local record = { id = actor.id, actor = actor, recruited = false }
local member = { actorId = record.id, alive = true }
local group = { oddball = { id = "test.folk:modern" }, members = { member }, lifecycle = "active" }
group.story = { stage = "has_trade" }
local activeRecord, affiliation, materialized = record, { group = group, member = member }, actor
local behaviorByID = {}
SC.Registry = {
    byId = function(id) if activeRecord.id == id then return activeRecord end end,
    isActive = function(subject, id) return activeRecord.id == id and activeRecord.actor == subject end,
}
SC.Factions = { affiliation = function() return affiliation end }
SC.FolkExchange = { blocked = function() return group.blocked == true end }
SC.Oddballs = {
    add = function(template, behavior) behaviorByID[template.id] = behavior; return true end,
}
SC.FolkMoves = { style = function() return {} end }
SC.OddballKit = {
    livingActor = function() return materialized end,
    story = function(subject, id)
        if subject.oddball.id == id then return subject.story end
    end,
}

local function guard(_, _, _, callback, ...) return pcall(callback, ...) end
local bind = SC.AddonFolk.binder(guard)
local function definition(id, callback)
    return { id = id, moves = "pace", where = { rooms = { "garage" } }, canRecruit = callback,
        identity = { gender = "female", forename = "Nora", surname = "Pike" }, menu = {}, kit = {}, lines = {} }
end

local modernChecks, prior, allow, mutate = 0, nil, false, nil
local modern
check(bind({ id = "test.folk", api = "1.0" }, definition(group.oddball.id, function(context)
    modernChecks = modernChecks + 1
    check(context ~= prior and context.person == record.id and context.stage == "has_trade"
        and context.actor == nil, "1.0 callback must get a fresh exact-ID context")
    check(not modern.canRecruit(group), "a recruitment callback could reenter its own evaluation")
    context.person, context.stage, prior = "external", "external", context
    if mutate then mutate() end
    return allow
end)), "modern definition could not bind")
modern = assert(behaviorByID[group.oddball.id])
check(modern.canRecruit(group) == false and modernChecks == 1 and group.story.stage == "has_trade",
    "declining or mutating the callback changed the persistent story")
allow = true
check(modern.canRecruit(group) and modernChecks == 2, "the bound living member did not pass")
materialized = nil
check(not modern.canRecruit(group) and modernChecks == 2, "an unloaded member ran a 1.0 callback")
materialized = actor
member.hibernated = true
check(not modern.canRecruit(group) and modernChecks == 2, "a hibernated member ran a callback")
member.hibernated = nil
affiliation = { group = { id = "other-group" }, member = member }
check(not modern.canRecruit(group) and modernChecks == 2, "the callback saw a member from another Folk group")
affiliation = { group = group, member = member }
mutate = function()
    local substitute = { id = record.id }
    record.actor, materialized = substitute, substitute
end
check(not modern.canRecruit(group) and modernChecks == 3, "a replaced actor passed the previously accepted guard")
record.actor, materialized, mutate = actor, actor, nil
group.blocked = true
check(not modern.canRecruit(group) and modernChecks == 3, "a pending exchange exposed recruitment")
group.blocked = nil
group.members[2] = { actorId = "sc-extra", alive = true }
check(not modern.canRecruit(group) and modernChecks == 3, "an ambiguous add-on Folk group was recruitable")
group.members[2] = nil

local previousCalls = 0
group.oddball.id = "test.folk:legacy"
check(bind({ id = "test.folk", api = "1.0" }, definition(group.oddball.id, function(context)
    previousCalls = previousCalls + 1
    check(context.person == record.id and context.stage == "has_trade", "the second callback has the same context")
    return true
end)), "legacy definition failed to bind")
materialized = nil
local legacy = assert(behaviorByID[group.oddball.id])
check(not legacy.canRecruit(group) and previousCalls == 0, "no recruitment before materialization")
materialized = actor
check(legacy.canRecruit(group) and previousCalls == 1, "recruitment runs once after materialization")

SC_TEST_REPORT = "API13_FOLK_RECRUITMENT_PASS checks=" .. status.checks
