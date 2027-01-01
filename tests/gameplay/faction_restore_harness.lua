-- SPDX-License-Identifier: MIT
-- Distinct subject regressions retained from the former gameplay monolith.
local f = assert(LivingFellows.TestFixture)
local check, item, inventory, actor, zombie = f.check, f.item, f.inventory, f.actor, f.zombie
local bodyPart, bodyDamage, buildKit = f.bodyPart, f.bodyDamage, f.buildKit
local cell, registry, player, containerObject = f.cell, f.registry, f.player, f.containerObject
local makeSquare, squares, movementLog, squareKey = f.makeSquare, f.squares, f.movementLog, f.squareKey
function LivingFellows.__testFactionRestoreTransactions()
local Factions = LivingFellows.Factions
local World = LivingFellows.FactionWorld
local Actor = LivingFellows.Actor
-- Earlier gameplay cases leave a marked store on this shared test square.
-- The transaction fixture needs a genuinely clear tile for its spawn ticket.
local fixtureSquare = cell:getGridSquare(2, 2, 0)
local fixtureObjects, fixtureSpecialObjects =
    fixtureSquare.objects, fixtureSquare.specialObjects
fixtureSquare.objects, fixtureSquare.specialObjects = {}, {}
local baseline = {
    schema = 1, sequence = 7, lastWorldSpawnDay = 3, lastProductionCheckDay = 4,
    order = { "faction-transaction-a" },
    groups = {
        ["faction-transaction-a"] = {
            id = "faction-transaction-a", archetype = "barricaded_household",
            name = "Transaction household A", lifecycle = "settled",
            standing = "Tolerated", reputation = 5, discovered = true,
            barterUnlocked = false, permanentHostility = false,
            shortageKind = "food",
            house = {
                id = "1:1:4:4", bounds = { x1 = 1, y1 = 1, x2 = 4, y2 = 4, z = 0 },
                anchor = { x = 2, y = 2, z = 0 },
                interior = { { x = 2, y = 2, z = 0 } }, openings = {},
            },
            members = { { key = "member-a", role = "leader", identity = {
                forename = "Ada", surname = "Test", gender = "female",
            }, alive = true, hibernated = false } },
            jobs = {}, offenses = {}, history = {},
            request = { kind = "food", status = "available", rewardReserved = true,
                required = { { category = "food", count = 1 } }, reward = {} },
        },
    },
}

local function candidateDocument()
    local candidate = LivingFellows.StableValue.copyStrict(baseline, {
        maxDepth = 16, maxEntries = 131072, path = "$.transactionCandidate",
    })
    local second = LivingFellows.StableValue.copyStrict(
        baseline.groups["faction-transaction-a"], {
            maxDepth = 16, maxEntries = 131072, path = "$.transactionGroup",
        })
    second.id, second.name = "faction-transaction-b", "Transaction household B"
    second.house.id = "5:1:8:4"
    second.house.anchor = { x = 6, y = 2, z = 0 }
    second.house.bounds = { x1 = 5, y1 = 1, x2 = 8, y2 = 4, z = 0 }
    second.house.interior = { { x = 6, y = 2, z = 0 } }
    second.members[1].key = "member-b"
    candidate.sequence = 99
    candidate.order[2] = second.id
    candidate.groups[second.id] = second
    return candidate
end

local function relationCount(document)
    local amount = 0
    for _ in pairs(document and document.relations or {}) do amount = amount + 1 end
    return amount
end

local function sameWorldState(left, right)
    return relationCount(left) == relationCount(right)
        and left.serial == right.serial and left.version == right.version
        and left.nextEventHour == right.nextEventHour
        and #(left.news or {}) == #(right.news or {})
end

Factions.reset()
check(Factions.restore(baseline), "transaction fixture restores its baseline household")
World.reset()
check(World.reconcile(), "transaction fixture starts with a reconciled world graph")
World.pulse(10)

do
    local point = { x = 2, y = 2, z = 0 }
    local house = baseline.groups["faction-transaction-a"].house
    local site = { kind = "family_pyre", room = "clearing", anchor = point,
        spawn = point, house = { id = "family-pyre:2:2", anchor = point,
            bounds = house.bounds, interior = {point}, openings = {} },
        familySpawns = {{x=1,y=2,z=0}, {x=2,y=3,z=0}, {x=3,y=2,z=0}} }
    local group, reason = Factions.createOddballGroup(site, { id = "family_pyre_caleb_hensley",
        name = "Caleb Hensley", archetype = "oddball_resident", recruitment = false,
        identity = { forename = "Caleb", surname = "Hensley", gender = "male", outfit = "Farmer" } }, true)
    check(group ~= nil, "create Caleb's clearing: " .. tostring(reason))
    local save = Factions.export()
    local restored, why = Factions.restore(save)
    check(restored and Factions.group("faction-transaction-a") and Factions.group(group.id)
        and #Factions.group(group.id).oddball.site.familySpawns == 3,
        "Caleb's clearing and its neighbouring household survive a restore: " .. tostring(why))
    local story = save.groups[group.id].oddball
    story.id = "other_encounter"
    check(not Factions.restore(save), "only Caleb can use his clearing")
    story.id = "family_pyre_caleb_hensley"
    story.site.familySpawns[2].x = "missing"
    check(not Factions.restore(save) and Factions.group(group.id).oddball.site.familySpawns[2].x == 2,
        "a damaged clearing cannot replace the healthy faction world")
    check(Factions.restore(baseline), "restore original household after clearing fixture")
end

do
    local save = candidateDocument()
    local group = save.groups["faction-transaction-b"]
    group.archetype = "oddball_resident"
    group.members[1].actorId = "sc-kenley-saved"
    group.oddball = { id = "gunshop_bob_kenley", stage = "siege",
        site = { kind = "resident", anchor = {x = 6, y = 2, z = 0},
            spawn = {x = 6, y = 2, z = 0} },
        spawned = 3, killed = 1 }
    local accepted, why = Factions.restore(save)
    local restored = Factions.group(group.id)
    check(accepted and restored and Factions.group("faction-transaction-a")
        and restored.oddball.spawned == true and restored.oddball.hordeSpawned == 3
        and restored.oddball.killed == 1 and restored.members[1].actorId == "sc-kenley-saved"
        and group.oddball.spawned == 3,
        "the legacy siege count restores alongside its household and original actor: " .. tostring(why))
    group.oddball.spawned = 0
    check(Factions.restore(save) and Factions.group(group.id).oddball.spawned == true,
        "zero zombies preserves an encounter whose actor had already spawned")
    group.members[1].actorId = nil
    check(Factions.restore(save) and Factions.group(group.id).oddball.spawned == false,
        "zero zombies keeps an unspawned encounter available")
    group.oddball.id = "different_encounter"
    check(not Factions.restore(save),
        "the migration applies only to Kenley's known legacy count")
    check(Factions.restore(baseline), "restore original household after gun-shop fixture")
end

do
    local beforeFaction, beforeWorld = Factions.export(), World.export()
    local originalReconcile = World.reconcile
    World.reconcile = function()
        originalReconcile()
        error("forced reconcile exception after mutation")
    end
    local accepted, reason = Factions.restore(candidateDocument())
    World.reconcile = originalReconcile
    local afterFaction, afterWorld = Factions.export(), World.export()
    check(not accepted
        and string.find(tostring(reason), "forced reconcile exception", 1, true) ~= nil
        and #afterFaction.order == 1 and afterFaction.order[1] == beforeFaction.order[1]
        and afterFaction.sequence == beforeFaction.sequence
        and Factions.group("faction-transaction-b") == nil
        and sameWorldState(afterWorld, beforeWorld),
        "a reconcile exception rolls back faction globals and world mutations")
end

do
    local beforeWorld = World.export()
    local originalReconcile = World.reconcile
    World.reconcile = function()
        originalReconcile()
        return false, "forced reconcile rejection after mutation"
    end
    local accepted, reason = Factions.restore(candidateDocument())
    World.reconcile = originalReconcile
    local afterWorld = World.export()
    check(not accepted
        and string.find(tostring(reason), "forced reconcile rejection", 1, true) ~= nil
        and Factions.group("faction-transaction-a") ~= nil
        and Factions.group("faction-transaction-b") == nil
        and sameWorldState(afterWorld, beforeWorld),
        "a reconcile false result is a transactional failure, not a partial restore")
end

do
    local beforeWorld = World.export()
    local replacement = LivingFellows.StableValue.copyStrict(beforeWorld, {
        maxDepth = 8, maxEntries = 8192, path = "$.worldReplacement",
    })
    replacement.serial, replacement.version = 41, 73
    replacement.nextEventHour = 999
    local originalReconcile = World.reconcile
    World.reconcile = function() return false, "forced world restore rejection" end
    local accepted, reason = World.restore(replacement)
    World.reconcile = originalReconcile
    check(not accepted and reason == "forced world restore rejection"
        and sameWorldState(World.export(), beforeWorld),
        "faction-world restore rolls back when reconciliation returns false")
end

do
    local originalBegin = Actor.beginSpawn
    local originalPoll = Actor.pollSpawn
    local originalCancel = Actor.cancelSpawn
    local activeTicket = { id = "faction-transaction-ticket" }
    local beginCalls, pollCalls, cancelCalls = 0, 0, 0
    Actor.beginSpawn = function()
        beginCalls = beginCalls + 1
        return activeTicket, "spawn_pending"
    end
    Actor.pollSpawn = function(ticket)
        if ticket == activeTicket then pollCalls = pollCalls + 1 end
        return nil, "spawn_pending"
    end
    Actor.cancelSpawn = function(ticket)
        if ticket == activeTicket then cancelCalls = cancelCalls + 1 end
        return false, "forced cancellation rejection"
    end
    Factions._nextProductionAt = math.huge
    Factions.pulse(player, f.clock)
    Factions.pulse(player, f.clock + 1)
    check(beginCalls == 1 and Factions.group("faction-transaction-a").members[1].spawnQueued == true,
        "transaction fixture owns one active faction spawn before restore")

    local beforeWorld = World.export()
    local cleared, clearReason = Factions.restore(nil)
    check(not cleared
        and string.find(tostring(clearReason), "forced cancellation rejection", 1, true) ~= nil
        and Factions.group("faction-transaction-a") ~= nil
        and Factions.group("faction-transaction-a").members[1].spawnQueued == true,
        "nil faction restore preserves live state when spawn cancellation fails")

    local accepted, reason = Factions.restore(candidateDocument())
    local afterWorld = World.export()
    check(not accepted
        and string.find(tostring(reason), "forced cancellation rejection", 1, true) ~= nil
        and cancelCalls == 2 and Factions.group("faction-transaction-a") ~= nil
        and Factions.group("faction-transaction-b") == nil
        and Factions.group("faction-transaction-a").members[1].spawnQueued == true
        and sameWorldState(afterWorld, beforeWorld),
        "late spawn cancellation failure rolls back candidate groups, queue state and world relations")
    Factions.pulse(player, f.clock + 2)
    check(pollCalls == 1 and beginCalls == 1,
        "the original active spawn ticket remains owned after restore rollback")

    Actor.cancelSpawn = function(ticket)
        if ticket == activeTicket then cancelCalls = cancelCalls + 1 end
        return true
    end
    check(Factions.restore(baseline) and cancelCalls == 3,
        "a verified cancellation commits the replacement and clears transient spawn work")
    Actor.beginSpawn, Actor.pollSpawn, Actor.cancelSpawn = originalBegin, originalPoll, originalCancel
end

-- A resident's distance-based wake must restore the same snapshot as a save
-- load before publishing the new native actor, or it wakes naked and empty.
do
    local SC = LivingFellows
    local originalPersistence, originalBegin, originalPoll = SC.Persistence, Actor.beginSpawn, Actor.pollSpawn
    local clockBefore = f.clock
    check(Factions.restore(baseline), "wake fixture restores one household")
    local group = Factions.group("faction-transaction-a")
    local member = group.members[1]
    local saved = { id = "resident-wake-test", identity = member.identity,
        inventory = { receipt = "outfit-and-kit" }, vitals = { health = 83 } }
    local native = actor(saved.id, 2, 2, { recruited = false })
    member.actorId = saved.id
    registry[saved.id] = { id = saved.id, actor = native, factionId = group.id, runtime = {} }
    local originalRemove, originalCanSee = Actor.remove, SC.GameplayUtil.canSee
    local originalSenses, originalComplete = SC.Senses.snapshot, SC.Senses.isCompleteObservation
    local originalX, originalY = player.worldX, player.worldY
    player.worldX, player.worldY = 1000, 1000
    Actor.remove = function(subject)
        assert(subject == native)
        registry[saved.id] = nil
        return true
    end
    SC.GameplayUtil.canSee = function() return false end
    SC.Senses.snapshot = function() return { valid = true, threatCount = 0 } end
    SC.Senses.isCompleteObservation = function() return true end
    local initialized, finished, reject = 0, 0, true
    SC.Persistence = {
        captureRecord = function(record)
            assert(record.actor == native)
            return saved
        end,
        initializeRestoredActor = function(native, input, snapshot)
            initialized = initialized + 1
            assert(snapshot == saved and input.factionId == group.id)
            if reject then return false, "saved_clothing_restore_failed" end
            native.savedInventory, native.savedVitals = snapshot.inventory, snapshot.vitals
            return true
        end,
        finishRestoredActor = function(native, snapshot)
            assert(registry[saved.id].actor == native and snapshot == saved)
            finished = finished + 1
        end,
    }
    for _ = 1, 12 do f.clock = f.clock + 3000; Factions.pulse(player, f.clock) end
    check(registry[saved.id] == nil and Factions.retainsActor(saved.id),
        "a distant household holds the sleeping actor's ID across repeated pulses")
    check(not Factions.affiliation({ id = saved.id, actor = native }),
        "a retained snapshot does not give a retired native actor active affiliation")
    check(not Factions.retainsActor("other-resident"), "a household snapshot is specific to one ID")
    local sleeping = assert(Factions.export())
    check(Factions.restore(nil) and not Factions.retainsActor(saved.id),
        "loading a fresh world drops the previous household's sleeping ID")
    check(Factions.restore(sleeping) and Factions.retainsActor(saved.id),
        "loading a sleeping household restores ownership before its actor wakes")
    group = Factions.group("faction-transaction-a")
    member = group.members[1]
    saved = member.snapshot
    local byId = SC.Registry.byId
    SC.Registry.byId = function() error("the faction snapshot lookup must not read the registry") end
    check(Factions.retainsActor(saved.id), "the sleeping identity is independent of the live registry")
    SC.Registry.byId = byId
    local id = saved.id
    saved.id = "other-snapshot"
    check(not Factions.retainsActor(id), "a mismatched saved identity cannot retain a house resident")
    saved.id = id
    member.away = "recruitment_trial"
    check(not Factions.retainsActor(id), "a trial recruit belongs to the party")
    member.away, member.departed = nil, true
    check(not Factions.retainsActor(id), "a departed member leaves faction ownership")
    member.departed, member.alive = nil, false
    check(not Factions.retainsActor(id), "a dead member cannot keep an old snapshot")
    member.alive = true
    group.lifecycle = "destroyed"
    check(not Factions.retainsActor(id), "a retired household cannot reclaim its member")
    group.lifecycle = "settled"
    group.oddball = { id = "hitchhiker_ruth_ann", stage = "gone_inside" }
    check(not Factions.retainsActor(id) and group.oddball.departed == nil,
        "the hitchhiker's permanent exit closes ownership without rewriting the story")
    group.oddball = nil
    player.worldX, player.worldY = 2, 2
    Actor.beginSpawn = function(square, profile)
        local native = actor(saved.id, square.x, square.y, { recruited = false })
        assert(profile.restored == true and profile.state == saved)
        local accepted, reason = profile.initialize(native, {})
        if not accepted then return nil, reason end
        return { native = native }
    end
    Actor.pollSpawn = function(ticket)
        registry[saved.id] = { actor = ticket.native, id = saved.id, runtime = {} }
        return ticket.native
    end
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    check(initialized > 0 and registry[saved.id] == nil and finished == 0
            and member.hibernated == true and member.snapshot == saved and Factions.retainsActor(saved.id),
        "failed clothing restoration retains the snapshot without publishing a bare actor")
    reject, f.clock = false, f.clock + 31000
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    local restored = registry[saved.id] and registry[saved.id].actor
    check(restored and restored.savedInventory == saved.inventory and restored.savedVitals == saved.vitals
            and finished == 1 and member.hibernated == false and member.snapshot == nil,
        "a successful wake restores outfit, kit and vitals once before consuming its snapshot")
    check(not Factions.retainsActor(saved.id), "a successful wake releases faction snapshot ownership")
    local unaffiliatedRecord = { id = id, actor = restored }
    group.members[2] = { key = "member-b", alive = true, role = "resident" }
    local function currentAffiliation()
        local found = Factions.affiliation(unaffiliatedRecord)
        return found and found.factionId
    end
    check(currentAffiliation() == group.id,
        "a waking member's actor ID still resolves its faction")
    check(Factions.detachMemberForRecruitment(group.id, member.key)
            and not Factions.affiliation(unaffiliatedRecord) and not Factions.retainsActor(id),
        "a public recruitment trial releases faction ownership")
    check(Factions.restoreMemberFromRecruitment(group.id, member.key, id)
            and currentAffiliation() == group.id,
        "a returned recruit regains its faction identity")
    check(Factions.detachMemberForRecruitment(group.id, member.key)
            and Factions.completeMemberRecruitment(group.id, member.key, id)
            and not Factions.affiliation(unaffiliatedRecord) and not Factions.retainsActor(id),
        "a completed recruitment releases the former faction identity")
    check(Factions.restore(sleeping), "restore household for captive release")
    group = Factions.group(group.id)
    group.oddball = { captives = true }
    group.members[1].captive, group.members[1].role = true, "captive"
    registry[id].factionId = group.id
    local releaseCaptive = SC.Commands.releaseFactionCaptive
    SC.Commands.releaseFactionCaptive = function(subject) return subject == restored end
    check(Factions.releaseCaptiveMember(group.id, member.key) and not Factions.retainsActor(id),
        "freeing a captive drops its former household claim")
    SC.Commands.releaseFactionCaptive = releaseCaptive
    check(Factions.restore(sleeping) and Factions.memberDied({ id = saved.id, factionId = group.id })
            and not Factions.retainsActor(saved.id), "final faction death releases the saved ID")
    registry[id] = nil
    check(Factions.restore(sleeping), "restore household for group deletion")
    Factions.group(group.id).debugCreated = true
    local configGet = SC.Config._setForTests("debugSpawnEnabled", true)
    check(Factions.debugDelete(group.id) and not Factions.retainsActor(id),
        "removing a household drops its sleeping actor IDs")
    SC.Config._setForTests("debugSpawnEnabled", configGet)
    check(Factions.restore(sleeping) and Factions.retainsActor(saved.id), "a later world can reuse its own resident ID")
    Factions.reset()
    check(not Factions.retainsActor(saved.id), "world reset drops sleeping faction identities")
    registry[saved.id] = nil

    -- A posted Folk can be far from the house. Hibernate beside the daily
    -- route, reload, then wake near that tile only after it leaves sight.
    local home = sleeping.groups["faction-transaction-a"]
    local homeAnchor = home.house.anchor
    local post = { x = 303, y = 2, z = 0 }
    home.archetype = "oddball_resident"
    home.oddball = { id = "walk.test:member", stage = "met", spawned = true,
        movePost = post, site = { kind = "resident", anchor = homeAnchor, spawn = homeAnchor } }
    check(Factions.restore(sleeping), "a posted resident restores independently of the original house")
    group = Factions.group(home.id)
    member, saved = group.members[1], group.members[1].snapshot
    post.z = 32
    check(not Factions.restore(sleeping) and Factions.group(home.id) == group,
        "an invalid saved post cannot replace a healthy group")
    post.z = 0
    native = actor(saved.id, 2, 2, { recruited = false })
    local wake = makeSquare(302, 2, 0)
    native.square, member.hibernated, member.snapshot = wake, false, nil
    registry[saved.id] = { id = saved.id, actor = native, factionId = group.id, runtime = {} }
    player.worldX, player.worldY = 2, 2
    local missing = SC.Oddballs.isMissingAddon
    SC.Oddballs.isMissingAddon = function() return false end
    for _ = 1, 12 do f.clock = f.clock + 3000; Factions.pulse(player, f.clock) end
    check(member.hibernated and group.oddball.site.wake and group.oddball.site.wake.x == 302
        and group.oddball.movePost.x == 303 and group.house.anchor.x == 2,
        "the moved resident sleeps by actor distance with a distinct post and wake tile")
    local carried = assert(Factions.export())
    check(Factions.restore(carried), "the moved resident survives a cold load")
    group = Factions.group(home.id)
    member, saved = group.members[1], group.members[1].snapshot
    check(Factions._chooseMemberSquareForTests(group, 1) == wake, "the wake uses the actual tile away from home")
    SC.GameplayUtil.canSee = function() return true end
    player.worldX, player.worldY = 300, 2
    local before = initialized
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    check(initialized == before and member.hibernated, "a visible relocated wake waits")
    SC.GameplayUtil.canSee = function() return false end
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    check(registry[saved.id] and registry[saved.id].actor.square == wake and finished == 2
        and not member.hibernated and group.oddball.movePost.x == 303,
        "a hidden relocated wake restores the same visitor without returning home")
    -- The first walk may be interrupted before it ever earns a post. A
    -- detached actor stays subject to the usual distance/visibility checks.
    -- Preserve only the verified wake tile, including across a cold load.
    local originalControl, originalRecover = SC.CompanionControl, Actor.recover
    local gridSquare, senses = SC.GameplayUtil.gridSquare, SC.Senses.snapshot
    local recoveries, lostTile = 0, makeSquare(307, 2, 0)
    local live = registry[saved.id]
    live.factionId, native = group.id, live.actor
    group.oddball.movePost = nil
    live.runtime.lastStablePosition = { x = 307, y = 2, z = 0 }
    native.square = lostTile
    function native:getCurrentSquare() return nil end
    SC.Senses.snapshot = function() return { valid = false } end
    SC.GameplayUtil.gridSquare = function(x, y, z)
        if x == 307 and y == 2 then return nil end
        return gridSquare(x, y, z)
    end
    Actor.recover = function() recoveries = recoveries + 1; return true end
    -- Stale native coordinates can still say "home" after the square
    -- unloads. Neither a departure nor a walk may recover there on that basis.
    native.worldX, player.worldX = 7, 7
    check(Factions._chooseMemberSquareForTests(group, 1) ~= nil, "the original recovery square is available")
    group.oddball.addonLeaving = saved.id
    check(not Factions.handleMissingSquare(live, player) and recoveries == 0,
        "a pending departure cannot recover at the house")
    group.oddball.addonLeaving = nil
    SC.CompanionControl = { movingPerson = function(subject) return subject == saved.id end }
    check(not Factions.handleMissingSquare(live, player) and recoveries == 0,
        "a detached walker still near the player cannot recover at home or hibernate")
    native.worldX = nil
    check(Factions.handleMissingSquare(live, player) and recoveries == 0 and member.hibernated
        and group.oddball.site.wake and group.oddball.site.wake.x == 307 and not group.oddball.movePost,
        "a distant first walk keeps only the stable wake tile")
    SC.CompanionControl, Actor.recover = originalControl, originalRecover
    SC.GameplayUtil.gridSquare, SC.Senses.snapshot = gridSquare, senses
    local interrupted = assert(Factions.export())
    local last = interrupted.groups[group.id].oddball.site.wake
    last.y = 2.5
    check(not Factions.restore(interrupted) and Factions.group(group.id) == group,
        "a malformed wake without a completed post cannot load")
    last.y = 2
    check(Factions.restore(interrupted), "a first walk can restore with only a wake tile")
    group = Factions.group(home.id)
    member, saved = group.members[1], group.members[1].snapshot
    check(Factions._chooseMemberSquareForTests(group, 1) == lostTile,
        "an unfinished walk wakes at the saved tile after reload")
    player.worldX, player.worldY = 305, 2
    SC.GameplayUtil.canSee = function() return true end
    before = initialized
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    check(initialized == before and member.hibernated and group.oddball.site.wake,
        "a visible unfinished wake waits without consuming its tile")
    local captures = 0
    SC.Persistence.captureRecord = function() captures = captures + 1; return nil, "unexpected_capture" end
    SC.GameplayUtil.canSee = function() return false end
    for _ = 1, 8 do f.clock = f.clock + 1000; Factions.pulse(player, f.clock) end
    check(captures == 0 and registry[saved.id] and registry[saved.id].actor.square == lostTile and finished == 3
        and not member.hibernated and not group.oddball.site.wake and not group.oddball.movePost,
        "the interrupted wake consumes its tile without assigning a post")
    SC.Oddballs.isMissingAddon = missing
    Factions.reset()
    registry[saved.id] = nil
    SC.Senses.snapshot, SC.Senses.isCompleteObservation = originalSenses, originalComplete
    Actor.remove, SC.GameplayUtil.canSee = originalRemove, originalCanSee
    player.worldX, player.worldY = originalX, originalY
    SC.Persistence, Actor.beginSpawn, Actor.pollSpawn, f.clock =
        originalPersistence, originalBegin, originalPoll, clockBefore
end

-- The wall clock jumps on pause and reload. Active time can also have a
-- different origin in the next process, before the residents wake up.
do
    local SC, U = LivingFellows, LivingFellows.GameplayUtil
    local id, resident = baseline.order[1], actor("resident-visit-test", 2, 2, { recruited = false })
    local x, y, aim, wall = player.worldX, player.worldY, player.aiming, f.clock
    local clock, played = U.playMs, 0
    local say, warnings = SC.Dialogue.say, {}
    SC.Dialogue.say = function(_, topic)
        warnings[topic] = (warnings[topic] or 0) + 1
        return true
    end
    U.playMs = function() return played end
    player.worldX, player.worldY, player.aiming = 2.5, 2.5, false
    registry[resident.id] = { id = resident.id, actor = resident, factionId = id, runtime = {} }
    local function loadHouse(document)
        local ok, reason = Factions.restore(document)
        check(ok, "restore visit: " .. tostring(reason))
        return Factions.group(id)
    end
    local group = loadHouse(baseline)
    group.members[1].actorId = resident.id
    check(Factions.forceStanding(id, "Wary"), "visit starts wary")
    local function visit(ms)
        played, f.clock = played + ms, f.clock + ms
        SC.FactionBehavior.intentFor(resident, player, { threatCount = 0 })
    end
    visit(0)
    played, f.clock = 2800, f.clock + 115000
    local first = assert(Factions.export())
    visit(0)
    check(group.warningLevel == 2 and #group.offenses == 0, "paused wall time cannot spend a warning")
    check(first.groups[id].trespassElapsedMs == 2800 and group.trespassStartedAt == 0,
        "export includes time since the last decision without resetting the running clock")
    played, f.clock = 0, f.clock + 115000
    group = loadHouse(first)
    played = 20000
    group = loadHouse(assert(Factions.export()))
    visit(0)
    check(group.warningLevel == 2 and #group.offenses == 0, "loading and a second save cannot spend the warning")
    visit(2199)
    check(#group.offenses == 0, "one millisecond remains before the last warning")
    visit(1)
    check(#group.offenses == 1 and group.offenses[1].kind == "trespass"
        and group.standing == "Wary", "last warning at five seconds of play")
    visit(2500)
    local warned = assert(Factions.export())
    local row = warned.groups[id]
    check(row.trespassStartedAt == nil and row.trespassRecordedAt == nil and row.trespassElapsedMs == 7500,
        "only elapsed time and the offense marker are durable")
    f.clock, played = f.clock + 115000, 500
    group = loadHouse(warned)
    visit(0)
    visit(4499)
    check(group.standing == "Wary" and #group.offenses == 1 and group.reputation == -32
        and warnings["faction.warn.inner"] == 1 and warnings["faction.warn.leave"] == 1,
        "a recorded offense survives without a second penalty")
    visit(1)
    check(group.standing == "Hostile" and #group.offenses == 1, "twelve active seconds still turn the household hostile")
    check(loadHouse(assert(Factions.export())).standing == "Hostile", "loading never forgives hostility")

    group = loadHouse(warned)
    player.worldX = 5
    visit(0)
    player.worldX = 2.5
    visit(0)
    visit(5000)
    check(group.standing == "Wary" and #group.offenses == 1 and group.warningLevel == 2,
        "stepping out breaks the countdown but keeps nearby warnings")
    player.worldX = 200
    visit(0)
    check(group.warningLevel == nil, "leaving the warning area resets the visit")
    player.worldX = 2.5
    visit(0)
    visit(5000)
    check(#group.offenses == 2, "a later visit can incur a new offense")

    row.trespassElapsedMs, row.trespassRecorded = nil, nil
    row.trespassStartedAt, row.trespassRecordedAt = 1000, 6000
    group = loadHouse(warned)
    visit(0)
    visit(11999)
    check(group.standing == "Wary" and #group.offenses == 1 and group.warningLevel == 2,
        "a legacy visit gets a fresh countdown without repeating the offense")
    visit(1)
    check(group.standing == "Hostile" and row.trespassStartedAt == 1000,
        "legacy counted time expires without mutating the source")
    first.groups[id].trespassElapsedMs, first.groups[id].trespassStartedAt = nil, 1000
    group = loadHouse(first)
    visit(0)
    visit(4999)
    check(#group.offenses == 0, "a legacy timestamp cannot trigger an immediate penalty")
    visit(1)
    check(#group.offenses == 1, "unrecorded legacy visits still incur the first penalty")
    group = loadHouse(first)
    local hand, kindOf, weapon = player.getPrimaryHandItem, instanceof, { __class = "HandWeapon" }
    player.aiming, player.getPrimaryHandItem = true, function() return nil end
    visit(0)
    check(#group.offenses == 0, "empty hands are no threat")
    player.getPrimaryHandItem = function() return weapon end
    instanceof = function(value, class)
        if value == weapon then return class == "HandWeapon" end
        return kindOf ~= nil and kindOf(value, class)
    end
    visit(0)
    check(#group.offenses == 1 and group.offenses[1].kind == "aim", "aiming still incurs an immediate offense")
    player.getPrimaryHandItem, instanceof = hand, kindOf
    registry[resident.id] = nil
    player.worldX, player.worldY, player.aiming, f.clock = x, y, aim, wall
    U.playMs, SC.Dialogue.say = clock, say
end

Factions.reset()
fixtureSquare.objects, fixtureSquare.specialObjects =
    fixtureObjects, fixtureSpecialObjects
end
LivingFellows.__testFactionRestoreTransactions()
LivingFellows.__testFactionRestoreTransactions = nil

do
    local SC = LivingFellows
    local factions, utility, api = SC.Factions, SC.GameplayUtil, SC.Registry
    local observer = actor("roster-observer-a", 2, 2)
    local other = actor("roster-observer-b", 2, 2)
    local first = actor("roster-target-a", 3, 2, { recruited = false })
    local second = actor("roster-target-b", 1, 2, { recruited = false })
    local closer = actor("roster-target-c", 2, 2, { recruited = false })
    local added = { observer, other, first, second, closer }
    for _, candidate in ipairs(added) do
        registry[candidate.id] = { id = candidate.id, actor = candidate, runtime = {},
            recruited = candidate == observer or candidate == other }
    end
    local closerState = registry[closer.id].runtime
    closerState.inactive = true
    local care = SC.Commands.peek(observer).care
    care.playerHostile = true

    local living, snapshot = api.living, api.snapshot
    local originalHostile, canSee = factions.isHostileBetween, utility.canSee
    local structuralRoster, livingReads, reads = nil, 0, 0
    api.living = function()
        livingReads = livingReads + 1
        return living()
    end
    api.snapshot = function()
        reads = reads + 1
        structuralRoster = structuralRoster or snapshot()
        return structuralRoster
    end
    local considered = {}
    factions.isHostileBetween = function(_, candidate)
        if candidate == player or candidate == first or candidate == second or candidate == closer then
            considered[#considered + 1] = candidate
        end
        return candidate == first or candidate == second or candidate == closer
    end
    utility.canSee = function(source, candidate) return source ~= other or candidate ~= first end

    local target = factions.hostileTargetFor(observer, player)
    check(livingReads == 0 and reads == 1,
        "faction targeting uses structural membership without rebuilding a living roster")
    check(target and target.actor == first and considered[1] == player and considered[2] == first
        and considered[3] == second and considered[4] == nil,
        "player is considered first, then live registry order breaks equal-distance ties")
    target = factions.hostileTargetFor(other, player)
    check(target and target.actor == second and reads == 2,
        "another observer uses the same membership but tests its own line of sight")
    closerState.inactive = nil
    target = factions.hostileTargetFor(observer, player)
    check(target and target.actor == closer, "activation is visible on unchanged structural membership")
    closer.dead = true
    target = factions.hostileTargetFor(observer, player)
    check(target and target.actor == first, "native death removes a target between observations")
    closer.dead, closer.body.health = false, 0
    target = factions.hostileTargetFor(observer, player)
    check(target and target.actor == first, "zero native health still rules out a target before LOS")
    local previousReads = reads
    check(factions.hostileTargetFor(first, player) == nil and reads == previousReads,
        "an unaligned unrecruited actor never sweeps the roster")

    factions.isHostileBetween, utility.canSee = originalHostile, canSee
    local health = player.body.health
    player.body.health = 20
    factions.hostileTargetFor(observer, player)
    check(care.playerCeasefire == true and care.playerHostile == false,
        "retaliation still records a ceasefire at the player's health threshold")
    player.body.health = health
    api.living, api.snapshot = living, snapshot
    for _, candidate in ipairs(added) do registry[candidate.id] = nil end
end

print("SUBJECT_PASS checks=" .. tostring(f.checks()))
