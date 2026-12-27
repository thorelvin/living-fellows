-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, SCExampleTest
local Host, Escort, Places, Scenes = SC.ApiHost, SC.PeopleEscort, SC.Places, SC.AddonScenes
local player = F.player
local NORA, LISTEN, TALK = "sc-example", "Hear Nora out", "Talk about the turnoff"
local WALK = "I'll walk back with you."
local JOIN, PART = "Stay with me. We can look together.", "I'll leave you here to look for him."
local LAST_LINE = "He isn't here. He might've gone on ahead."
local hour, nora = 100, F.person(NORA, false)
local held = LFTestSceneHold()
local other = F.person("sc-other", true)
player.z = 0
nora.key, nora.actor.square = "nora", {}
nora.actor.z = 0
function getGameTime() return { getWorldAgeHours = function() return hour end } end

local function atTurnoff()
    player.x, player.y = 7.5, 8.5
end

local function away()
    player.x, player.y = 17.5, 8.5
end

local refusals, requests, starts, leaves = 0, 0, 0, 0
local spawnStatus, spawnReason = "pending", nil
SC.People.spawn = function(request, _, fromAddon)
    assert(request.owner == F.owner and request.key == "nora" and request.how == "walk_in"
        and request.recruited == false and request.stayGameHours == 24 and fromAddon,
        "reserve one named walk-in with a bounded stay")
    assert(request.at.x == 7 and request.at.y == 8 and request.at.z == 0, "pin the initial ground square")
    requests = requests + 1
    if refusals > 0 then
        refusals = refusals - 1
        return nil, "square_unsafe"
    end
    F.requests[requests] = request
    return requests
end
SC.People.spawnStatus = function(handle, owner)
    assert(owner == F.owner and F.requests[handle], "read the correct saved spawn")
    return spawnStatus, spawnReason
end

local copyIdCheck = SC.Registry.isValidId
SC.Registry.isValidId = copyIdCheck or function(id) return F.records[id] ~= nil end
Host.views.readCompanion = function(id, public14)
    if nora.recruited and not Escort.isEscorted(nora) then return Host.views.readPerson(id, public14) end
end
SC.PeopleStrangers.leave = function(owner, id)
    assert(owner == F.owner and id == NORA and not nora.recruited and not SC.AddonDialogue.current(),
        "leave the right stranger after the conversation closes")
    leaves = leaves + 1
    nora.personLeaving = true
    return true
end
local memory
local errands = {}
SC.Commands = {
    peekExisting = function(actor) return errands[actor] end,
    beginEscort = function(actor, viewer)
        assert(actor == nora.actor and viewer == player and not SC.AddonDialogue.current(),
            "start the escort after Talk releases Nora")
        starts = starts + 1
        nora.recruited = true
        return true
    end,
    endEscort = function(actor)
        assert(actor == nora.actor and nora.recruited)
        nora.recruited = false
        return true
    end,
    rememberStory = function(actor, record, owner, line)
        assert(actor == nora.actor and record == nora and owner == F.owner and nora.recruited,
            "remember the walk only after ordinary recruitment")
        assert(not memory, "the memory is written once")
        memory = line
        return true
    end,
}
SC.Factions = { describeLocation = function(point)
    assert(point.x == 7 and point.y == 8, "describe the saved rendezvous")
    return { distance = 1, direction = "N", nearestStreet = { name = "Mill Road" } }
end }

local lines, thoughts, danger = {}, {}, false
SC.Dialogue = {
    lastDisplayUntil = function() return 0 end,
    emitResolved = function(actor, _, text)
        assert(actor == nora.actor)
        lines[#lines + 1] = text
        return true
    end,
}
SC.Senses = { cached = function() return danger and { immediateCount = 1 } end }
SC.Banter = { spendBudget = function() end, releaseExchangeFor = function() end }
HaloTextHelper = { addText = function(actor, text)
    assert(actor == player)
    thoughts[#thoughts + 1] = text
end }

-- The API modules publish outcomes, but this story must progress even if the
-- queued event never reaches an add-on. Leave game.ready on the real bus.
local missed = { scene = 0, place = 0, escort = 0 }
SC.Lifecycle.publishSceneFinished = function() missed.scene = missed.scene + 1 end
SC.Lifecycle.publishPlaceEntered = function() missed.place = missed.place + 1 end
SC.Lifecycle.publishEscortFinished = function() missed.escort = missed.escort + 1 end

local task
local function checkStory()
    SC_TEST_CLOCK = SC_TEST_CLOCK + 2500
    task(SC_TEST_CLOCK, 3)
    for _, record in ipairs(Host.ordered()) do
        assert(not record.errors.tasks and not record.errors.places and not record.errors.people,
            "no guarded callback failed")
    end
end

local function data()
    return F.save().addons[F.owner].data
end

local function stage(expected)
    local actual = data().stage
    assert(actual == expected, "expected story stage " .. expected .. ", got " .. tostring(actual))
end

local function reload(store)
    store = store or F.save()
    Scenes.reset()
    SC.AddonPlayer.reset()
    Places.reset()
    Escort.reset()
    F.restore(nil)
    F.restore(store)
    F.ready()
end

local function notebook(state, visited, arrived, decided)
    local entry = assert(F.quest("turnoff"), "Notebook entry exists")
    assert(entry.state == state and entry.at.x == 7 and entry.at.y == 8
        and entry.place == "on Mill Road", "Notebook state and original pin")
    assert(entry.steps[1].done == visited and entry.steps[2].done == arrived
        and entry.steps[3].done == decided, "Notebook steps reflect saved progress")
    return entry
end

local function listen()
    assert(F.menu(nora, LISTEN), "show the scene interaction when Nora can resume")()
end

local function talk(choice)
    assert(F.menu(nora, TALK), "show the story conversation")()
    assert(F.pick(choice), "choose " .. choice)
end

local function scenePulse(elapsed)
    SC_TEST_CLOCK = SC_TEST_CLOCK + elapsed
    Scenes.pulse()
end

F.boot()
Host.tasks.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(name, interval, _, fn, options)
        assert(name == "addon." .. F.owner .. ".check_turnoff" and interval == 2500
            and options.lane == "background", "one slow story task")
        task = fn
        return true
    end,
}, { preciseNowMs = function() return 0 end, startSystemMinuteRates = function() end })

F.noPlayer = true
reload()
stage("waiting")
assert(requests == 0 and not F.quest("turnoff"))
local waiting = F.save()
F.noPlayer, refusals = false, 1
checkStory()
reload()
checkStory()
assert(requests == 1, "a refused arrival has a saved backoff")
hour = 100.5
checkStory()
stage("approaching")
reload()
assert(requests == 2, "pending arrival is not reissued on reload")
spawnStatus, spawnReason = "failed", "square_unsafe"
checkStory()
stage("waiting")
hour = 101
reload()
assert(requests == 3, "known failed arrival retries without its event")
F.id, F.missingSnapshot, spawnStatus = NORA, true, "pending"
checkStory()
stage("approaching")
spawnStatus, spawnReason = "failed", "spawn_not_found"
reload()
assert(requests == 3 and data().stage == "approaching", "an unknown receipt never duplicates Nora")
F.missingSnapshot, spawnStatus = false, "spawned"
away()
checkStory()
reload()
stage("introduction")
local guard = assert(F.recruitment(nora))
assert(type(F.requests[3].canRecruit) == "function", "spawn carries the recruitment guard")
assert(not guard(NORA) and not F.requests[3].canRecruit(NORA), "recruitment starts locked")
assert(not F.menu(other, LISTEN) and not F.menu(other, TALK), "no story with another companion")

-- On a walk of the player's, Nora can't be held for the scene. It waits, and plays later.
errands[nora.actor] = { order = "move_to" }
listen()
scenePulse(0)
assert(#lines == 0 and not Scenes.isRunning(), "no scene while Nora is on an errand")
errands[nora.actor] = nil
listen()
scenePulse(0)
assert(#lines == 1 and Scenes.isRunning(), "the authored scene plays its first beat")
assert(held[nora.actor], "Nora stops to talk")
danger = true
scenePulse(9000)
checkStory()
assert(missed.scene == 1 and data().nextBeat == 2 and not F.quest("turnoff"),
    "interruption without event checkpoints the next beat")
danger = false
listen()
scenePulse(0)
checkStory()
assert(#lines == 1 and #thoughts == 1 and data().nextBeat == 3,
    "retry resumes at the thought without repeating speech")
reload()
listen()
scenePulse(0)
checkStory()
assert(#lines == 2 and #thoughts == 1 and data().nextBeat == 4 and Scenes.isRunning(),
    "reload during the scene resumes at the final line")
reload()
stage("invitation")
assert(not F.menu(nora, LISTEN), "a save during the last beat's hold completes the introduction")
notebook("open", false, false, false)
assert(Places.watchCount() == 1, "reload rebuilds the entry watch")

talk("Give me a minute.")
assert(not guard(NORA) and Escort.activeCount() == 0, "postponing changes neither recruitment nor escort")
local invitation = F.save()
talk(WALK)
assert(starts == 0, "judgment and movement wait until Talk has closed")
reload()
stage("escorting")
local active = assert(Escort.savedData(nora))
local inTransit = F.save()
-- The saved add-on data can arrive at game.ready before the actor restore
-- pulse has a body to bind. A missing handle in that gap is provisional.
F.missingSnapshot = true
reload(inTransit)
assert(data().stage == "escorting" and data().escort == active.handle,
    "actor reload lag must keep the saved escort handle")
checkStory()
assert(data().escort == active.handle, "wait for Nora's actor before discarding a missing escort")
F.missingSnapshot = false
assert(Escort.bindRestored(nora, assert(Escort.copySaved(active, F.owner, nora.key))))
checkStory()
assert(starts == 1 and data().escort == active.handle and Escort.activeCount() == 1,
    "the saved active escort resumes without a second transition")

atTurnoff()
Places.pulse()
Escort.pulse()
checkStory()
notebook("open", true, false, false)
assert(missed.place == 1 and Places.watchCount() == 0, "the watch callback works without its event and is released")
stage("escorting")
nora.actor.x, nora.actor.y = 8.5, 8.5
Escort.pulse()
assert(missed.escort == 1, "the resumed escort finished without a callback or an event")
checkStory()
stage("deciding")
assert(lines[3] == LAST_LINE, "say the arrival line once")
notebook("open", true, true, false)
local decision = F.save()
reload()
assert(#lines == 3 and not guard(NORA), "arrival is not repeated and recruitment still awaits the choice")

talk(JOIN)
assert(SC.AddonDialogue.current().node == "join" and F.pick("All right."))
reload()
stage("joining")
assert(guard(NORA) and F.requests[3].canRecruit(NORA) and not guard(other.id) and not memory,
    "choice unlocks only Nora's ordinary recruitment")
nora.recruited = true
checkStory()
stage("together")
assert(memory == "You walked back to the turnoff with me when I needed to look.", "joined companion gets the story memory")
notebook("done", true, true, true)
reload()
assert(not F.menu(nora, TALK), "completed recruitment cannot replay")

nora.recruited = false
reload(decision)
talk(PART)
assert(leaves == 0, "parting choice persists before departure starts")
reload()
stage("leaving")
assert(leaves == 1 and nora.personLeaving and not guard(NORA), "parting leaves the stranger free to depart")
notebook("open", true, true, false)
reload()
assert(leaves == 1, "departure is not requested again on reload")
F.id, F.fate = nil, "left"
checkStory()
stage("apart")
notebook("done", true, true, true)
reload()
assert(leaves == 1, "the parting ending is final after the saved departure")
F.id, F.fate = NORA, nil

-- If the watch first sees a player already inside, the actual escort's
-- arrival still fills both steps. A finishing callback closes the small
-- save window between arrival and the add-on's next task.
atTurnoff()
nora.personLeaving = nil
reload(invitation)
talk(WALK)
checkStory()
Escort.pulse()
assert(data().stage == "deciding" and missed.place == 1, "fresh escort is recorded before the next task")
reload()
notebook("open", true, true, false)
assert(#lines == 4 and missed.escort == 2, "arrival counts even without a watch entry or event")

away()
nora.actor.x = 17.5
reload(invitation)
talk(WALK)
checkStory()
local forgottenEscort = F.save()
nora.recruited = false
reload(forgottenEscort)
stage("invitation")
assert(F.menu(nora, TALK), "a lost session ending allows the player to offer the walk again")

F.id, F.fate = nil, "died"
F.records[NORA] = nil
checkStory()
stage("lost")
notebook("failed", false, false, false)
reload()
assert(requests == 3, "death without its event cannot respawn Nora")
F.records[NORA], F.id, F.fate = nora, NORA, nil
reload(invitation)
talk(WALK)
checkStory()
hour = 125
checkStory()
stage("lost")
notebook("failed", false, false, false)
assert(leaves == 2 and Escort.activeCount() == 0 and Places.watchCount() == 0,
    "ignoring the story stops the escort, drops the watch and lets Nora go")
reload()
assert(leaves == 2 and requests == 3 and not F.menu(nora, TALK), "expiry persists without another spawn or departure")
F.id, F.fate, refusals, hour = nil, nil, 4, 101
atTurnoff()
reload(waiting)
for _ = 1, 4 do
    hour = hour + 0.5
    checkStory()
end
stage("lost")
reload()
assert(requests == 7 and not F.quest("turnoff"), "four refused arrivals end quietly with no Notebook entry")
for _ in pairs(held) do error("Nora is free again after every scene") end
SC_TEST_REPORT = "API_EXAMPLE_TURNOFF_PASS"
