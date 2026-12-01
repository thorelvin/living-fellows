-- SPDX-License-Identifier: MIT
-- Witnessed trader reports and brief ambient exchanges. This module never owns movement.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Social = {}
SC.TraderSocial = Social

local lines = {
    hester = {
        greeting = "I got six cans and a door that only shuts uphill. Pick your trouble.",
        offer = "I need a battery. Been adding the books by lightning.",
        sold = "That’ll do. If the corn’s got an opinion, boil it longer.",
        withdrawal = "Leave me room to turn. I like a little road in front of me when I say goodbye.",
        question = "You keep a ledger for all this?",
        answer = "Sure. Paper don’t go bad when the lights go out.",
        arrival = "Hester’s pulled up by the roadside. She’s out of the van now.",
        left = "Hester stopped by in the van. She’s back on the road now.",
    },
    errol = {
        greeting = "They call me Tally. I used to count deer. County gave me other things to count.",
        offer = "Six shells on the blanket. The loose one’s promised to a coyote that owes me money.",
        sold = "Fair swap. I’ll put a mark by your name. A good mark.",
        withdrawal = "Shut that gate gentle. Whole county hears a slam now.",
        question = "What’re those marks on the dash?",
        answer = "Mile markers that ain’t there anymore. I know where they ought to be.",
        arrival = "Tally’s wagon is parked down the road. He’s out by the car.",
        left = "Tally brought the wagon around earlier. He’s gone now.",
    },
    dovie = {
        greeting = "Used to carry the mail. Now I carry whatever still needs getting there.",
        offer = "Two clean bandages for a tin. I take the labels off mine. Makes supper a surprise.",
        sold = "Much obliged. I’ll eat that somewhere with a view of both ways out.",
        withdrawal = "Can’t stay through dark. The creek starts calling roll at sundown.",
        question = "You got a letter for anybody?",
        answer = "One for whoever turned the lights off. Address keeps changing.",
        arrival = "Dovie walked in with that doctor bag. She’s waiting by the path.",
        left = "Dovie came by on foot earlier. She’s moved on.",
    },
    clovis = {
        greeting = "That little one answers to June. If you buy her, tell her where she’s going.",
        offer = "She’s empty. I count twice now. Used to count once.",
        sold = "Fair deal. Tell June I said the road gets prettier after the county line.",
        withdrawal = "Hold up. Something out there’s walking like it forgot its shoes. I’m gone.",
        question = "You name all of ’em?",
        answer = "Only the ones I reckon I’ll miss.",
        arrival = "See that fella on the shoulder? Two holsters and a schoolbag.",
        left = "I saw a fella on the shoulder with two holsters and a schoolbag. He’s gone now.",
    },
}

local barkEvents = { greeting = true, offer = true, sold = true, withdrawal = true }
local nextVoiceAt = {}
local pendingChat, pendingBark, activeId, nextActiveAt
local receiptSequence = 0

local function U() return SC.GameplayUtil end
local function call(value, method, ...)
    if value == nil then return nil end
    return (U().call(value, method, ...))
end

local function worldHour()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    return tonumber(call(time, "getWorldAgeHours"))
end

local function near(a, b, radius)
    return a ~= nil and b ~= nil and U().sameFloor(a, b) and U().distanceSq(a, b) <= radius * radius
end

local function awake(actor)
    return actor ~= nil and U().isValidActor(actor) and not U().isSleeping(actor)
end

local function flags(visit)
    if type(visit.social) ~= "table" then visit.social = {} end
    return visit.social
end

local function speaking(actor, current)
    local speech = SC.Dialogue
    return speech and speech.lastDisplayUntil and speech.lastDisplayUntil(actor) > current
end

local function emit(actor, event, text)
    local dialogue = SC.Dialogue
    if dialogue and dialogue.emitResolved then
        return dialogue.emitResolved(actor, "trader." .. event, text)
    end
    return U().say(actor, text)
end

function Social.interrupt(visit)
    if pendingChat and (not visit or pendingChat.visit == visit) then pendingChat = nil end
end

function Social.bark(visit, actor, event, player)
    local voice = visit and lines[visit.traderId]
    if not voice or not barkEvents[event] or not awake(actor) or not awake(player)
        or not near(actor, player, 10) then return false end
    if event ~= "greeting" then Social.interrupt(visit) end
    if event == "withdrawal" then pendingBark = nil end
    local social = flags(visit)
    local field = "said_" .. event
    if social[field] then return false end
    if event ~= "withdrawal" and speaking(actor, U().nowMs()) then
        if event ~= "greeting" then pendingBark = { visit = visit, event = event } end
        return false
    end
    if pendingBark and pendingBark.visit == visit then pendingBark = nil end
    if emit(actor, event, voice[event]) then
        social[field] = true
        return true
    end
    return false
end

local function command(actor)
    return SC.Commands and SC.Commands.peek and SC.Commands.peek(actor) or nil
end

local function threatened(record)
    local runtime = record and record.runtime
    if not runtime then return false end
    local observation = runtime.senses and runtime.senses.current or runtime.snapshot
    return runtime.grabStopped == true or type(observation) == "table"
        and ((tonumber(observation.threatCount) or 0) > 0
            or (tonumber(observation.immediateCount) or 0) > 0
            or (tonumber(observation.pressure) or 0) > 0)
end

local function recruited(record)
    if not record or not awake(record.actor) then return false end
    local state = command(record.actor)
    return record.recruited == true or state and state.recruited == true or false
end

local function records()
    return SC.Registry and SC.Registry.records and SC.Registry.records() or {}
end

local function witness(visit, actor, player)
    local best, nearest
    for _, record in ipairs(records()) do
        local companion = record.actor
        local orders = companion and command(companion)
        local traveling = orders and (orders.order == "follow" or orders.order == "regroup")
            and near(companion, player, 16)
        if (visit.traderId ~= "clovis" or traveling) and recruited(record)
            and not threatened(record) and near(companion, actor, 16)
            and U().canSee(companion, actor) then
            local d = U().distanceSq(companion, actor)
            if orders and orders.order == "guard" then d = d - 32 end
            if nearest == nil or d < nearest then best, nearest = record, d end
        end
    end
    return best
end

local function radioNotice(visit, player, companion, text)
    local radio, endpoints = SC.PickupRadio, SC.RadioEndpoints
    if not radio or not radio.send or not endpoints or not endpoints.portable then return false end
    local source = endpoints.portable(companion, call(companion, "getEquipedRadio"))
    if not source then return false end
    local target = endpoints.portable(player, call(player, "getEquipedRadio"))
    if not target then
        local window = SC.Terminal and SC.Terminal.window
        if window and not window.closed and window.player == player and endpoints.station then
            target = endpoints.station(player, window.object)
        end
    end
    local delivered = false
    if target then
        receiptSequence = receiptSequence + 1
        local ran, received = pcall(radio.send, source, target, text,
            "LF-TRADER-" .. tostring(visit.id) .. "-" .. tostring(receiptSequence), "ARRIVAL")
        delivered = ran and received == true
    end
    endpoints.release(source)
    endpoints.release(target)
    return delivered
end

local function deliverNotice(visit, player, current)
    local social = flags(visit)
    if not social.witnessId or social.noticeDelivered or current < (nextVoiceAt[visit.id] or 0) then
        return false
    end
    local record = SC.Registry and SC.Registry.byId(social.witnessId)
    if not recruited(record) or threatened(record) then return false end
    local companion = record.actor
    nextVoiceAt[visit.id] = current + 5000
    local text = lines[visit.traderId][visit.phase == "departed" and "left" or "arrival"]
    local delivered
    if near(player, companion, 10) then
        delivered = not speaking(companion, current) and emit(companion, "notice", text)
    else
        delivered = radioNotice(visit, player, companion, text)
        if delivered then call(player, "setHaloNote", text) end
    end
    if delivered then
        social.noticeDelivered = true
        nextVoiceAt[visit.id] = nil
    end
    return delivered == true
end

local function idle(record)
    local actor = record.actor
    return not threatened(record) and call(actor, "getVehicle") == nil
        and call(actor, "isMoving") ~= true
        and (not SC.ActionSupervisor or not SC.ActionSupervisor.current
            or SC.ActionSupervisor.current(actor) == nil)
        and (not SC.Positioning or not SC.Positioning.activeConversation
            or SC.Positioning.activeConversation(actor) == nil)
end

local function tradeOpen(visit)
    local ui = SC.TraderTradeUI
    return ui and ui.isOpenFor and ui.isOpenFor(visit) == true
end

local function canChat(record, actor, player)
    return recruited(record) and idle(record) and near(record.actor, actor, 6)
        and near(record.actor, player, 10) and near(actor, player, 10)
        and U().canSee(record.actor, actor)
end

local function chatPulse(visit, actor, player, current)
    local chat = pendingChat
    if chat then
        local record = SC.Registry and SC.Registry.byId(chat.speakerId)
        local orders = record and command(record.actor)
        local dialogue = SC.Dialogue
        if chat.visit ~= visit or chat.merchant ~= actor or current > chat.expiresAt
            or not canChat(record, actor, player) or call(actor, "isMoving") == true
            or (orders and orders.commandSerial) ~= chat.commandSerial
            or dialogue and dialogue.lastSpokenTopic
                and dialogue.lastSpokenTopic(record.actor) ~= "trader.question" then
            pendingChat = nil
            return
        end
        if current < chat.replyAt then return end
        pendingChat = nil
        if not speaking(actor, current) then emit(actor, "answer", lines[visit.traderId].answer) end
        return
    end
    local social = flags(visit)
    local banter = SC.Banter
    if social.chatted or not banter or not banter.availableSpeaker
        or not banter.budgetAllows or not banter.budgetAllows(current)
        or speaking(actor, current) or call(actor, "isMoving") == true then return end
    for _, record in ipairs(records()) do
        if canChat(record, actor, player) and banter.availableSpeaker(record, player, current, 10) then
            local spoke, _, receipt = emit(record.actor, "question", lines[visit.traderId].question)
            if spoke then
                local orders = command(record.actor)
                local display = receipt and tonumber(receipt.displayUntil) or current + 2800
                social.chatted = true
                pendingChat = { visit = visit, merchant = actor, speakerId = record.id,
                    commandSerial = orders and orders.commandSerial,
                    replyAt = math.max(current + 1800, display), expiresAt = current + 10000 }
                banter.spendBudget(current)
                return
            end
        end
    end
end

function Social.archive(visit, hour)
    nextVoiceAt[visit.id] = nil
    Social.interrupt(visit)
    local social = flags(visit)
    hour = hour or worldHour()
    if pendingBark and pendingBark.visit == visit then pendingBark = nil end
    if not hour or not social.witnessId or social.noticeDelivered then return nil end
    return { id = visit.id, traderId = visit.traderId, phase = "departed",
        social = { witnessId = social.witnessId, noticeExpiresAt = hour + 24 } }
end

function Social.pending(visit, hour)
    local social = visit and visit.social
    hour = hour or worldHour()
    local expires = social and tonumber(social.noticeExpiresAt)
    local valid = expires ~= nil and hour ~= nil and hour <= expires
        and social.witnessId ~= nil and social.noticeDelivered ~= true
    if not valid and visit then nextVoiceAt[visit.id] = nil end
    return valid
end

function Social.tick(visit, actor, player, current, hour)
    if not visit or not lines[visit.traderId] then return false end
    if not awake(player) then
        Social.interrupt(visit)
        return false
    end
    current = current or U().nowMs()
    if visit.phase == "departed" then
        return Social.pending(visit, hour) and deliverNotice(visit, player, current)
    end
    if visit.phase ~= "trading" or not awake(actor) or call(actor, "getVehicle") ~= nil then
        Social.interrupt(visit)
        return false
    end
    if tradeOpen(visit) then Social.interrupt(visit) end
    local social = flags(visit)
    if activeId == visit.id and current < (nextActiveAt or 0) then return false end
    activeId, nextActiveAt = visit.id, current + 750
    if not social.witnessId then
        local seen = witness(visit, actor, player)
        if seen then social.witnessId = seen.id end
    end
    if deliverNotice(visit, player, current) then return true end
    if pendingBark and pendingBark.visit == visit then
        if not near(actor, player, 10) then pendingBark = nil
        elseif not speaking(actor, current) then
            local event = pendingBark.event
            return Social.bark(visit, actor, event, player)
        end
        return false
    end
    if tradeOpen(visit) then return false end
    if not pendingChat and not social.said_offer and not social.said_sold
        and Social.bark(visit, actor, "greeting", player) then return true end
    chatPulse(visit, actor, player, current)
    return false
end

function Social.reset()
    nextVoiceAt, pendingChat, pendingBark, activeId, nextActiveAt = {}, nil, nil, nil, nil
    -- Keep receipt GUIDs monotonic across world resets in the same game process.
    return true
end

return Social
