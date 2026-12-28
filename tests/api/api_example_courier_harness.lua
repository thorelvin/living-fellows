-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, SCExampleTest
local JACK, OTHER = "sc-example", "sc-other"
local label = "Ask Jack about the delivery"
local promise, bandage = "I'll help you look.", "Here's a bandage. I'll take the pen."
local walk, found = "Let's check the meeting place.", "What did you find?"
local jack, other = F.person(JACK, false), F.person(OTHER, true)

local function atMeeting(at)
    return at.x == 11 and at.y == 9 and at.z == 1
end

local delivered, savedDuringDrop = {}, nil
function getCell()
    return { getGridSquare = function(_, x, y, z)
        assert(atMeeting({ x = x, y = y, z = z }), "set the note beside Jack")
        return { AddWorldInventoryItem = function(_, item)
            delivered[#delivered + 1] = item
            savedDuringDrop = F.save()
            return item
        end }
    end }
end
function instanceItem(kind)
    assert(kind == "Base.Note")
    local data = {}
    return { getFullType = function() return kind end, getCategory = function() return "Literature" end,
        getContainer = function() return nil end, canBeWrite = function() return false end,
        getModData = function() return data end, setCustomName = function() end,
        setName = function(item, title) item.title = title end }
end
UIFont = { FromString = function(value) return value end }
function getTextManager()
    return { MeasureStringX = function(_, _, value) return #value * 10 end, getFontHeight = function() return 40 end }
end

local moves, pending, mode = 0, nil, nil
SC.ApiCompanionControl = { moveTo = function(owner, id, route, callback)
    assert(owner.id == F.owner and id == JACK and jack.recruited, "move the recruited Jack")
    local point = route.points[1]
    assert(#route.points == 1 and atMeeting(point) and point.wait == 4 and point.emote == "shrug",
        "one stop at the saved meeting place, with the wait and shrug")
    assert(type(callback) == "function", "the example must handle the move result")
    moves = moves + 1
    if mode == "refused" then return nil, "destination_invalid" end
    pending = callback
    return moves
end }

local exchanges, transfers, paid, rewardCalls = 0, 0, 0, 0
local committed, refuseExchange = {}, true
SC.ApiInventory = { exchange = function(owner, id, request)
    assert(owner.id == F.owner and id == JACK and jack.recruited, "exchange with the recruited Jack")
    assert(request.receipt == "bandage" and #request.toPerson == 1 and request.toPerson[1] == "Base.Bandage"
        and #request.toPlayer == 1 and request.toPlayer[1] == "Base.Pen", "stable receipt for one exact bandage and pen")
    exchanges = exchanges + 1
    if refuseExchange then return nil, "item_missing" end
    if not committed[request.receipt] then
        F.loose = F.loose - 1
        transfers = transfers + 1
        committed[request.receipt] = true
    end
    return request.receipt
end }
SC.CompanionAdjust = { adjust = function(id, changes, public14)
    assert(id == JACK and public14 and changes.trust == 5 and changes.bond == 3, "reward Jack by the stated amounts")
    rewardCalls = rewardCalls + 1
    if rewardCalls == 1 then return nil, "daily_limit" end
    paid = paid + 1
    return { trust = 5, bond = 3 }
end }
SC.ApiPlaces = { describe = function(owner, point)
    assert(owner.id == F.owner and atMeeting(point), "describe Jack's square, not the player's")
    return { text = "Meeting place" }
end }

local function talk()
    assert(F.menu(jack, label), "Jack's right-click row must be present")()
    local view = assert(SC.AddonDialogue.current())
    assert(view.id == JACK and view.name == "delivery" and view.phase == "open", "Jack's conversation opened")
end

local function steps(state, a, b, c)
    local entry = assert(F.quest(), "delivery is in the real Notebook")
    assert(entry.state == state and entry.title == "The delivery" and entry.giver == "Jack Wexler"
        and entry.text == "Jack Wexler was to meet his brother. Nobody showed up."
        and atMeeting(entry.at) and entry.place == "Meeting place" and #entry.steps == 3, "Notebook entry and map pin")
    for index, text in ipairs({ "Find a bandage for Jack", "Check the meeting place", "Leave a note for his brother" }) do
        assert(entry.steps[index].text == text and entry.steps[index].done == ({ a, b, c })[index],
            "Notebook step " .. index .. " in state " .. state)
    end
end

local function readyStage(expected)
    local value = F.save().addons[F.owner].data.stage
    assert(value == expected, "saved stage: expected " .. expected .. ", got " .. tostring(value))
end

SC.ApiNotes.bindHost()
F.boot()
SC.Notes.start()
F.restore(nil)
F.noPlayer = true
F.ready()
assert(#F.requests == 0, "do not spawn without a player")
F.noPlayer, F.refuseSpawn = false, true
F.ready()
assert(#F.requests == 1, "one refused spawn attempt")
readyStage("new")
F.refuseSpawn = false
F.ready()
assert(#F.requests == 2, "retry a synchronous refusal on next load")
local saved = F.save()
for _ = 1, 2 do
    F.restore(nil)
    F.restore(saved)
    F.ready()
end
assert(#F.requests == 2, "one accepted request across three loads while pending")
local function spawnEvent(request, source, outcome)
    F.emit("spawn.finished", { request = request, key = "jack", source = source, outcome = outcome, how = "walk_in",
        recruited = false, id = outcome == "spawned" and JACK or nil,
        reason = outcome == "failed" and "square_unsafe" or nil })
end
spawnEvent(1, F.owner, "failed")
spawnEvent(55, "fixture.other", "failed")
spawnEvent(2, F.owner, "spawned")
F.ready()
assert(#F.requests == 2, "unrelated or successful completions must not reset the request")
spawnEvent(2, F.owner, "failed")
assert(#F.requests == 2, "known failure waits until the next load")
F.restore(F.save())
F.ready()
assert(#F.requests == 3, "known failed request retried once")
F.id = JACK
local guard = assert(F.recruitment({ id = JACK, source = F.owner, key = "jack" }))
assert(not guard(JACK) and not F.requests[3].canRecruit(JACK), "recruitment is closed before the promise")
assert(not F.menu(other, label), "the menu belongs to Jack only")
talk()
assert(not F.choice(bandage) and not F.choice(walk) and not F.choice(found), "the opening offers no later choices")
assert(F.pick("Maybe later.") and not SC.AddonDialogue.current() and not F.quest() and not guard(JACK),
    "Maybe later leaves everything alone")
readyStage("met")

talk()
F.missingSnapshot = true
assert(not F.pick(promise) and SC.AddonDialogue.current().refused and not F.quest() and not guard(JACK),
    "cannot promise without Jack's position")
F.missingSnapshot = false
assert(F.pick(promise) and SC.AddonDialogue.current().node == "promise", "the promise opens its reply")
assert(F.pick("All right.") and not SC.AddonDialogue.current(), "the reply closes")
assert(guard(JACK) and F.requests[3].canRecruit(JACK), "the promise unlocks both recruitment paths")
steps("open", false, false, false)
local promised = F.save()

F.loose = 1
talk()
assert(not F.choice(bandage) and not F.choice(promise), "a stranger cannot take the bandage after the promise")
assert(F.pick("Maybe later."))
jack.recruited, F.missingSnapshot = true, true
talk()
assert(not F.choice(bandage), "a missing snapshot cannot take the bandage")
assert(F.pick("Maybe later."))
F.missingSnapshot, F.loose, F.bag = false, 0, 1
talk()
assert(not F.choice(bandage), "a bandage in a bag cannot be exchanged")
assert(F.pick("Maybe later."))
F.loose, F.bag = 1, 0
talk()
local revision = SC.Quests.revision()
local accepted = F.pick(bandage)
local refusal = SC.AddonDialogue.current()
assert(not accepted and refusal and refusal.refused and F.choice(bandage),
    "a refused exchange keeps the choice open")
assert(SC.Quests.revision() == revision and exchanges == 1 and transfers == 0 and rewardCalls == 0,
    "refusal leaves the Notebook and the reward alone")
readyStage("promised")
refuseExchange = false
assert(F.pick(bandage) and SC.AddonDialogue.current().node == "thanks", "exchange opens Jack's thanks")
assert(F.pick("Rest first.") and not SC.AddonDialogue.current())
assert(exchanges == 2 and transfers == 1 and F.loose == 0 and rewardCalls == 1 and paid == 0,
    "one committed exchange, with the reward still owed")
assert(not guard(JACK) and not F.requests[3].canRecruit(JACK), "recruitment closes again after the bandage")
steps("open", true, false, false)

F.loose = 1
talk()
assert(not F.choice(bandage) and rewardCalls == 2 and paid == 1, "later talk pays the owed reward without offering another swap")
mode = "refused"
assert(not F.pick(walk) and SC.AddonDialogue.current().refused and F.choice(walk), "refused walk leaves its choice open")
steps("open", true, false, false)
mode = "later"
assert(F.pick(walk) and not F.menu(jack, label), "hide the menu while Jack walks")
assert(pending, "move callback was registered")({ outcome = "interrupted", reason = "danger" })
steps("open", true, false, false)
talk()
assert(F.choice(walk) and not F.choice(found) and rewardCalls == 2, "interruption restores the walk and reward stays paid")
assert(F.pick(walk))
local previousWalk = pending
local checking = F.save()
assert(checking.addons[F.owner].data.stage == "checking")
F.restore(nil)
F.restore(checking)
F.ready()
previousWalk({ outcome = "arrived" })
assert(#delivered == 0, "no note after the stale arrival")
steps("open", true, false, false)
talk()
assert(F.choice(walk) and not F.choice(found), "reload retries the walk and ignores a stale arrival")
assert(F.pick(walk) and not F.menu(jack, label))
pending({ outcome = "arrived" })
local paper = assert(delivered[1], "Jack's arrival sets out the authored note")
assert(#delivered == 1 and paper.title == "Note for Jack" and SC.Notes.itemKey(paper) == "example.courier:brother")
assert(paper:getModData().printMedia.text == [[Jack,

I waited two days. Too many of them on the road south, so I'm going north. I'll keep to the river.

If you get this, come after me. Don't go home first.

Sam]])
steps("open", true, true, false)
talk()
assert(not F.choice(walk) and F.pick(found) and SC.AddonDialogue.current().node == "letter")
assert(F.pick("I'll write it. We'll leave it here."))
steps("done", true, true, true)
assert(not F.menu(jack, label), "completed story has no menu")
local done = F.save()

assert(exchanges == 2 and transfers == 1 and rewardCalls == 2 and moves == 4, "no repeated payment, exchange or extra route")

assert(savedDuringDrop.addons[F.owner].data.brotherNotePlaced == true)
F.restore(savedDuringDrop)
F.ready()
talk()
assert(F.pick(walk))
pending({ outcome = "arrived" })
assert(#delivered == 1, "reloading while the note is dropped must not set out a second copy")

local function fate(event, value)
    F.id, F.fate = nil, value
    local data = { source = F.owner, key = "jack", id = JACK, companion = JACK, at = 1000,
        reason = value == "left" and "departed" or "retired" }
    F.emit(event, data)
end
for _, case in ipairs({
    { "person.died", "died" }, { "person.left", "left" },
    { "companion.died", "died" }, { "companion.left", "left" },
}) do
    F.restore(promised)
    fate(case[1], case[2])
    steps("failed", false, false, false)
    readyStage("lost")
    F.ready()
    assert(#F.requests == 3, "no return after Jack's fate")
    F.restore(done)
    fate(case[1], case[2])
    steps("done", true, true, true)
    readyStage("done")
    F.restore(nil)
    fate(case[1], case[2])
    assert(not F.quest(), "no entry before the promise")
    F.ready()
    assert(#F.requests == 3, "a fate before the promise still prevents another Jack")
end
F.restore(promised)
F.ready()
steps("failed", false, false, false)
SC_TEST_REPORT = "API_EXAMPLE_COURIER_PASS"
