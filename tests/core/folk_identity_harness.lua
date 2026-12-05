-- SPDX-License-Identifier: MIT
-- Strange Folk attribution follows the exact recruitment member and survives
-- save/restore without borrowing the actor's rolled gameplay personality.
local SC = LivingFellows
local fixture = SC.TestFixture
local identity = SC.FolkIdentity
local commands = SC.Commands
local recruitment = SC.FactionRecruitment
local factions = SC.Factions
local oddballs = SC.Oddballs

local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "folk identity " .. tostring(checks) .. ": " .. message)
end

local groups, groupRows = {}, {}
local function newActor(id, factionId)
    local actor = fixture.actor(id, 2, 2, {})
    local record = {
        id = id, actor = actor, recruited = factionId == nil, factionId = factionId,
        factionRole = factionId and "leader" or nil,
        identity = { forename = "Kentucky", surname = "Fixture" },
    }
    fixture.registry[id] = record
    check(commands.restore(actor, record), "restore fixture actor")
    return actor, record
end

local function newGroup(folk, suffix)
    local id = "folk-group-" .. suffix
    local actor, record = newActor("folk-actor-" .. suffix, id)
    local member = {
        key = "member-1", role = "leader", actorId = record.id, alive = true,
        identity = record.identity,
    }
    local group = {
        id = id, standing = "Trusted", lifecycle = "settled", members = { member },
        oddball = { id = folk }, offenses = {},
    }
    groups[id] = group
    groupRows[#groupRows + 1] = group
    return group, member, actor, record
end

factions.group = function(id) return groups[id] end
factions.list = function() return groupRows end
local rejectReturn, rejectJoin
factions.detachMemberForRecruitment = function(id, key)
    local member = factions.member(groups[id], key)
    member.away = "recruitment_trial"
    return true, { actorId = member.actorId, role = member.role }
end
factions.restoreMemberFromRecruitment = function(id, key)
    if rejectReturn then return false, "fixture_refused_return" end
    local member = factions.member(groups[id], key)
    member.away = nil
    return true, member
end
factions.completeMemberRecruitment = function(id, key, actorId)
    if rejectJoin then return false, "fixture_refused_join" end
    local group = groups[id]
    local member = factions.member(group, key)
    if member.actorId ~= actorId then return false, "wrong_actor" end
    member.away, member.actorId = nil, nil
    member.departed, member.departedActorId = true, actorId
    group.lifecycle, group.oddball.stage = "destroyed", "recruited"
    return true, member
end

local speech = {}
local oldDialogue = SC.Dialogue.say
SC.Dialogue.say = function(actor, topic, _, _, options)
    speech[#speech + 1] = { actor = actor, topic = topic, folk = options.folk }
    return true, options.fallback
end

check(identity.known("duelist_clem_sutter") and not identity.known("hostile_fake")
    and not identity.known("tupelo_boys/member-1")
    and identity.known("tupelo_boys/member-2")
    and identity.known("rosewood_auxiliary/member-3")
    and identity.known("crabtree_sheep_farm/member-1")
    and identity.known("crabtree_sheep_farm/member-2"),
    "known encounter IDs bind the exact supported group member")

local group, member, actor, record = newGroup("duelist_clem_sutter", "clem")
group.oddball.stage = "won"
group.oddball.duelEnded, group.oddball.duelResult = true, "clem_wounded"
check(recruitment.ask(group, fixture.player, true)
    and speech[#speech].topic == "faction.recruit.candidate"
    and speech[#speech].folk == group.oddball.id
    and commands.peek(actor).folk == nil,
    "candidate speech receives exact identity without mutating an unjoined actor")
check(recruitment.startTrial(group, fixture.player, true)
    and commands.peek(actor).folk == group.oddball.id,
    "the command transaction stamps the trial identity before speech")
local facts = identity.evidence(actor, commands.peek(actor))
check(facts.clem_lost_duel and not facts.clem_gear_claimed,
    "duel completion does not assert that optional gear was claimed")

rejectReturn = true
check(not recruitment.returnNow(group, fixture.player, true)
    and commands.peek(actor).folk == group.oddball.id
    and record.recruited == true and group.recruitment.status == "trial",
    "a failed faction return restores the existing exact trial identity")
rejectReturn = false
check(recruitment.returnNow(group, fixture.player, true)
    and commands.peek(actor).folk == nil and record.recruited == false
    and speech[#speech].topic == "faction.recruit.return" and speech[#speech].folk == group.oddball.id,
    "a successful return clears the roster identity but still owns its line")

local refused, _, refusedActor, refusedRecord = newGroup("morton_buster", "refused")
check(recruitment.ask(refused, fixture.player, true) and recruitment.startTrial(refused, fixture.player, true),
    "create a trial for a rejected join")
local beforeJoin = #speech
rejectJoin = true
check(not recruitment.decide(refused, fixture.player, "join")
    and commands.peek(refusedActor).folk == nil and refusedRecord.recruited == false
    and #speech == beforeJoin,
    "rejected join rolls back identity and never delivers its committed join line")
rejectJoin = false

local joined, joinedMember, joinedActor, joinedRecord = newGroup("duchess_hollis_burkett", "hollis")
check(recruitment.ask(joined, fixture.player, true) and recruitment.startTrial(joined, fixture.player, true)
    and recruitment.decide(joined, fixture.player, "join"),
    "complete the fixture's ordinary public faction recruitment")
check(joined.lifecycle == "destroyed" and joinedMember.actorId == nil
    and joinedMember.departedActorId == joinedRecord.id
    and speech[#speech].actor == joinedActor and speech[#speech].topic == "faction.recruit.join",
    "join speech survives retirement through the exact accepted actor")
local nicknamed, nickReason = SC.NicknameLife.onRecruit(joinedActor, fixture.player)
check(not nicknamed and nickReason == "oddball", "joined Strange Folk retain their authored name at recruitment")

local exported = commands.export(joinedActor)
commands.reset(joinedActor)
local cold, coldRecord = newActor(joinedRecord.id)
coldRecord.folk, coldRecord.folkFacts = exported.folk, exported.folkFacts
check(commands.restore(cold, coldRecord) and commands.peek(cold).folk == joined.oddball.id,
    "cold command export and restore preserve encounter identity")
local _, badRecord = newActor("folk-unknown")
badRecord.folk = "future_encounter/not_yet_known"
badRecord.folkFacts = { duchess_alive = true }
check(commands.restore(badRecord.actor, badRecord)
    and commands.export(badRecord.actor).folk == badRecord.folk
    and identity.evidence(badRecord.actor, commands.peek(badRecord.actor)).duchess_alive == nil,
    "opaque future identity stays saved without conferring a known voice")

local legacy, legacyMember, legacyActor, legacyRecord = newGroup("milli_tea_and_trouble", "legacy")
legacy.lifecycle = "destroyed"
legacyMember.departed, legacyMember.departedActorId, legacyMember.actorId = true, legacyRecord.id, nil
legacy.recruitment = { status = "joined", candidateKey = legacyMember.key, joinedActorId = legacyRecord.id }
legacyRecord.recruited, legacyRecord.factionId, legacyRecord.factionRole = true, nil, nil
legacyActor:getModData().SC_FactionId = nil
legacyActor:getModData().SC_FactionRole = nil
check(commands.restore(legacyActor, legacyRecord) and commands.peek(legacyActor).folk == nil,
    "old roster record starts without attribution")
local beforeSerial = commands.peek(legacyActor).commandSerial
local animals = {}
SC.OddballAnimals = { status = function(_, slot) return animals[slot], fixture.player end }
animals[1], animals[2] = "alive", "unloaded"
fixture.worldHour = 16.5
oddballs.pulse(fixture.player, fixture.clock)
local legacyState = commands.peek(legacyActor)
local legacyFacts = identity.evidence(legacyActor, legacyState)
check(legacyState.folk == legacy.oddball.id and legacyState.commandSerial == beforeSerial,
    "a retired stock story backfills the exact saved member without a new order")
check(legacyFacts.dumpling_alive and legacyFacts.four_pm
    and not legacyFacts.bandit_alive and not legacyFacts.bandit_dead,
    "clock and live animal gates distinguish unknown from death")

local caregiver, caregiverRecord = newActor("folk-caregiver")
legacy.oddball.keeperDead, legacy.oddball.caregiverActorId = true, caregiverRecord.id
legacyMember.alive = false
legacy.recruitment.joinedActorId = caregiverRecord.id
identity.observeRecruited(legacy, fixture.clock)
check(commands.peek(caregiver).folk == nil, "substitute caregiver never receives the original keeper's voice")
fixture.clock = fixture.clock + 3001
check(not identity.evidence(legacyActor, legacyState).dumpling_alive, "outdated animal facts expire")

local morton, _, performer = newGroup("morton_buster", "puppet")
check(SC.OddballMorton.onSpawn(morton, performer), "spawn the original puppet")
local ownerInventory = performer:getInventory()
local puppet
for _, item in ipairs(ownerInventory:getItems()) do
    if SC.GameplayUtil.itemType(item) == "Base.Doll" then puppet = item end
end
check(SC.OddballMorton.busterVoiceStatus(morton, performer) == true
    and SC.GameplayUtil.itemStableId(puppet, false) == morton.oddball.busterToken,
    "voice proof identifies the actual original item by its persistent token")
ownerInventory:Remove(puppet)
local substitute = fixture.item("Base.Doll")
substitute:setName("Buster")
ownerInventory:AddItem(substitute)
check(SC.OddballMorton.busterVoiceStatus(morton, performer) == false,
    "a same-type replacement with the same display name cannot voice Buster")
local rehydrated = fixture.item("Base.Doll", nil, { modData = puppet:getModData() })
ownerInventory:AddItem(rehydrated)
check(SC.OddballMorton.busterVoiceStatus(morton, performer) == true,
    "the exact item ModData token can prove the recreated puppet")
morton.oddball.busterToken = nil
check(SC.OddballMorton.busterVoiceStatus(morton, performer) == nil,
    "a legacy item with no proof is unknown rather than invented")

SC.Dialogue.say = oldDialogue
SC_TEST_REPORT = "FOLK_IDENTITY_PASS checks=" .. tostring(checks)
