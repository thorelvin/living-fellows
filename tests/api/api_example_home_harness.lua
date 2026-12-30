-- SPDX-License-Identifier: MIT
-- The same public add-on runs through each controlled sequence.
local f, checks = HomeTest, 0
local s, p = f.story, f.player
local function verify(condition, label)
    assert(condition, "home story: " .. label)
    checks = checks + 1
end
local function set(point, x, y, z)
    point.x, point.y, point.z = x, y, z
end
local function world()
    local keys = {}
    for k in pairs(s) do keys[#keys+1] = k end
    for _, k in ipairs(keys) do s[k] = nil end
    s.started, s.attempts = false, 0
    f.book, f.clock = {}, 100
    f.kate = { id="n1", recruited=true, injury={ mobility="down" }, care={ part="LowerLeg_R", fractured=true } }
    f.help = { state = "down", canCarry = true, canAssist = false }
    set(p, 10748, 9414, 1)
    set(f.kate, 10748, 9413, 1)
    f.bobby, f.fate, f.left, f.oven, f.fire, f.visible, f.unknown = nil, nil, nil, nil, false, false, false
    f.stopped, f.ended, f.interrupted, f.noTimer = nil, nil, false, false
    f.spawnState, f.spawnReason, f.result, f.reason = "pending", nil, "pending", nil
    f.zone = { known = true, inside = true, outsideHours = 0, totalOutsideHours = 0 }
    f.doors = { west = {loaded=true, present=true, open=false, locked=true},
        south = {loaded=true, present=true, open=false, locked=true} }
    f.greetings, f.silence = 0, nil
    f.starts, f.tracked, f.carries, f.assists, f.requests = 0, 0, 0, 0, 0
    f.warnings, f.demands, f.leaves, f.memories, f.writes, f.finishes = 0, 0, 0, 0, 0, 0
    f.status, f.answer = "waiting", nil
    f.events["game.ready"]()
end
local function joined()
    f.status, f.answer = "chosen", "home"
    f.def.run({name = "home"})
    f.events["scenario.started"]({name="home", people={{key="kate",id="n1",outcome="spawned"}}})
    f.tick()
end
local function advance(hours)
    f.clock = f.clock + hours
    f.tick()
end
local function restore()
    f.events["game.ready"]()
    f.tick()
end
local function knock()
    set(p, 10745, 9413, 0)
    f.clock = 100.5
    f.events["timer.finished"]({name="visitor",hoursLate=0})
    f.tick()
    verify(f.requests == 1 and f.demands == 0, "first request")
    restore()
    verify(f.requests == 1 and f.demands == 0, "pending restore")
    f.bobby = { id="b1", recruited=false, x=10743,y=9413,z=0 }
    f.tick()
end
local function encounter()
    world()
    joined()
    knock()
    f.visible = true
    advance(0.03)
    verify(f.warnings == 0 and f.demands == 0, "closed entrance")
    f.doors.west = {loaded=true,present=true,open=true,barricaded=false,passageBlocked=true}
    advance(0.02)
    verify(f.demands == 0 and f.warnings == 0, "open but blocked")
    f.doors.west.passageBlocked, f.visible = false, false
    advance(0.02)
    verify(f.demands == 0 and f.warnings == 0, "no sight")
    f.visible = true
    f.tick()
    verify(f.warnings == 1 and f.demands == 0, "warning before demand")
    advance(0.04)
    verify(f.warnings == 1 and f.demands == 1, "one demand after warning")
    restore()
    advance(0.08)
    verify(f.warnings == 1 and f.demands == 1 and not s.outcome, "restore pending")
end

world()
local radio = f.device("IsoRadio", true)
local tv = f.device("IsoRadio", true, true)
local lamp = f.device("IsoLightSwitch", true)
local off = f.device("IsoRadio", false)
f.bedside = { lamp, tv, off, radio }
f.tick()
verify(not s.started and f.tracked == 0 and f.starts == 0 and f.writes == 0, "waiting")
f.status = "none"
restore()
advance(40)
verify(f.tracked == 0 and f.requests == 0 and not f.actions.bedside.available("n1"), "ordinary play")
f.status, f.answer = "chosen", "other:home"
restore()
verify(not s.started and f.writes == 0 and f.greetings == 0, "foreign home")
verify(radio.power and radio.writes == 0, "radio before admission")
world()
joined()
verify(radio.power == false and radio.writes == 1, "quiet opening")
verify(tv.writes == 0 and lamp.writes == 0 and off.writes == 0, "other devices unchanged")
radio:setIsTurnedOn(true)
restore()
f.def.run({name="home"})
verify(radio.power and radio.writes == 2, "player can turn radio back on")
world()
f.otherRoom = "hall"
joined()
verify(radio.power and radio.writes == 2, "radio outside bedroom")
f.otherRoom, f.bedside = nil, {}
world()
joined()
verify(s.started and s.timer and f.starts == 1, "empty nightstand")
f.bedside = nil
world()
joined()
verify(f.def.site.room == "bedroom" and f.def.people[1].fracture == "right", "site and injury")
local partner, look = f.def.people[1], f.def.outfit
verify(partner.key == "kate" and partner.identity.forename == "Kate"
    and partner.identity.surname == "Smith" and partner.identity.gender == "female", "Kate Smith")
verify(string.find(f.def.description, "You play Bob Smith", 1, true)
    and string.find(f.def.description, "Your wife Kate Smith", 1, true)
    and string.find(look.player, "Bald Spot", 1, true), "Bob and Kate")
verify(partner.relationship == "family", "married at story start")
verify(partner.bed and partner.bed.x == 10746 and partner.bed.y == 9412 and partner.bed.z == 1, "upstairs mattress")
local hair = partner.appearance.hairColor
verify(partner.appearance.hair == "CentrePartingLong" and hair[1] == 212/255
    and hair[2] == 171/255 and hair[3] == 69/255, "blonde hair")
verify(string.find(look.partner, "Kate Smith", 1, true)
    and table.concat(partner.appearance.clothes, "/") ==
        "Base.Shirt_FormalWhite_ShortSleeve/Base.Trousers_NavyBlue/Base.Shoes_Black", "Kate outfit")
verify(string.find(look.player, "Bob Smith", 1, true)
    and table.concat(look.clothes, "/") ==
        "Base.Shirt_Denim/Base.Trousers_Black/Base.Shoes_Black", "Bob outfit")
verify(s.kate == "n1" and f.starts == 1 and f.tracked == 1 and f.writes == 1, "first appearance")
f.def.run({name="home"})
restore()
verify(f.starts == 1 and f.tracked == 2 and f.requests == 0, "reload rebinds, never restarts")
verify(not f.actions.bedside.available("other") and f.actions.bedside.available("n1"), "identity")
verify(f.memories == 0 and not s.signal, "nothing agreed")
local agree = f.dialogue.nodes.signal.choices[1]
verify(not agree.run("other") and not s.signal, "stale dialogue")
verify(agree.run("n1") and s.signal, "two taps")
f.tick()
restore()
verify(f.memories == 1 and not f.dialogue.nodes.bedside.choices[1].available("n1"), "remember only once")
local offer
local function menu()
    offer = nil
    f.menu(0, {addOption=function(self, label, target, cb)
        assert(label == "Tap twice for Kate")
        offer = cb
    end}, {}, false)
    return offer
end
verify(not menu(), "no signal upstairs")
set(p, 10743, 9413, 0)
f.zone = {known=true, inside=false, outsideHours=0.1, totalOutsideHours=0.1}
f.tick()
local chosen = menu()
verify(type(chosen) == "function", "door signal")
set(p, 10740, 9413, 0)
chosen()
verify(not s.tapped, "walked away before click")
set(p, 10743, 9413, 0)
f.unknown = true
verify(not menu(), "no sound from an unloaded room")
f.unknown = false
f.help = {state="carry"}
verify(not menu(), "linked pair cannot signal across the door")
f.help = {state="down", canCarry=true, canAssist=false}
chosen()
verify(s.tapped and s.recognized and not menu(), "one signal")
set(p, 10748, 9414, 1)
f.zone = {known=true, inside=true, outsideHours=0, totalOutsideHours=0.1, lastOutsideHours=0.1}
f.tick()
f.actions.bedside.run("n1")
verify(not s.tapped and not s.recognized and string.find(f.lines.greeting,"coffee"), "recognized once")
local assist = f.actions.leave_together
verify(f.carries == 0 and f.assists == 0, "no forced travel")
assist.run("n1")
verify(f.carries == 1 and f.assists == 0, "carry offered")
f.kate.care.lastAttempt = {state = "cancelled"}
f.tick()
verify(not s.splint, "interrupted treatment")
f.kate.care.lastSplint, f.kate.care.splinted = {state="completed"}, true
f.help, f.kate.injury.mobility = {state="assisted",canAssist=true,canCarry=true}, "assisted"
f.tick()
assist.run("n1")
verify(s.splint and f.carries == 1 and f.assists == 1, "assisted offer")
f.kate.care.lastMeal = {hungerRelief=0}
f.tick()
verify(not s.ate, "handover is not a meal")
f.kate.care.lastMeal = {hungerRelief=0.02}
f.tick()
verify(s.ate, "real hunger relief")

-- Both sides of an exact clock boundary, plus a save during the second trip.
local function away(minutes, total)
    set(p, 10741, 9413, 0)
    f.zone = { known=true, inside=false, outsideHours=minutes/60, totalOutsideHours=total/60 }
    f.tick()
end
local function home(minutes, total)
    set(p, 10748, 9414, 1)
    f.zone = { known=true, inside=true, outsideHours=0, lastOutsideHours=minutes/60, totalOutsideHours=total/60 }
    f.tick()
end
world()
joined()
away(12, 12)
home(12, 12)
verify(not s.returnLine and not s.totalReached, "quick return stays quiet")
away(18, 30)
verify(s.totalReached and not s.longTrip, "twelve plus eighteen")
restore()
home(18, 30)
verify(s.returnLine == "many", "cumulative return")
f.interrupted = true
f.actions.bedside.run("n1")
verify(s.returnLine == "many" and not s.totalTold, "interrupted talk")
f.interrupted = false
f.actions.bedside.run("n1")
verify(s.returnLine == nil and s.totalTold, "hear return once")
away(30, 60)
verify(s.longTrip, "half-hour trip")
home(30, 60)
verify(s.returnLine == "long" and not s.longTrip, "return at deadline")
f.actions.bedside.run("n1")
away(2, 62)
f.zone.known = false
f.tick()
home(31, 93)
verify(not s.returnLine, "gap cannot prove absence")

world()
joined()
f.help = {state="carry"}
away(1, 1)
verify(not s.alone and not s.rescued, "rescuer ahead")
set(f.kate, 10742, 9413, 0)
f.leave({id="someone-else"})
away(2, 2)
verify(not s.rescued and not s.crossed, "other crossing")
f.leave({id="n1"})
f.tick()
verify(not s.rescued, "still linked")
f.help, f.unknown = {state="down"}, true
f.tick()
verify(not s.rescued, "unloaded landing")
f.unknown = false
f.tick()
verify(s.rescued and s.outcome == "together" and f.finishes == 1, "set down on level ground")
restore()
advance(2)
verify(f.requests == 0 and f.finishes == 1 and not s.alone, "no new visitor after rescue")
world()
joined()
set(p, 10746, 9410, 0)
f.oven = {loaded=true,present=true,active=true,powered=false,foods={}}
f.tick()
verify(s.kitchen == nil, "no power")
f.oven.powered = true
f.tick()
verify(s.kitchen == "hot", "hot is not fire")
f.oven.active = false
f.tick()
verify(s.kitchen == "off", "early shutoff")
f.oven.foods[1] = {burnt=true}
f.tick()
verify(s.kitchen == "burnt", "burnt food")
f.fire = true
f.tick()
verify(s.kitchen == "fire", "fire observed")

world()
joined()
knock()
advance(0.25)
verify(s.outcome == "held" and f.demands == 0 and f.leaves == 1, "closed doors")
restore()
verify(f.leaves == 1 and f.finishes == 1 and f.stopped and f.ended, "stop once")
for _, result in ipairs({"paid", "refused", "fought", "fled", "interrupted"}) do
    encounter()
    f.result = result
    if result == "interrupted" then f.reason = "addon_missing" end
    restore()
    verify(s.bobby == "b1", "Bobby stays the same visitor on reload")
    if result == "interrupted" then
        verify(f.book.home.text == "The demand is over. I need to look around.", "no claim that Bobby left")
    end
    verify(s.outcome == result and s.reason == f.reason and f.finishes == 1, "outcome " .. result)
    restore()
    advance(5)
    verify(f.demands == 1 and f.requests == 1 and f.finishes == 1 and f.leaves == 0, "settled " .. result)
end
world()
joined()
f.kate, f.fate = nil, "died"
f.tick()
restore()
verify(s.loss == "died" and f.book.home.state == "failed" and f.finishes == 1, "loss never respawns")
world()
f.noTimer = true
joined()
set(p, 10745, 9413, 0)
advance(0.499)
verify(f.requests == 0, "too early")
advance(0.002)
verify(f.requests == 1, "timer fallback")
f.spawnState, f.spawnReason = "failed", "square_unsafe"
for i = 1, 12 do advance(0.12) end
verify(f.requests == 3 and s.outcome == "passed" and f.demands == 0, "bounded retries")
world()
f.status, f.answer = "chosen", "home"
f.def.run({name="home"})
local function arrival(id)
    f.events["scenario.started"]({name="home", people={{key="kate",id=id,outcome="spawned"}}})
end
arrival("unrelated")
verify(not s.kate and f.greetings == 0, "reject stale greeting")
arrival("n1")
verify(f.greetings == 1 and s.greeted, "greet before first task")
restore()
arrival("n1")
verify(f.greetings == 1, "no replay on cold load or late arrival")
world()
f.silence = "speech_cooldown"
joined()
for index=1,8 do advance(0.001) end
verify(f.greetings == 10 and not s.greeted, "retain opening during speech")
f.silence = nil
restore()
verify(f.greetings == 11 and s.greeted, "greet after speech")
restore()
verify(f.greetings == 11, "one successful greeting")
for _, reason in ipairs({"speech_cooldown", "busy"}) do
    world()
    f.silence = reason
    joined()
    for index=1,15 do advance(0.001) end
    verify(f.greetings == (reason == "speech_cooldown" and 12 or 3), "bounded opening " .. reason)
    set(p,10745,9413,0)
    f.clock = 100.5
    f.events["timer.finished"]({name="visitor", hoursLate=0})
    f.tick()
    verify(f.requests == 1, "visitor timer independent")
end
world()
f.silence = "speech_cooldown"
joined()
f.silence = nil
set(p,10748,9413,0)
f.tick()
verify(f.greetings == 2, "no greeting from another floor")
set(p,10748,9414,1)
s.talked = true
restore()
verify(f.greetings == 2, "no greeting after conversation")
s.talked = nil
advance(0.5)
verify(f.greetings == 2, "no late greeting")
print("HOME_STORY_PASS checks=" .. checks)
