-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Encounter = SC.BanditEncounter
local checks, now, hour, lastSpeech, quotes, payments = 0, 1000, 80, {}, 0, 0
local roster, allowQuote, allowPayment, discovered = {}, true, true, 0

local function check(condition, message)
    checks = checks + 1
    assert(condition, "bandit encounter check " .. checks .. ": " .. message)
end

local player = { x = 9, y = 0, z = 0 }
function player:isAiming() return self.aiming == true end
function player:isRunning() return self.running == true end
function player:isSprinting() return self.sprinting == true end
function player:getPrimaryHandItem() return self.primary end
function player:getSecondaryHandItem() return self.secondary end

function getGameTime()
    return { getWorldAgeHours = function() return hour end }
end

SC.Config = { get = function() return nil end }
SC.GameplayUtil = {
    nowMs = function() return now end,
    call = function(value, method, ...)
        if value and type(value[method]) == "function" then
            return value[method](value, ...), true
        end
        return nil, false
    end,
    isValidActor = function(actor) return not actor.dead end,
    isDead = function(actor) return actor.dead == true end,
    sameFloor = function(a, b) return a.z == b.z end,
    position = function(actor) return actor.x, actor.y, actor.z end,
    distance = function(a, b)
        return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
    end,
    canSee = function(a, b) return not a.blind and not b.hidden end,
    instanceOf = function(item, class) return item.weapon == true and class == "HandWeapon" end,
}
SC.Registry = { byId = function(id) return roster[id] end }
SC.Factions = { markDiscovered = function() discovered = discovered + 1 end }
SC.Dialogue = {
    say = function(actor, topic, _, arguments)
        lastSpeech[#lastSpeech + 1] = { actor = actor, topic = topic, arguments = arguments }
        return true
    end,
}
SC.BanditToll = {
    quote = function()
        quotes = quotes + 1
        if allowQuote then return { label = "two cans of stew", items = { { id = "stew-1" }, { id = "stew-2" } } } end
    end,
    pay = function(_, source, demand)
        payments = payments + 1
        if not allowPayment then return false, "bandit_toll_item_changed" end
        return true, { square = { x = source.x, y = source.y, z = source.z }, items = demand.items }
    end,
}

local function newCamp(phase)
    now, hour, lastSpeech, quotes, payments = 1000, 80, {}, 0, 0
    allowQuote, allowPayment, discovered = true, true, 0
    player.x, player.y, player.z = 9, 0, 0
    player.aiming, player.running, player.sprinting, player.hidden, player.blind = false, false, false, false, false
    player.primary, player.secondary = nil, nil
    local leader = { id = "leader", x = 0, y = 0, z = 0 }
    local watch = { id = "watch", x = 1, y = 1, z = 0 }
    roster = { leader = { actor = leader }, watch = { actor = watch } }
    local members = {
        { key = "member-1", role = "leader", actorId = leader.id },
        { key = "member-2", role = "raider", actorId = watch.id },
    }
    return { id = "the-camp", archetype = "bandit_camp", lifecycle = "settled", members = members,
        bandit = { engagement = phase or "unaware" } }, leader, watch
end

local function tick(group, actor, index, advanceMs, threat)
    now = now + (advanceMs or 0)
    return Encounter.advance(group, actor, group.members[index], player, threat, threat and threat.inRange == true)
end

local function offerAtEight(group, leader, watch)
    check(tick(group, watch, 2, 0) == "challenging", "the first sentry starts the shared challenge")
    check(lastSpeech[1].actor == leader and lastSpeech[1].topic == "faction.bandit.challenge"
        and discovered == 1, "only the leader gives the initial challenge")
    player.x = 8
    check(tick(group, leader, 1, 2999) == "challenging" and quotes == 0,
        "challenge holds for three full real seconds")
    check(tick(group, watch, 2, 1) == "challenging" and quotes == 0,
        "a nearby non-leader cannot name another toll")
    check(tick(group, leader, 1, 0) == "demanding" and quotes == 1, "leader names one toll at eight metres")
    check(tick(group, watch, 2, 0) == "demanding" and quotes == 1
        and group.bandit.demand.remainingMs == 20000, "a second actor does not advance the same clock twice")
    check(lastSpeech[2].actor == leader and lastSpeech[2].topic == "faction.bandit.demand"
        and lastSpeech[2].arguments[1] == "two cans of stew" and Encounter.validate(group),
        "demand speech names the quoted items and leaves a valid save receipt")
    return assert(Encounter.tollOffer(group, player))
end

do
    local group, leader, watch = newCamp()
    player.x = 24.01
    check(tick(group, leader, 1) == "unaware", "awareness stops at twenty-four metres")
    player.x = 24
    check(tick(group, leader, 1) == "challenging", "a visible player on the awareness boundary is challenged")
    player.x = 8.01
    check(tick(group, leader, 1, 3000) == "challenging" and quotes == 0,
        "a leader outside eight metres is still approaching")
    player.hidden = true
    check(tick(group, leader, 1, 5999) == "challenging",
        "lost sight briefly preserves the observed challenge")
    check(tick(group, watch, 2, 2) == "unaware" and quotes == 0,
        "walking out of contact before demand ends the challenge quietly")
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    check(not Encounter.respond(group, player, "pay", demand.serial + 1) and payments == 0,
        "stale menu cannot issue a new payment")
    player.blind = true
    check(Encounter.tollOffer(group, player) == nil and not Encounter.respond(group, player, "refuse", demand.serial),
        "the UI rechecks sight when the player clicks")
    player.blind, player.x = false, 8.01
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 0,
        "payment cannot be made outside the actual speaking range")
    player.x, allowPayment = 8, false
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 1
        and group.bandit.demand == demand and group.bandit.engagement == "demanding",
        "failed exact payment leaves the same demand active")
    allowPayment = true
    check(Encounter.respond(group, player, "pay", demand.serial) and payments == 2 and Encounter.validate(group),
        "verified payment moves to paid and clears the menu")
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 2,
        "clicking a paid offer again cannot drop duplicate items")
    player.x = 19.99
    check(tick(group, leader, 1, 1) == "paid" and not group.bandit.collectionReleased,
        "collection waits until the player has backed away twelve metres from the drop")
    player.x = 20
    check(tick(group, watch, 2, 1) == "paid" and group.bandit.collectionReleased,
        "collection becomes eligible at twelve metres")
    player.z, player.x = 1, 8
    check(tick(group, leader, 1, 1) == "paid", "returning on another floor cannot break the agreement")
    player.z = 0
    check(tick(group, leader, 1, 1) == "attacking" and not group.bandit.drop,
        "returning before floor collection finishes breaks the truce")
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    check(Encounter.respond(group, player, "pay", demand.serial), "second fixture can also pay")
    player.x = 20
    tick(group, leader, 1, 1)
    group.bandit.drop.settled = true
    player.x = 8
    check(tick(group, leader, 1, 1) == "paid", "coming back after collection preserves the truce")
    hour, player.hidden = 103.99, true
    check(tick(group, leader, 1, 1) == "paid", "paid memory lasts a full game day")
    hour = 104
    check(tick(group, leader, 1, 1) == "unaware" and Encounter.validate(group),
        "paid memory expires at twenty-four game hours")
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    check(Encounter.respond(group, player, "refuse", demand.serial) and group.bandit.engagement == "attacking"
        and payments == 0, "explicit refusal starts a fight without touching inventory")
    player.hidden, hour = true, 81.99
    check(tick(group, leader, 1, 100) == "attacking", "fight memory lasts two hours without contact")
    hour = 82
    check(tick(group, watch, 2, 10) == "grudge" and group.bandit.grudgeUntilHour == 154,
        "the fight leaves a grudge at two hours")
    hour, player.hidden = 83, false
    check(tick(group, leader, 1, 1, { visible = true, inRange = false }) == "grudge",
        "a visible target outside the leash cannot restart a fight")
    check(tick(group, leader, 1, 1, { visible = true, inRange = true }) == "attacking"
        and lastSpeech[#lastSpeech].topic == "faction.bandit.taunt" and quotes == 1,
        "a grudge restarts the fight on contact without a second toll")
    player.hidden, hour = true, 85
    check(tick(group, watch, 2, 1) == "grudge", "a renewed fight can end normally")
    hour = 156.99
    check(tick(group, leader, 1, 1) == "grudge", "grudge remains for three game days")
    hour = 157
    check(tick(group, leader, 1, 1) == "unaware", "grudge expires at three game days")
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    check(tick(group, leader, 1, 19999) == "demanding", "the payment window remains open one tick before deadline")
    now = now + 1
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 0,
        "the click cannot race the deadline into payment")
    check(tick(group, leader, 1, 0) == "attacking", "the controller starts the fight at the deadline")
end

do
    local group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    player.aiming = true
    check(tick(group, leader, 1, 1) == "demanding", "bare hands in aim mode are not a weapon threat")
    player.x, player.primary = 8.01, { weapon = true }
    check(tick(group, leader, 1, 1) == "demanding", "aiming outside eight metres does not start a fight")
    player.x = 8
    check(tick(group, leader, 1, 1) == "attacking", "aiming a held weapon at eight metres starts a fight")
end

do
    local group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    player.x = 3.01
    check(tick(group, leader, 1, 1) == "demanding", "approach outside three metres keeps the decision open")
    player.x = 2.95
    check(tick(group, leader, 1, 1) == "attacking", "an advancing player inside three metres starts a fight")
    group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    player.running = true
    check(tick(group, leader, 1, 1) == "attacking", "running away breaks the challenge")
    group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    player.sprinting = true
    check(tick(group, leader, 1, 1) == "attacking", "sprinting also breaks the challenge")
end

do
    local group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    check(Encounter.onHit(group, { id = "companion" }, player, watch)
        and group.bandit.engagement == "attacking" and lastSpeech[#lastSpeech].topic == "faction.bandit.hurt"
        and lastSpeech[#lastSpeech].actor == watch,
        "a companion hit starts the fight, and only the struck bandit says it hurt")
    check(not Encounter.onHit(group, player, player) and #lastSpeech == 3,
        "an active fight does not repeat the first-hit line")
end

do
    local group, leader = newCamp()
    allowQuote, player.x = false, 8
    check(tick(group, leader, 1, 0) == "challenging", "empty pockets still get the warning")
    check(tick(group, leader, 1, 3000) == "paid" and lastSpeech[2].topic == "faction.bandit.empty"
        and not group.bandit.drop and Encounter.validate(group), "an empty-handed player is waved through")
end

do
    local group, leader, watch = newCamp("challenging")
    check(Encounter.validate(group), "an old group without encounter schema is admissible")
    Encounter.normalize(group)
    check(group.bandit.engagement == "unaware" and group.bandit.encounterSchema == 1,
        "a legacy partial challenge reloads safely")
    local oldAttack = { bandit = { engagement = "attacking", attackedHour = 40 } }
    Encounter.normalize(oldAttack)
    check(oldAttack.bandit.engagement == "attacking" and oldAttack.bandit.lastContactHour == 40,
        "a legacy active fight retains its real last-contact hour")
    local demand = offerAtEight(group, leader, watch)
    demand.speakerKey = "nonexistent"
    check(not Encounter.validate(group), "restore rejects a demand naming a nonexistent actor")
end

do
    local group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    tick(group, leader, 1, 7000)
    local saved = { id = group.id, archetype = group.archetype, lifecycle = group.lifecycle,
        bandit = group.bandit, members = group.members }
    now = 1000000
    check(tick(saved, leader, 1, 0) == "demanding" and saved.bandit.demand.remainingMs == 13000,
        "restored demand resumes from its saved duration rather than the old process clock")
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    local refund = { square = { x = 8, y = 0, z = 0 }, items = { demand.items[1] } }
    demand.refund = refund
    check(Encounter.debugSet(group, "unaware") and group.bandit.engagement == "unaware"
        and group.bandit.demand == nil and group.bandit.refund == refund
        and group.bandit.demandSerial == demand.serial and Encounter.validate(group),
        "reset preserves outstanding rollback custody and the offer generation")
    check(Encounter.debugSet(group, "challenging") and group.bandit.challengeRemainingMs == 3000,
        "debug challenge initializes the same three-second clock")
    check(Encounter.debugSet(group, "attacking") and group.bandit.lastContactHour == hour,
        "debug attack initializes the same two-hour contact clock")
    check(not Encounter.debugSet(group, "paid"), "debug controls do not invent a payment")
    local recoveries = 0
    SC.BanditToll.resumeRefund = function(_, holder)
        recoveries = recoveries + 1
        if recoveries == 2 then holder.refund = nil end
    end
    tick(group, leader, 1, 0)
    tick(group, watch, 2, 999)
    check(recoveries == 1 and group.bandit.refund == refund, "two actors share the bounded refund retry")
    tick(group, leader, 1, 1)
    check(recoveries == 2 and not group.bandit.refund, "later verified recovery clears the retained receipt")
    SC.BanditToll.resumeRefund = nil
end

do
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    local refund = { square = { x = 8, y = 0, z = 0 }, items = { demand.items[1] } }
    demand.refund = refund
    check(tick(group, leader, 1, 20000) == "attacking" and group.bandit.refund == refund
        and Encounter.validate(group), "the demand timeout also preserves outstanding rollback custody")
    check(Encounter.debugSet(group, "unaware"), "pauses the synthetic fixture fight")
    lastSpeech, quotes, discovered = {}, 0, 0
    local fresh = offerAtEight(group, leader, watch)
    check(fresh.serial == 2 and not Encounter.respond(group, player, "pay", fresh.serial) and payments == 0,
        "an outstanding earlier rollback prevents another payment")
end

do
    -- A struck bandit who cannot speak leaves the leader to call the fight.
    local group, leader, watch = newCamp()
    offerAtEight(group, leader, watch)
    watch.dead = true
    check(Encounter.onHit(group, player, player, watch)
        and lastSpeech[#lastSpeech].actor == leader and lastSpeech[#lastSpeech].topic == "faction.bandit.attack",
        "nobody else claims the wound of a bandit who fell")
end

do
    -- A player already running when first seen gets time to stop.
    local group, leader = newCamp()
    player.x, player.running = 20, true
    check(tick(group, leader, 1, 0) == "challenging" and #lastSpeech == 1
        and lastSpeech[1].topic == "faction.bandit.challenge", "a running player is challenged, not attacked on sight")
    check(tick(group, leader, 1, 1999) == "challenging", "the runner has two seconds to stop")
    check(tick(group, leader, 1, 1) == "attacking", "still running after the warning starts the fight")
    group, leader = newCamp()
    player.x, player.running = 20, true
    tick(group, leader, 1, 0)
    player.running = false
    check(tick(group, leader, 1, 1500) == "challenging", "stopping within the grace keeps the talk going")
    player.running = true
    check(tick(group, leader, 1, 500) == "attacking", "breaking into a run again after the grace is a refusal")

    group, leader = newCamp()
    local watch = roster.watch.actor
    player.x = 20
    check(tick(group, leader, 1, 0) == "challenging", "a first meeting at a walk is a challenge")
    player.hidden = true
    tick(group, leader, 1, 5999)
    check(tick(group, watch, 2, 2) == "unaware", "the player slips away before any demand")
    now = now + 600000
    player.hidden, player.running = false, true
    check(tick(group, leader, 1, 0) == "challenging",
        "a runner seen again ten minutes later gets a fresh two seconds")
end

do
    -- Paying is refused when the player steps in or runs at the same moment.
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    player.x = 3.5
    check(tick(group, leader, 1, 1) == "demanding", "standing just outside three metres keeps the offer")
    player.x = 2.9
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 0
        and group.bandit.engagement == "attacking", "stepping in while paying counts as an advance")
    group, leader, watch = newCamp()
    demand = offerAtEight(group, leader, watch)
    player.running = true
    check(not Encounter.respond(group, player, "pay", demand.serial) and payments == 0
        and group.bandit.engagement == "attacking", "running at the moment of paying is a refusal")
end

do
    -- Picking the toll back up before walking off is a refusal.
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    local takenBack
    SC.BanditToll.dropTakenBack = function() return takenBack end
    check(Encounter.respond(group, player, "pay", demand.serial), "the fixture pays the toll")
    check(tick(group, leader, 1, 1) == "paid", "an unreadable floor is no evidence")
    takenBack = false
    check(tick(group, leader, 1, 1000) == "paid", "an intact toll keeps the truce")
    takenBack = true
    check(tick(group, leader, 1, 999) == "paid", "the floor is checked at most once a second")
    check(tick(group, leader, 1, 1) == "attacking" and not group.bandit.drop
        and lastSpeech[#lastSpeech].topic == "faction.bandit.refused",
        "taking the toll back before the bandits collect it starts the fight")
    SC.BanditToll.dropTakenBack = nil
end

do
    -- Walkers pause the toll clock.
    local group, leader, watch = newCamp()
    local demand = offerAtEight(group, leader, watch)
    for _ = 1, 5 do
        now = now + 10000
        check(Encounter.pause(group), "the camp holds its clock while fighting walkers")
    end
    check(Encounter.tollOffer(group, player) == demand, "the toll stays open through a walker fight")
    check(tick(group, leader, 1, 100) == "demanding" and demand.remainingMs == 19900,
        "only time outside the walker fight counts")
end

do
    -- The spoken demand uses words; the menu keeps its count.
    local group, leader = newCamp()
    local quote = SC.BanditToll.quote
    SC.BanditToll.quote = function()
        quotes = quotes + 1
        return { label = "2 Chips", speech = "the chips", items = { { id = "chips-1" } } }
    end
    player.x = 8
    tick(group, leader, 1, 0)
    check(tick(group, leader, 1, 3000) == "demanding" and lastSpeech[#lastSpeech].arguments[1] == "the chips",
        "the bandit says the items in words")
    SC.BanditToll.quote = quote
end

SC_TEST_REPORT = "BANDIT_ENCOUNTER_PASS checks=" .. checks
