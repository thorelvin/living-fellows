-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local O, Identity = SC.Oddballs, SC.FolkIdentity
local id, actorId = "fixture.folk:recruited", "companion-id"
local actor = { name = "June Sample", identity = { forename = "June", surname = "Sample" } }
local group = { id = "origin", lifecycle = "destroyed", oddball = { id = id }, recruitment = {
    status = "joined", joinedActorId = actorId,
} }
local record = { id = actorId, actor = actor, recruited = true, folk = id }
SC.GameplayUtil.idOf = function() return actorId end
SC.Registry = { byId = function(value) if value == actorId then return record end end }
SC.Actor = { remove = function() error("A recruited orphan was removed") end }
SC.Factions.affiliation = function() return nil end
SC.FactionRecruitment = { originForActor = function() return { group = group } end }
local logged = 0
SC.Diagnostics = { report = function(_, owner, message, detail)
    assert(owner == actorId and message == "missing add-on Folk remains a companion" and detail == id)
    logged = logged + 1
end }
assert(O.isMissingAddon(group) and Identity.savedId(id) == id and Identity.known(id) == false)
assert(O.groupForActor(actor) == nil and O.intentFor(actor, {}, {}, nil) == nil)
assert(O.noteMissingRecruited(id, actorId) == true)
assert(O.pulseMissingAddon(group, {}, 0) == true and O.pulseMissingAddon(group, {}, 5000) == true)
assert(logged == 1 and record.actor == actor and record.recruited == true
    and record.folk == id and actor.name == "June Sample" and actor.identity.surname == "Sample",
    "ordinary companion identity or one-time orphan log was lost")
SC_TEST_REPORT = "FOLK_ORPHAN_RECRUITED_PASS ordinary_companion=true retained_identity=true logs=1"
