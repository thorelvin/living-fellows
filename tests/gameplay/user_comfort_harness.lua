-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local banter, tales, gestures = SC.Banter, SC.Tales, SC.Gestures
local checks = 0
local function check(value, message)
    checks = checks + 1
    assert(value, "comfort check " .. tostring(checks) .. ": " .. message)
end

local options = { chatter = "normal", coughSneezes = "normal", ordinaryColds = true }
SC.UserOptions = { get = function(key) return options[key] end }
check(banter.chatterMultiplier() == 1, "normal chatter keeps original timing")
options.chatter = "less"
check(banter.chatterMultiplier() == 2, "less chatter doubles incidental cooldowns")
options.chatter = "rare"
check(banter.chatterMultiplier() == 4, "rare chatter quadruples incidental cooldowns")

banter.reset()
local party = banter._partyForTests()
party.lastFlavorAt = 0
check(banter.budgetAllows(20000) and not banter.incidentalBudgetAllows(20000)
        and banter.incidentalBudgetAllows(80000),
    "urgent speech keeps its original budget while incidental speech waits longer")

local _, campConversation, advanceExchange = banter._socialForTests()
party.lastFlavorAt = -math.huge
party.lastCampConversationAt = 0
local _, beforeTable = campConversation({}, {}, 239999)
local _, afterTable = campConversation({}, {}, 240000)
check(beforeTable == "camp_conversation_cooldown"
        and afterTable == "camp_conversation_no_pair",
    "table-talk starts use the scaled party cooldown")

local first = { id = "first", commands = { recruited = true } }
local second = { id = "second", commands = { recruited = true } }
function first:isAsleep() return false end
function second:isAsleep() return false end
party.exchange = {
    first = first, second = second, secondCommands = second.commands,
    replyTopic = "banter.camp.reply", kind = "camp",
    nextAt = 1000, expiresAt = 9000,
}
local replied, replyTopic = advanceExchange({ { actor = first }, { actor = second } }, 1000)
check(replied and replyTopic == "banter.camp.reply"
        and party.exchange == nil,
    "an in-progress conversation replies on its original schedule")

tales.reset()
local previousTales = SC.Config._setForTests("talesEnabled", false)
local startedTale, disabledTale = tales.update({}, {}, 0)
SC.Config._setForTests("talesEnabled", previousTales)
check(not startedTale and disabledTale == "tales_disabled",
    "the disabled tales switch stops the party pulse")
local taleParty = tales._partyForTests()
taleParty.lastTellAt = 0
local _, beforeTale = tales.update({}, {}, 7199999)
local _, afterTale = tales.update({}, {}, 7200000)
check(beforeTale == "tales_cooldown" and afterTale == "tales_no_teller",
    "rare chatter quadruples the delay before a new tale starts")
taleParty.telling = {
    teller = first, record = { actor = first },
    tale = { kills = 5, tellings = 0 },
    beats = { { actor = first, topic = "tales.body", args = {} } },
    index = 1, nextAt = 1000, spoken = 0,
}
local continued, beat = tales.update({}, {}, 1000)
check(continued and beat == "tales.body" and first.lastTopic == "tales.body",
    "an in-progress tale beat is not delayed by the chatter setting")

options.chatter = "normal"
SC.Config._setForTests("sneezeDustyChancePercent", 100)
SC.Config._setForTests("gestureActorCooldownMs", 0)
SC.Config._setForTests("gesturePartyGapMs", 0)
local actor = { id = "sneezer", commands = { recruited = true }, moves = 0 }
function actor:isMoving() return false end
function actor:isAsleep() return false end
function actor:isSneaking() return false end
function actor:setCompanionSymptomMode(mode) self.symptomMode = mode end
function actor:setCompanionOrdinaryColdsEnabled(enabled) self.coldsEnabled = enabled end
function actor:setCompanionHiddenByWalls(hidden) self.hiddenByWalls = hidden end
function actor:canCompanionScriptedSymptom()
    if self.symptomMode == "off" then return false end
    local gap = self.symptomMode == "rare" and 300000 or 60000
    return SC.ComfortTestNow - (self.lastSymptomAt or -math.huge) >= gap
end
function actor:noteCompanionScriptedSymptom()
    self.lastSymptomAt = SC.ComfortTestNow
    return true
end
local list = { { actor = actor, recruited = true } }
gestures.reset()
SC.ComfortTestRoom = "storageunit"
SC.ComfortTestNow = 100000
gestures.update(nil, list, SC.ComfortTestNow)
check(#gestures._partyForTests().pending == 1, "dust entry queues one scripted sneeze")
check(actor.hiddenByWalls == false, "a companion stays visible behind walls")
gestures.applyNativeOptions({ { actor = actor, recruited = false } })
check(actor.hiddenByWalls == true, "a wall hides somebody who is not in the squad")
gestures.applyNativeOptions(list)
check(actor.hiddenByWalls == false, "joining the squad makes them visible again")
SC.ComfortTestNow = 101500
gestures.update(nil, list, SC.ComfortTestNow)
check(actor.moves == 1 and actor.lastIntent.action == "ext_gesture"
        and actor.lastSymptomAt == 101500,
    "scripted sneeze plays and reserves the shared native symptom interval")

options.coughSneezes = "rare"
SC.ComfortTestNow = 110000
SC.ComfortTestRoom = nil
gestures.update(nil, list, SC.ComfortTestNow)
SC.ComfortTestRoom = "storageunit"
SC.Config._setForTests("sneezeDustyChancePercent", 500) -- rare scales this to 100
SC.ComfortTestNow = 110100
gestures.update(nil, list, SC.ComfortTestNow)
SC.ComfortTestNow = 111600
gestures.update(nil, list, SC.ComfortTestNow)
check(actor.moves == 1 and #gestures._partyForTests().pending == 0,
    "rare mode suppresses a scripted sneeze inside its five-minute gap")

SC.ComfortTestRoom = nil
SC.ComfortTestNow = 500000
gestures.update(nil, list, SC.ComfortTestNow)
SC.ComfortTestRoom = "storageunit"
SC.ComfortTestNow = 500100
gestures.update(nil, list, SC.ComfortTestNow)
check(#gestures._partyForTests().pending == 1,
    "a later dusty entry may queue another symptom")
options.coughSneezes = "off"
SC.ComfortTestNow = 500200
gestures.update(nil, list, SC.ComfortTestNow)
check(actor.symptomMode == "off" and #gestures._partyForTests().pending == 0
        and actor.moves == 1,
    "symptom off cancels a queued scripted sneeze immediately")

local body = { catchCold = 12, hasCold = true, strength = 48,
    knox = 73, foodSickness = 9, woundInfection = 4 }
function body:setCatchACold(value) self.catchCold = value end
function body:setHasACold(value) self.hasCold = value end
function body:setColdStrength(value) self.strength = value end
local resident = { id = "resident" }
function resident:getBodyDamage() return body end
options.ordinaryColds = false
gestures.applyNativeOptions({ { actor = resident, recruited = false } })
check(body.catchCold == 0 and body.hasCold == false and body.strength == 0
        and body.knox == 73 and body.foodSickness == 9 and body.woundInfection == 4,
    "cold off clears only an LF actor's ordinary cold, including unrecruited residents")
check(actor.coldsEnabled == true,
    "ordinary-cold option remains independent from cough/sneeze mode")

gestures.reset()
options.coughSneezes = "normal"
local previousGestures = SC.Config._setForTests("gesturesEnabled", false)
local movesBeforeDisable = actor.moves
SC.ComfortTestRoom = "storageunit"
SC.ComfortTestNow = 900000
local startedGesture, disabledGesture = gestures.update(nil, list, SC.ComfortTestNow)
SC.ComfortTestNow = 901500
gestures.update(nil, list, SC.ComfortTestNow)
SC.Config._setForTests("gesturesEnabled", previousGestures)
check(not startedGesture and disabledGesture == "gestures_disabled"
        and actor.moves == movesBeforeDisable and #gestures._partyForTests().pending == 0,
    "the disabled gesture switch prevents a scripted sneeze from queuing and starting")

do -- Chatting with each other is small talk; a talk of another kind isn't.
    local party, prior = SC.Banter._partyForTests(), SC.Positioning
    local pose, other = { exchangeId = "x1" }, {}
    party.exchange = { id = "x1", first = actor, second = other }
    SC.Positioning = { activeConversation = function() return pose end }
    check(SC.Banter.inSmallTalk(actor) and SC.Banter.inSmallTalk(other) and not SC.Banter.inSmallTalk({}), "both in the chat")
    pose = { action = "camp_talk" }
    check(not SC.Banter.inSmallTalk(actor), "another talk took over")
    party.exchange, pose = nil, { exchangeId = "x1" }
    check(not SC.Banter.inSmallTalk(actor), "the chat is over")
    SC.Positioning = prior
end

print("USER_COMFORT_PASS checks=" .. tostring(checks))
