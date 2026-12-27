-- SPDX-License-Identifier: MIT
-- API 1.4 step Q5d through the public facade, before 1.4 is published:
-- lf.player.think (a thought above the player), lf.player.hurt (safe
-- wounds) and lf.people.leave (the add-on's own stranger walks away and is
-- removed once unseen). LF's real model, strangers module and event copy run
-- here; the game's halo text, body damage and the native removal are fakes
-- with the shapes HaloTextHelper, BodyDamage/BodyPart and SCActor give. The
-- text on screen, the wounds and the walk away are native and are proven by
-- the live -EncounterProbe.

local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local Player, Strangers = SC.AddonPlayer, SC.PeopleStrangers
local U = SC.GameplayUtil
local checks = 0
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api player check " .. tostring(checks) .. ": " .. message)
end

SC.Scheduler = { setEnabled = function() return true end }
local clock, hour = 100000, 500
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return hour end } end
U.isDead = function(value) return type(value) == "table" and value.dead == true end
U.squareOf = function(value) if type(value) == "table" and value.x then return {} end end
local seen = false
U.canSee = function() return seen end

-- The game's body damage: 17 parts by BodyPartType, overall health, and
-- the count of bleeding parts.
BodyPartType = {}
local names = { "Hand_L", "Hand_R", "ForeArm_L", "ForeArm_R", "UpperArm_L", "UpperArm_R", "Torso_Upper",
    "Torso_Lower", "Head", "Neck", "Groin", "UpperLeg_L", "UpperLeg_R", "LowerLeg_L", "LowerLeg_R", "Foot_L", "Foot_R" }
local parts, calls = {}, {}
local function newPart(name)
    local part = { name = name, stiffness = 0 }
    function part:bleeding() return self.isBleeding == true end
    function part:setScratched(on, noInfection)
        calls[#calls + 1] = { part = self.name, call = "setScratched", on = on, noInfection = noInfection }
        if self.fail then error("engine refused") end
        self.scratched = on
    end
    function part:setCut(on, noInfection)
        calls[#calls + 1] = { part = self.name, call = "setCut", on = on, noInfection = noInfection }
        self.cut, self.isBleeding = on, on
    end
    function part:getStiffness() return self.stiffness end
    function part:setStiffness(value)
        calls[#calls + 1] = { part = self.name, call = "setStiffness", value = value }
        self.stiffness = value
    end
    return part
end
for _, name in ipairs(names) do
    BodyPartType[name] = "type:" .. name
    parts[name] = newPart(name)
end
local function bleedingCount()
    local count = 0
    for _, part in pairs(parts) do if part.isBleeding then count = count + 1 end end
    return count
end
local damage = { health = 100 }
function damage:getOverallBodyHealth() return self.health end
function damage:getNumPartsBleeding() return bleedingCount() end
function damage:getBodyPart(partType)
    for name, token in pairs(BodyPartType) do
        if token == partType then return parts[name] end
    end
end
local function healAll()
    for _, part in pairs(parts) do
        part.scratched, part.cut, part.isBleeding, part.stiffness, part.fail = nil, nil, nil, 0, nil
    end
    calls = {}
end

local player = { x = 10.5, y = 10.5, z = 0 }
function player:getBodyDamage() return damage end
function player:isAsleep() return self.asleep == true end
function player:isOnBed() return false end
function player:getVariableString() return "" end
function player:getVehicle() return nil end
function getSpecificPlayer() return player end

-- The game's thought text above the player.
local shown = {}
HaloTextHelper = { addText = function(who, text, separator, r, g, b)
    shown[#shown + 1] = { who = who, text = text, separator = separator, colour = { r, g, b } }
end }

-- English and the player's language for translation keys.
local english = { UI_Pl_Steps = "Fresh footprints in the mud.", UI_Pl_Long = string.rep("t", 190) }
local locale = { UI_Pl_Steps = "Frische Spuren im Schlamm." }
SCBridge = {
    addonEnglishText = function(key) return english[key] end,
    addonLocaleText = function(key) return locale[key] or english[key] end,
}

-- People: the add-on's own strangers, another add-on's, and a companion.
local records, byActor, cancelled, removed = {}, {}, {}, {}
local function person(id, fields)
    local actor = { x = 14.5, y = 10.5, z = 0, id = id }
    local record = { id = id, actor = actor, key = id .. "-key", runtime = {}, recruited = false,
        source = "pl.one", personStayUntil = hour + 24 }
    for key, value in pairs(fields or {}) do record[key] = value end
    records[id], byActor[actor] = record, record
    return record
end
SC.Registry.byId = function(id) return records[id] end
SC.Registry.idOf = function(actor) local record = byActor[actor] return record and record.id end
SC.Registry.records = function()
    local list = {}
    for _, record in pairs(records) do list[#list + 1] = record end
    return list
end
local escorted = {}
SC.PeopleEscort = { isEscorted = function(record) return escorted[record.id] == true end }
local conversations = {}
SC.Positioning = { activeConversation = function(actor) return conversations[actor] end }
SC.People = {
    cancelNeutralArrival = function(id) cancelled[#cancelled + 1] = id end,
    personFate = function() return nil end,
    markFate = function() return true end,
}
SC.Actor = { remove = function(actor) removed[#removed + 1] = actor; return true end }

-- Add-ons: two on 1.4 and one on 1.3.
local one = assert(API.addon({ id = "pl.one", name = "Player one", version = "1", api = "1.4" }))
local two = assert(API.addon({ id = "pl.two", name = "Player two", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "pl.old", name = "Player old", version = "1", api = "1.3" }))
check(type(one.player) == "table" and type(one.player.think) == "function" and type(one.player.hurt) == "function"
    and type(one.people.leave) == "function", "a 1.4 add-on has lf.player.think, hurt and lf.people.leave")
check(old.player == nil and (old.people == nil or old.people.leave == nil), "a 1.3 add-on has none of them")
local left = {}
check(one.events.on("person.left", function(data) left[#left + 1] = data end), "the add-on listens for person.left")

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
local function recordOf(id)
    for _, record in ipairs(Host.ordered()) do
        if record.id == id then return record end
    end
end

-- lf.player.think: the text's shape.
local function refused(expected, path, ...)
    local value, reason, gotPath = ...
    return value == nil and reason == expected and gotPath == path
end
check(refused("think_invalid", "text", one.player.think(nil)), "a thought needs text")
check(refused("think_invalid", "text", one.player.think("   ")), "blank text is refused")
check(refused("think_invalid", "text", one.player.think(string.rep("x", 190))), "a thought is at most 189 bytes")
check(refused("think_invalid", "text", one.player.think({ translate = "UI_Pl_Missing" })),
    "a translation key needs English text")
check(refused("think_invalid", "text", one.player.think({ translate = "UI_Pl_Long" })),
    "a translated thought is at most 189 bytes too")
check(refused("think_invalid", "text", one.player.think({ text = "hi" })), "a table needs one translate key")
check(#shown == 0, "a refused thought shows nothing")

-- A thought shows as the game's own thought text, one at a time.
check(one.player.think("Someone was here [col=255,0,0]today[/].") == true and #shown == 1
    and shown[1].who == player and shown[1].text == "Someone was here (col=255,0,0)today(/).",
    "a thought goes up above the player, its brackets shown as written")
check(shown[1].separator == "[col=175,175,175], [/]" and shown[1].colour[1] == 255 and shown[1].colour[2] == 255
    and shown[1].colour[3] == 255, "in white, not the halo's green for gains, with the game's separator")
clock = clock + 3000
check(select(2, two.player.think("Another thought.")) == "think_cooldown" and #shown == 1,
    "another add-on waits while a thought is up")
clock = clock + 2500
check(select(2, one.player.think("Too soon.")) == "think_cooldown" and #shown == 1,
    "the same add-on waits 10 s between thoughts")
check(two.player.think({ translate = "UI_Pl_Steps" }) == true and shown[2].text == "Frische Spuren im Schlamm.",
    "another add-on's thought may go up once the last is gone, in the player's language")
clock = clock + 5000
check(one.player.think("Ten seconds on.") == true and shown[3].text == "Ten seconds on.",
    "after 10 s the add-on may think again")
clock = clock + 11000
player.asleep = true
check(select(2, one.player.think("Asleep.")) == "player_unavailable", "an asleep player has no thoughts")
player.asleep, player.dead = nil, true
check(select(2, one.player.think("Dead.")) == "player_unavailable", "a dead player has no thoughts")
player.dead = nil
check(one.player.think("Awake again.") == true and #shown == 4, "a refusal does not use up the add-on's turn")
clock = clock + 11000
local halo = HaloTextHelper
HaloTextHelper = nil
check(select(2, one.player.think("No halo.")) == "api_unavailable", "without the game's thought text it is refused")
HaloTextHelper = { addText = function() error("engine refused") end }
check(select(2, one.player.think("Halo failed.")) == "api_unavailable", "a failing halo call is refused")
HaloTextHelper = halo
check(one.player.think("Halo back.") == true, "a failed show does not use up the add-on's turn")
clock = clock + 11000
Host.disable(recordOf("pl.two"), "player", "test")
check(select(2, two.player.think("Disabled.")) == "api_unavailable"
    and select(2, two.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "api_unavailable",
    "a disabled player area refuses both calls")

-- lf.player.hurt: the wounds' shape.
check(refused("hurt_invalid", "wounds", one.player.hurt(nil)), "hurt needs a list")
check(refused("hurt_invalid", "wounds", one.player.hurt({})), "an empty list is refused")
check(refused("hurt_invalid", "wounds", one.player.hurt({ { part = "Hand_L", wound = "scratch" },
    { part = "Hand_R", wound = "scratch" }, { part = "Head", wound = "pain" } })), "at most 2 wounds a call")
check(refused("hurt_invalid", "wounds", one.player.hurt({ [2] = { part = "Hand_L", wound = "scratch" } })),
    "the list has no holes")
-- Built with a nil first, the length operator may report 2 with a hole at 1.
check(refused("hurt_invalid", "wounds", one.player.hurt({ nil, { part = "Hand_L", wound = "scratch" } })),
    "a list starting with a hole is refused as a list")
check(refused("hurt_invalid", "wounds", one.player.hurt({ { part = "Hand_L", wound = "scratch" }, extra = true })),
    "the list has no named keys")
check(refused("hurt_invalid", "wounds[1]", one.player.hurt({ "Hand_L" })), "a wound is a table")
check(refused("hurt_invalid", "wounds[1]", one.player.hurt({ { part = "Hand_L", wound = "scratch", deep = true } })),
    "a wound has only part and wound")
check(refused("hurt_invalid", "wounds[1].part", one.player.hurt({ { part = "left hand", wound = "scratch" } })),
    "a part is one of the game's body part names")
check(refused("hurt_invalid", "wounds[1].part", one.player.hurt({ { part = "MAX", wound = "scratch" } })),
    "the game's MAX is not a body part")
check(refused("hurt_invalid", "wounds[1].wound", one.player.hurt({ { part = "Hand_L", wound = "bite" } })),
    "bites are never allowed")
check(refused("hurt_invalid", "wounds[1].wound", one.player.hurt({ { part = "Hand_L", wound = "deep" } })),
    "deep wounds are never allowed")
check(refused("hurt_invalid", "wounds[1].wound", one.player.hurt({ { part = "Neck", wound = "laceration" } })),
    "the neck takes no laceration")
check(refused("hurt_invalid", "wounds[2].part", one.player.hurt({ { part = "Hand_L", wound = "scratch" },
    { part = "Hand_L", wound = "pain" } })), "each part once a call")
check(#calls == 0, "a refused call wounds nothing")

-- The game's own wound calls, never infected.
check(one.player.hurt({ { part = "ForeArm_L", wound = "scratch" }, { part = "Neck", wound = "scratch" } }) == true
    and #calls == 2 and calls[1].call == "setScratched" and calls[1].part == "ForeArm_L" and calls[1].on == true
    and calls[1].noInfection == true and calls[2].part == "Neck" and calls[2].noInfection == true,
    "scratches use the game's call with zombie infection forced off, the neck included")
healAll()
check(one.player.hurt({ { part = "UpperLeg_R", wound = "laceration" } }) == true
    and calls[1].call == "setCut" and calls[1].on == true and calls[1].noInfection == true
    and parts.UpperLeg_R.isBleeding == true, "a laceration uses the game's cut, infection forced off, and bleeds")
healAll()
parts.Torso_Upper.stiffness = 70
check(one.player.hurt({ { part = "Torso_Lower", wound = "pain" }, { part = "Torso_Upper", wound = "pain" } }) == true
    and parts.Torso_Lower.stiffness == 40 and parts.Torso_Upper.stiffness == 70,
    "pain raises the game's stiffness to at least 40 and never lowers it")

-- Never below the health floor, never more than two parts bleeding.
healAll()
damage.health = 49.9
check(select(2, one.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "player_too_hurt" and #calls == 0,
    "below 50 health the player is not hurt")
damage.health = 50
check(one.player.hurt({ { part = "Hand_L", wound = "scratch" } }) == true, "at 50 health they may be")
healAll()
damage.health = 90
parts.Foot_L.isBleeding = true
check(select(2, one.player.hurt({ { part = "Hand_L", wound = "laceration" }, { part = "Hand_R", wound = "laceration" } }))
    == "player_too_hurt" and #calls == 0, "a call never leaves three parts bleeding")
check(one.player.hurt({ { part = "Foot_L", wound = "laceration" }, { part = "Hand_R", wound = "laceration" } }) == true
    and bleedingCount() == 2, "a laceration on a part already bleeding adds no bleeding part")
calls = {}
check(select(2, one.player.hurt({ { part = "Head", wound = "laceration" } })) == "player_too_hurt",
    "with two parts bleeding no more lacerations")
check(one.player.hurt({ { part = "Head", wound = "scratch" }, { part = "Groin", wound = "pain" } }) == true,
    "scratches and pain do not bleed, so they still may")
healAll()
parts.Hand_L.fail = true
check(select(2, one.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "api_unavailable",
    "a failing engine call is reported")
healAll()
player.dead = true
check(select(2, one.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "player_unavailable",
    "a dead player is not hurt")
player.dead = nil
local saved = player.getBodyDamage
player.getBodyDamage = function() return nil end
check(select(2, one.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "api_unavailable",
    "no body damage, no wounds")
player.getBodyDamage = saved
check(select(2, two.player.hurt({ { part = "Hand_L", wound = "scratch" } })) == "api_unavailable"
    and #calls == 0, "the disabled add-on still cannot hurt")

-- lf.people.leave: whose stranger, and when.
local stranger = person("sc-pl-stranger")
local theirs = person("sc-pl-theirs", { source = "pl.two" })
local mate = person("sc-pl-mate", { recruited = true })
local walked = person("sc-pl-walked", { recruited = true })
local talker = person("sc-pl-talker")
local going = person("sc-pl-going")
escorted[walked.id] = true
check(select(2, one.people.leave("sc-pl-nobody")) == "person_not_found", "an unknown person is not found")
check(select(2, one.people.leave(theirs.id)) == "person_not_found", "another add-on's stranger is not found")
check(select(2, one.people.leave(mate.id)) == "person_not_found", "a companion cannot be sent off")
check(select(2, one.people.leave(walked.id)) == "person_busy", "an escorted person is busy")
going.runtime.removalPending = true
check(select(2, one.people.leave(going.id)) == "person_unavailable", "a person already being removed is unavailable")
conversations[talker.actor] = { partner = player, action = "addon_dialogue" }
check(select(2, one.people.leave(talker.id)) == "person_busy", "someone talking with the player is busy")
conversations[talker.actor] = { partner = stranger.actor, action = "meeting" }
SC.AddonScenes = { hasPerson = function(id) return id == talker.id end }
check(select(2, one.people.leave(talker.id)) == "person_busy" and talker.personLeaving == nil,
    "someone in a scene is busy")
SC.AddonScenes = nil
check(one.people.leave(talker.id) == true, "LF's chatter with another person does not stop them leaving")
check(theirs.personLeaving == nil and mate.personLeaving == nil and walked.personLeaving == nil
    and going.personLeaving == nil, "a refusal changes nothing")

-- Sent off: walking away, no longer recruitable, removed once unseen.
check(one.people.leave(stranger.id) == true and stranger.personLeaving == true
    and cancelled[#cancelled] == stranger.id, "the stranger is leaving and any walk-in is cancelled")
check(one.people.leave(stranger.id) == true, "asking again is fine")
check(Strangers.isLeaving(stranger.actor) and not Strangers.isLeaving(theirs.actor)
    and not Strangers.isLeaving(mate.actor), "only the stranger told to leave walks away")
check(Strangers.canRecruit(stranger) == false, "a leaving stranger cannot be recruited")
seen = true
check(Strangers.expire(stranger, player, clock) == false and #removed == 0, "seen, they are not removed")
seen = false
Strangers.expire(stranger, player, clock)
clock = clock + 60000
check(Strangers.expire(stranger, player, clock) == true and removed[#removed] == stranger.actor,
    "out of sight long enough, they are removed")
Strangers.pulse()
drain()
check(#left == 1 and left[1].id == stranger.id and left[1].reason == "addon_leave",
    "person.left reaches the add-on with reason addon_leave")

-- A stranger recruited while leaving stops leaving.
local turned = person("sc-pl-turned")
check(one.people.leave(turned.id) == true and turned.personLeaving == true, "another stranger is leaving")
turned.personRecruitGuarded = nil
Strangers.recruited(turned)
check(turned.personLeaving == nil and turned.personStayUntil == nil, "once recruited they no longer leave")

-- A disabled people area refuses leave.
Host.disable(recordOf("pl.one"), "people", "test")
local late = person("sc-pl-late")
check(select(2, one.people.leave(late.id)) == "api_unavailable" and late.personLeaving == nil,
    "a disabled people area refuses leave")

print("API_PLAYER_PASS checks=" .. checks)
