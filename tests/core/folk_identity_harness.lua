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
    speech[#speech + 1] = { actor = actor, topic = topic, folk = options and options.folk }
    return true, options and options.fallback
end

check(identity.known("duelist_clem_sutter") and not identity.known("hostile_fake")
    and not identity.known("tupelo_boys/member-1")
    and identity.known("tupelo_boys/member-2")
    and identity.known("rosewood_auxiliary/member-3")
    and identity.known("crabtree_sheep_farm/member-1")
    and identity.known("crabtree_sheep_farm/member-2"),
    "known encounter IDs bind the exact supported group member")

local farm, lyle = newGroup("crabtree_sheep_farm", "lyle")
local dewayneActor, dewayne = newActor("folk-actor-dewayne", farm.id)
farm.members[2] = { key = "member-2", role = "resident", actorId = dewayne.id,
    alive = true, identity = dewayne.identity }
farm.oddball.stage, farm.oddball.side = "farm_settled", "dewayne"
fixture.registry[dewayne.id] = nil
local spokenBeforeFarm = #speech
local offeredFarm, farmReason = SC.OddballCrabtree.action(farm, "recruit", fixture.player)
check(not offeredFarm and farmReason == "candidate_not_loaded"
    and farm.recruitment.status == "available" and #speech == spokenBeforeFarm,
    "the Crabtree story cannot offer Lyle while the chosen Dewayne is unloaded")

fixture.registry[dewayne.id] = dewayne
farm.recruitment = { status = "candidate", candidateKey = lyle.key, actorId = lyle.actorId }
local farmSummary = recruitment.summary(farm)
check(farmSummary.canAsk and not farmSummary.canStartTrial and not farmSummary.candidateKey
    and farm.recruitment.candidateKey == lyle.key,
    "the recruitment panel offers a new conversation for a stale saved offer without mutating it")
local staleStarted, staleReason = recruitment.startTrial(farm, fixture.player, false)
check(not staleStarted and staleReason == "named_candidate_no_longer_eligible"
    and farm.recruitment.status == "available" and lyle.away == nil,
    "an old saved offer cannot directly start a trial with the unchosen brother")
check(SC.OddballCrabtree.action(farm, "recruit", fixture.player)
    and farm.recruitment.candidateKey == "member-2"
    and commands.peek(dewayneActor).folk == "crabtree_sheep_farm/member-2",
    "reloading Dewayne enables the story action with the exact recruit and voice")
farm.oddball.side = "lyle"
SC.OddballCrabtree.canRecruit(farm)
local existingTrial = recruitment.summary(farm)
check(existingTrial.status == "trial" and existingTrial.actorId == dewayne.id
    and recruitment.decide(farm, fixture.player, "join")
    and farm.recruitment.joinedActorId == dewayne.id,
    "a previously started trial keeps its actual recruit through an authored-candidate mismatch")

local household, leader = newGroup("duelist_clem_sutter", "ordinary")
household.oddball = nil
local _, resident = newActor("folk-actor-ordinary-resident", household.id)
household.members[2] = { key = "member-2", role = "resident", actorId = resident.id,
    alive = true, identity = resident.identity }
check(leader.role == "leader" and recruitment.ask(household, fixture.player, true)
    and household.recruitment.candidateKey == "member-2",
    "ordinary household selection still chooses its eligible loaded resident")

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
SC.Community.processEvents(64)
local joinMemories = {}
for _, row in ipairs(SC.Community.historyRows()) do
    if row.kind == "folk_joined" then joinMemories[row.sourceId] = row end
end
local hollisJoin = joinMemories[joinedRecord.id]
check(hollisJoin and hollisJoin.folkJoin == "duchess_hollis_burkett"
    and hollisJoin.outcome == "joined" and hollisJoin.at == SC.LifeEvents.now(),
    "confirmed permanent recruitment records the exact actor and date")
check(joinMemories[refusedRecord.id] == nil and joinMemories[record.id] == nil,
    "declined, returned and rolled-back trials leave no permanent join memory")
local nicknamed, nickReason = SC.NicknameLife.onRecruit(joinedActor, fixture.player)
check(not nicknamed and nickReason == "oddball", "joined Strange Folk retain their authored name at recruitment")

-- Denny keeps out of fights from the first step, unless the player says otherwise.
local function doctrineOf(actor) return commands.peek(actor).combatDoctrine end
local run, _, runActor, runRecord = newGroup("jogger_denny_ruckle", "denny")
check(doctrineOf(joinedActor) ~= "stealth" and recruitment.ask(run, fixture.player, true)
    and recruitment.startTrial(run, fixture.player, true) and doctrineOf(runActor) == "stealth"
    and commands.peek(runActor).combatMode == "passive", "his own way of fighting, not the team's")
check(commands.issue(runRecord.id, "set_combat_doctrine", "ranged_support", fixture.player)
    and recruitment.decide(run, fixture.player, "join") and doctrineOf(runActor) == "ranged_support",
    "the player's order outlasts the trial")

-- Blows: nothing in a melee, the end of a trial in a quiet moment, and a
-- companion who leaves where somebody else would fight.
local oldPlayer, oldClock = getPlayer, SC_TEST_CLOCK
function getPlayer() return fixture.player end
local function blow(actor) SC_TEST_CLOCK = SC_TEST_CLOCK + 4000 return factions.onWeaponHitCharacter(fixture.player, actor, nil, 0.1) end
local stories, oldStory = {}, oddballs.storyAction
oddballs.storyAction = function(id, action) stories[#stories + 1] = id .. ":" .. action return true end
local hit, _, hitActor, hitRecord = newGroup("jogger_denny_ruckle", "denny-hit")
recruitment.ask(hit, fixture.player, true) recruitment.startTrial(hit, fixture.player, true)
hitRecord.runtime = { snapshot = { threatCount = 1 } } blow(hitActor)
check(#stories == 0, "a stray swing beside a zombie is an accident")
hitRecord.runtime = nil blow(hitActor)
check(#stories == 1 and stories[1] == hit.id .. ":hurt" and (commands.peek(hitActor).care.playerStrikes or 0) == 0,
    "on a trial run the story hears of the blow")
local issued, oldLife = {}, SC.CompanionLife
SC.CompanionLife = { sendAway = function(id, reason) issued[#issued + 1] = id .. ":" .. reason return true end }
for _ = 1, 3 do blow(runActor) end
check(#issued == 0 and #stories == 1, "a companion bears three")
blow(runActor)
check(#issued == 1 and issued[1] == runRecord.id .. ":player_hit" and commands.peek(runActor).care.playerHostile ~= true,
    "then he leaves and never fights")
for _ = 1, 4 do blow(joinedActor) end
check(#issued == 1 and commands.peek(joinedActor).care.playerHostile == true, "others still fight back")
commands.peek(joinedActor).care.playerHostile, commands.peek(joinedActor).care.playerStrikes = nil, nil
SC.CompanionLife, oddballs.storyAction = oldLife, oldStory
getPlayer, SC_TEST_CLOCK = oldPlayer, oldClock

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
local ownerInventory = performer:getInventory()
local seedDoll = fixture.item("Base.Doll")
function seedDoll:setCustomName(flag) self.nativeCustomName = flag end
ownerInventory:AddItem(seedDoll)
morton.oddball.stage = "unmet"
check(SC.OddballMorton.onSpawn(morton, performer) and morton.oddball.stage == "performing",
    "the factory's unmet Morton starts his first show when his puppet is seeded")
check(seedDoll:getName() == "Buster" and seedDoll.nativeCustomName == true,
    "the original doll receives the native custom-name flag required by save capture")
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

-- Worlds from before 0.27.141 have a seeded puppet with no token.
local function legacyMorton(suffix, stage, names)
    local group, _, actor = newGroup("morton_buster", suffix)
    group.oddball.dollSeeded, group.oddball.stage = true, stage
    actor.inventory = fixture.inventory({})
    local dolls = {}
    for n, name in ipairs(names) do
        dolls[n] = fixture.item("Base.Doll")
        if name ~= "" then dolls[n]:setName(name) end
        actor:getInventory():AddItem(dolls[n])
    end
    return group, actor, dolls
end
local older, olderActor, olderDolls = legacyMorton("legacy-puppet", "together", { "", "Buster" })
check(SC.OddballMorton.busterVoiceStatus(older, olderActor) == true
    and older.oddball.busterToken ~= nil
    and SC.GameplayUtil.itemStableId(olderDolls[2], false) == older.oddball.busterToken
    and SC.GameplayUtil.itemStableId(olderDolls[1], false) == nil,
    "an older Morton adopts the one doll he still carries as Buster")
local adopted = older.oddball.busterToken
olderActor:getInventory():Remove(olderDolls[2])
local renamed = fixture.item("Base.Doll")
renamed:setName("Buster")
olderActor:getInventory():AddItem(renamed)
check(SC.OddballMorton.busterVoiceStatus(older, olderActor) == false and older.oddball.busterToken == adopted
    and SC.GameplayUtil.itemStableId(renamed, false) == nil,
    "after adoption a renamed substitute cannot voice Buster")
local twins, twinsActor = legacyMorton("legacy-twins", "together", { "Buster", "Buster" })
check(SC.OddballMorton.busterVoiceStatus(twins, twinsActor) == nil and twins.oddball.busterToken == nil,
    "two dolls named Buster leave an older Morton unknown rather than invented")
local silent, silentActor = legacyMorton("legacy-silent", "silent", { "Buster" })
check(SC.OddballMorton.busterVoiceStatus(silent, silentActor) == nil and silent.oddball.busterToken == nil,
    "a Morton whose puppet was taken never adopts a doll given back under that name")
local unseeded, unseededActor = legacyMorton("legacy-unseeded", "together", { "Buster" })
unseeded.oddball.dollSeeded = nil
check(SC.OddballMorton.busterVoiceStatus(unseeded, unseededActor) == nil and unseeded.oddball.busterToken == nil,
    "without a seeded puppet a doll named Buster stays unproven")
local waiting, waitingActor = legacyMorton("legacy-waiting", "together", {})
check(SC.OddballMorton.busterVoiceStatus(waiting, waitingActor) == nil, "an empty inventory stays unknown")
local late = fixture.item("Base.Doll")
late:setName("Buster")
waitingActor:getInventory():AddItem(late)
check(SC.OddballMorton.busterVoiceStatus(waiting, waitingActor) == true
    and SC.GameplayUtil.itemStableId(late, false) == waiting.oddball.busterToken,
    "an inventory restored after the first look is adopted on a later look")

-- The review found an exact 128-item legacy cutoff and a separate late-token cutoff.
local function fillBusterInventory(container, total, puppetIndex, nativeList)
    local puppet
    for index = 1, total do
        local item = fixture.item(index == puppetIndex and "Base.Doll" or "Base.Nails")
        if index == puppetIndex then
            item:setName("Buster")
            puppet = item
        end
        container:AddItem(item)
    end
    local view
    if nativeList then
        view = { reads = 0 }
        function view:size() return #container.items end
        function view:get(index)
            self.reads = self.reads + 1
            return container.items[index + 1]
        end
        function container:getItems() return view end
    end
    return puppet, view
end

local function settleBuster(group, actor, view)
    for _ = 1, 12 do
        local previous = view and view.reads
        local status = SC.OddballMorton.busterVoiceStatus(group, actor)
        if view then
            check(view.reads - previous <= 136, "one flat native-list poll does not reread the prior slice")
        end
        if status ~= nil then return status end
    end
end

for _, arrangement in ipairs({
    { 127, 127 }, { 128, 1 }, { 129, 128 }, { 129, 129 }, { 513, 410, true },
}) do
    local total, index, useNativeList = arrangement[1], arrangement[2], arrangement[3]
    local specimen, specimenActor = legacyMorton("legacy-" .. total .. "-" .. index, "recruited", {})
    local original, view = fillBusterInventory(specimenActor:getInventory(), total, index, useNativeList)
    local first = SC.OddballMorton.busterVoiceStatus(specimen, specimenActor)
    check((total <= 128 and first == true) or (total > 128 and first == nil),
        "legacy adoption boundary " .. index .. "/" .. total .. ", first=" .. tostring(first)
            .. ", raw count=" .. #specimenActor:getInventory().items)
    check((first == true or settleBuster(specimen, specimenActor, view) == true)
        and specimen.oddball.busterToken == SC.GameplayUtil.itemStableId(original, false),
        "legacy lookup eventually adopts the exact unique doll at " .. index .. "/" .. total)
end

local lateToken, lateTokenActor = legacyMorton("token-late", "recruited", {})
local lateTokenInventory = lateTokenActor:getInventory()
local lateOriginal, lateView = fillBusterInventory(lateTokenInventory, 385, 385, true)
lateToken.oddball.busterToken = SC.GameplayUtil.itemStableId(lateOriginal, true)
check(SC.OddballMorton.busterVoiceStatus(lateToken, lateTokenActor) == nil
    and settleBuster(lateToken, lateTokenActor, lateView) == true,
    "exact tokens found after several bounded slices")
check(SC.OddballMorton.busterVoiceStatus(lateToken, lateTokenActor) == true,
    "later observations revalidate the exact doll without restarting from the beginning")
lateTokenInventory:Remove(lateOriginal)
check(SC.OddballMorton.busterVoiceStatus(lateToken, lateTokenActor) == nil
    and settleBuster(lateToken, lateTokenActor, lateView) == false,
    "removing the cached original revokes proof and missing requires a completed scan")

local function busterBag(parent)
    local bag = fixture.inventory({})
    parent:AddItem(fixture.item("Base.Bag_Schoolbag", "Container", { nestedInventory = bag }))
    return bag
end

local nestedLegacy, nestedActor = legacyMorton("legacy-bags", "recruited", {})
local nestedRoot = nestedActor:getInventory()
local filledBag, puppetBag = busterBag(nestedRoot), busterBag(nestedRoot)
local _, bagView = fillBusterInventory(filledBag, 280, nil, true)
fillBusterInventory(puppetBag, 80, nil, true)
local nestedOriginal = fillBusterInventory(busterBag(puppetBag), 5, 5, true)
check(SC.OddballMorton.busterVoiceStatus(nestedLegacy, nestedActor) == nil
    and settleBuster(nestedLegacy, nestedActor, bagView) == true
    and nestedLegacy.oddball.busterToken == SC.GameplayUtil.itemStableId(nestedOriginal, false),
    "resumes inside a long first bag and enters a later nested puppet bag")

local splitTwins, splitActor = legacyMorton("legacy-split-twins", "recruited", {})
local splitRoot = splitActor:getInventory()
local firstTwin = fillBusterInventory(busterBag(splitRoot), 1, 1)
local secondTwin = fillBusterInventory(busterBag(splitRoot), 200, 200, true)
check(settleBuster(splitTwins, splitActor) == nil and splitTwins.oddball.busterToken == nil
    and SC.GameplayUtil.itemStableId(firstTwin, false) == nil
    and SC.GameplayUtil.itemStableId(secondTwin, false) == nil,
    "does not stamp either same-name doll across different slices and bags")

local changed, changedActor = legacyMorton("legacy-changing", "recruited", {})
local changedRoot = changedActor:getInventory()
local candidateBag = busterBag(changedRoot)
local removedCandidate = fillBusterInventory(candidateBag, 1, 1)
fillBusterInventory(busterBag(changedRoot), 259)
check(SC.OddballMorton.busterVoiceStatus(changed, changedActor) == nil,
    "starts legacy proof before checking the whole inventory")
candidateBag:Remove(removedCandidate)
check(settleBuster(changed, changedActor) == nil and changed.oddball.busterToken == nil
    and SC.GameplayUtil.itemStableId(removedCandidate, false) == nil,
    "does not stamp a candidate removed from an already-inspected bag")
candidateBag:AddItem(removedCandidate)
check(settleBuster(changed, changedActor) == true,
    "restarts from current contents after a bag mutation")

local moved, movedActor = legacyMorton("legacy-bag-moved", "recruited", {})
local movedRoot = movedActor:getInventory()
fillBusterInventory(movedRoot, 1)
local movedBag = busterBag(movedRoot)
local packedDoll = fillBusterInventory(movedBag, 1, 1)
fillBusterInventory(busterBag(movedRoot), 220, nil, true)
local luggage = movedRoot.items[2]
check(SC.OddballMorton.busterVoiceStatus(moved, movedActor) == nil, "sees a puppet in a bag on the first slice")
movedRoot:Remove(luggage)
local borrowedInventory = fixture.inventory({})
borrowedInventory:AddItem(luggage)
movedRoot:AddItem(fixture.item("Base.Nails"))
movedRoot.items[2], movedRoot.items[3] = movedRoot.items[3], movedRoot.items[2]
check(settleBuster(moved, movedActor) == nil and moved.oddball.busterToken == nil
    and SC.GameplayUtil.itemStableId(packedDoll, false) == nil,
    "a doll in the same bag and slot is no longer eligible when that bag leaves the actor")

local moveWithin, withinActor = legacyMorton("legacy-puppet-moved", "recruited", {})
local withinRoot = withinActor:getInventory()
local oldBag, newBag = busterBag(withinRoot), busterBag(withinRoot)
local transferred = fillBusterInventory(oldBag, 1, 1)
local equalFiller = fixture.item("Base.Nails")
newBag:AddItem(equalFiller)
fillBusterInventory(busterBag(withinRoot), 220, nil, true)
check(SC.OddballMorton.busterVoiceStatus(moveWithin, withinActor) == nil,
    "starts observing the legacy candidate at its old location")
oldBag:Remove(transferred)
newBag:Remove(equalFiller)
newBag:AddItem(transferred)
oldBag:AddItem(equalFiller)
check(SC.OddballMorton.busterVoiceStatus(moveWithin, withinActor) == nil
    and SC.GameplayUtil.itemStableId(transferred, false) == nil,
    "moving an exact item between previously observed bags requires a fresh uniqueness walk")
check(settleBuster(moveWithin, withinActor) == true
    and moveWithin.oddball.busterToken == SC.GameplayUtil.itemStableId(transferred, false),
    "the fresh walk adopts the same item at its current location")


local modified, modifiedActor = legacyMorton("legacy-invalidation", "recruited", {})
local modifiedRoot = modifiedActor:getInventory()
local originalCandidate = fillBusterInventory(modifiedRoot, 257, 4)
check(SC.OddballMorton.busterVoiceStatus(modified, modifiedActor) == nil, "starts a partial flat scan")
local newlyNamed = modifiedRoot.items[7]
newlyNamed.itemType = "Base.Doll"
newlyNamed:setName("Buster")
SC.InventoryIndex.touch(modifiedActor)
check(settleBuster(modified, modifiedActor) == nil and modified.oddball.busterToken == nil
    and SC.GameplayUtil.itemStableId(originalCandidate, false) == nil,
    "an inventory revision invalidates candidates already inspected in an unchanged-size list")

SC.Dialogue.say = oldDialogue
local darlaKey = "sleeping_it_off/darla_jo"
local kennyKey = "sleeping_it_off/kenny_hoskins"
local darla, darlaMember, darlaActor = newGroup("sleeping_it_off", "darla")
local kenny, kennyMember, kennyActor, kennyRecord = newGroup("sleeping_it_off", "kenny")
darlaMember.identity = { forename = "Renamed", visualSeed = 3100212 }
kennyMember.identity = { forename = "Darla Jo", visualSeed = 3100213 }
check(identity.fromGroup(darla, darlaMember) == darlaKey and identity.fromGroup(kenny, kennyMember) == kennyKey,
    "the stock visual seed distinguishes both Sleeper castings even after renaming")
check(identity.fromGroup(darla, kennyMember) == nil and not identity.known("sleeping_it_off/another"),
    "another group's member and an unrecognized casting cannot claim a profile")
local unknown, unknownMember = newGroup("sleeping_it_off", "uncertain")
unknownMember.identity = { forename = "Darla Jo", surname = "Simms" }
check(identity.fromGroup(unknown, unknownMember) == "sleeping_it_off",
    "a display name alone leaves a Sleeper identity unqualified")
local recruits, voluntary, orderEvents = {}, {}, {}
local previousDarlaOrder = commands.peek(darlaActor).order
SC.Lifecycle.on("order.changed", "event-faction-fixture", function(event)
    orderEvents[#orderEvents + 1] = event
end)
SC.Lifecycle.on("companion.recruited", "event-faction-fixture", function(event)
    recruits[#recruits + 1] = { payload = event, status = recruitment.initialize(kenny).status }
end)
SC.Lifecycle.on("companion.left", "event-faction-fixture", function(event)
    voluntary[#voluntary + 1] = event
end)
check(recruitment.ask(darla, fixture.player, true) and recruitment.startTrial(darla, fixture.player, true)
    and commands.peek(darlaActor).folk == darlaKey,
    "a fresh Sleeper trial receives its exact cast identity")
check(#orderEvents == 1 and orderEvents[1].companion == darlaActor.id
        and orderEvents[1].previous == previousDarlaOrder and orderEvents[1].order == "follow",
    "joining a trial notifies the new order only after acceptance")
rejectReturn = true
check(not recruitment.returnNow(darla, fixture.player, true) and #orderEvents == 1,
    "a faction rollback does not publish the temporary order")
rejectReturn = false
commands.peek(darlaActor).folk = "sleeping_it_off"
check(recruitment.returnNow(darla, fixture.player, true) and commands.peek(darlaActor).folk == nil,
    "returning a pre-upgrade Sleeper trial also clears the old unqualified stamp")
check(#recruits == 0 and #voluntary == 1 and voluntary[1].reason == "dismissed"
        and type(voluntary[1].at) == "number",
    "a rescinded trial publishes its departure and no permanent recruitment")
check(#orderEvents == 2 and orderEvents[2].previous == "follow" and orderEvents[2].order == "faction_duty"
        and orderEvents[2].serial == commands.peek(darlaActor).commandSerial,
    "a committed return publishes only its final order")
check(recruitment.ask(kenny, fixture.player, true) and recruitment.startTrial(kenny, fixture.player, true)
    and recruitment.decide(kenny, fixture.player, "join"), "join the alternative Sleeper normally")
check(#recruits == 1 and recruits[1].payload.companion == kennyRecord.id and recruits[1].status == "joined",
    "the permanent faction join emits once after both membership owners commit")
kennyRecord.folk = "sleeping_it_off"
kennyRecord.state.folk = "sleeping_it_off"
kennyActor:getModData().SC_Folk = "sleeping_it_off"
commands.reset(kennyActor)
check(commands.restore(kennyActor, kennyRecord)
    and commands.peek(kennyActor).folk == "sleeping_it_off", "pre-upgrade Sleeper save loads without guessing")
local kennySerial = commands.peek(kennyActor).commandSerial
identity.observeRecruited(kenny, fixture.clock)
check(commands.peek(kennyActor).folk == kennyKey and commands.peek(kennyActor).commandSerial == kennySerial
    and commands.export(kennyActor).folk == kennyKey, "exact older-save evidence upgrades the proper casting once")
check(not commands.rememberFolk(kennyActor, darlaKey)
    and commands.peek(kennyActor).folk == kennyKey, "the other casting cannot overwrite a proved identity")

-- The Journal tells the same story the person tells in Talk.
local function journalFor(suffix, folk, revealed, rolled)
    local actor = newActor("folk-journal-" .. suffix)
    local state = commands.peek(actor)
    state.folk, state.personality = folk, rolled
    state.personalityProfile = state.personalityProfile or {}
    state.personalityProfile.archetype = rolled
    state.reveals = state.reveals or {}
    state.reveals.background = revealed
    return SC.Journal.build(actor, state, { name = suffix }), state
end
local clemKit = SC.FolkVoiceLines.duelist_clem_sutter
local clemJournal, clemState = journalFor("clem", "duelist_clem_sutter", 3, "cautious")
local rolledProfession = SC.Background.professionLabel(clemState.background)
local clemRows = clemJournal.background
check(identity.known("duelist_clem_sutter") and clemKit.voice == "brave"
    and clemJournal.backgroundProfile.profession == clemKit.occupation
    and clemJournal.backgroundProfile.profession ~= rolledProfession
    and clemJournal.profile.label == SC.GameplayUtil.text("UI_SC_Personality_brave", "Brave")
    and clemJournal.profile.archetype == "cautious",
    "a Strange Folk's Journal names the work and manner they speak of, not the rolled ones")
check(#clemRows == 3 and clemRows[1].spoken and clemRows[1].key == "occupation"
    and clemRows[1].value == "\"" .. clemKit.background[1][1] .. "\""
    and clemRows[2].value == "\"" .. clemKit.background[2][1] .. "\""
    and clemRows[3].value == "\"" .. clemKit.background[3][1] .. "\"",
    "revealed Journal facts quote the person's own background answers in reveal order")
local hiddenJournal = journalFor("clem-hidden", "duelist_clem_sutter", 0, "cautious")
check(#hiddenJournal.background == 0, "an unrevealed Strange Folk past stays private")
local mortonJournal = journalFor("morton", "morton_buster", 2, "brave")
check(#mortonJournal.background == 2
    and mortonJournal.background[1].value
        == "\"I worked as a ventriloquist. Birthday parties, weddings, and one very sad funeral.\""
    and not mortonJournal.background[2].value:find("Buster:", 1, true)
    and not mortonJournal.background[2].value:find("Morton:", 1, true),
    "Morton's Journal quotes him without the speaker label or a line only Buster's presence allows")
local plainJournal, plainState = journalFor("plain", nil, 1, "cautious")
check(plainJournal.backgroundProfile.profession == SC.Background.professionLabel(plainState.background)
    and plainJournal.background[1] and plainJournal.background[1].spoken == nil
    and plainJournal.background[1].value == SC.Background.professionLabel(plainState.background)
    and plainJournal.profile.label == SC.GameplayUtil.text("UI_SC_Personality_cautious", "Cautious"),
    "an ordinary companion's Journal keeps the rolled background")
local occupations = 0
for folk, kit in pairs(SC.FolkVoiceLines) do
    check(type(kit.occupation) == "string" and kit.occupation ~= "" and #kit.occupation <= 32
        and not kit.occupation:find("[^%w ,%-]") and type(kit.voice) == "string",
        "every Strange Folk kit names a short Journal occupation: " .. tostring(folk))
    occupations = occupations + 1
end
check(occupations == 42, "all 42 recruitable folk have a Journal occupation")

SC_TEST_REPORT = "FOLK_IDENTITY_PASS checks=" .. tostring(checks)
