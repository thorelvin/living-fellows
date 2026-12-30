-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T = SC_TEST
local rescue = SC.OddballGarageRescue
local group, actor, player = T.group, T.actor, T.player

local ready, reason = rescue.onSpawn(group, actor)
assert(ready == true, tostring(reason))
assert(T.part.fracture == 60 and T.part.scratch == true,
    "the real left leg needs both treatments")
assert(T.door.locked == true and actor.seated == true
    and actor.sheltered == true, "the garage is locked and Eli rests safely")
local waiting = rescue.intentFor(actor, player, { threatCount = 0 }, group)
assert(waiting and waiting.mode == "garage_broken_leg_wait"
    and rescue.update(actor, player, nil, waiting, group) == true,
    "an untreated leg keeps Eli at the wall instead of falling through to generic wandering")
actor.seated, T.poseSquareClear, group.oddball.nextPoseAt = false, false, 0
actor.lastAction = nil
rescue.update(actor, player, nil, waiting, group)
assert(actor.lastAction == nil,
    "Eli does not sit on the floor inside furniture in a restored garage")
T.poseSquareClear = true
rescue.update(actor, player, nil, waiting, group)
assert(actor.seated == true,
    "Eli can sit after moving to a clear tile in the same garage")
local radio = actor.secondary
assert(radio and radio.fullType == "Base.WalkieTalkie2"
    and radio:getDeviceData():getHasBattery()
    and radio:getDeviceData():getChannel() == 90000,
    "Eli carries a powered and equipped 90 MHz walkie")
rescue.onSpawn(group, actor)
assert(actor.secondary == radio and #actor.inventory.items == 1,
    "repeated spawn cannot duplicate the radio")

local offer = rescue.radioOffer(group, player, 0)
assert(offer and offer.frequency == 90000 and offer.range == 550
    and offer.x == 10 and offer.text:find("splint") == nil,
    "the first distress call is on the real radio without leaking location: "
        .. tostring(offer and offer.frequency) .. " "
        .. tostring(offer and offer.range) .. " "
        .. tostring(offer and offer.x) .. " "
        .. tostring(offer and offer.text))
assert(rescue.radioOffer(group, player, 1000) == nil,
    "broadcasts are timed")
assert(rescue.radioRespond(group, player) == false,
    "an unreceived transmission cannot unlock the reply")
group.oddball.radioHeard = true
local answered, status, response = rescue.radioRespond(group, player)
assert(answered and status == "garage_rescue_location_shared"
    and response:find("10, 10") and group.oddball.radioAnswered,
    "answer gives exact map coordinates to the shared radio service")
assert(rescue.radioOffer(group, player, 90000) == nil,
    "answered distress does not keep broadcasting")

T.ms = 2000
rescue.pulse(group, player, T.ms)
assert(T.door.locked == false and group.oddball.doorUnlocked,
    "Eli unlocks the door when the player reaches it")
T.door.open = true
T.ms = 2500
rescue.pulse(group, player, T.ms)
assert(group.oddball.doorOpened and T.calls.guardRelease == 1
    and actor.sheltered == false,
    "opening the garage ends encounter protection")
player.x = 10
local choices = rescue.menuOptions(group, player)
assert(choices[2] and choices[2].enabled == false,
    "a treatment invitation requires the player's supplies")
local impossible, missing, spoke = rescue.action(group, "treat_leg", player)
assert(not impossible and missing == "garage_splint_missing"
    and not group.oddball.rescued,
    "missing supplies never heal the leg")
assert(spoke == true, "Eli asks for the splint himself, so the menu adds nothing")
player.inventory:AddItem("Base.Splint")
impossible, missing, spoke = rescue.action(group, "treat_leg", player)
assert(not impossible and missing == "garage_bandage_missing" and spoke == true,
    "Eli asks for the bandage himself")
player.inventory:AddItem("Base.Bandage")
choices = rescue.menuOptions(group, player)
assert(choices[2].enabled == true,
    "player's splint and clean bandage enable native treatment")
local savedGuide, reports = SC.Guidance, {}
SC.Guidance = { report = function(event) reports[#reports + 1] = event end }
local started = rescue.action(group, "treat_leg", player)
assert(started == true and T.calls.panel == 1,
    "treatment opens the real player-as-doctor health panel")
T.ms = 3000
rescue.pulse(group, player, T.ms)
assert(not group.oddball.rescued,
    "opening a medical panel is not itself a completed treatment")
T.part.bandage = true
T.ms = 3500
rescue.pulse(group, player, T.ms)
assert(not group.oddball.rescued,
    "a bandage without splint does not resolve the rescue")
assert(#reports == 0, "partial care cannot finish the introduction")
T.part.factor = 0.8
T.ms = 4000
rescue.pulse(group, player, T.ms)
assert(group.oddball.rescued and actor.lastAction == "stand_ground"
    and T.calls.standing == "Trusted" and rescue.canRecruit(group),
    "only observed native bandage and splint completion frees Eli")
assert(rescue.intentFor(actor, player, { threatCount = 0 }, group).mode
    == "oddball_idle", "treated Eli leaves the forced waiting pose")
assert(actor.secondary == nil and actor.inventory.items[1] == radio and #actor.inventory.items == 1,
    "Eli stows the exact walkie after treatment and keeps it")
local battery = radio:getDeviceData():getPower()
assert(rescue.onSpawn(group, actor) and actor.secondary == nil
    and actor.inventory.items[1] == radio and #actor.inventory.items == 1
    and radio:getDeviceData():getPower() == battery, "reload does not replace, equip or recharge it")
assert(#reports == 1 and reports[1] == "met" and not T.calls.recruited,
    "treatment counts as meeting Eli exactly once and leaves recruitment to the player")
SC.Guidance = savedGuide

-- The story only requests confirmation. The player response belongs to LF.
do
    local lookup, text = SC.Registry.byId, SC.GameplayUtil.text
    local entry = { actor = actor, id = group.members[1].actorId, factionId = group.id }
    SC.Registry.byId = function(id) if id == entry.id then return entry end end
    SC.GameplayUtil.text = function(key, fallback) return fallback end
    local offered, rev, mode, willing, seated = {}, 1, nil, true, false
    SC.FolkRescue = { willing = function(record, patient, helper)
        return record == entry and patient == actor and helper == player and willing
    end }
    SC.Commands = { patientAtRest = function(patient, record)
        return record == entry and patient == actor and seated
    end }
    SC.Rescue = {
        status = function() return mode end, revision = function() return rev end,
        offerCandidate = function(patient, helper, action)
            return patient == actor and helper == player and (action == "set_down") == (mode ~= nil)
        end,
        offerFolk = function(patient, helper, action)
            if patient ~= actor or helper ~= player then return false end
            offered[#offered + 1] = action
            return true, "pending"
        end,
    }
    local function row(id)
        for _, option in ipairs(rescue.menuOptions(group, player, actor)) do
            if option.id == id then return option end
        end
    end
    local function ask(choice)
        return rescue.action(group, choice.id, player, choice.payload)
    end
    local walk, lift = row("help_walk"), row("carry")
    assert(walk and lift and walk.enabled and lift.enabled and #offered == 0,
        "opening the help menu neither starts an action nor asks to recruit")
    assert(#rescue.menuOptions(group, player, {}) == 0, "reject the wrong speaker")
    rev = 2
    assert(not ask(walk) and #offered == 0, "discard an old confirmation")
    willing = false
    assert(not row("carry") and not row("help_walk"), "hide unsolicited help")
    rev = 1
    assert(not ask(lift) and #offered == 0, "check his willingness again at the click")
    willing = true
    assert(ask(walk) and ask(lift) and table.concat(offered, ",") == "help_walk,carry"
        and not entry.rescueLeg and not T.calls.recruited, "only LF confirmation may enroll a patient")
    entry.rescueLeg, mode = "left", "carry"
    assert(not row("recruit").enabled and not ask(row("recruit")) and not T.calls.recruited,
        "the grip blocks recruitment before the ledger changes")
    assert(row("set_down").label == "Set down" and ask(row("set_down")), "request a safe landing")
    mode = "help_walk"
    assert(row("set_down").label == "Stop helping" and ask(row("set_down")), "request an end to support")
    mode, seated = nil, true
    assert(row("recruit").enabled and entry.rescueLeg == "left", "a lowered patient can still join")
    SC.Registry.byId, SC.GameplayUtil.text = lookup, text
    SC.FolkRescue, SC.Commands, SC.Rescue = nil, nil, nil
end
actor.inventory:Remove(radio)
actor.secondary = nil
local reloaded, reloadReason = rescue.onSpawn(group, actor)
assert(reloaded == true and reloadReason == "garage_radio_removed"
    and #actor.inventory.items == 0 and actor.secondary == nil,
    "reloading after the player takes Eli's radio does not create another")
local joined = rescue.action(group, "recruit", player)
assert(joined and T.calls.recruited, "treated Eli may join the player")

-- A destroyed door is a verified breach once the room guard reports it.
-- Reloading that scene must not leave Eli sheltered or block his treatment.
local breached = { id = "garage-breached", members = group.members,
    oddball = { id = "garage_rescue_eli_rourke", stage = "trapped",
        site = group.oddball.site, roomGuardDone = true,
        injurySeeded = true, radioReady = true } }
T.doorLoaded = false
local breachReady = rescue.onSpawn(breached, actor)
assert(breachReady == true and actor.sheltered == false,
    "a guard-confirmed destroyed door survives reload without shelter")
rescue.pulse(breached, player, T.ms + 1000)
assert(breached.oddball.doorOpened == true
    and breached.oddball.stage == "reached"
    and rescue.menuOptions(breached, player)[2].enabled == true,
    "a destroyed garage door opens the ordinary treatment flow")
print("GARAGE_RESCUE_TEST_PASS")
