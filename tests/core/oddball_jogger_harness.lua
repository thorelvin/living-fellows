-- SPDX-License-Identifier: MIT
-- Denny runs early, hides out of sight, waits for quiet, and only tells what he saw.
local SC = LivingFellows
local checks, clock, hours = 0, 100000, 500
function getGameTime() return { getWorldAgeHours = function() return hours end } end
local function check(value, message) checks = checks + 1 assert(value, "jogger check " .. checks .. ": " .. message) end

local HOUSE = {}
BLIND = false
local squares = {}
local function square(x, y, z)
    local key = x .. "," .. y .. "," .. (z or 0)
    squares[key] = squares[key] or { x = x + 0.5, y = y + 0.5, z = z or 0,
        getRoom = function() return x >= 8 and x <= 12 and y >= -2 and y <= 2 and HOUSE or nil end }
    return squares[key]
end
local function bag() return { items = {} } end
local denny = { id = "denny", x = 0.5, y = 0.5, z = 0, inv = bag(), heard = {} }
local player = { id = "player", x = 2.5, y = 0.5, z = 0, inv = bag() }
local group = { id = "run", standing = "Wary", members = { { actorId = "denny" } }, oddball = { id = "jogger_denny_ruckle" } }
local function put(owner, kind) local item = { kind = kind, container = owner.inv } owner.inv.items[#owner.inv.items + 1] = item return item end
local function count(owner, kind) local n = 0 for _, item in ipairs(owner.inv.items) do if item.kind == kind then n = n + 1 end end return n end
SC.Registry = { byId = function(id) return id == "denny" and { actor = denny } or nil end }
SC.GameplayUtil = {
    nowMs = function() return clock end, isValidActor = function(a) return a ~= nil end, isDead = function(a) return a.dead == true end,
    position = function(a) return a.x, a.y, a.z end,
    distance = function(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end, canSee = function() return not BLIND end,
    gridSquare = square, squareOf = function(a) return square(math.floor(a.x), math.floor(a.y), a.z) end,
    isSquareFree = function(s) return s.taken ~= true end,
    inventory = function(a) return a.inv end, inventoryItemsDeep = function(inv) return inv.items end, itemType = function(i) return i.kind end,
    call = function(target, name, ...) if name == "getContainer" then return target.container, true end
        local m = target and target[name] if type(m) == "function" then return m(target, ...), true end return nil, false end,
    transferItemVerified = function(from, to, item)
        for i, have in ipairs(from.items) do if have == item then table.remove(from.items, i) to.items[#to.items + 1] = item item.container = to return true end end
        return false end,
}
SC.Oddballs = { markMet = function(g) g.met = (g.met or 0) + 1 end,
    say = function(a, line, info) check(type(line) == "string" and line ~= "", "a real line") a.heard[#a.heard + 1] = info.beat a.last = line return true end }
SC.Factions = { forceStanding = function(_, standing) group.standing = standing return true end }
SC.Idle = { place = function() return 0 end }
local asked, shut = nil, {}
SC.Navigation = { request = function(_, where, mode, intent)
    asked = { where = where, mode = mode, sprint = intent.sprint, engine = intent.engineRoute and intent.continuousApproach } return not shut[where], shut[where] and "door" or "moving" end }
local Jogger = SC.OddballJogger
local function tick(ms, zombies)
    clock = clock + ms local threats = {} for _, z in ipairs(zombies or {}) do threats[#threats + 1] = { actor = z } end
    local intent = Jogger.intentFor(denny, player, { threats = threats }, group)
    local ok, reason = Jogger.update(denny, player, nil, intent, group) return intent.mode, reason, ok
end
local function heard(beat) local n = 0 for _, b in ipairs(denny.heard) do if b == beat then n = n + 1 end end return n end

-- Very fit from the start, and only given once.
local given, broken = 0, true
SC.Persistence = { applySkills = function(_, skills)
    if broken then return false, "not now" end
    given = given + 1 check(#skills == 2 and skills[1].level == 10 and skills[2].level == 10, "the best there is") return true end }
check(not Jogger.onSpawn(group, denny) and group.oddball.fit == nil, "a failure is tried again") broken = false
check(Jogger.onSpawn(group, denny) and Jogger.onSpawn(group, denny) and given == 1, "once")

-- Meeting him.
Jogger.pulse(group, player, clock) Jogger.pulse(group, player, clock + 100)
check(group.met == 1 and heard("greet") == 1, "he says hello once")
Jogger.pulse(group, player, clock + 7000) Jogger.pulse(group, player, clock + 9000) check(heard("thirsty") == 1, "and asks for water once")
check(Jogger.canRecruit(group) == false and Jogger.avoidsZombieCombat() == true, "he joins no stranger and never fights")

-- Laps: runs, never sprints, and stops to talk.
check(select(2, tick(1000)) == "jogger_talks", "he stays to talk")
player.x = 40 tick(1000) tick(7000) tick(1000) check(asked and asked.mode == "run" and not asked.sprint and asked.engine, "a lap is a run, on the game's own route")
asked = nil

-- Somebody comes up to him in the middle of a lap.
local stopped = 0
SC.Navigation.cancel = function() stopped = stopped + 1 end SC.GameplayUtil.stop = function() stopped = stopped + 1 end
player.x = 4.5 check(select(2, tick(500)) == "jogger_talks" and stopped == 2, "he stops") tick(500)
check(stopped == 2, "once")
player.x = 7.5 check(select(2, tick(4000)) == "jogger_talks", "a step back is not a goodbye")
player.x = 40 check(select(2, tick(500)) ~= "jogger_talks", "and runs on when they leave") asked = nil

-- A zombie far away is nothing. One at 12 metres is enough.
local zombie = { x = -19.5, y = 0.5, z = 0 }
check(tick(1000, { zombie }) == "jogger_lap", "far away is far away")
zombie.x = -11.5 check(tick(1000, { zombie }) == "jogger_flee" and asked.sprint == true and asked.engine and heard("flee") == 1, "he sprints early")
check(asked.where:getRoom() == HOUSE, "into the house, out of sight")
local spot = asked.where
tick(500, { zombie }) check(asked.where == spot and heard("flee") == 1, "and sticks to it")
denny.x, denny.y = spot.x, spot.y zombie.x = spot.x - 10 zombie.y = spot.y
check(select(2, tick(500, { zombie })) == "jogger_hidden" and heard("hide") == 1, "he hides") tick(500, { zombie }) check(heard("hide") == 1, "quietly")
zombie.x = spot.x - 2 tick(2000, { zombie }) check(asked.where ~= spot and asked.sprint, "found: off again, somewhere else")

-- A shut door: another spot, not the same one for ever.
local second = asked.where shut[second] = true tick(500, { zombie }) tick(2000, { zombie }) tick(2000, { zombie })
check(asked.where ~= second, "a spot he can't reach is given up")
local third = asked.where denny.x, denny.y = third.x, third.y

-- A way that looks open but leads nowhere: two seconds, then another one,
-- and no other square of that room.
denny.x, denny.y = 0.5, 0.5 zombie.x, zombie.y = -9.5, 0.5
tick(40000) tick(40000) tick(500, { zombie }) local trap = asked.where check(trap:getRoom() == HOUSE, "the house looks best again")
tick(1000, { zombie }) check(asked.where == trap, "a second is patience") tick(1000, { zombie })
check(asked.where ~= trap and asked.where:getRoom() ~= HOUSE, "no way in: out of here, and not that room again")
denny.x, denny.y = third.x, third.y

-- The house is behind a zombie: then not the house.
tick(40000) tick(40000) denny.x, denny.y, zombie.x, zombie.y = 0.5, 0.5, 4.5, 0.5
tick(500, { zombie }) check(asked.where:getRoom() ~= HOUSE and asked.where.x < 4, "never past one of them")
denny.x, denny.y = third.x, third.y tick(40000) tick(40000) zombie.x, zombie.y = third.x - 9, third.y

-- Waits for quiet.
tick(500, { zombie }) tick(500, { zombie }) third = asked.where denny.x, denny.y = third.x, third.y
local outs = heard("out") check(tick(500) == "jogger_hide", "gone, but he stays") tick(20000) check(heard("out") == outs, "twenty seconds is not enough")
zombie.x, zombie.y = third.x - 9, third.y tick(1000, { zombie }) tick(1000) tick(20000) check(heard("out") == outs, "a new one starts the count again")
tick(15000) check(heard("out") == outs + 1 and tick(500) == "jogger_lap", "then he comes out and runs on")

-- News: what he saw, in metres.
player.x, player.y = denny.x, denny.y + 2
group.oddball.sawX, group.oddball.sawY, group.oddball.sawCount = player.x + 52, player.y, 7
check(Jogger.action(group, "ask_news", player) and denny.last == "A whole crowd, about 50 metres east of here. I didn't wave.", "true news")
group.oddball.sawX = nil Jogger.action(group, "ask_news", player) check(heard("nothing") == 1, "nothing seen, nothing told")

-- Water.
for _, kind in ipairs({ "Base.Whistle", "Base.GranolaBar", "Base.GranolaBar" }) do put(denny, kind) end
local function offered(id) for _, o in ipairs(Jogger.menuOptions(group, player)) do if o.id == id then return o end end end
check(offered("give_water").enabled == false and not Jogger.action(group, "give_water", player), "no bottle, no gift")
put(player, "Base.WaterBottle") check(offered("give_water").enabled and Jogger.action(group, "give_water", player), "a bottle")
check(count(player, "Base.WaterBottle") == 0 and count(denny, "Base.WaterBottle") == 1 and count(player, "Base.Whistle") == 1 and count(denny, "Base.Whistle") == 0, "moved once, whistle back")
check(not offered("ask_home") and not Jogger.action(group, "ask_home", player), "home is not for strangers")
put(player, "Base.WaterBottle") Jogger.action(group, "give_water", player) check(count(player, "Base.GranolaBar") == 1, "a bar for the second")
put(player, "Base.WaterBottle") check(not offered("give_water") and not Jogger.action(group, "give_water", player) and count(player, "Base.WaterBottle") == 1, "two are enough")
check(offered("ask_home") and Jogger.action(group, "ask_home", player) and heard("home") == 1 and not offered("ask_home"), "he tells it once")

-- Two bottles make a friend: he can be asked along, on a trial first.
local joining = { status = "available" }
local calls = {}
SC.FactionRecruitment = { summary = function() return joining end,
    ask = function() calls[#calls + 1] = "ask" joining.status = "candidate" return true end,
    startTrial = function() calls[#calls + 1] = "trial" joining.status = "trial" return true, "trial_started" end,
    decide = function(_, _, forced) calls[#calls + 1] = "decide:" .. tostring(forced) joining.status = "returned" return true end }
group.oddball.water = 1
check(not offered("recruit") and not Jogger.canRecruit(group) and not Jogger.action(group, "recruit", player) and #calls == 0, "one bottle is not enough")
group.oddball.water = 2
check(offered("recruit").enabled and Jogger.canRecruit(group) == true and Jogger.action(group, "recruit", player), "two are")
check(table.concat(calls, ",") == "ask,trial" and not offered("recruit") and offered("recruitment_decide").enabled == false, "a trial first, the answer later")
joining.canDecide = true check(offered("recruitment_decide").enabled and Jogger.action(group, "recruitment_decide", player) and calls[3] == "decide:nil", "then his own answer")

-- Hurt him: he never hits back. He is off, and for a day nobody gets near him.
tick(40000) tick(40000) denny.x, denny.y, player.x, player.y = 0.5, 0.5, -3.5, 0.5
joining.status = "trial" group.oddball.sawX, group.oddball.sawCount = 77, 3
local dropped SC.Medical = { cancel = function(actor, reason) dropped = actor == denny and reason end }
check(Jogger.action(group, "hurt", player) == true and dropped == "player_hit" and group.standing ~= "Hostile" and heard("hurt") == 1, "no war")
check(calls[#calls] == "decide:return", "a trial run ends there and then")
check(#Jogger.menuOptions(group, player) == 0 and select(2, Jogger.action(group, "ask_news", player)) == "jogger_scared"
    and select(2, Jogger.canRecruit(group)) == "jogger_scared", "nothing to talk about")
asked = nil local flees = heard("flee")
check(tick(1000) == "jogger_flee" and asked.sprint and asked.where.x > 0 and heard("away") == 1 and heard("flee") == flees, "he sprints away from the player")
check(group.oddball.sawX == 77 and group.oddball.sawCount == 3, "the player is not a zombie he tells about")
tick(500, { { x = -6.5, y = 0.5, z = 0 } }) check(group.oddball.sawX == -7 and group.oddball.sawCount == 1, "a real one is, and only that one")
BLIND, player.x = true, -9.5 check(tick(500) == "jogger_hide", "he can't run from what he can't see")
player.x = -4.5 check(tick(500) == "jogger_flee", "but he hears them close by") BLIND = false
group.standing = "Hostile" hours = hours + 25 check(tick(500) == "jogger_flee", "hostile or not, he only runs") group.standing = "Wary"
check(tick(500) ~= "jogger_flee" and #Jogger.menuOptions(group, player) > 0 and Jogger.canRecruit(group) == true, "a day later he has calmed down")

-- Far from his old street he starts new laps where he is.
tick(40000) tick(40000) denny.x = 300.5 player.x = 0 tick(1000) check(group.oddball.homeX == 300, "new laps, not a run home across the map")
denny.x = denny.x + 20 tick(1000) check(group.oddball.homeX == 300, "the same street stays the same street")
player.x, player.y = denny.x, denny.y
player.x = player.x + 30 check(#Jogger.menuOptions(group, player) == 0 and not Jogger.action(group, "ask_news", player), "not from far away")
for key, value in pairs(group.oddball) do local kind = type(value) if key == "lines" then for _, n in pairs(value) do check(type(n) == "number", "saved counters") end
    else check(kind == "string" or kind == "number" or kind == "boolean", "only plain values are saved: " .. key) end end
print("JOGGER_PASS checks=" .. checks)
