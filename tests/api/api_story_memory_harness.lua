-- SPDX-License-Identifier: MIT
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not same(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

function LFTestRememberStory(owner, other, record, unavailable, player, said, check)
    local SC = LivingFellows
    local actor, id = record.actor, record.id
    local commands, relationship = SC.Commands, SC.Relationship
    local function state() return commands.peek(actor) end
    local function newest() return state().memories[#state().memories] end
    check(select(2, owner.companions.remember(unavailable.id, "A line.")) == "companion_not_found",
        "only recruited companions remember stories")
    local square = actor.square
    actor.square = nil
    check(select(2, owner.companions.remember(id, "A line.")) == "companion_unavailable",
        "an unavailable companion refuses a memory")
    actor.square = square
    local _, why, path = owner.companions.remember(id, string.rep("x", 190))
    check(why == "memory_invalid" and path == "text", "invalid memory identifies its text")
    local live = state()
    live.memories = {}
    for index = 1, SC.Config.get("maxMemories") do
        live.memories[index] = { kind = "shadow", text = "Old " .. index, at = index, impact = 1 }
    end
    local before = assert(SC.StableValue.copyStrict(live, { maxDepth = 12, maxEntries = 8192 }))
    check(owner.companions.remember(id, { translate = "UI_Gate" }) == true, "remember translated text")
    local after = assert(SC.StableValue.copyStrict(state(), { maxDepth = 12, maxEntries = 8192 }))
    local added = table.remove(after.memories)
    check(same(before, after), "remember changes only the list and keeps all ordinary memories")
    check(added.kind == "addon_story" and added.text == "Lock it." and added.source == "story.one"
        and added.impact == 0 and added.praised == false and added.at == SC_TEST_CLOCK, "stored story row")
    check(other.companions.remember(id, "Another owner's memory."), "second author can remember")
    local withOther = #state().memories
    assert(other.companions.remember(id, "Another owner's memory."))
    check(#state().memories == withOther, "repeat before the cap keeps the same list size")
    for index = 1, 8 do assert(owner.companions.remember(id, "Line " .. index)) end
    local memories = state().memories
    check(#memories == #before.memories + 9 and memories[#before.memories + 1].source == "story.two"
        and memories[#before.memories + 2].text == "Line 1", "ninth memory evicts only its owner's oldest")
    SC_TEST_CLOCK = SC_TEST_CLOCK + 1
    assert(owner.companions.remember(id, "Line 1"))
    check(#state().memories == #memories and newest().text == "Line 1" and newest().at == SC_TEST_CLOCK,
        "repeat refreshes the row instead of adding one")
    relationship.noteSharedEvent(state(), "recent_stock", SC_TEST_CLOCK, "known_event")
    check(#state().memories == #memories and state().memories[1].text == "Old 2",
        "stock memory evicts only an old stock memory")
    local beforeStories = {}
    for index, memory in ipairs(state().memories) do beforeStories[index] = SC.GameplayUtil.copyShallow(memory) end
    -- An add-on's story between two of the same event starts no second row.
    assert(owner.companions.remember(id, "Line 2"))
    local rows, runAt = #state().memories, SC_TEST_CLOCK + 1000
    relationship.noteSharedEvent(state(), "recent_stock", runAt, "second_event")
    local known = 0
    for _, memory in ipairs(state().memories) do
        if memory.kind == "recent_stock" then known = known + 1 end
    end
    check(#state().memories == rows and known == 1 and newest().kind == "recent_stock" and newest().at == runAt
        and newest().eventId == "second_event" and state().memories[rows - 1].text == "Line 2",
        "the same event after a story refreshes its row and becomes the latest")
    relationship.noteSharedEvent(state(), "other_stock", runAt, "third_event")
    assert(owner.companions.remember(id, "Line 2"))
    relationship.noteSharedEvent(state(), "recent_stock", runAt, "fourth_event")
    check(newest().eventId == "fourth_event" and state().memories[#state().memories - 1].text == "Line 2",
        "another event in between still starts a new row")
    -- Back to the list the checks below count on.
    state().memories = beforeStories
    local recentBefore = newest()
    -- Refuse after writeStable has updated actor mod-data and the registry's state.
    local stableBefore, liveBefore, dataBefore = record.state, state(), actor.modData.SC_Memories
    record.memories = nil
    setmetatable(record, { __newindex = function(target, key, value)
        if key == "memories" then error("fixture write refused") end
        rawset(target, key, value)
    end })
    check(select(2, owner.companions.remember(id, "Must roll back.")) == "companion_unavailable",
        "failed memory commit refuses")
    setmetatable(record, nil)
    check(record.state == stableBefore and state() == liveBefore and actor.modData.SC_Memories == dataBefore
        and newest() == recentBefore, "failed write restores both stores and live state")
    local ordered = owner.companions.order(id, "stay")
    local memoryAfterOrder = state().memories[#memories - 1]
    check(ordered and memoryAfterOrder and memoryAfterOrder.text == "Line 1",
        "an immediate API order keeps the memory")

    -- Real Commands/Relationship/Dialogue; the fixture replaces the native
    -- conversation approach and overhead channel to control the speech receipt.
    local ready, recalls = nil, 0
    local originalBegin, originalAccess, originalInteraction = SC.Positioning.beginConversation,
        SC.Navigation.conversationAccess, SC.Interaction
    SC.Positioning.beginConversation = function(_, _, options) ready = options.onReady; return true end
    SC.Navigation.conversationAccess = function() return true end
    SC.Interaction = { begin = function() end, state = function() return { action = "memory", state = "approaching" } end,
        finish = function() return false end }
    local originalPrepare = SC.Recall.prepare
    SC.Recall.prepare = function() recalls = recalls + 1; return "Stock recall." end
    local function ask()
        assert(commands.issue(id, "memory", nil, player))
        check(ready ~= nil, "Talk stages its response")
        return ready()
    end
    actor.refuseSpeech = true
    check(not ask() and state().memories[#memories - 1].told == nil and recalls == 0,
        "refused line leaves story untold and ahead of recall")
    actor.refuseSpeech = false
    check(ask() and said[#said].line == "Line 1" and state().memories[#memories - 1].told == true
        and record.state.personality.memories[#memories - 1].told == true,
        "spoken story marks and saves the receipt")
    for index = 8, 2, -1 do check(ask() and said[#said].line == "Line " .. index, "untold stories come first") end
    check(ask() and said[#said].line == "Another owner's memory." and recalls == 0,
        "untold second author's story also comes before recall")
    check(ask() and said[#said].line == "Stock recall." and recalls == 1, "returns to stock recall")
    assert(owner.companions.remember(id, "Line 1"))
    check(newest().told == true, "refresh preserves a previously told receipt")
    SC.Recall.prepare = function() end
    check(ask() and said[#said].line == relationship.memoryText(recentBefore),
        "returns to stock fallback when recall has no line")
    local kept = state().memories
    state().memories = { kept[#kept] }
    check(ask() and said[#said].line == "Line 1", "a told story comes up again when nothing else is left")
    state().memories = kept
    local journal = SC.Journal.build(actor, state(), {})
    check(journal.memories[1].text == "Line 1" and journal.relationship.reasons[1] ~= "Line 1",
        "the journal shows the story without treating it as a relationship reason")
    SC.Recall.prepare = originalPrepare
    SC.Interaction = originalInteraction
    SC.Positioning.beginConversation, SC.Navigation.conversationAccess = originalBegin, originalAccess
end
