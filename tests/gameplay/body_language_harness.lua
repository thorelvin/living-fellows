-- SPDX-License-Identifier: MIT
-- Breath, cold, pain, noticing the player, greetings: by nature and mood.
local SC = LivingFellows
local checks = 0
local function check(value, message) checks = checks + 1 assert(value, "body check " .. checks .. ": " .. message) end

local seed = 11
function ZombRand(limit) seed = (seed * 16807) % 2147483647 return seed % limit end
local age, mode, clock, done, said = 100, "full", 0, {}, {}
function getGameTime() return { getWorldAgeHours = function() return age end, getHour = function() return math.floor(age) % 24 end } end
SC.UserOptions = { get = function() return mode end }
SC.Commands = { peek = function(actor) return actor.commands end }
SC.GameplayUtil = {
    isValidActor = function() return true end, isDead = function(a) return a.dead == true end, nowMs = function() return clock end,
    call = function(target, name, ...) local m = target and target[name] if type(m) == "function" then return m(target, ...), true end return nil, false end,
    distance = function(a, b) return math.abs(a.x - b.x) end, sameFloor = function(a, b) return a.z == b.z end,
    canSee = function(a) return a.blind ~= true end,
    characterStatValue = function(a, stat, fallback) return a[stat] or fallback end,
    position = function(a) return a.x, a.y, a.z end,
    move = function(actor, _, intent)
        done[#done + 1] = { actor = actor, what = intent.action, to = intent.targetPosition, at = clock } return true end,
}
SC.Idle = { isFree = function(actor) return actor.busy ~= true end }
SC.Relationship = { mood = function(state) return state.mood or "steady" end,
    playEmote = function(actor, emote) done[#done + 1] = { actor = actor, what = emote, at = clock } return true end }
SC.Dialogue = { define = function(topic) SC.Dialogue.known = topic end,
    say = function(actor, topic) said[#said + 1] = topic return topic == SC.Dialogue.known end }
local ended = 0
SC.NativeVisualActions = { endExtGesture = function() ended = ended + 1 end }

local player = { x = 50, y = 0, z = 0, health = 1, getHealth = function(self) return self.health end }
function getSpecificPlayer() return player end
local function person(nature, x)
    local a = { x = x or 0, y = 0, z = 0, vars = {}, commands = { recruited = true, trust = 50, bond = 30,
        personalityProfile = { archetype = nature } } }
    function a:isMoving() return self.running == true end
    function a:isRunning() return self.running == true end
    function a:isSprinting() return false end
    function a:isAttacking() return self.fighting == true end
    function a:isSittingOnFurniture() return self.seated == true end
    function a:setVariable(key, value) self.vars[key] = value end
    function a:getForwardDirection() return { getX = function() return 0 end, getY = function() return 1 end } end
    function a:getBodyDamage() return { getBodyParts = function() return { size = function() return 2 end, get = function(_, i)
        return { getPain = function() return i == 1 and (a.pain or 0) or 5 end, getType = function() return i == 1 and "ForeArm_L" or "Hand_R" end } end } end } end
    return a
end
local list
local function run(seconds) for _ = 1, seconds do clock = clock + 1000 SC.BodyLanguage.update(player, list, clock) end end
local function with(...) SC.BodyLanguage.reset() list, done = {}, {} for _, a in ipairs({ ... }) do list[#list + 1] = { actor = a } end end
-- Out of the room for some seconds and hours, then in again.
local function visit(seconds, hours) player.x = 15 run(seconds) age = age + (hours or 0) player.x = 2 done = {} run(12) return done end

-- Breath.
local runner = person("practical") player.x = 2
with(runner) run(5) check(runner.vars.LFBreath == nil, "calm people breathe as the game says")
runner.running = true run(10) check(runner.vars.LFBreath > 0.5, "a run is heard in the chest")
runner.running = false local before = runner.vars.LFBreath run(15)
check(runner.vars.LFBreath < before and runner.vars.LFBreath > 0, "it calms slowly") run(60)
check(runner.vars.LFBreath == 0, "about a minute later it is gone")
runner.fighting = true run(6) runner.fighting = nil check(runner.vars.LFBreath > 0.3, "a fight too")
mode = "off" run(1) check(runner.vars.LFBreath == 0, "off means off") mode = "full"

-- Cold and pain, and each ends.
local function weight(actor, name) for _, hint in ipairs(SC.BodyLanguage.hints(actor)) do if hint[1] == name then return hint[2] end end return 0 end
local brave, caring, cautious, practical = person("brave"), person("caring"), person("cautious"), person("practical")
check(#SC.BodyLanguage.hints(caring) == 0, "warm and well: nothing to show")
for _, a in ipairs({ brave, caring, cautious }) do a.TEMPERATURE, a.pain = 36, 45 end
check(weight(cautious, "Shiver") > weight(brave, "Shiver") and weight(brave, "Shiver") > 0, "the brave hide the cold")
check(weight(caring, "PainArmL") > weight(brave, "PainArmL") and weight(brave, "PainHandR") == 0, "the arm that really hurts")
with(caring) run(1) SC.BodyLanguage.started(caring, "Shiver", clock) run(2) check(ended == 0, "a shiver lasts a moment")
run(3) check(ended == 1, "and then it ends") run(5) check(ended == 1, "once")
SC.BodyLanguage.started(caring, "Yawn", clock) run(10) check(ended == 1, "the game ends its own")
for _, a in ipairs({ brave, caring, cautious }) do a.TEMPERATURE, a.pain = nil, nil end

-- Coming in.
with(practical) run(20) check(#done == 0, "the first sight after a load is no arrival")
check(#visit(20) == 0, "a short while away is nothing")
visit(200) check(done[1].what == "face_alert" and done[1].to.x == 2, "after minutes they turn to you")
check(done[2].what == "face_alert" and done[2].to.y == 3 and #done == 2, "and back to what they did")
local function count(actor) with(actor) player.x = 2 run(3) local n = 0 for _ = 1, 4 do if #visit(100) > 0 then n = n + 1 end end return n end
check(count(cautious) == 4 and count(practical) == 0, "the cautious look up more often")
local function first(actor) with(actor) player.x = 2 run(3) local from = clock + 200000 visit(200) return done[1].at - from, done[2].at - done[1].at end
local quick, short = first(practical) local slow, long = first(brave)
check(long > short, "the brave look longer than the practical")
with(cautious) player.x = 2 run(3) for _ = 1, 6 do visit(70) end visit(70) check(#done == 0, "they get used to you")
mode = "calm" check(count(cautious) == 1, "Calm: one look") mode = "off" check(#visit(300, 30) == 0, "Off: none") mode = "full"

-- Hours apart.
local function sign(actor, far) with(actor) player.x = 2 run(3) player.x = 15 run(200) age = age + 7 player.x = far and 6 or 2 done = {} run(12)
    return done[2] and done[2].what end
age = 12
check(sign(caring) == "wavehi" and sign(practical) == "yes" and sign(brave, true) == "wavehi" and sign(cautious, true) == "yes", "each greets their own way")
with(caring) player.x = 2 run(3) visit(200, 4) check(done[2].what == "wavehi", "the caring greet after a shorter time")
with(practical) run(3) visit(200, 4) check(done[2].what == "face_alert", "the practical only look")
practical.commands.bond = 80 with(practical) run(3) visit(200, 4) check(done[2].what == "yes", "a close friend greets sooner") practical.commands.bond = 30
caring.commands.mood = "low" check(sign(caring) ~= "wavehi", "nobody waves with a heavy heart") caring.commands.mood = nil
caring.commands.recruited = false check(sign(caring) ~= "wavehi", "strangers look, and don't wave") caring.commands.recruited = true
caring.busy = true with(caring) run(3) check(#visit(200, 8) == 0, "work comes first") caring.busy = nil
caring.seated = true with(caring) run(3) check(#visit(200, 8) == 0, "nobody is made to stand up") caring.seated = nil
with(caring, practical, brave) player.x = 2 run(3) visit(200, 8)
for i = 2, #done do if done[i].what == "face_alert" and done[i - 1].what == "face_alert" then check(done[i].at > done[i - 1].at, "two never turn in the same moment") end end

-- Mood and trust.
practical.commands.trust = 0 check(sign(practical) == "yes", "a new companion greets from the first day")
practical.commands.recruited = false check(count(practical) == 4, "a stranger keeps an eye on you")
check(sign(practical) ~= "yes", "and doesn't greet") practical.commands.recruited = true
cautious.commands.mood = "low" check(count(cautious) == 0, "a heavy heart barely looks up") cautious.commands.mood = nil
with(cautious) player.x = 2 run(3) player.x = 500 run(100) player.x = 2 done = {} run(12)
check(#done > 0, "a fast drive away counts as away too")

-- After a talk, and at night.
with(caring) run(1) done = {} SC.BodyLanguage.talkEnded(caring) run(2) check(#done == 1 and done[1].what == "yes", "a nod ends a talk")
age = 12 + 24 * 9 check(not SC.BodyLanguage.bedtime(caring), "a nap is no goodnight")
age = 22 + 24 * 9 SC.DowntimeActivities = { activityPosture = function(activity) return activity.posture end }
check(not SC.BodyLanguage.begun(caring, { posture = "chair" }) and #said == 0, "a chair is no bed")
check(SC.BodyLanguage.begun(caring, { posture = "bed" }) and said[#said] == "body.goodnight", "goodnight to whoever is near")
check(not SC.BodyLanguage.bedtime(caring), "once a night") age = age + 24 player.x = 40
check(not SC.BodyLanguage.bedtime(caring), "not to an empty room")
print("BODY_LANGUAGE_PASS checks=" .. checks)
