-- SPDX-License-Identifier: MIT

local gifts = LivingFellows.CompanionGifts
local clock, day = 100000, 30
local function inventory()
    local result = { items = {} }
    function result:contains(item)
        for _, value in ipairs(self.items) do if value == item then return true end end
        return false
    end
    return result
end
local actor = { id = "gift-companion", inventory = inventory(), data = {} }
local player = { id = "gift-player", inventory = inventory(), data = {} }
function actor:getInventory() return self.inventory end
function actor:getModData() return self.data end
function actor:getPrimaryHandItem() return nil end
function actor:getSecondaryHandItem() return nil end
function actor:isEquippedClothing() return false end
function player:getInventory() return self.inventory end
function player:getModData() return self.data end
function player:getVehicle() return nil end
function player:isAsleep() return false end
function player:isAiming() return false end
getGameTime = function()
    return { getWorldAgeHours = function() return day * 24 end }
end

local state = { recruited = true, order = "base_duty", trust = 85,
    bond = 85, care = {} }
local speech, dialog, conversation, held = {}, nil, nil, nil
local faults, saves, releases, reports, offers = {}, {}, {}, {}, {}
local moves, closeCalls, staySerial = 0, 0, 0
LivingFellows.Diagnostics = { report = function(...)
    reports[#reports + 1] = { ... }
end }
LivingFellows.GameplayUtil = {
    isValidActor = function(value) return value == actor or value == player end,
    call = function(value, name, ...)
        local method = value and value[name]
        if type(method) ~= "function" then return nil, false end
        local ok, result = pcall(method, value, ...)
        return result, ok
    end,
    sameFloor = function() return true end,
    distance = function() return 2 end,
    nowMs = function() return clock end,
    stableHash = function() return 0 end,
    nameOf = function() return "Player" end,
    idOf = function(value) return value.id end,
    inventory = function(value) return value.inventory end,
    inventoryItemsDeep = function(value)
        if faults.itemChoice then error("fixture item choice") end
        return value.items
    end,
    itemType = function(value) return value.fullType end,
    itemName = function(value) return value.fullType end,
    containerContainsIdentity = function(container, item) return container:contains(item) end,
    addItem = function(container, fullType)
        local value = { fullType = fullType, container = container, data = {} }
        function value:getContainer() return self.container end
        function value:getModData() return self.data end
        function value:isFavorite() return false end
        container.items[#container.items + 1] = value
        return value
    end,
    transferItemVerified = function(source, destination, item)
        if not source:contains(item) then return false, "source_missing" end
        for index, value in ipairs(source.items) do
            if value == item then table.remove(source.items, index) break end
        end
        destination.items[#destination.items + 1] = item
        item.container = destination
        moves = moves + 1
        return true, "transferred"
    end,
}
LivingFellows.BaseLife = {
    isInside = function() return true end,
    jobFor = function() return nil end,
}
LivingFellows.Senses = { cached = function()
    return { threatCount = 0, immediateCount = 0, pressure = 0,
        player = { danger = 0 } }
end }
LivingFellows.Relationship = { score = function() return 85 end }
LivingFellows.Commands = {
    peek = function() return state end,
    persist = function()
        saves[#saves + 1] = { state = state, day = state.care.lastSocialGiftDay,
            playerDay = player.data.SC_LastSocialGiftDay }
        if faults.stateDuringSave then state = faults.stateDuringSave end
        if faults.throwSave then error("fixture save threw") end
        if faults.refuseSave then return false, "fixture save refused" end
        return true
    end,
    isTemporaryStay = function() return held ~= nil end,
    beginTemporaryStay = function(_, reason)
        if held then return held, "already_held" end
        staySerial = staySerial + 1
        held = { actor = actor, serial = staySerial, reason = reason, originalOrder = state.order }
        return held, "temporary_stay"
    end,
    endTemporaryStay = function(_, token)
        assert(token ~= nil, "gift tried to clear every kind of Stay")
        releases[#releases + 1] = { token = token, held = held }
        if not held then return true, "superseded_by_command" end
        if token ~= held then return false, "temporary_stay_token_mismatch" end
        held = nil
        return true
    end,
}
LivingFellows.Positioning = {
    activeConversation = function() return conversation end,
    beginConversation = function(_, _, options)
        conversation = options
        return true, "conversation_staged"
    end,
    cancelConversation = function(_, reason)
        local old = conversation
        conversation = nil
        if old and old.onCancel then old.onCancel(reason) end
    end,
}
LivingFellows.UI = {
    canOpenGiftOffer = function() return dialog == nil end,
    openGiftOffer = function(_, item)
        offers[#offers + 1] = { item = item, token = held }
        if faults.refuseOpen then return false, "fixture UI refused" end
        dialog = item
        if faults.cancelVisibleDialog then faults.cancelVisibleDialog(item) end
        if faults.throwOpen then error("fixture open threw after exposing the dialog") end
        return true
    end,
    closeGiftOffer = function()
        closeCalls = closeCalls + 1
        dialog = nil
        if faults.throwClose then error("fixture close threw") end
        return true
    end,
}
LivingFellows.Dialogue = {
    lastSpokenAt = function() return -math.huge end,
    say = function(_, topic)
        speech[#speech + 1] = topic
        if faults.speech then error("fixture speech threw") end
        return true
    end,
}

local record = { id = actor.id, actor = actor, recruited = true }
local started = gifts.pulse(player, { record })
assert(started == true and conversation ~= nil and #actor.inventory.items == 0,
    "rare camp offer did not stage a real approach before creating an item")
assert(conversation.onReady() == true and gifts.current() ~= nil and dialog ~= nil,
    "arrival did not open the centered gift offer")
local item = gifts.current().item
assert(actor.inventory:contains(item) and not player.inventory:contains(item)
    and speech[#speech] == "gift.offer" and state.care.lastSocialGiftDay == day
    and held ~= nil,
    "offered item left the companion before acceptance or did not persist cooldown")
local accepted = gifts.accept(actor, player)
assert(accepted == true and player.inventory:contains(item)
    and not actor.inventory:contains(item) and dialog == nil and held == nil,
    "accept did not transfer the exact item once")
assert(gifts.pulse(player, { record }) == false,
    "another gift appeared on the same day")

day = day + 21
conversation = nil
local second = gifts.pulse(player, { record })
assert(second == true and conversation.onReady() == true,
    "a later rare opportunity did not stage a second offer")
local declinedItem = gifts.current().item
assert(gifts.decline(actor, player) == true
    and actor.inventory:contains(declinedItem)
    and not player.inventory:contains(declinedItem) and dialog == nil and held == nil,
    "declining a gift did not leave the exact item with its owner")

day = day + 21
conversation = nil
assert(gifts.pulse(player, { record }) == true and conversation.onReady() == true,
    "third offer was not staged")
local stolen = gifts.current().item
assert(LivingFellows.GameplayUtil.transferItemVerified(
    actor.inventory, player.inventory, stolen), "test could not move offered item")
assert(gifts.accept(actor, player) == false and gifts.current() == nil
    and player.inventory:contains(stolen) and held == nil,
    "an item moved to another owner must cancel the gift, not transfer it again")

day = day + 21
conversation = nil
assert(gifts.pulse(player, { record }) == true and conversation.onReady() == true,
    "fourth offer was not staged")
local bagGift = gifts.current().item
local bagItem = { container = actor.inventory }
function bagItem:getContainer() return self.container end
local bag = inventory()
function bag:getContainingItem() return bagItem end
actor.inventory.items[#actor.inventory.items + 1] = bagItem
assert(LivingFellows.GameplayUtil.transferItemVerified(
    actor.inventory, bag, bagGift), "test could not move offer into donor bag")
assert(gifts.accept(actor, player) == true
    and player.inventory:contains(bagGift) and not bag:contains(bagGift),
    "the same donor may gift an item moved between their own bags")
gifts.reset()
-- Match the real Positioning callback order, including the rejected callback
-- asking the original conversation to release itself. The dedicated gameplay
-- integration also drives the native-facing Positioning controller.
local function arrive()
    local callback = assert(conversation.onReady)
    conversation.onReady = nil
    local called, accepted = pcall(callback)
    if not called or accepted ~= true then
        LivingFellows.Positioning.cancelConversation(actor, "conversation_rejected")
        return false
    end
    conversation.onCancel = nil
    return true
end

local function stage()
    assert(gifts.current() == nil and dialog == nil and held == nil, "prior gift did not settle")
    day = day + 21
    conversation = nil
    assert(gifts.pulse(player, { record }), "test failed to stage a later gift")
    return assert(conversation)
end

local function sameItem(item, owner, other)
    local count = 0
    for _, value in ipairs(owner.items) do if value == item then count = count + 1 end end
    return count == 1 and not other:contains(item) and item:getContainer() == owner
end

do
    stage()
    local dayBefore, playerDayBefore = state.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay
    local closesBefore, releasesBefore, savesBefore, movesBefore = closeCalls, #releases, #saves, moves
    local visible
    -- Cancel while the dialog is visible and Ready is still running. On a
    -- successful return Positioning drops the conversation's cancel callback.
    faults.cancelVisibleDialog = function(item)
        local offer = gifts.current()
        visible = dialog == item and offer and offer.item == item and held ~= nil
        LivingFellows.Positioning.cancelConversation(actor, "conversation_interrupted_by_danger")
    end
    assert(not arrive(), "a cancelled opening cannot report a valid arrival")
    faults.cancelVisibleDialog = nil
    local cancelled = offers[#offers]
    assert(visible and conversation == nil and gifts.current() == nil
        and dialog == nil and closeCalls == closesBefore + 1
        and held == nil and #releases == releasesBefore + 1
        and releases[#releases].token == cancelled.token,
        "cancelling a visible gift must close its dialog and release its exact Stay")
    assert(sameItem(cancelled.item, actor.inventory, player.inventory) and moves == movesBefore
        and #saves == savesBefore and state.care.lastSocialGiftDay == dayBefore
        and player.data.SC_LastSocialGiftDay == playerDayBefore,
        "cancelling a visible gift must preserve the item and leave both cooldowns unchanged")
end

stage()
local oldDay, oldPlayerDay, oldMoves = state.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay, moves
local oldReports, oldReleases = #reports, #releases
faults.throwOpen = true
assert(not arrive(), "a thrown open cannot report a valid arrival")
faults.throwOpen = nil
local unshown = offers[#offers]
assert(gifts.current() == nil and held == nil and dialog == nil
    and #releases == oldReleases + 1 and releases[#releases].token == unshown.token,
    "thrown opening must clear the matching offer and release its exact Stay")
assert(sameItem(unshown.item, actor.inventory, player.inventory) and moves == oldMoves
    and state.care.lastSocialGiftDay == oldDay and player.data.SC_LastSocialGiftDay == oldPlayerDay
    and #reports > oldReports, "a failed opening leaves the exact item and cooldowns unchanged and reports the error")

stage()
oldDay, oldPlayerDay, oldMoves = state.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay, moves
oldReleases = #releases
local beforeRefusalSave = #saves
faults.refuseOpen = true
assert(not arrive(), "ordinary UI refusal rejects the gift")
faults.refuseOpen = nil
local refused = offers[#offers]
assert(gifts.current() == nil and held == nil and dialog == nil
    and #releases == oldReleases + 1 and releases[#releases].token == refused.token
    and sameItem(refused.item, actor.inventory, player.inventory) and moves == oldMoves
    and state.care.lastSocialGiftDay == oldDay and player.data.SC_LastSocialGiftDay == oldPlayerDay
    and #saves == beforeRefusalSave,
    "an ordinary refusal releases Stay and keeps the exact gift and both cooldowns")

for _, fault in ipairs({ "itemChoice", "speech", "throwSave" }) do
    stage()
    oldDay, oldPlayerDay, oldMoves = state.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay, moves
    oldReports, oldReleases = #reports, #releases
    local donorCount = #actor.inventory.items
    faults[fault] = true
    assert(not arrive(), "a thrown step cannot finish the approach: " .. fault)
    faults[fault] = nil
    assert(gifts.current() == nil and held == nil and dialog == nil
        and state.care.lastSocialGiftDay == oldDay and player.data.SC_LastSocialGiftDay == oldPlayerDay
        and moves == oldMoves and #actor.inventory.items == donorCount
        and #reports > oldReports and #releases == oldReleases + 1
        and releases[#releases].token.serial == staySerial,
        "each thrown step releases only the acquired Stay and preserves the gift: " .. fault)
end

stage()
assert(arrive(), "close failure test stages an otherwise valid offer")
local closeGift, closeToken = gifts.current().item, held
oldMoves, oldReports, oldReleases = moves, #reports, #releases
local beforeClose = closeCalls
faults.throwClose = true
local closeCalled, closeAccepted, closeReason, transferred = pcall(gifts.accept, actor, player)
faults.throwClose = nil
assert(closeCalled and closeAccepted and closeReason == "gift_accepted" and transferred == closeGift
    and gifts.current() == nil and held == nil and #releases == oldReleases + 1
    and releases[#releases].token == closeToken and closeCalls == beforeClose + 1,
    "thrown closing must release the exact Stay and preserve the committed acceptance")
assert(#reports > oldReports and sameItem(closeGift, player.inventory, actor.inventory) and moves == oldMoves + 1,
    "a thrown closing reports the UI failure after transferring the exact item once")
assert(not gifts.accept(actor, player) and not gifts.decline(actor, player)
    and moves == oldMoves + 1 and #releases == oldReleases + 1 and closeCalls == beforeClose + 1,
    "retrying committed UI callbacks cannot transfer or release twice")

local function commandState(order, lastDay)
    return { recruited = true, order = order, trust = 85, bond = 85, care = { lastSocialGiftDay = lastDay } }
end

stage()
local beforeReplacing = state
oldDay, oldPlayerDay, oldMoves = beforeReplacing.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay, moves
local duringApproach = commandState("base_duty", day - 18)
state = duringApproach
local saveCount = #saves
assert(arrive() and #saves == saveCount + 1 and saves[#saves].state == duringApproach
    and saves[#saves].day == day and saves[#saves].playerDay == oldPlayerDay
    and duringApproach.care.lastSocialGiftDay == day and beforeReplacing.care.lastSocialGiftDay == oldDay
    and player.data.SC_LastSocialGiftDay == day and held ~= nil,
    "a state replacement during approach commits to the current state and only then stamps the player")
local stateGift = gifts.current().item
assert(gifts.decline(actor, player) and sameItem(stateGift, actor.inventory, player.inventory) and moves == oldMoves,
    "the state replacement does not duplicate the declined gift")

stage()
beforeReplacing = state
oldDay, oldPlayerDay, oldMoves = beforeReplacing.care.lastSocialGiftDay, player.data.SC_LastSocialGiftDay, moves
local commitCandidate, replacementAtWrite = commandState("base_duty", day - 19), commandState("base_duty", day - 23)
state = commitCandidate
oldReleases = #releases
saveCount = #saves
faults.refuseSave, faults.stateDuringSave = true, replacementAtWrite
assert(not arrive(), "refused persistence rejects the offer")
faults.refuseSave, faults.stateDuringSave = nil, nil
local refusedSave = offers[#offers]
assert(#saves == saveCount + 1 and saves[#saves].state == commitCandidate and saves[#saves].day == day
    and saves[#saves].playerDay == oldPlayerDay and state == replacementAtWrite
    and beforeReplacing.care.lastSocialGiftDay == oldDay and commitCandidate.care.lastSocialGiftDay == day - 19
    and replacementAtWrite.care.lastSocialGiftDay == day - 23 and player.data.SC_LastSocialGiftDay == oldPlayerDay,
    "a refused save rolls back the same state it attempted to write, even if another state replaces it")
assert(gifts.current() == nil and dialog == nil and held == nil
    and #releases == oldReleases + 1 and releases[#releases].token == refusedSave.token
    and sameItem(refusedSave.item, actor.inventory, player.inventory) and moves == oldMoves,
    "refused persistence releases its Stay without transferring or dropping the selected item")

local duplicate = stage().onReady
assert(arrive(), "duplicate callback test stages a valid offer")
local live, liveToken = assert(gifts.current()), held
oldReleases, saveCount, oldMoves = #releases, #saves, moves
local openedCount, speechCount = #offers, #speech
assert(pcall(duplicate) and gifts.current() == live and held == liveToken and dialog == live.item
    and #releases == oldReleases and #saves == saveCount and #offers == openedCount and #speech == speechCount
    and moves == oldMoves, "a duplicate Ready neither opens again nor releases its existing offer")
assert(gifts.accept(actor, player) and not gifts.accept(actor, player) and moves == oldMoves + 1
    and sameItem(live.item, player.inventory, actor.inventory), "a duplicate Ready still leaves one exact transfer")

stage()
assert(arrive(), "replacement order test stages a valid offer")
live, liveToken, oldReleases, oldMoves = gifts.current(), held, #releases, moves
-- A real command which changes the original order supersedes its temporary
-- Stay in Commands. The gift still holds its original identity for cleanup.
state.order, held = "follow", nil
assert(gifts.decline(actor, player) and state.order == "follow" and not held
    and gifts.current() == nil and #releases == oldReleases + 1 and releases[#releases].token == liveToken
    and sameItem(live.item, actor.inventory, player.inventory) and moves == oldMoves,
    "a superseding order survives exact cleanup of the preceding gift")

stage()
assert(arrive(), "replacement token test stages a valid offer")
live, liveToken, oldReleases, oldMoves = gifts.current(), held, #releases, moves
state.order, held = "base_duty", nil
local foreign = assert(LivingFellows.Commands.beginTemporaryStay(actor, "inventory"))
assert(pcall(gifts.decline, actor, player) and gifts.current() == nil and dialog == nil and held == foreign
    and #releases == oldReleases + 1 and releases[#releases].token == liveToken and releases[#releases].held == foreign
    and sameItem(live.item, actor.inventory, player.inventory) and moves == oldMoves,
    "a stale gift token never releases the inventory's replacement Stay")
assert(LivingFellows.Commands.endTemporaryStay(actor, foreign), "the fixture can close its own inventory hold")

local oldConversation = stage()
local staleReady, staleCancel = oldConversation.onReady, oldConversation.onCancel
LivingFellows.Positioning.cancelConversation(actor, "fixture_replaced_approach")
stage()
assert(arrive(), "an older cancelled approach does not block a new offer")
live, liveToken, oldReleases, saveCount = gifts.current(), held, #releases, #saves
beforeClose, oldMoves = closeCalls, moves
assert(pcall(staleReady) and gifts.current() == live and held == liveToken and dialog == live.item
    and #releases == oldReleases and closeCalls == beforeClose and #saves == saveCount,
    "a stale Ready must leave the newer offer, dialog, and exact Stay alone")
assert(pcall(staleCancel, "fixture_stale_cancel") and gifts.current() == live and held == liveToken and dialog == live.item
    and #releases == oldReleases and closeCalls == beforeClose and #saves == saveCount,
    "a stale Cancel must leave the newer offer, dialog, and exact Stay alone")
assert(gifts.accept(actor, player) and not gifts.accept(actor, player) and moves == oldMoves + 1
    and sameItem(live.item, player.inventory, actor.inventory) and held == nil and dialog == nil,
    "the newer gift completes its one exact transfer after both stale callbacks")
gifts.reset()
SC_TEST_REPORT = "COMPANION_GIFTS_PASS exact custody, save rollback, dialog faults, live cancellation, and stale callbacks"
