-- SPDX-License-Identifier: MIT
-- Production follow dispatch, bounded obstacle routing and verified door access.
local SC, f = LivingFellows, LivingFellows.TestFixture
local check = f.check
local follower = f.actor("essential-follower", 0, 0, {})
f.registry[follower.id] = follower
local player = f.player
local startingSquare = player.square
player.square = f.cell:getGridSquare(8, 0, 0)
local playerMoves, playerHealth = player.movementCalls or 0, player.body.health
local obstacle = f.cell:getGridSquare(2, 0, 0)
obstacle.solid = true
local goal = f.cell:getGridSquare(4, 0, 0)
local nodeBudget = SC.Config.get("navigationNodeBudget")
local path, reason, expanded = SC.Navigation.findPath(follower.square, goal,
    { actor = follower, nodeBudget = nodeBudget })
check(path and #path >= 5 and type(expanded) == "number" and expanded > 0
        and expanded <= nodeBudget,
    "bounded production routing finds a detour: " .. tostring(reason))
local limited, limitReason, limitedExpanded = SC.Navigation.findPath(follower.square, goal,
    { actor = follower, nodeBudget = 1 })
check(not limited and limitReason == "budget" and limitedExpanded == 1,
    "the production path search stops at its explicit expansion budget")
for _, node in ipairs(path or {}) do
    local x, y = SC.GameplayUtil.position(node.square or node)
    check(x ~= nil and (math.floor(x) ~= obstacle.x or math.floor(y) ~= obstacle.y),
        "the route never enters the solid obstacle")
end
obstacle.solid = false
local handled, followReason = SC.Decision._doFollowForTests(follower, player, {},
    { recruited = true, order = "follow", moveMode = "walk", followDistance = 3,
        commandSerial = 1 }, { threats = {}, threatCount = 0, immediateCount = 0,
        player = { danger = 0 } })
local route = SC.Navigation.peek(follower)
check(handled and route and route.goalAction == "follow_formation",
    "Follow reaches the production route controller: " .. tostring(followReason))

do
    local selectTarget, stop = SC.Positioning.formationTarget, SC.GameplayUtil.stop
    local blocked, owner, traversal = SC.GameplayUtil.movementStateBlocker,
        SC.ActionSupervisor.current, SC.NativeTraversalActions
    local stops, detail = 0, nil
    SC.Positioning.formationTarget = function() return nil, detail end
    SC.GameplayUtil.stop = function(actor) stops = stops + 1 return stop(actor) end
    local function follow()
        return SC.Decision._doFollowForTests(follower, player, {},
            { recruited = true, order = "follow", moveMode = "walk", followDistance = 3,
                commandSerial = 1 }, { threats = {}, threatCount = 0, immediateCount = 0,
                player = { danger = 0 } })
    end
    local function retains(message)
        local ok, why = follow()
        check(ok == false and why == "no_formation_target" and stops == 0
            and SC.Navigation.peek(follower) == route, message)
    end
    retains("an ordinary missing formation target does not claim a hold")
    detail = { mode = "indoor_wait" }
    local lease = route.nativeLease
    route.nativeLease = { affordance = "stairs" }
    retains("indoor wait preserves a stair lease")
    route.nativeLease = nil
    route.goalAction = "ordered_move"
    retains("indoor wait cannot cancel a different movement order")
    route.goalAction = "follow_formation"
    SC.GameplayUtil.movementStateBlocker = function() return "climbing" end
    retains("indoor wait cannot interrupt a native climb")
    SC.GameplayUtil.movementStateBlocker = blocked
    SC.ActionSupervisor.current = function() return {} end
    retains("indoor wait cannot interrupt a supervised action")
    SC.ActionSupervisor.current = owner
    SC.NativeTraversalActions = { activityStatus = function() return "active" end }
    retains("indoor wait preserves an active crossing")
    SC.NativeTraversalActions = traversal
    local held = follow()
    check(held and stops > 0 and not SC.Navigation.peek(follower),
        "indoor wait releases the stale follow route and holds until space opens")
    route.nativeLease = lease
    local landing = f.cell:getGridSquare(1, 0, 0)
    follower.worldX = 0.95
    SC.Positioning.formationTarget = function()
        return landing, { mode = "indoor_space", indoor = true }
    end
    local moving, why = follow()
    local crossing = SC.Navigation.peek(follower)
    local request = crossing and crossing.lastApproachRequest
    check(moving and request and request.goal == landing and request.intent.requireSameSquare
        and not request.arrived and not crossing.arrivedAt and why ~= "arrived",
        "indoor navigation stopped on the threshold before reaching the safe tile: " .. tostring(why))
    follower.worldX = nil
    SC.Navigation.cancel(follower, "test_reset")
    SC.Positioning.formationTarget, SC.GameplayUtil.stop = selectTarget, stop
    check(follow() and SC.Navigation.peek(follower), "follow resumes as soon as a slot opens")
    check(not SC.Navigation.peek(follower).lastApproachRequest.intent.requireSameSquare,
        "outdoor follow lost ordinary arrival tolerance")
end

local from, to = f.cell:getGridSquare(0, 2, 0), f.cell:getGridSquare(1, 2, 0)
local door = { open = false, locked = true }
function door:IsOpen() return self.open end
function door:isLocked() return self.locked end
function door:ToggleDoor() self.open = not self.open end
function from:isDoorTo(other) return other == to end
function to:isDoorTo(other) return other == from end
function to:getDoor(north) if north == false then return door end end
local edge = SC.Topology.classifyEdge(follower, from, to, {})
check(not edge.traversable and edge.reason == "door_locked",
    "a locked doorway cannot become a traversable follow edge")
local context = {
    objectOpen = SC.Topology.objectOpen, objectLocked = SC.Topology.objectLocked,
    actorCanUnlock = function() return false end,
}
local state = { openedDoors = {} }
local opened, doorReason = SC.NavTraversal.handleDoor(follower, state, door, from, to, f.clock, context)
check(not opened and doorReason == "locked_door" and not door.open,
    "door traversal preserves a lock the actor cannot open")
door.locked = false
opened = SC.NavTraversal.handleDoor(follower, state, door, from, to, f.clock, context)
check(opened and door.open and #state.openedDoors == 1,
    "an unlocked route door opens and records its verified passage")
SC.NavTraversal.release(door, follower)
check((player.movementCalls or 0) == playerMoves and player.body.health == playerHealth,
    "companion routing never moves or damages the local player")
do
    local items, visits = {}, {}
    for index = 1, 20 do items[index] = f.item("Base.SearchSlice" .. index, "Item", {}) end
    local cupboard, owner = f.containerObject(follower.square, items)
    local precise, count, found = 0, 0, nil
    local clock = SC.Performance.preciseNowMs
    SC.Performance.preciseNowMs = function() precise = precise + .6 return precise end
    local visit = SC.ScavengeLoot.new(follower, owner, cupboard)
    for _ = 1, 30 do
        count = 0
        local complete = SC.ScavengeLoot.scan(visit, function(item)
            count, visits[item] = count + 1, (visits[item] or 0) + 1
            return item == items[20] and 100 or 0, "general", 1
        end)
        check(count <= 3, "expensive scavenging yields after a bounded item slice")
        if complete then found = SC.ScavengeLoot.rows(visit)[1].item break end
    end
    check(found == items[20] and #cupboard.items == 20,
        "time-sliced scavenging reaches the late useful item without moving stock")
    for _, item in ipairs(items) do check(visits[item] == 1, "scavenging resumes without rescoring the prefix") end
    SC.Performance.preciseNowMs = clock
end
do
    local originalFaction = SC.FactionBehavior
    local guest = f.actor("essential-car-resident", 0, 0, {recruited=false})
    f.registry[guest.id] = guest
    guest.vehicle = {getCurrentSpeedKmHour=function() return 0 end,getSqlId=function() return 97 end}
    local storyUpdates = 0
    SC.FactionBehavior = {
        intentFor=function(who) if who==guest then return {mode="loretta_wait",priority=90} end end,
        update=function(who) if who==guest then storyUpdates=storyUpdates+1; return true,"waiting_in_car" end end,
    }
    local quiet = {threats={},threatCount=0,immediateCount=0,pressure=0,allies={},player={danger=0}}
    local guestHandled,guestReason
    for _=1,3 do
        f.clock=f.clock+1000
        guestHandled,guestReason=SC.Decision.update(guest,player,{snapshot=quiet},f.clock)
        if storyUpdates>0 then break end
    end
    check(storyUpdates==1 and guest.vehicle~=nil,
        "a seated unrecruited car resident keeps her authored policy while the player is on foot: "..tostring(guestHandled).."/"..tostring(guestReason).." updates="..storyUpdates.." recruited="..tostring(SC.Commands.peek(guest).recruited))
    SC.FactionBehavior = originalFaction
    local passenger = f.actor("essential-party-passenger", 0, 0, {})
    f.registry[passenger.id] = passenger
    passenger.vehicle=guest.vehicle
    local first=#f.movementLog
    SC.Decision.update(passenger,player,{snapshot=quiet},f.clock+1000)
    local exited=false
    for i=first+1,#f.movementLog do local move=f.movementLog[i]
        if move.actor==passenger and move.intent.action=="exit_vehicle" then exited=true end
    end
    check(exited,"ordinary recruited passengers still leave after the player gets out")
end
do
    local U, navigation = SC.GameplayUtil, SC.Navigation.request
    local partner = f.actor("talk-partner", 20, 20, {})
    for index, direction in ipairs({{1,0},{-1,0},{0,1},{0,-1},{1,1},{-1,-1}}) do
        local speaker = f.actor("talk-approach-"..index,20+direction[1]*5,20+direction[2]*5,{})
        f.registry[speaker.id] = speaker
        local destination, intent, replies
        replies = 0
        SC.Navigation.request = function(actor, target, mode, options)
            destination, intent = target, options
            return navigation(actor, target, mode, options)
        end
        check(SC.Positioning.beginConversation(speaker,partner,{onReady=function() replies=replies+1;return true end}),
            "a distant conversation is staged")
        SC.Positioning.updateConversation(speaker,{allies={},threatCount=0,immediateCount=0})
        check(destination~=nil,"conversation has an accessible standing destination")
        local x,y = U.targetPosition(destination,"square")
        local px,py = U.position(partner)
        local distance = math.sqrt((x-px)^2+(y-py)^2)
        local stop = intent.arrivalDistance or U.config("navigationArrivalDistance")
        speaker.worldX,speaker.worldY = x+(x-px)*stop/distance,y+(y-py)*stop/distance
        speaker.square = destination
        SC.Positioning.updateConversation(speaker,{allies={},threatCount=0,immediateCount=0})
        check(replies==1,"a companion at the route's stopping point can answer without timing out")
        SC.Positioning.reset(speaker)
    end
    SC.Navigation.request = navigation
end
do
    -- Someone already standing on the chosen spot: the speaker picks another.
    local navigation = SC.Navigation.request
    local partner = f.actor("talk-partner-crowd", 40, 20, {})
    local speaker = f.actor("talk-approach-crowd", 45, 20, {})
    f.registry[speaker.id] = speaker
    local destination, intent
    SC.Navigation.request = function(actor, target, mode, options)
        destination, intent = target, options
        return navigation(actor, target, mode, options)
    end
    local quiet = { allies = {}, threatCount = 0, immediateCount = 0 }
    SC.Positioning.beginConversation(speaker, partner, { onReady = function() return true end })
    SC.Positioning.updateConversation(speaker, quiet)
    local first = destination
    check(first ~= nil, "a free spot is chosen to talk from")
    check(intent and intent.engineRoute == nil, "an ordinary walk over keeps LF's own route search")
    local bystander = f.actor("talk-bystander", first:getX(), first:getY(), {})
    SC.Positioning.reset(speaker)
    destination = nil
    SC.Positioning.beginConversation(speaker, partner, { onReady = function() return true end })
    SC.Positioning.updateConversation(speaker, quiet)
    local px, py = SC.GameplayUtil.position(partner)
    local x, y = SC.GameplayUtil.targetPosition(destination or first, "square")
    local distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
    check(destination ~= nil and destination ~= first and bystander.square == first
            and distance <= SC.Config.get("conversationMaximumDistance"),
        "a spot someone stands on is passed over for another within talking range")
    SC.Positioning.reset(speaker)
    intent = nil
    SC.Positioning.beginConversation(speaker, partner, { onReady = function() return true end, engineRoute = true })
    SC.Positioning.updateConversation(speaker, quiet)
    check(intent and intent.engineRoute == true, "a walk over staged for the game's pathfinder asks for it")
    SC.Positioning.reset(speaker)
    SC.Navigation.request = navigation
end
do
    local downtime, navigation, actorService = SC.Downtime, SC.Navigation, SC.Actor
    local oldPeek, oldUpdate, oldAccess, oldStop = downtime.peek, downtime.update,
        navigation.conversationAccess, actorService.stop
    local sitter = f.actor("talk-seated-ruth", 24, 20, {})
    f.registry[sitter.id] = sitter
    player.square = f.cell:getGridSquare(22, 20, 0)
    sitter.worldX = player:getX() + 2.5
    function sitter:isSittingOnFurniture() return true end
    local commands = SC.Commands.peek(sitter)
    local token = assert(SC.ActionSupervisor.begin(sitter, {
        owner = "downtime", action = "sit", priority = SC.ActionSupervisor.Priority.WORK,
        phase = "waiting", deadlines = { waiting = 60000 }, ignoreRetry = true,
        onCancel = function() return true end,
        metadata = { commandSerial = commands.commandSerial or 0 },
    }))
    local activity = { kind = "sit", startedAt = f.clock, furnitureEntered = true }
    local polls, stops, blocked = 0, 0, false
    downtime.peek = function(actor)
        if actor == sitter then return { active = activity } end
        return oldPeek(actor)
    end
    downtime.update = function(actor, ...)
        if actor ~= sitter then return oldUpdate(actor, ...) end
        polls = polls + 1
        return true, "sitting_on_furniture"
    end
    navigation.conversationAccess = function(actor, partner)
        return not (actor == sitter and blocked) and oldAccess(actor, partner)
    end
    actorService.stop = function(actor)
        if actor == sitter then stops = stops + 1 end
        return oldStop(actor)
    end
    local quiet = { allies = {}, threats = {}, threatCount = 0, immediateCount = 0 }
    local function poll()
        return SC.Decision._holdOwnedActivityOrPacingForTests(sitter, player, quiet,
            { health = 100, bleedingCount = 0 }, {}, SC.Commands.peek(sitter), {}, f.clock, {})
    end
    local function ask()
        local accepted, why = SC.Commands.issue(sitter.id, "memory", nil, player)
        check(accepted and SC.Interaction.state(sitter.id).state == "approaching",
            "Talk about memories is staged during downtime: " .. tostring(why))
    end

    ask()
    local firstMove = #f.movementLog
    check(poll() and polls == 1, "the seated companion still polls her downtime controller")
    local reply = SC.Interaction.state(sitter.id)
    check(reply.state == "replied" and #reply.lines == 2
            and reply.lines[2].speaker == "companion" and reply.lines[2].text ~= "",
        "a settled companion answers Talk about memories from her chair at 2.5 metres")
    check(poll() and #reply.lines == 2 and not SC.Positioning.activeConversation(sitter)
            and SC.ActionSupervisor.isCurrent(token) and stops == 0 and #f.movementLog == firstMove,
        "the reply completes once without movement, a standing pose or loss of the seat owner")

    ask()
    sitter.asleep = true
    check(poll() and reply.state == "approaching", "a sleeping companion does not answer")
    sitter.asleep, blocked = false, true
    check(poll() and reply.state == "approaching" and #f.movementLog == firstMove,
        "a seated companion does not answer or approach through blocked access")
    blocked, sitter.worldX = false, player:getX() + 3
    check(poll() and reply.state == "approaching" and #f.movementLog == firstMove,
        "a seated companion waits when the player is outside speaking range")
    f.clock = f.clock + 30001
    check(poll() and reply.state == "interrupted" and reply.action == nil
            and not SC.Positioning.activeConversation(sitter),
        "an unanswered Talk request expires while the companion keeps sitting")

    SC.ActionSupervisor.reset(sitter)
    token = assert(SC.ActionSupervisor.begin(sitter, {
        owner = "downtime", action = "tv_watch", priority = SC.ActionSupervisor.Priority.WORK,
        phase = "waiting", deadlines = { waiting = 60000 }, ignoreRetry = true,
        onCancel = function() return true end,
        metadata = { commandSerial = SC.Commands.peek(sitter).commandSerial or 0 },
    }))
    sitter.worldX = player:getX() + 2.5
    function sitter:isSittingOnFurniture() return self.inChair end
    function sitter:isMoving() return self.stillWalking end

    for _, seated in ipairs({ true, false }) do
        sitter.inChair = seated
        activity = { kind = "tv_watch", seated = seated, approaching = true }
        ask()
        local lines = #reply.lines
        check(poll() and reply.state == "approaching" and #reply.lines == lines,
            "a companion approaching the TV waits to reply")
        activity.approaching, activity.actionAccepted, activity.startedAt = nil, true, f.clock
        sitter.stillWalking = true
        check(poll() and reply.state == "approaching" and #reply.lines == lines,
            "a moving TV viewer waits to reply")
        sitter.stillWalking = false
        check(poll() and reply.state == "replied" and #reply.lines == lines + 2
                and reply.lines[#reply.lines].speaker == "companion",
            (seated and "seated" or "standing") .. " companion replies from their TV viewing spot")
        check(poll() and #reply.lines == lines + 2
                and SC.ActionSupervisor.isCurrent(token) and stops == 0 and #f.movementLog == firstMove,
            "replying leaves the TV watch owner, location and pose intact")
    end

    local doing, posture = SC.Relationship.respond("doing", sitter, player,
        SC.Commands.peek(sitter), {
            actionSummary = { active = true, action = "tv_watch", phase = "waiting",
                targetLabel = "Television" },
        })
    check(posture == "yes" and string.find(doing:lower(), "watching television", 1, true),
        "settled TV watch describes the program as in progress")

    local label = "Guard 100% of Camp"
    local stockGetText = getText
    getText = function(key, value, ...)
        if key == "UI_SC_Base_ProductionOperationSelector" then return "Job: " .. value end
        if key == "UI_SC_Info_CurrentAction" then return "Current action: " .. value end
        if stockGetText then return stockGetText(key, value, ...) end
        return key
    end
    for _, phase in ipairs({ "performing", "waiting", "recovering" }) do
        doing, posture = SC.Relationship.respond("doing", sitter, player, SC.Commands.peek(sitter), {
            actionSummary = { active = true, action = "api_work_steps", phase = phase, targetLabel = label },
        })
        check(doing:sub(-#label - 5) == "Job: " .. label
                and not string.find(doing, " at " .. label, 1, true),
            "the job title is a literal title during " .. phase)
    end
    doing = SC.Relationship.respond("doing", sitter, player, SC.Commands.peek(sitter), {
        actionSummary = {
            lastFailure = { action = "api_work_steps", targetLabel = label },
            retry = { remainingMs = 1000 },
        },
    })
    check(doing:sub(-#label - 5) == "Job: " .. label, "the title is kept during retry")
    local activity = "porch.habits:evening-task"
    doing, posture = SC.Relationship.respond("doing", sitter, player, SC.Commands.peek(sitter), {
        actionSummary = { active = true, action = activity, phase = "performing", targetLabel = label },
    })
    check(posture == "yes" and doing:sub(-#label - 16) == "Current action: " .. label
            and not string.find(doing, " at " .. label, 1, true),
        "an authored downtime title is literal dialogue text rather than a location")
    getText = stockGetText

    downtime.peek, downtime.update = oldPeek, oldUpdate
    navigation.conversationAccess, actorService.stop = oldAccess, oldStop
    SC.ActionSupervisor.reset(sitter)
end
do
    local U, commands, gifts, positioning = SC.GameplayUtil, SC.Commands,
        SC.CompanionGifts, SC.Positioning
    local recipient = f.actor("gift-conversation-player", 25, 25,
        { className = "IsoPlayer", recruited = false })
    local gift = f.item("Base.ToyBear", "Item")
    local donor = f.actor("gift-conversation-donor", 24, 25,
        { inventory = f.inventory({ gift }) })
    f.registry[donor.id] = donor
    local state = commands.peek(donor)
    state.order, state.trust, state.bond = "follow", 85, 85
    check(SC.BaseLife.create(recipient.square, "Gift test camp"),
        "the gift approach uses a real camp")
    local quiet = { allies = {}, threats = {}, threatCount = 0,
        immediateCount = 0, player = { danger = 0 } }
    U.actorState(donor).senses = { current = quiet }

    local oldClock, oldUi = f.clock, SC.UI
    local day = 30
    while U.stableHash(U.nameOf(recipient) .. ":social-gift:" .. day) % 12 ~= 0 do
        day = day + 1
        check(day < 90, "the deterministic gift roll has an eligible day")
    end
    f.clock = (day - 10) * 86400000 + 100000

    local offeredActor, offeredItem, offeredTo, heldAtOpen
    SC.UI = {
        canOpenGiftOffer = function() return true end,
        openGiftOffer = function(actor, item, target)
            offeredActor, offeredItem, offeredTo = actor, item, target
            heldAtOpen = commands.isTemporaryStay(donor)
            error("injected gift dialog open failure")
        end,
        closeGiftOffer = function() end,
    }
    local record = { id = donor.id, actor = donor, recruited = true }
    local staged, stageReason = gifts.pulse(recipient, { record })
    check(staged and positioning.activeConversation(donor),
        "the gift stages a real Positioning conversation: " .. tostring(stageReason))
    local delivered, reason = positioning.updateConversation(donor, quiet)
    check(delivered == false and reason == "conversation_rejected"
            and offeredActor == donor and offeredItem == gift and offeredTo == recipient
            and heldAtOpen and not positioning.activeConversation(donor),
        "Positioning cancels the real approach after the gift dialog throws: " .. tostring(reason))
    check(not commands.isTemporaryStay(donor) and gifts.current() == nil
            and commands.peek(donor).order == "follow",
        "Positioning cancellation releases the exact gift Stay and clears the broken offer")
    check(donor.inventory:contains(gift) and not recipient.inventory:contains(gift)
            and recipient.modData.SC_LastSocialGiftDay == nil,
        "a failed gift dialog neither transfers the exact item nor records a cooldown")
    SC.UI, f.clock = oldUi, oldClock
end
do
    local oldUi, oldClock = SC.UI, f.clock
    local quiet = { allies = {}, threats = {}, threatCount = 0, immediateCount = 0, player = { danger = 0 } }
    local sequence = 0
    local function askStatus(mode, tab)
        sequence = sequence + 1
        local x = 26 + sequence
        local listener = f.actor("status-listener-" .. sequence, x, 27,
            { className = "IsoPlayer", recruited = false })
        local speaker = f.actor("status-speaker-" .. sequence, x - 1, 27, {})
        f.registry[speaker.id] = speaker
        local root = { selectedTab = tab or "orders", selectedId = "previous-selection" }
        local opens, rosters, details, showCalls = {}, 0, 0, 0
        local ui = { instance = root }
        function ui.open(view, id, description)
            opens[#opens + 1] = view
            rosters = rosters + 1
            root.selectedTab, root.selectedId = "status", id
            check(id == speaker.id and description.id == speaker.id,
                "opening Status addresses the actual conversation companion")
            return root
        end
        if mode ~= "missing" then
            function ui.showStatus(description)
                showCalls = showCalls + 1
                if mode == "refused" then return false end
                if mode == "unsupported" then return "not a panel" end
                local result = ui.open("status", description.id, description)
                if mode == "boolean" then return true end
                return result
            end
        end
        function ui.refresh() rosters = rosters + 1 end
        function ui.refreshTalk(id)
            if root.selectedTab == "talk" then
                check(id == speaker.id, "the Talk detail refresh targets this conversation")
                details = details + 1
            end
        end
        SC.UI = ui
        if mode == "unavailable" then SC.UI = nil end
        f.clock = f.clock + 2000
        local staged, startReason = SC.Commands.conversation(speaker.id, "status", listener)
        check(staged, "the real Status conversation stages: " .. tostring(startReason))
        local handled, reason = SC.Positioning.updateConversation(speaker, quiet)
        local conversation = SC.Positioning.activeConversation(speaker)
        check(handled == true and conversation and conversation.onReady == nil,
            "the real Status conversation delivers its reply before the finishing pose: " .. tostring(reason))
        SC.Positioning.cancelConversation(speaker, "test_finished")
        local interaction = SC.Interaction.state(speaker.id)
        check(interaction and #interaction.lines > 0, "the Status reply reaches the conversation transcript")
        return { opens = opens, rosters = rosters, details = details, show = showCalls, root = root }
    end
    local result = askStatus("table")
    check(#result.opens == 1 and result.opens[1] == "status" and result.show == 1,
        "a live table return opens Status once, observed " .. #result.opens .. " opens")
    check(result.rosters == 1 and result.details == 0 and result.root.selectedTab == "status",
        "a successful Status command refreshes the roster once")
    result = askStatus("boolean")
    check(#result.opens == 1 and result.rosters == 1 and result.show == 1, "literal success retains the original path")
    for _, mode in ipairs({ "refused", "unsupported", "missing" }) do
        result = askStatus(mode)
        check(#result.opens == 1 and result.opens[1] == "Overview" and result.rosters == 1
            and result.show == (mode == "missing" and 0 or 1), "Status uses one fallback for " .. mode)
    end
    result = askStatus("table", "talk")
    check(#result.opens == 0 and result.rosters == 0 and result.details == 1 and result.show == 0
        and result.root.selectedTab == "talk", "Talk updates the reply without opening Status or refreshing the roster")
    result = askStatus("unavailable")
    check(#result.opens == 0 and result.rosters == 0 and result.details == 0 and result.show == 0,
        "Status still answers when there is no panel")
    SC.UI, f.clock = oldUi, oldClock
end
player.square = startingSquare
print("BEHAVIOUR_NAVIGATION_PASS checks=" .. tostring(f.checks()))
