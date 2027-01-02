-- SPDX-License-Identifier: MIT
-- A head follows someone who walks past: who, when, how far, and letting go.
local SC = LivingFellows
local checks = 0
local function check(value, message) checks = checks + 1 assert(value, "gaze check " .. checks .. ": " .. message) end

local roll, mode, clock = 0, "full", 100000
function ZombRand(limit) return math.min(roll, limit - 1) end
SC.UserOptions = { get = function() return mode end }
SC.Commands = { peek = function(actor) return actor.commands end }
SC.Relationship = { mood = function(state) return state.mood or "steady" end }
local started, ended, playing = 0, 0, {}
SC.GameplayUtil = {
    isValidActor = function(a) return a.gone ~= true end, isDead = function(a) return a.dead == true end,
    call = function(target, name, ...) local m = target and target[name] if type(m) == "function" then return m(target, ...), true end return nil, false end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end,
    sameFloor = function(a, b) return a.z == b.z end, canSee = function(a) return a.blind ~= true end,
    position = function(a) return a.x, a.y, a.z end,
    move = function(a, _, intent) check(intent.action == "ext_gesture", "only the head moves") started = started + 1 playing[a] = intent.ext return true end,
}
SC.Idle = { isFree = function(a) return a.busy ~= true end, isCalm = function(r) return r.danger ~= true end }
SC.NativeVisualActions = { extPlaying = function(a) return playing[a] end,
    endExtGesture = function(a) ended = ended + 1 playing[a] = nil return true end }

-- Everybody looks along +y, so +x is to the left and -x to the right.
local function person(nature, x, y)
    local a = { x = x or 0, y = y or 0, z = 0, health = 1, head = 0, biggest = 0,
        commands = { recruited = true, personalityProfile = { archetype = nature } } }
    function a:isMoving() return self.moving == true end
    function a:getHealth() return self.health end
    function a:isSittingOnFurniture() return self.seated == true end
    function a:getForwardDirection() return { getX = function() return 0 end, getY = function() return 1 end } end
    function a:setHeadLookAroundDirection(h, v)
        assert(v == 0, "the head never nods")
        self.biggest = math.max(self.biggest, math.abs(h - self.head)) self.head = h
    end
    return a
end
local player, list = person("none"), {}
player.commands = nil
local function with(...)
    SC.Gaze.reset() list, started, ended, playing, roll = {}, 0, 0, {}, 0
    for _, a in ipairs({ ... }) do list[#list + 1] = { actor = a } a.head, a.biggest, a.busy = 0, 0, nil end
    player.x, player.y, player.z, player.moving = 30, 3, 0, true
    clock = clock + 60000
end
local function tick(ms) for _ = 1, math.floor(ms / 33) do clock = clock + 33 SC.Gaze.update(player, list, clock) end end
-- The player walks from one side to the other in front of them.
local low, high
local function pass(watcher, ms)
    low, high = 0, 0
    for i = 0, math.floor((ms or 4000) / 33) do
        player.x = 5 - i * 33 / 400
        tick(33) low, high = math.min(low, watcher.head), math.max(high, watcher.head)
    end
end

local a, b, c = person("cautious"), person("cautious", 1), person("cautious", -1)
with(a) pass(a, 2400)
check(started == 1 and low < -0.5, "the head turns to the side they come from")
check(a.biggest <= 0.11, "evenly, never a jerk")
pass(a) tick(3000)
check(a.head == 0 and ended == 1 and not SC.Gaze.active(a), "and comes back")
with(a) pass(a, 700) a.biggest = 0 clock = clock + 400 SC.Gaze.update(player, list, clock)
check(a.biggest <= 0.22, "nor after a stutter")
with(a) a.seated = true pass(a, 2400) check(started == 0 and low < -0.5, "seated people need no pose and stay seated")
tick(6000) check(a.head == 0 and ended == 0, "a seated head comes back too") a.seated = nil

-- It follows from left to right.
with(a) pass(a, 1000) local first = a.head player.x = -1.5 tick(700)
check(first < -0.3 and a.head > 0.3, "the head follows across")

-- Who is not looked at.
with(a) player.x, player.y = 2, -3 tick(3000) check(started == 0, "nobody looks behind them") 
with(a) player.x = 2 player.z = 1 tick(3000) check(started == 0, "nor to another floor")
with(a) player.x = 2 player.moving = false tick(3000) check(started == 0, "nor at someone who stands still")
with(a) player.x, player.y = 2, 9 tick(3000) check(started == 0, "nor far away")
with(a) a.blind = true pass(a) check(started == 0, "nor through a wall") a.blind = nil
with(a) a.busy = true pass(a) check(started == 0, "nor during work") a.busy = nil
with(a) list[1].danger = true pass(a) check(started == 0, "nor in danger")
with(a) playing[a] = "Yawn" pass(a) check(started == 0 and ended == 0, "a yawn is not cut off")
with(a) mode = "off" pass(a) check(started == 0, "off means off") mode = "full"

-- Letting go.
with(a) pass(a, 1000) a.busy = true tick(33) check(a.head == 0 and ended == 1, "work takes over at once")
with(a) pass(a, 1000) playing[a] = "Cough" tick(33) check(a.head == 0 and ended == 0 and playing[a] == "Cough", "a cough goes on")
with(a) pass(a, 1000) mode = "off" tick(33) check(a.head == 0 and ended == 1, "the setting works at once") mode = "full"
with(a) pass(a, 1000) player.moving = false tick(1500) check(a.head == 0, "they look away when you stop")
with(a) pass(a, 1000) player.gone = true tick(1000) check(a.head == 0, "nobody left to look at") player.gone = nil
with(a) pass(a, 1000) a.gone = true tick(66) check(not SC.Gaze.active(a), "someone who left is forgotten") a.gone = nil

-- Once for each pass, and not everybody.
with(a) roll = 99 pass(a, 2000) roll = 0 pass(a, 2000) check(started == 0, "one chance for each pass")
player.x = 30 tick(5000) pass(a, 1500) check(started == 1, "the next time may be different")
with(a, b, c) player.x = 2 tick(1000) check(started == 2, "two heads at most, not the whole room")
with(a, b) b.moving = true b.x, b.y, player.moving = 1, 3, false tick(1500) check(started == 1 and a.head < 0, "they notice each other, not only you")
b.moving, b.x, b.y = nil, 1, 0

-- By nature.
local function looks(nature, chance, change)
    local who = person(nature) if change then change(who) end
    with(who) roll = chance player.x = 2 tick(1000) player.health = 1 return started == 1
end
check(looks("cautious", 55) and not looks("caring", 55), "the cautious look most")
check(looks("practical", 20) and not looks("brave", 20), "the brave seldom")
check(looks("brave", 30, function(w) w.commands.recruited = false end), "a stranger keeps an eye on you")
check(looks("caring", 60, function() player.health = 0.5 end), "caring people see that you are hurt")
check(not looks("cautious", 20, function(w) w.commands.mood = "low" end), "a heavy heart hardly looks up")
mode = "calm" check(not looks("cautious", 40), "calm means less") mode = "full"
print("GAZE_PASS checks=" .. checks)
