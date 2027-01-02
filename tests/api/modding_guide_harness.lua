-- SPDX-License-Identifier: MIT
-- Native boundaries for the guide's pasteable add-ons. The examples use the
-- stock registration, seal, facade, event delivery and save data modules.
local SC = LivingFellows
local Host, Bus, F, U = SC.ApiHost, SC.Lifecycle, SC.TestFixture, SC.GameplayUtil
local case = assert(string.match(SC_TEST_GROUP, "^modding%-guide%-(.+)$"))
local storage, logs, thoughts, speech, tasks = {}, {}, {}, {}, {}
local owner = ({
    visitor = "yourname.wade", story = "yourname.ellen", conversation = "yourname.creek", scene = "yourname.gate",
    escort = "yourname.escort-nora", place = "yourname.pump", trade = "yourname.bandage-trade",
    job = "yourname.corner", rounds = "yourname.fence-check", downtime = "yourname.whittle", household = "yourname.price-house",
    notebook = "yourname.shed-note", mark = "yourname.pen-watch", recovery = "yourname.mabel",
})[case]
assert(owner, "known guide case")
function require(name)
    if name == "LivingFellowsAPI" then return SC.API end
    return true
end
function print(line) logs[#logs + 1] = tostring(line) end
local function logged(line)
    for _, actual in ipairs(logs) do
        if actual == line then return true end
    end
    return false
end

ModData = {
    get = function(key) return storage[key] end,
    add = function(key, value) storage[key] = value; return true end,
}
local function save()
    Bus.notify("persistence-after-save")
    return assert(storage.LF_AddonsV1.addons[owner]).data
end
local function reload(document)
    SC.Places.reset()
    SC.AddonScenes.reset()
    SC.AddonDialogue.reset()
    SC.Quests.reset()
    storage.LF_AddonsV1 = document
    Bus.notify("persistence-after-restore")
    SC.Quests.start()
    Host.save.reachReady()
end
local function drain()
    for _ = 1, 20 do
        if not tasks["api.events"] then return end
        local _, _, more = tasks["api.events"](nil, 1000)
        if not more then return end
    end
    error("guide events did not drain")
end
local function ready()
    Bus.notify("game.ready", {})
    drain()
end

local square = F.makeSquare(10620, 9800, 0)
local player = F.actor("player", 10620, 9800, { className = "IsoPlayer" })
function getSpecificPlayer() return player end
function getPlayer() return player end
local function person(id, source)
    local actor = F.actor(id, 10620, 9800)
    local row = { id = id, actor = actor, source = source, recruited = not source, state = {}, runtime = {} }
    F.registry[id] = row
    function actor:faceThisObject() end
    return row
end
local first, second = person("sc-first"), person("sc-second")
local roster = { first.id, second.id }
Host.views = {
    list = function() return roster end,
    readCompanion = function(id)
        if F.registry[id] and F.registry[id].recruited then return { name = id } end
    end,
    readPerson = function(id) if F.registry[id] then return { name = id } end end,
    bindCamp = function() end,
    setPerformance = function() end,
}
U.say = function(_, line) speech[#speech + 1] = line; return true end
U.canSee = function() return true end
HaloTextHelper = { addText = function(_, line) thoughts[#thoughts + 1] = line end }
SC.Senses.cached = function() return nil end
SC.Scheduler = { setEnabled = function() end }
local holder, conversation
SC.Positioning = {
    activeConversation = function(actor) if actor == holder then return conversation end end,
    beginConversation = function(actor, viewer, options)
        assert(viewer == player and options.engineRoute)
        holder, conversation = actor, options
        return options.onReady()
    end,
    cancelConversation = function(actor)
        assert(actor == holder)
        holder, conversation = nil, nil
    end,
}
local held = LFTestSceneHold()

SC.ContextMenu = {
    group = function(menu) return menu end,
    action = function(menu, _, label, binding, run, group, entry)
        menu[label] = function() assert(run(binding, group, entry)) end
        return {}
    end,
}
local function action(row, label)
    local menu = {}
    SC.OrderRegistry.renderMenu("person.tail", menu, { row = row })
    return menu[label]
end

-- Supply arrivals and escort outcomes at the world/actor boundary. The
-- production facade scopes owner, callbacks and events to the add-on.
local request, arrival, fate, spawnRefusal, started, escortOutcome
SC.People = {
    find = function(keyOwner, key)
        if request and request.owner == keyOwner and request.key == key then return arrival, fate end
    end,
    spawn = function(spec, _, addon)
        assert(addon and spec.owner == owner and spec.recruited == false)
        assert(spec.at.x == 10620 and spec.at.y == 9800 and spec.at.z == 0)
        if spawnRefusal then return nil, "square_unsafe" end
        assert(not request, "arrival requested once")
        request = spec
        return 1
    end,
    spawnStatus = function(handle, keyOwner)
        assert(handle == 1 and keyOwner == owner)
        if arrival then return "spawned", arrival end
        return "pending"
    end,
}
SC.PeopleStrangers = {
    source = function(row) return row.source end,
    is = function(row) return not row.recruited end,
    isFolk = function() return false end, isCampMember = function() return false end,
    bindStartupRecruitment = function() end,
}
local function arrive(id)
    assert(request, "the example requested an arrival")
    local row = person(id, owner)
    arrival = id
    return row
end
SC.PeopleEscort = {
    isEscorted = function() return false end,
    start = function(keyOwner, id, target)
        assert(owner == keyOwner and id == arrival and target.radius == 4)
        assert(target.at.x == 10620 and target.at.y == 9800, "escort uses the chosen home")
        if spawnRefusal then return nil, "person_unavailable" end
        started = "lf-escort:fixture"
        return started
    end,
    status = function(keyOwner, handle)
        if keyOwner == owner and handle == started then return escortOutcome or "pending" end
    end,
}
local clear, clearRefusal
SC.PlaceClearing = { start = function(keyOwner, area, finish)
    assert(keyOwner == owner and area.x == 10620 and area.radius == 5)
    if clearRefusal then return nil, "area_unavailable" end
    clear = finish
    return "lf-clear:fixture"
end }
local function step(x)
    player.worldX = x
    SC.Places.pulse()
end

local plan, activity, campSnapshot, finished
local base = { id = "camp", jobs = {}, core = { x = 10620, y = 9800, z = 0 } }
Host.views.camp = function() return campSnapshot end
if case == "job" or case == "rounds" then
    SC.BaseLife.withinWorkReach = function() return true end
    Host.bindCampWork(SC.CampJobs, {
        active = function() return base end,
        outdoorNightRestricted = function() return false end,
        bindAddonJobReset = function() return true end,
        enqueueJob = function(row) plan = row end,
        completeJob = function() finished = true; return true end,
        releaseJob = function() return true end,
        cancelJob = function() return true end,
    }, SC.WorkSteps)
elseif case == "downtime" then
    Host.bindDowntime({ defineAddon = function(template) activity = template; return true end })
end

SC.State = { active = false }
SC.ApiQuests.bindHost()
Host.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
if case == "trade" then
    SC.Senses.snapshot = function()
        return { valid = true, time = SC_TEST_CLOCK, scanComplete = true,
            scanDiscoveryComplete = true, scanVisualComplete = true }
    end
    function getScriptManager()
        return { FindItem = function(_, name)
            if name == "Base.Pen" or name == "Base.Bandage" then
                return { getFullName = function() return name end }
            end
        end }
    end
end
LFGuideExamples[case]()
assert(Host.seal(), "guide add-on seals")
SC.State.active = true
Host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(name, _, _, callback) tasks[name] = callback; return true end,
    unregister = function(name) tasks[name] = nil; return true end,
}, case == "story" and {
    preciseNowMs = function() return SC_TEST_CLOCK end, startSystemMinuteRates = function() end,
} or nil)
reload(nil)


local run = {}

function run.visitor()
    spawnRefusal = true
    ready()
    assert(logged("[Visitor] square_unsafe"), "visitor reports rejected square")
    spawnRefusal = false
    ready()
    assert(request and request.key == "wade" and request.how == "walk_in"
        and request.identity.forename == "Wade", "visitor requests a named walk-in")
    local row = arrive("sc-wade")
    Bus.notify("spawn.finished", { source = owner, request = 1, key = "wade", outcome = "spawned",
        how = "walk_in", id = row.id, recruited = false })
    drain()
    assert(logged("[Visitor] sc-wade"), "visitor logs the arrival")
    save()
    reload(storage.LF_AddonsV1)
    logs = {}
    ready()
    assert(logged("[Visitor] sc-wade"), "visitor finds the same person after reload")
end

function run.story()
    local tick = assert(tasks["addon." .. owner .. ".story"])
    local function stage() return save().stage end
    local function page() return SC.Quests.get(owner, "ellen") end
    local function pick(index, line)
        assert(SC.AddonDialogue.openTopic(owner, arrival, "sister"))
        assert(SC.AddonDialogue.choose(assert(SC.AddonDialogue.current()).view, index))
        if line then assert(SC.AddonDialogue.current().text[1] == line, "Ellen answers the choice") end
    end
    tick(SC_TEST_CLOCK, 1000)
    assert(not request and not page(), "a task before game.ready leaves the story alone")
    spawnRefusal = true
    ready()
    assert(logged("[Ellen] square_unsafe") and stage() == "new", "a refused arrival leaves the story at the start")
    spawnRefusal = false
    tick(SC_TEST_CLOCK, 1000)
    assert(request and request.key == "ellen" and stage() == "new", "the task asks again after a refusal")
    local ellen = arrive("sc-ellen")
    tick(SC_TEST_CLOCK, 1000)
    assert(stage() == "met" and page().state == "open", "her arrival opens the Notebook entry")
    local topics = SC.AddonDialogue.topics(ellen.id, "menu")
    assert(#topics == 1 and topics[1].label == "Ask where she's going", "her menu offers the talk")
    assert(not request.canRecruit(ellen.id), "she can't join before the choice")
    pick(3)
    assert(stage() == "met", "thinking about it decides nothing")
    local asked, answer = 0, nil
    SC.PeopleStrangers.leave = function(keyOwner, id)
        assert(keyOwner == owner and id == ellen.id)
        asked = asked + 1
        return answer, not answer and "person_busy" or nil
    end
    pick(1, "Then I'd better start while it's light.")
    assert(stage() == "going" and #SC.AddonDialogue.topics(ellen.id, "menu") == 0, "the choice is kept and closes the topic")
    tick(SC_TEST_CLOCK, 1000)
    answer = true
    tick(SC_TEST_CLOCK, 1000)
    assert(asked == 2 and page().state == "open", "a busy refusal is asked again")
    save()
    reload(storage.LF_AddonsV1)
    ready()
    assert(stage() == "going" and asked > 2, "she is sent on her way again after a reload")
    arrival, fate = nil, "left"
    tick(SC_TEST_CLOCK, 1000)
    assert(stage() == "gone" and page().state == "done", "her departure ends the story")
    save()
    reload(storage.LF_AddonsV1)
    ready()
    assert(stage() == "gone" and page().state == "done", "the ending survives a reload")

    -- The other answer, and a death, in fresh worlds.
    arrival, fate = ellen.id, nil
    reload(nil)
    ready()
    assert(stage() == "met")
    pick(2, "All right. Ask me along and I'll come.")
    assert(stage() == "staying" and request.canRecruit(ellen.id) and page().state == "done", "she may join once she stays")
    reload(nil)
    ready()
    arrival, fate = nil, "died"
    tick(SC_TEST_CLOCK, 1000)
    assert(stage() == "lost" and page().state == "failed", "her death ends an unanswered story")
end

function run.conversation()
    ready()
    local dialogue = SC.AddonDialogue
    local topics = dialogue.topics(first.id, "talk", "get_to_know")
    assert(#topics == 1 and topics[1].label == "Ask about the creek", "creek topic appears in Talk")
    assert(dialogue.openTopic(owner, first.id, "creek"))
    local view = assert(dialogue.current())
    assert(view.text[1] == "The creek washed out the road.", "creek opens at the road")
    assert(dialogue.choose(view.view, 2))
    assert(save().asked == false, "declining leaves the choice unset")
    assert(dialogue.openTopic(owner, first.id, "creek"))
    view = assert(dialogue.current())
    assert(dialogue.choose(view.view, 1))
    assert(dialogue.current().text[1] == "Try the footbridge by the mill.", "creek reveals the bridge")
    assert(save().asked == true, "creek choice is saved")
end

function run.scene()
    ready()
    local label = "Ask about the gate"
    roster = { first.id }
    assert(action(first, label))()
    assert(logged("[Gate] Bring two companions."), "scene reports a missing second speaker")
    roster = { first.id, second.id }
    assert(action(first, label))()
    SC.AddonScenes.pulse()
    assert(speech[1] == "The back gate is open.", "scene plays the first line")
    assert(not action(first, label), "scene prevents a duplicate start")
    second.actor.worldX = 10720
    SC.AddonScenes.pulse()
    assert(save().nextBeat == 2, "scene saves the next beat after interruption")
    second.actor.worldX = nil
    reload(storage.LF_AddonsV1)
    ready()
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    assert(action(first, label))()
    SC.AddonScenes.pulse()
    assert(speech[2] == "I'll shut it before dark." and #speech == 2, "scene resumes at the second line")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    SC.AddonScenes.pulse()
    assert(save().done and not action(first, label), "finished scene no longer offers the action")
    for _ in pairs(held) do error("both people are free again") end
end

function run.escort()
    ready()
    assert(request and request.key == "nora" and request.how == "walk_in",
        "Nora walks in to meet the player on an occupied square")
    local nora = arrive("sc-nora")
    local label = "Walk Nora home"
    assert(not action(first, label), "escort is offered only for Nora")
    spawnRefusal = true

    assert(action(nora, label))()
    assert(logged("[Escort] person_unavailable"), "escort refusal is reported")
    spawnRefusal = false
    assert(action(nora, label))()
    Bus.publishEscortFinished(owner, nora.id, "other", "arrived")
    drain()
    assert(not save().ending, "an unrelated escort does not end Nora's story")
    Bus.publishEscortFinished(owner, nora.id, started, "arrived")
    drain()
    assert(save().ending == "arrived" and thoughts[1] == "Nora made it home.", "escort records arrival")
    assert(not action(nora, label), "arrival removes the menu action")

    request, started = nil, nil
    SC_TEST_CLOCK = SC_TEST_CLOCK + 10000
    reload(nil)
    ready()
    nora = arrive("sc-nora")
    assert(action(nora, label))()
    Bus.publishEscortFinished(owner, nora.id, started, "abandoned")
    drain()
    assert(save().ending == "abandoned" and thoughts[2] == "Nora didn't make it home.",
        "escort records a failed journey")

    request, started = nil, nil
    reload(nil)
    ready()
    nora = arrive("sc-nora")
    assert(action(nora, label))()
    assert(not action(nora, label), "pending escort hides the start action")
    save()
    escortOutcome = "arrived"
    reload(storage.LF_AddonsV1)
    ready()
    assert(save().ending == "arrived" and #thoughts == 2,
        "escort restores its ending without replaying the arrival thought")
end

function run.place()
    step(10608)
    ready()
    assert(clear and SC.Places.watchCount() == 0, "place waits for clear before watching")
    clear({ outcome = "cleared", removed = 1, left = 0 })
    assert(SC.Places.watchCount() == 1, "place starts its watch after clearing")
    step(10620.5)
    assert(save().visited and thoughts[1] == "There's the pump.", "place records and shows the first visit")
    assert(SC.Places.watchCount() == 0, "place removes the used watch")
    step(10608)
    step(10620.5)
    assert(#thoughts == 1, "repeat visits are quiet")
    step(10608)
    reload(storage.LF_AddonsV1)
    ready()
    assert(SC.Places.watchCount() == 0, "visited world stays quiet after reload")
    reload(nil)
    clearRefusal = true
    ready()
    assert(logged("[Pump] area_unavailable") and SC.Places.watchCount() == 1, "clear refusal still watches")
end

function run.trade()
    ready()
    local label = "Trade a bandage for a pen"
    local pen, bandage = F.item("Base.Pen"), F.item("Base.Bandage")
    function pen:getID() return 1 end
    function bandage:getID() return 2 end
    first.actor.inventory:AddItem(pen)
    assert(action(first, label))()
    assert(logged("[Trade] items_missing"), "trade reports missing supplies")
    player.inventory:AddItem(bandage)
    -- Stop delivery at the source, then recover the real retained receipt.
    local publish = Bus.publishInventoryTransfer
    Bus.publishInventoryTransfer = function() end
    assert(action(first, label))()
    Bus.publishInventoryTransfer = publish
    assert(save().count == 0 and not logged("[Trade] Count: 1"), "trade missed its queued notice")
    assert(pen.container == player.inventory and bandage.container == first.actor.inventory,
        "trade moved both real fixture items")
    local receipts = SC.CompanionExchange.export()
    SC.CompanionExchange.reset()
    assert(SC.CompanionExchange.restore(receipts))
    reload(storage.LF_AddonsV1)
    ready()
    assert(save().count == 1 and logged("[Trade] Count: 1"), "trade recovers one committed receipt")
    Bus.publishInventoryTransfer(owner, first.id, "bandage_for_pen", { "Base.Bandage" }, { "Base.Pen" })

    drain()
    assert(save().count == 1 and not action(first, label), "trade does not count the same receipt again")
end

function run.job()
    ready()
    campSnapshot = { id = base.id, active = true, outdoorWorkAllowed = false,
        areas = { { x1 = 10620, y1 = 9800, z = 0 } } }
    tasks["api.jobs"](SC_TEST_CLOCK)
    assert(not plan, "job declines outdoor work when barred")
    campSnapshot.outdoorWorkAllowed = true
    tasks["api.jobs"](SC_TEST_CLOCK + 120000)
    assert(plan and plan.type == owner .. ":corner", "camp job offers its named plan")
    assert(#plan.target.steps == 1 and plan.target.steps[1][1] == "moveTo"
        and plan.target.x == 10620.5 and plan.target.y == 9800.5, "camp job plans one walk to the corner")
    assert(SC.CampJobs.label(plan.type) == "Check the corner", "camp menu shows the job label")
    plan.id, plan.reservedBy = "job:fixture", first.id
    SC.WorkSteps.run = function(actor, id, steps)
        assert(actor == first.actor and id == plan.id and steps == plan.target.steps)
        return "completed"
    end
    assert(SC.CampJobs.definition(plan.type).update.method(first.actor, nil, plan))
    drain()
    assert(finished and logged("[Corner] Checked."), "camp job reports a finished walk")
end

function run.rounds()
    ready()
    campSnapshot = { id = base.id, active = true, outdoorWorkAllowed = true,
        areas = { { x1 = 10620, y1 = 9800, x2 = 10630, y2 = 9810, z = 0 } } }
    local clock = SC_TEST_CLOCK
    local function round(outcome)
        clock, plan = clock + 600000, nil
        tasks["api.jobs"](clock)
        if not plan then return nil end
        local east = plan.target.x == 10630.5
        plan.id, plan.reservedBy, base.jobs = "job:fixture", first.id, {}
        SC.WorkSteps.run = function() return outcome end
        SC.CampJobs.definition(plan.type).update.method(first.actor, nil, plan)
        drain()
        return true, east
    end
    local walked, east = round("completed")
    assert(walked and not east and save().done == 1 and logged("[Fence] Round 1 of 5."), "the first round counts")
    walked, east = round("cancelled")
    assert(walked and east and save().done == 1, "a round that was called off does not, and the corner changed")
    reload(storage.LF_AddonsV1)
    walked, east = round("completed")
    assert(walked and east and save().done == 2, "a load continues where they were")
    for _ = 3, 5 do assert(round("completed")) end
    assert(save().done == 5 and not round("completed"), "five rounds, then nothing more to plan")
end

function run.downtime()
    ready()
    assert(activity and activity.label == "Whittling" and activity.pose == "work_hands"
        and activity.place == "seat", "downtime binds a seat activity")
    campSnapshot = { active = false }
    assert(not activity.candidate(first.id), "downtime refuses inactive camp")
    campSnapshot.active = true
    assert(activity.candidate(first.id), "downtime offers work at an active camp")
    activity.finish(first.id, "cancelled")
    drain()
    assert(not logged("[Whittling] Finished."), "cancelled downtime gets no credit")
    activity.finish(first.id, "completed")
    drain()
    assert(logged("[Whittling] Finished."), "downtime reports a finished activity")
end

function run.household()
    ready()
    local group = SC.AddonGroups.status(owner .. ":price_house")
    assert(group and group.kind == "household" and group.home.x == 10620
        and group.home.y == 9800 and #group.members == 2, "household binds both members to the chosen home")
    assert(logged("[House] waiting"), "household reads waiting status at ready")
end

function run.notebook()
    local function note() return assert(SC.Quests.get(owner, "shed")) end
    step(10608)
    ready()
    assert(note().text == "Look for the fence.", "Notebook shows the first hint")
    step(10620.5)
    assert(save().stage == 2 and note().text == "Follow the fence to the shed.",
        "Notebook advances to the shed after the first visit")
    reload(storage.LF_AddonsV1)
    ready()
    assert(note().at.x == 10630, "Notebook restores the second stop")
    step(10630.5)
    assert(save().stage == 3 and note().state == "done", "Notebook finishes after the second visit")
    step(10608)
    reload(nil)
    ready()
    local open = SC.Quests.visible()
    assert(SC.Quests.drop(owner, "shed", open[1].created))
    reload(storage.LF_AddonsV1)
    ready()
    assert(note().state == "dropped" and SC.Places.watchCount() == 0,
        "Notebook leaves a dropped entry alone after reload")
end

function run.mark()
    local cell = getCell
    getCell = function() return nil end
    ready()
    assert(logged("[Pen] The square isn't loaded."), "an unloaded pen reports the refusal")
    getCell = cell
    local firstBody = { __class = "IsoZombie", data = {} }
    function firstBody:getModData() return self.data end
    function firstBody:hasModData() return self.data.YourName_PenWatch == true end
    function firstBody:isDead() return false end
    local secondBody = { __class = "IsoZombie", hasModData = function() return false end }
    local original = square.getMovingObjects
    square.getMovingObjects = function()
        return { size = function() return 2 end, get = function(_, index)
            if index == 0 then return firstBody end
            return secondBody
        end }
    end

    ready()
    square.getMovingObjects = original
    assert(SC.TargetRules.match(firstBody, U) == "ignore", "first marked zombie is ignored")
    assert(SC.TargetRules.match(secondBody, U) == nil, "unmarked zombie keeps ordinary targeting")
end

function run.recovery()
    local function note() return assert(SC.Quests.get(owner, "mabel")) end
    spawnRefusal = true
    ready()
    assert(logged("[Mabel] square_unsafe"), "recovery reports a refused arrival")
    spawnRefusal = false
    ready()
    assert(save().stage == "waiting" and note().text == "Wait by the road.", "recovery records a pending arrival")
    arrive("sc-mabel")
    reload(storage.LF_AddonsV1)
    ready()
    assert(save().stage == "here" and note().text == "Mabel is here. Go meet her.",
        "recovery rebuilds the note without a spawn event")
    arrival, fate = nil, "left"
    ready()
    assert(save().stage == "gone" and note().text == "Mabel won't be coming.", "recovery respects the person's fate")
end

run[case]()
SC_TEST_REPORT = "MODDING_GUIDE_EXAMPLE_PASS " .. case
