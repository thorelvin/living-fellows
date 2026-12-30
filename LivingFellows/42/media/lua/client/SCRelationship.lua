-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Dialogue and type(require) == "function" then pcall(require, "SCDialogue") end
if not SC.Background and type(require) == "function" then pcall(require, "SCBackground") end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end

SC.Relationship = SC.Relationship or {}
local Relationship = SC.Relationship
local observations = setmetatable({}, { __mode = "k" })

local validEmotes = {
    wavehi = true, wavebye = true, clap = true, thumbsup = true, thankyou = true,
    insult = true, stop = true, surrender = true, thumbsdown = true,
    followme = true, comehere = true, yes = true, no = true, shrug = true,
    undecided = true, ceasefire = true, signalok = true, moveout = true,
    freeze = true, followbehind = true, signalfire = true, comefront = true,
    salute = true,
}

local function U()
    return SC.GameplayUtil
end

local function clamp(value, low, high)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then value = low end
    if value < low then return low end
    if value > high then return high end
    return value
end

local function copyMap(source)
    local result = {}
    local count = 0
    if type(source) == "table" then
        for key, value in pairs(source) do
            if (type(key) == "string" or type(key) == "number")
                and (type(value) == "string" or type(value) == "number"
                    or type(value) == "boolean") then
                result[key] = value
                count = count + 1
                if count >= 64 then break end
            end
        end
    end
    return result
end

local function copyCare(source)
    if source == nil then return {} end
    local stable = SC.StableValue
    if type(source) ~= "table" or not stable or type(stable.copyStrict) ~= "function" then
        error("relationship_care_copy_unavailable")
    end
    local copied, reason = stable.copyStrict(source, {
        maxDepth = 4, maxEntries = 512, path = "$.relationship.care",
    })
    if not copied then error("relationship_care_copy_failed: " .. tostring(reason)) end
    return copied
end

local function replaceArguments(value, arguments)
    local result = tostring(value or "")
    for index, argument in ipairs(arguments or {}) do
        result = string.gsub(result, "%%" .. tostring(index), tostring(argument))
    end
    return result
end

local function text(key, fallback, ...)
    local arguments = { ... }
    return U().text(key, replaceArguments(fallback, arguments), unpack(arguments))
end

local function varied(actor, topic, fallback, arguments, state, options)
    options = type(options) == "table" and options or {}
    options.state, options.fallback = state, fallback
    if SC.Dialogue and type(SC.Dialogue.choose) == "function" then
        local line, detail = SC.Dialogue.choose(actor, topic, nil, arguments, options)
        if type(line) == "string" and line ~= "" then return line, detail end
    end
    return replaceArguments(fallback, arguments)
end

local function voicedReply(actor, topic, fallback, state, emote, changed)
    local line, detail = varied(actor, topic, fallback, nil, state)
    return line, emote, changed, nil, detail and detail.folk and { topic = topic, folk = detail.folk } or nil
end

local function backgroundFor(actor, source)
    local seed = actor and U().idOf(actor) or "survivor"
    if SC.Background and type(SC.Background.initialize) == "function" then
        return SC.Background.initialize(seed, source)
    end
    source = type(source) == "table" and source or {}
    return source
end

function Relationship.initialize(actor, state)
    if type(state) ~= "table" then return nil end
    state.trust = clamp(state.trust, 0, 100)
    state.bond = clamp(state.bond, 0, 100)
    state.morale = clamp(state.morale == nil and 55 or state.morale, 0, 100)
    state.stress = clamp(state.stress == nil and 12 or state.stress, 0, 100)
    state.memories = type(state.memories) == "table" and state.memories or {}
    state.background = backgroundFor(actor, state.background)
    state.care = copyCare(state.care)
    state.reveals = copyMap(state.reveals)
    state.timeTogetherMs = math.max(0, tonumber(state.timeTogetherMs) or 0)
    return state
end

function Relationship.isEmote(name)
    return type(name) == "string" and validEmotes[name] == true
end

function Relationship.playEmote(actor, emote)
    if not actor or not Relationship.isEmote(emote) then return false, "invalid_emote" end
    local accepted = U().move(actor, "walk", {
        action = "hand_signal",
        emote = emote,
        humanAnimationOnly = true,
    })
    return accepted == true, accepted == true and "emote_started" or "emote_rejected"
end

function Relationship.tier(state)
    state = type(state) == "table" and state or {}
    local score = Relationship.score(state)
    if score >= 80 then return "family" end
    if score >= 55 then return "close" end
    if score >= 30 then return "trusted" end
    if score >= 10 then return "ally" end
    return "cautious"
end

function Relationship.score(state)
    state = type(state) == "table" and state or {}
    return clamp(state.trust, 0, 100) * 0.55 + clamp(state.bond, 0, 100) * 0.45
end

-- Stage boundaries are unchanged. Progress describes the whole relationship,
-- not just trust, and never promises recruitment from a household.
function Relationship.progress(state)
    local score = Relationship.score(state)
    local steps = { { 0, "cautious" }, { 10, "ally" }, { 30, "trusted" },
        { 55, "close" }, { 80, "family" } }
    for index = #steps, 1, -1 do
        if score >= steps[index][1] then
            local nextStep = steps[index + 1]
            return { stage = steps[index][2], nextStage = nextStep and nextStep[2],
                fraction = nextStep and (score - steps[index][1])
                    / (nextStep[1] - steps[index][1]) or 1 }
        end
    end
end

local function earnedThresholdDelta(state, context, configKey, lowScore)
    context = type(context) == "table" and context or {}
    if context.playerRequested ~= true then return 0 end
    local cap = U().config(configKey)
    local score = Relationship.score(state)
    local delta
    if lowScore == 0 then
        delta = math.max(0, (score - 25) / 75) * cap
    else
        delta = ((score - 50) / 50) * cap
    end
    if (tonumber(context.escapeCount) or 0) <= 0
        or (tonumber(context.support) or 0) <= 0 then
        delta = math.min(0, delta)
    end
    return clamp(delta, -cap, cap)
end

--- A request means more when it comes from somebody the survivor trusts. This
--- is deliberately absent from autonomous engagements and can never create an
--- escape route or supporting ally that the tactical model did not find.
function Relationship.overrunThresholdDelta(state, context)
    return earnedThresholdDelta(state, context,
        "combatRelationshipOverrunModifierCap", -1)
end

--- A repeated Focus is a push. Its extra tactical effect is earned entirely by
--- trust/bond, and is zero for a cautious relationship.
function Relationship.pushThresholdDelta(state, context)
    context = type(context) == "table" and context or {}
    if context.pushed ~= true then return 0 end
    context.playerRequested = true
    return earnedThresholdDelta(state, context, "combatPushOverrunModifierCap", 0)
end

function Relationship.mood(state)
    state = type(state) == "table" and state or {}
    local stress = clamp(state.stress, 0, 100)
    local morale = clamp(state.morale == nil and 55 or state.morale, 0, 100)
    if stress >= 72 then return "shaken" end
    if morale <= 25 then return "low" end
    if stress >= 42 then return "uneasy" end
    if clamp(state.bond, 0, 100) >= 70 then return "loyal" end
    if morale >= 72 then return "hopeful" end
    return "steady"
end

local function latestMemory(state, predicate)
    local memories = type(state) == "table" and state.memories or nil
    if type(memories) ~= "table" then return nil end
    for index = #memories, 1, -1 do
        local memory = memories[index]
        if type(memory) == "table" and (not predicate or predicate(memory)) then return memory end
        if not predicate and memory ~= nil then return memory end
    end
    return nil
end

local memoryText = {
    help_food = { "IGUI_SC_Memory_HelpFood", "You gave me food when I was hungry." },
    help_water = { "IGUI_SC_Memory_HelpWater", "You gave me drinking water when I needed it." },
    recruited = { "IGUI_SC_Memory_Recruited", "You asked me to come with you. I remember deciding I did not want to face this alone." },
    treatment = { "IGUI_SC_Memory_Treatment", "You stayed close when I was hurt and helped me get patched up." },
    meal = { "IGUI_SC_Memory_Meal", "You made sure I had something to eat when I needed it." },
    drink = { "IGUI_SC_Memory_Drink", "You made sure I had water when I was running dry." },
    shared_escape = { "IGUI_SC_Memory_Escape", "We got out together when things were closing in. I have not forgotten that." },
    rescued_player = { "IGUI_SC_Memory_Rescue", "I helped pull the danger away from you. We made it through." },
    companion_hurt = { "IGUI_SC_Memory_Hurt", "I got hurt while we were together. I was scared, but you did not leave." },
    player_helped = { "IGUI_SC_Memory_HelpedPlayer", "You were hurt, and I did what I could to help you." },
    background = { "IGUI_SC_Memory_Background", "You took the time to ask who I was before all this." },
    worked = { "IGUI_SC_Memory_Worked", "I used the quiet time to keep our gear and supplies in shape." },
    goal_completed = { "IGUI_SC_Memory_GoalCompleted", "We managed something that mattered to me." },
    combat_push = { "IGUI_SC_Memory_CombatPush", "You pushed me to take a fight I did not want." },
    combat_push_succeeded = { "IGUI_SC_Memory_CombatPushSucceeded", "You pushed me, and I got us through it." },
    combat_push_injury = { "IGUI_SC_Memory_CombatPushInjury", "You pushed me into that fight, and I got hurt." },
    player_hit_warning = { "IGUI_SC_Memory_PlayerHitWarning", "You hit me. I warned you to watch your swing." },
    player_hit_angered = { "IGUI_SC_Memory_PlayerHitAngered", "You hit me again. I do not feel safe standing close to you." },
    player_hit_last_warning = { "IGUI_SC_Memory_PlayerHitLastWarning", "You kept hitting me after I asked you to stop." },
    player_hit_hostile = { "IGUI_SC_Memory_PlayerHitHostile", "You attacked me four times. I fought back." },
    player_hit_ceasefire = { "IGUI_SC_Memory_PlayerHitCeasefire", "I stopped fighting when you were badly hurt, but I remember what happened." },
    player_hit_after_ceasefire = { "IGUI_SC_Memory_PlayerHitAfterCeasefire", "I spared you, and you attacked me again. There will be no second ceasefire." },
}

-- Shared-history events (SCCommunity) reach every companion who took part or
-- watched. Each kind needs its own line; without one the journal and Talk fell
-- back to the generic day-together line for every fight.
local sharedMemoryText = {
    combat_encounter = { "IGUI_SC_Memory_SharedFight", "We fought off the dead and lived through it." },
    alarm_fought_off = { "IGUI_SC_Memory_SharedAlarm", "The camp alarm went off, and we held the place." },
    expedition_homecoming = { "IGUI_SC_Memory_SharedHomecoming", "We made it back from a run together." },
    supply_run_completed = { "IGUI_SC_Memory_SharedSupplyRun", "The last supply run brought us home together." },
    supply_run_rough = { "IGUI_SC_Memory_SharedRoughRun", "The last run went badly." },
    promise_broken = { "IGUI_SC_Memory_SharedPromiseBroken", "The promised supply run never happened." },
    first_meeting = { "IGUI_SC_Memory_SharedFirstMeeting", "I remember meeting one of the others for the first time." },
    first_camp_night = { "IGUI_SC_Memory_SharedFirstCampNight", "I remember our first night in this camp." },
    survival_milestone = { "IGUI_SC_Memory_SharedMilestone", "We have lasted longer than I thought we would." },
    companion_bitten = { "IGUI_SC_Memory_SharedBitten", "Someone in our group got bitten. I keep coming back to it." },
    burial = { "IGUI_SC_Memory_SharedBurial", "We put someone in the ground and said what we could." },
    player_close_call = { "IGUI_SC_Memory_SharedCloseCall", "You nearly did not get free that time." },
    witnessed_injury = { "IGUI_SC_Memory_SharedInjury", "I watched someone get hurt." },
    encouraged = { "IGUI_SC_Memory_SharedEncouraged", "Someone took the time to steady me." },
    joy_shared = { "IGUI_SC_Memory_SharedJoy", "Someone's good mood lifted the room." },
    argument = { "IGUI_SC_Memory_SharedArgument", "That argument is still sitting with me." },
    reconciled = { "IGUI_SC_Memory_SharedReconciled", "We faced the problem instead of letting it grow." },
    social_fight = { "IGUI_SC_Memory_SharedSocialFight", "Things between us became physical." },
    breakdown_finished = { "IGUI_SC_Memory_SharedBreakdown", "The strain broke through for a while. It passed, but I remember it." },
    bottle_smashed = { "IGUI_SC_Memory_SharedBottle", "A bottle got smashed when the strain boiled over." },
    furniture_hit = { "IGUI_SC_Memory_SharedFurniture", "Someone took their anger out on the furniture." },
}

function Relationship.memoryText(memory)
    if type(memory) ~= "table" then
        if type(memory) == "string" and memory ~= "" then return memory end
        return text("IGUI_SC_Memory_None", "I do not have much to say about that yet.")
    end
    if type(memory.text) == "string" and memory.text ~= "" then return memory.text end
    if memory.kind == "companion_died" then
        return text("IGUI_SC_Memory_CompanionDied",
            "%1 died. I keep thinking about the time we had together.",
            type(memory.subjectName) == "string" and memory.subjectName or "Someone from our group")
    end
    if memory.kind == "goal_completed" and type(memory.objectiveKind) == "string"
        and SC.Objectives and type(SC.Objectives.label) == "function" then
        return text("IGUI_SC_Memory_GoalCompletedNamed", "We did it: %1.",
            SC.Objectives.label(memory.objectiveKind))
    end
    local specification = memoryText[memory.kind] or sharedMemoryText[memory.kind]
    if specification then return text(specification[1], specification[2]) end
    return text("IGUI_SC_Memory_Generic", "I remember us getting through another day together.")
end

function Relationship.recentMemory(state)
    return Relationship.memoryText(latestMemory(state))
end

function Relationship.rememberStory(state, source, line)
    local memories, oldest, count, memory = state.memories, nil, 0, nil
    for index, candidate in ipairs(memories) do
        if type(candidate) == "table" and candidate.kind == "addon_story" and candidate.source == source then
            oldest, count = oldest or index, count + 1
            if candidate.text == line then
                memory = table.remove(memories, index)
                break
            end
        end
    end
    if not memory then
        if count >= 8 then table.remove(memories, oldest) end
        memory = { kind = "addon_story", text = line, source = source, impact = 0, praised = false }
    end
    memory.at = math.max(0, math.floor(U().nowMs()))
    memories[#memories + 1] = memory
end

function Relationship.markStoryTold(state, receipt)
    local memory = latestMemory(state, function(candidate)
        return candidate.kind == "addon_story" and candidate.source == receipt.storySource
            and candidate.text == receipt.storyText
    end)
    if not memory or memory.told == true then return false end
    memory.told = true
    return true
end

local function recordEvent(state, kind, changes)
    if type(state) ~= "table" or type(kind) ~= "string" then return nil end
    Relationship.initialize(nil, state)
    changes = type(changes) == "table" and changes or {}
    local memory = {
        kind = kind,
        at = math.max(0, math.floor(tonumber(changes.at) or U().nowMs())),
        impact = tonumber(changes.impact) or 1,
        praised = false,
    }
    if type(changes.objectiveKind) == "string" then memory.objectiveKind = changes.objectiveKind end
    if type(changes.subjectId) == "string" then memory.subjectId = changes.subjectId end
    if type(changes.subjectName) == "string" then memory.subjectName = changes.subjectName end
    if type(changes.eventId)=="string" then memory.eventId=changes.eventId:sub(1,100) end
    if changes.witnessed ~= nil then memory.witnessed = changes.witnessed == true end
    local trustBefore, bondBefore = state.trust, state.bond
    state.memories[#state.memories + 1] = memory
    local maximum = U().config("maxMemories")
    if #state.memories > maximum then
        local count, oldest = 0, nil
        for index = #state.memories, 1, -1 do
            local candidate = state.memories[index]
            if type(candidate) ~= "table" or candidate.kind ~= "addon_story" then
                count = count + 1
                if count > maximum then oldest = index; break end
            end
        end
        if oldest then
            for index = oldest, 1, -1 do
                local candidate = state.memories[index]
                if type(candidate) ~= "table" or candidate.kind ~= "addon_story" then
                    table.remove(state.memories, index)
                end
            end
        end
    end
    state.trust = clamp((state.trust or 0) + (tonumber(changes.trust) or 0), 0, 100)
    state.bond = clamp((state.bond or 0) + (tonumber(changes.bond) or 0), 0, 100)
    state.morale = clamp((state.morale or 55) + (tonumber(changes.morale) or 0), 0, 100)
    state.stress = clamp((state.stress or 12) + (tonumber(changes.stress) or 0), 0, 100)
    if type(changes.counter) == "string" then
        state.care[changes.counter] = (tonumber(state.care[changes.counter]) or 0) + 1
    end
    if SC.Commands and SC.Commands.relationshipWritten then
        SC.Commands.relationshipWritten(state, trustBefore, bondBefore)
    end
    return memory
end

-- Add-on changes move trust and bond without adding a memory the companion
-- could not explain. Returns the measured change of each requested field.
function Relationship.shift(state, trust, bond)
    Relationship.initialize(nil, state)
    local measured = {}
    if trust ~= nil then
        local before = state.trust
        state.trust = clamp(before + trust, 0, 100)
        measured.trust = state.trust - before
    end
    if bond ~= nil then
        local before = state.bond
        state.bond = clamp(before + bond, 0, 100)
        measured.bond = state.bond - before
    end
    return measured
end

function Relationship.noteEvent(state, kind, changes)
    return recordEvent(state, kind, changes)
end

-- A companion keeps its own measured memory of kinds it records itself
-- (recruited, rescued_player, shared_escape and the rest), so the shared copy
-- is not added twice. A run of the same event keeps one memory, refreshed,
-- instead of pushing the older ones out of the bounded list.
function Relationship.noteSharedEvent(state, kind, at, eventId)
    if type(state) ~= "table" or type(kind) ~= "string"
        or memoryText[kind] or kind == "companion_died" then return nil end
    Relationship.initialize(nil, state)
    -- An add-on's story in between does not end the run.
    local memories, index = state.memories, #state.memories
    while index > 0 and type(memories[index]) == "table" and memories[index].kind == "addon_story" do
        index = index - 1
    end
    local last = memories[index]
    if type(last) == "table" and last.kind == kind and type(last.eventId) == "string" then
        table.remove(memories, index)
        memories[#memories + 1] = last
        last.at = math.max(0, math.floor(tonumber(at) or U().nowMs()))
        if type(eventId) == "string" then last.eventId = eventId:sub(1, 100) end
        return last, false
    end
    return recordEvent(state, kind, { at = at, eventId = eventId }), true
end

local function careHour()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hour = time and select(1, U().call(time, "getWorldAgeHours"))
    return tonumber(hour) or U().nowMs() / 3600000
end

function Relationship.helpMultiplier(state, kind)
    local care = type(state.care) == "table" and state.care or {}
    local start = tonumber(care[kind .. "HelpHour"])
    local now = careHour()
    local count = start and now >= start and now - start < 24
        and (tonumber(care[kind .. "HelpCount"]) or 0) or 0
    return count == 0 and 1 or count == 1 and 0.5 or 0
end

function Relationship.noteHelp(state, kind, relief)
    if kind ~= "food" and kind ~= "water" then return false, "invalid_help" end
    Relationship.initialize(nil, state)
    local multiplier = Relationship.helpMultiplier(state, kind)
    local now, care = careHour(), state.care
    local start = tonumber(care[kind .. "HelpHour"])
    if not start or now < start or now - start >= 24 then
        care[kind .. "HelpHour"], care[kind .. "HelpCount"] = now, 0
    end
    care[kind .. "HelpCount"] = math.min(3, (tonumber(care[kind .. "HelpCount"]) or 0) + 1)
    -- Handover already paid for the next matching observed use. Consume that
    -- receipt once, rather than suppressing unrelated meals for a whole day.
    care[kind .. "HelpPendingUntil"] = now + 3
    local scale = clamp(relief, 0, 1) * multiplier
    if scale > 0 then
        recordEvent(state, "help_" .. kind, { trust = 3 * scale, bond = 2 * scale,
            morale = 2 * scale, counter = "suppliesGiven" })
    end
    return true, scale > 0 and "help_appreciated" or "help_supplied"
end

local function alreadyCreditedHelp(state, kind)
    local key = kind .. "HelpPendingUntil"
    local expires = tonumber(state.care[key])
    state.care[key] = nil
    return expires ~= nil and careHour() < expires
end

function Relationship.noteWork(state, fact)
    if type(state) ~= "table" or type(fact) ~= "table" then return false end
    local kind = fact.activity or fact.kind
    if kind ~= "repair" and kind ~= "craft_supply" and kind ~= "replace_bandage" then return false end
    local now = U().nowMs()
    local previous = tonumber(state.lastWorkMemoryAt) or 0
    if previous > 0 and now - previous < 300000 then return false end
    state.lastWorkMemoryAt = now
    recordEvent(state, "worked", { morale = 1, counter = "usefulWork" })
    return true
end

local function woundCount(actor)
    if SC.Medical and type(SC.Medical.assess) == "function" then
        local ok, assessment = pcall(SC.Medical.assessCached or SC.Medical.assess, actor)
        if ok and type(assessment) == "table" then
            return tonumber(assessment.woundCount) or 0, tonumber(assessment.health) or U().nativeHealth(actor)
        end
    end
    return 0, U().nativeHealth(actor)
end

local function eventReady(runtime, kind, now, cooldown)
    runtime.cooldowns = runtime.cooldowns or {}
    if now < (tonumber(runtime.cooldowns[kind]) or 0) then return false end
    runtime.cooldowns[kind] = now + (cooldown or 60000)
    return true
end

--- Strikes from the player cool off. A companion keeps its distance after a
--- second hit, and a fourth in quick succession is an attack; but strikes that
--- never expired turned months of stray swings into a permanent retreat and,
--- eventually, a fight. After a quiet spell of game time the count clears.
--- Open hostility and a ceasefire are left to the conflict rules.
function Relationship.coolPlayerStrikes(state)
    local care = type(state) == "table" and state.care or nil
    if type(care) ~= "table" or (tonumber(care.playerStrikes) or 0) <= 0
        or care.playerHostile == true or care.playerCeasefire == true then return false end
    local hours
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        local age, called
        if ok and gameTime then age, called = U().call(gameTime, "getWorldAgeHours") end
        hours = called and tonumber(age) or nil
    end
    if hours == nil then return false end
    local last = tonumber(care.playerStrikeHour)
    if last == nil or last > hours then
        care.playerStrikeHour = hours
        return true
    end
    if hours - last < (U().config("playerStrikeMemoryGameHours")) then
        return false
    end
    care.playerStrikes, care.playerStrikeHour = 0, nil
    -- Undo only the distance the strikes imposed. A distance the player has
    -- chosen since then stays.
    local before = tonumber(care.followDistanceBeforeStrikes)
    care.followDistanceBeforeStrikes = nil
    if before and state.followDistance == 8 then state.followDistance = before end
    return true
end

function Relationship.observe(actor, player, snapshot, state)
    if not actor or not player or type(state) ~= "table" then return false end
    Relationship.initialize(actor, state)
    local now = U().nowMs()
    local runtime = observations[actor]
    local interval = U().config("relationshipObservationIntervalMs")
    if runtime and now - (tonumber(runtime.sampledAt) or 0) < interval then return false end
    local strikesCooled = Relationship.coolPlayerStrikes(state)
    local wounds, health = woundCount(actor)
    local playerWounds, playerHealth = woundCount(player)
    local hunger = U().characterStatValue(actor, "HUNGER", 0)
    local thirst = U().characterStatValue(actor, "THIRST", 0)
    local danger = tonumber(snapshot and (snapshot.pressure or snapshot.immediateCount)) or 0
    local playerDanger = tonumber(snapshot and snapshot.player and snapshot.player.danger) or 0
    local close = U().distance(actor, player) <= 8 and U().sameFloor(actor, player)
    if SC.VoiceMemory then SC.VoiceMemory.observeTogether(actor,close and state.recruited==true) end
    local playerGrabbed,grabKnown=U().call(player,"isBeingGrappled")
    local playerDowned,downKnown=U().call(player,"isKnockedDown")
    local sawPlayer=close and U().canSee(actor,player)
    if not runtime then
        observations[actor] = {
            sampledAt = now, health = health, wounds = wounds, hunger = hunger, thirst = thirst,
            danger = danger, playerDanger = playerDanger, playerHealth = playerHealth,
            playerWounds = playerWounds, cooldowns = {}, persistedAt = now,
            playerGrabbed=sawPlayer and grabKnown and playerGrabbed==true,playerDowned=sawPlayer and downKnown and playerDowned==true,
            playerRestrictedSince=sawPlayer and (playerGrabbed or playerDowned) and now or nil,
        }
        return false
    end

    -- A cleared grudge is saved straight away, like any relationship event.
    local changed, meaningful, events = false, strikesCooled == true, {}
    local function observed(kind, changes)
        local memory = recordEvent(state, kind, changes)
        if memory then events[#events + 1] = memory end
        return memory
    end
    local elapsed = math.max(0, math.min(30000, now - (runtime.sampledAt or now)))
    if close and elapsed > 0 then
        state.timeTogetherMs = (state.timeTogetherMs or 0) + elapsed
        changed = true
    end
    if close and ((health - (runtime.health or health)) >= 5 or wounds < (runtime.wounds or wounds))
        and eventReady(runtime, "treatment", now, 90000) then
        observed("treatment", { trust = 5, bond = 4, morale = 4, stress = -8, counter = "treatments" })
        meaningful = true
    elseif close and health < (runtime.health or health) - 7
        and eventReady(runtime, "companion_hurt", now, 120000) then
        observed("companion_hurt", { bond = 1, stress = 8, morale = -3, counter = "sharedInjuries" })
        meaningful = true
    end
    if close and hunger < (runtime.hunger or hunger) - 0.12
        and eventReady(runtime, "meal", now, 90000) then
        if not alreadyCreditedHelp(state, "food") then
            observed("meal", { trust = 3, bond = 2, morale = 3, stress = -2, counter = "meals" })
        end
        meaningful = true
    end
    if close and thirst < (runtime.thirst or thirst) - 0.12
        and eventReady(runtime, "drink", now, 90000) then
        if not alreadyCreditedHelp(state, "water") then
            observed("drink", { trust = 3, bond = 2, morale = 2, stress = -2, counter = "drinks" })
        end
        meaningful = true
    end
    if close and (runtime.danger or 0) >= 0.5 and danger < 0.2
        and eventReady(runtime, "shared_escape", now, 180000) then
        observed("shared_escape", { trust = 2, bond = 4, morale = 3, stress = -5, counter = "sharedEscapes" })
        meaningful = true
    end
    if close and (runtime.playerDanger or 0) >= 0.5 and playerDanger < 0.2
        and eventReady(runtime, "rescued_player", now, 180000) then
        observed("rescued_player", { trust = 2, bond = 5, morale = 4, stress = -3, counter = "rescues" })
        meaningful = true
    end
    if close and ((playerHealth - (runtime.playerHealth or playerHealth)) >= 5
        or playerWounds < (runtime.playerWounds or playerWounds))
        and eventReady(runtime, "player_helped", now, 120000) then
        observed("player_helped", { bond = 3, morale = 3, counter = "playerTreatments" })
        meaningful = true
    end

    runtime.sampledAt, runtime.health, runtime.wounds = now, health, wounds
    runtime.hunger, runtime.thirst = hunger, thirst
    runtime.danger, runtime.playerDanger = danger, playerDanger
    runtime.playerHealth, runtime.playerWounds = playerHealth, playerWounds
    local restricted=sawPlayer and (grabKnown and playerGrabbed==true or downKnown and playerDowned==true)
    if restricted and not runtime.playerRestrictedSince then runtime.playerRestrictedSince=now end
    local offense=SC.Combat and SC.Combat.peek and SC.Combat.peek(actor)
    if sawPlayer and runtime.playerRestrictedSince and offense
        and (tonumber(offense.lastAcceptedOffenseAt) or -math.huge)>=runtime.playerRestrictedSince
        and select(1,U().call(offense.lastOffensiveTarget,"getTarget"))==player then
        runtime.playerCoverAt=offense.lastAcceptedOffenseAt
    end
    if sawPlayer and (runtime.playerGrabbed or runtime.playerDowned)
        and (not runtime.playerGrabbed or grabKnown and playerGrabbed==false)
        and (not runtime.playerDowned or downKnown and playerDowned==false) and not U().isDead(player)
        and SC.LifeEvents and SC.LifeEvents.observed then
        local helped=runtime.playerCoverAt and runtime.playerRestrictedSince
            and runtime.playerCoverAt>=runtime.playerRestrictedSince
        SC.LifeEvents.observed(helped and "rescued_player" or "player_close_call",actor,{participants={U().idOf(actor),"player:local"},
            targetId="player:local",wasGrabbed=runtime.playerGrabbed==true,wasDowned=runtime.playerDowned==true,
            outcome=helped and "freed_with_cover" or "player_got_free"})
    end
    if not restricted then runtime.playerRestrictedSince=nil runtime.playerCoverAt=nil end
    runtime.playerGrabbed=sawPlayer and grabKnown and playerGrabbed==true
    runtime.playerDowned=sawPlayer and downKnown and playerDowned==true
    if meaningful or (changed and now - (runtime.persistedAt or 0) >= 60000) then
        runtime.persistedAt = now
        return true, meaningful and "relationship_event" or "time_together", events
    end
    return false
end

local function needCode(description, state)
    description = type(description) == "table" and description or {}
    if description.knoxInfected == true then return "knox" end
    if tonumber(description.health or 100) < 45 or tonumber(description.woundCount or 0) > 0 then return "medical" end
    if tonumber(description.thirst or 0) >= 0.62 then return "water" end
    if tonumber(description.hunger or 0) >= 0.62 then return "food" end
    if tonumber(description.fatigue or 0) >= 0.68 then return "rest" end
    if clamp(state.stress, 0, 100) >= 60 then return "safety" end
    local supplies = type(description.supplies) == "table" and description.supplies or {}
    if tonumber(supplies.bandages or 0) <= 0 then return "bandages" end
    if tonumber(description.ammunition or 0) <= 0 and state.weaponPriority == "firearm" then return "ammunition" end
    return "ready"
end

function Relationship.summary(actor, state, description)
    state = type(state) == "table" and state or {}
    local background = backgroundFor(actor, state.background)
    local publicBackground = {}
    local backgroundFields = { "occupation", "history", "home", "value", "fear", "habit" }
    local revealedBackground = math.max(0, math.min(#backgroundFields,
        math.floor(tonumber(type(state.reveals) == "table" and state.reveals.background or 0) or 0)))
    for index = 1, revealedBackground do
        local key = backgroundFields[index]
        if key == "occupation" and SC.Background and SC.Background.professionLabel then
            publicBackground[key] = SC.Background.professionLabel(background)
        elseif key == "history" and SC.Background and SC.Background.historyText then
            publicBackground[key] = SC.Background.historyText(background)
        elseif type(background[key]) == "string" then
            publicBackground[key] = background[key]
        end
    end
    local hours = math.floor(((tonumber(state.timeTogetherMs) or 0) / 3600000) * 10) / 10
    local profession = SC.Background and SC.Background.professionLabel
        and SC.Background.professionLabel(background) or background.occupation
    local aptitude = SC.Background and SC.Background.aptitudeLabel
        and SC.Background.aptitudeLabel(background) or "Adaptable"
    local reasons = {}
    for index = #(state.memories or {}), 1, -1 do
        local memory = state.memories[index]
        if type(memory) == "table" and memoryText[memory.kind] then
            reasons[#reasons + 1] = Relationship.memoryText(memory)
            if #reasons == 3 then break end
        end
    end
    return {
        bond = clamp(state.bond, 0, 100),
        morale = clamp(state.morale == nil and 55 or state.morale, 0, 100),
        stress = clamp(state.stress == nil and 12 or state.stress, 0, 100),
        relationshipTier = Relationship.tier(state),
        progress = Relationship.progress(state),
        reasons = reasons,
        helpFoodMultiplier = Relationship.helpMultiplier(state, "food"),
        helpWaterMultiplier = Relationship.helpMultiplier(state, "water"),
        mood = Relationship.mood(state),
        currentNeed = needCode(description, state),
        recentMemory = Relationship.recentMemory(state),
        background = publicBackground,
        profession = profession,
        aptitude = aptitude,
        backgroundLabel = profession .. " / " .. aptitude,
        timeTogetherHours = hours,
    }
end

local needResponses = {
    knox = { "IGUI_SC_Needs_Knox", "I need you to know something is wrong. It feels like Knox symptoms.", "undecided" },
    medical = { "IGUI_SC_Needs_Medical", "I need treatment and a clean bandage.", "undecided" },
    water = { "IGUI_SC_Needs_Water", "Water, if we can spare it. I am getting very thirsty.", "undecided" },
    food = { "IGUI_SC_Needs_Food", "Food would help. I am running on empty.", "undecided" },
    rest = { "IGUI_SC_Needs_Rest", "I need sleep before I make a mistake.", "undecided" },
    safety = { "IGUI_SC_Needs_Safety", "I need a quiet minute somewhere safe.", "ceasefire" },
    bandages = { "IGUI_SC_Needs_Bandages", "We should find clean bandages before someone needs one.", "undecided" },
    ammunition = { "IGUI_SC_Needs_Ammo", "I am short on ammunition. I will save what I have.", "ceasefire" },
    ready = { "IGUI_SC_Needs_Ready", "I am all right for now. Ready when you are.", "signalok" },
}

local function voiced(state, sentence)
    local voice = type(state.personalityProfile) == "table"
        and state.personalityProfile.archetype or state.personality or "practical"
    local fallbacks = {
        brave = "Straight answer: ",
        cautious = "If we are careful: ",
        caring = "Between us: ",
        practical = "Simply put: ",
    }
    return text("IGUI_SC_VoiceLead_" .. tostring(voice),
        fallbacks[voice] or fallbacks.practical) .. sentence
end

local function backgroundLine(codeType, code)
    if codeType == "History" then return tostring(code or "") end
    local key = "IGUI_SC_Background_" .. codeType .. "_" .. tostring(code)
    local fallback = tostring(code):gsub("_", " ")
    if codeType == "Occupation" then fallback = "Before this, I worked as a " .. fallback .. "." end
    if codeType == "Home" then fallback = "I was living around " .. fallback .. " when it started." end
    if codeType == "Value" then fallback = "The thing I try not to lose is " .. fallback .. "." end
    if codeType == "Fear" then fallback = "What scares me most is " .. fallback .. "." end
    if codeType == "Habit" then fallback = "I still " .. fallback .. ". It helps me feel normal." end
    return text(key, fallback)
end

local function keepsakeLine(state)
    local keepsake = type(state.possessions) == "table" and state.possessions.keepsake or nil
    local kind = type(keepsake) == "table" and keepsake.kind or "memento"
    local fallbacks = {
        photo = "I keep an old photo with me. It reminds me that there was a life before this.",
        locket = "This locket is one of the few personal things I have left.",
        watch = "This watch belonged to someone I do not want to forget.",
        journal = "I keep this journal so the days do not all disappear into each other.",
        memento = "I carry a small memento. It is personal, but I wanted you to know.",
    }
    return text("IGUI_SC_Keepsake_Reveal_" .. tostring(kind), fallbacks[kind] or fallbacks.memento)
end

local function folkBackgroundLine(actor, state, index)
    if not SC.FolkVoice or not SC.Dialogue then return nil end
    local lines, folk = SC.FolkVoice.background(actor, state, index)
    if not lines or #lines == 0 then return nil end
    local topic = "background.folk." .. tostring(index)
    local line = SC.Dialogue.choose(actor, topic, lines, nil, { state = state })
    if line then return line, { topic = topic, folk = folk } end
end

local function backgroundResponse(actor,state)
    local trust = clamp(state.trust, 0, 100)
    local allowed = trust >= 80 and 7 or trust >= 70 and 6 or trust >= 55 and 5
        or trust >= 40 and 4 or trust >= 25 and 3 or trust >= 10 and 2 or 1
    local revealed = math.floor(tonumber(state.reveals.background) or 0)
    local history = SC.Background and SC.Background.historyText
        and SC.Background.historyText(state.background) or state.background.history
    local occupation = SC.Background and SC.Background.professionLabel
        and string.lower(SC.Background.professionLabel(state.background))
        or state.background.occupation
    local details = {
        { "Occupation", occupation }, { "History", history }, { "Home", state.background.home },
        { "Value", state.background.value }, { "Fear", state.background.fear },
        { "Habit", state.background.habit },
        { "Keepsake", "personal" },
    }
    if revealed < allowed then
        revealed = revealed + 1
        state.reveals.background = revealed
        state.bond = clamp((state.bond or 0) + 1, 0, 100)
        if revealed == 1 and not latestMemory(state, function(memory) return memory.kind == "background" end) then
            recordEvent(state, "background", { bond = 1, morale = 1, counter = "conversations" })
        end
        if details[revealed][1] == "Keepsake" then
            state.reveals.keepsake = true
            if type(state.possessions) == "table" and type(state.possessions.keepsake) == "table" then
                state.possessions.keepsake.revealed = true
            end
            local line, receipt = folkBackgroundLine(actor, state, revealed)
            return line or keepsakeLine(state), "thankyou", true, nil, receipt
        end
        local line, receipt = folkBackgroundLine(actor, state, revealed)
        return line or backgroundLine(details[revealed][1], details[revealed][2]), "yes", true, nil, receipt
    end
    if revealed < 7 then
        return text("IGUI_SC_Background_Reserved", "Maybe another time. Some things are still hard to talk about."), "undecided", false
    end
    if SC.DeepBackground then
        local line,receipt=SC.DeepBackground.line(actor,state)
        if line then return line,"yes",false,nil,receipt end
    end
    local line, receipt = folkBackgroundLine(actor, state, 6)
    return line or backgroundLine("Habit", state.background.habit), "shrug", false, nil, receipt
end

local doingLabels = {
    api_work_steps = "busy with a job",
    addon_timed_action = "working on an order",
    carry = "being carried",
    help_walk = "walking with help",
    walk_with = "walking with you",
    set_down = "settling back down",
    move = "moving as ordered",
    approach_player_cautiously = "approaching someone cautiously",
    approach_trap = "checking the trap line",
    approach_trap_workbench = "getting ready to make a trap",
    approach_camp_craft_surface = "looking for a work surface",
    camp_craft = "making supplies for camp",
    apply_plantain = "applying a plantain poultice",
    apply_comfrey = "applying a comfrey poultice",
    apply_garlic = "applying a wild garlic poultice",
    approach_forage = "foraging near camp",
    approach_ladder = "walking to a ladder",
    clearing_ladder = "clearing a ladder landing",
    climb_ladder = "climbing a ladder",
    climb_down_ladder = "climbing down a ladder",
    retreat_ladder = "withdrawing up a ladder",
    approach_forage_expedition = "looking for something to pick",
    expedition_trap_line = "working the forest trap line",
    move_to_generator_service = "approaching a generator",
    generator_service = "servicing a generator",
    wood = "cutting and hauling logs",
    wood_preparation = "collecting an axe for a wood expedition",
    wood_move_to_tree = "heading to a tree",
    wood_collect_log = "collecting a log",
    wood_car_cargo = "hauling logs to the car",
    expedition_wood_storage = "putting expedition logs into camp storage",
    auxiliary_return_to_kitchen = "heading back to the kitchen counter",
    bandage_treatment = "bandaging a wound",
    chris_chase_rascal = "going after Rascal",
    chris_run_to_bin = "checking a trash can",
    crabtree_walk_away = "walking off",
    trader_walk = "walking to a roadside stop",
    dancer_approach_bed = "heading back to bed",
    dancer_club_errand = "heading to the club",
    elmer_approach_chair = "going back to my chair",
    goatman_trestle_watch = "watching the trestle",
    jockey_footrace = "racing",
    merle_approach_grave = "heading to a grave",
    morton_approach_chair = "taking a seat on stage",
    smoker_approach_chair = "heading to my window chair",
    replace_bandage = "tending a wound",
    remove_stitches = "taking out stitches",
    remove_splint = "taking off a splint",
    remove_bullet = "removing a bullet",
    remove_glass = "removing glass",
    clean_burn = "cleaning a burn",
    disinfect_wound = "disinfecting a wound",
    stitch_wound = "stitching a wound",
    take_painkillers = "taking painkillers",
    take_antibiotics = "taking antibiotics",
    give_medicine = "giving medicine",
    receiving_care = "receiving medical care",
    wash_bandage = "washing bandages",
    wash_dressings = "washing bandages",
    survivalist_escape = "getting out of here",
    treat_patient = "treating an injury",
    scavenge = "searching for useful supplies",
    loot_container = "searching a container",
    wear_clothing = "changing equipment",
    equip_weapon = "equipping a weapon",
    camp_fire_move = "finding a safe way to the fire",
    suppress_fire = "putting out a camp fire",
    build_campfire = "building a cooking fire",
    fuel_campfire = "feeding the cooking fire",
    fuel_bbq = "adding fuel to the grill",
    extinguish_campfire = "putting out the cooking fire",
    extinguish_bbq = "putting out the grill",
    toggle_propane = "tending the propane grill",
    board_vehicle = "getting into the vehicle",
    drive_route = "driving or waiting with the car",
    expedition_enter_site = "finding a way into the search site",
    exit_vehicle = "getting out of the vehicle",
    read = "reading",
    repair = "repairing equipment",
    gear_check = "checking my gear",
    window_watch = "watching the window",
    tv_watch = "watching television",
    radio_listen = "listening to the radio",
    radio_setup = "tuning the radio",
    computer_use = "reading at the computer",
    craft_supply = "making supplies",
    sit = "taking a short rest",
    rest_bed = "sleeping in a bed",
    wash = "washing up",
    follow_formation = "keeping formation",
    regroup = "moving back toward the group",
    approach_vehicle = "reaching the passenger door",
    evacuation_driver_stage = "walking to the driver's door",
    walk_to_square = "heading back to the safe room",
    fenced_survivor_escape = "getting out through the fence",
    wade_return_bank = "heading back to the riverbank",
    logistics_pack = "repacking my gear",
    logistics_deposit = "putting surplus gear into storage",
    logistics_drop = "dropping surplus gear",
    logistics_wear = "changing my equipment",
    unfinished_action = "finishing an action",
    action_animation_state = "finishing an action",
    approach_interaction = "walking over to talk",
    attack_firearm = "firing at a threat",
    attack_melee = "fighting a threat",
    backstep = "stepping back",
    barricade = "barricading an opening",
    base_guard_patrol = "patrolling the camp",
    bash_door = "forcing a door",
    burn_body = "tending a pyre",
    bury_body = "burying someone",
    check_room = "checking a room",
    clem_approach_duel_ground = "walking to the duel ground",
    chop_tree = "chopping a tree",
    clean_base = "cleaning the camp",
    smoke_break = "taking a smoke break",
    drink_break = "having a drink",
    move_to_cleaning_water = "fetching water for cleaning",
    climb_window = "climbing through a window",
    collision_recovery = "finding a clear step",
    combat_approach = "closing on a threat",
    combat_retreat = "falling back",
    human_threat_retreat = "falling back from armed people",
    conversation_approach = "coming over to talk",
    conversation_pose = "talking",
    copy_player_posture = "matching your posture",
    corner_escape = "escaping a corner",
    crisis_approach = "going to help someone",
    cult_return_church = "heading back to the church",
    crowd_yield_order = "making room for the group",
    dig_grave = "digging a grave",
    deputy_return_checkpoint = "heading back to the checkpoint",
    dismantle = "taking something apart",
    drag_body_to_pyre = "dragging a body to the pyre",
    drag_body_to_safe_drop = "carrying a body outside",
    drag_body_to_window = "dragging a body to a window",
    drink_item = "getting a drink",
    drink_source = "getting a drink",
    drop_body = "setting a body down",
    throw_body_window = "putting a body out a window",
    eat_food = "eating",
    ext_gesture = "making a gesture",
    face_alert = "watching for danger",
    face_conversation = "listening",
    face_formation = "watching our formation",
    fill_grave = "filling a grave",
    grab_body = "lifting a body",
    guard_patrol = "patrolling",
    bandit_patrol = "walking the perimeter",
    bandit_patrol_return = "heading back to camp",
    bandit_investigate_sound = "checking a noise",
    bandit_toll_approach = "coming closer",
    bandit_collect_toll = "collecting what was left",
    bandit_store_toll = "carrying supplies back",
    bandit_night_stage = "moving into position",
    bandit_night_withdraw = "heading back to camp",
    bandit_raid_loot = "searching camp supplies",
    extortion_handover = "bringing supplies to the door",
    faction_collection_approach = "heading to the household",
    faction_collection_return = "returning to the bandit camp",
    bandit_flee = "heading for shelter",
    bandit_leave = "moving on",
    guard_choke_holding = "holding the guard post",
    guard_choke_no_room = "waiting for room at the guard post",
    guard_choke_withdrawal = "falling back to you",
    return_to_guard = "returning to the guard post",
    stair_landing_reset = "making room at the stairs",
    stair_landing_wait = "waiting above the stairs",
    guard_landing_align = "taking position above the stairs",
    guard_combat_step = "making room to swing",
    hand_signal = "signaling the team",
    hide_indoors = "staying out of sight",
    handover_shelter = "heading for shelter",
    idle = "keeping watch",
    investigate_sound = "checking a noise",
    missing_tool = "asking for a tool",
    social_gift = "bringing you a gift",
    lateral_kite = "keeping distance from a threat",
    leave_base = "leaving camp",
    leave_group = "going my own way",
    lonnie_wedding = "returning to the wedding",
    move_to_base_build = "heading to the work site",
    move_to_base_check_in = "checking in on someone at camp",
    move_to_tv = "finding a place to watch television",
    move_to_computer = "going to the computer",
    move_to_radio = "heading to the radio",
    move_to_base_storage = "heading to storage",
    move_to_log_yard = "heading to the log yard",
    move_to_production_body = "going over to a body",
    move_to_production_tree = "heading to a tree",
    move_to_production_grave = "heading to the burial ground",
    move_to_pyre_body = "going to light the pyre",
    move_to_gather_item = "going to pick something up",
    move_to_gather_destination = "taking supplies to storage",
    move_to_floor_item = "picking up from the sorting floor",
    move_to_trash_pile = "taking trash to the pile",
    move_to_alert_rally = "answering the alarm",
    move_to_alert_fallback = "falling back to the rally point",
    move_to_alert_wake = "waking someone for the alarm",
    move_to_alert_post = "heading back to the watch",
    move_to_car_trunk = "heading to the parked car",
    move_to_car_fuel = "heading to the car's fuel inlet",
    move_to_car_service = "heading to the car for upkeep",
    move_to_generator_fuel = "heading to the generator",
    move_to_camp_storage = "heading to storage",
    move_to_clean_stain = "heading to a stain",
    move_to_corpse = "going to a body",
    move_to_corpse_belongings_floor = "taking belongings to the marked floor",
    move_to_farm_plot = "heading to the plot",
    move_to_fishing_spot = "heading to the fishing bank",
    patch = "mending my clothes",
    workout = "working out",
    getting_mending_supplies = "getting sewing supplies",
    fishing_net_setting = "setting a fishing net",
    fishing_net_baiting = "baiting a fishing net",
    fishing_net_checking = "checking a fishing net",
    fishing_net_recovering = "bringing in a fishing net",
    fishing_net_approach = "heading to a fishing net",
    fishing_net_collecting_supplies = "getting net supplies",
    fishing_net_supply_pending = "returning net supplies",
    fishing_net_stored = "putting the net away",
    fishing_net_kept = "keeping the net, there is no shelf for it",
    fishing_net_broke = "checking a broken net",
    move_to_fishing_net = "heading to a fishing net",
    fishing_net_storage_wait = "waiting to put the net away",
    move_to_pyre_watch = "heading to the pyre",
    move_to_quarantine = "heading to quarantine",
    move_to_scavenge = "heading to supplies",
    move_to_seat = "finding a seat",
    chef_serve_player = "bringing you a meal",
    move_to_treat = "going to treat someone",
    move_to_water_refill = "heading to refill a bottle",
    move_to_water_source = "heading to water",
    move_to_wash_water = "filling a container for car washing",
    move_to_window = "going to a window",
    move_to_light_switch = "turning off the bedroom light",
    none = "taking a breath",
    oddball_clear_ground_pose = "moving to a clear place to sit",
    oddball_arthur_bed = "returning to bed",
    oddball_arthur_floor = "moving beside the bed",
    offscreen_safe_recovery = "getting clear of an obstacle",
    ordered_move = "moving as ordered",
    ordered_retreat = "falling back as ordered",
    purposeful_idle = "keeping busy",
    purdy_return_to_perch = "returning to a firing position",
    ready_weapon = "getting my weapon ready",
    rear_guard_watch = "watching our rear",
    rear_scan = "checking behind us",
    red_approach_corpse = "heading to a body",
    red_flee_horde = "getting clear of a horde",
    red_gut_up = "renewing his disguise",
    red_roam_road = "walking the road",
    red_runner_depart = "heading out for supplies",
    red_runner_return = "bringing back supplies",
    recover_from_downed = "getting back up",
    refill_drinking_water = "refilling a bottle",
    reload = "reloading",
    remove_barricade = "removing a barricade",
    retreat_cover_fire = "covering our retreat",
    retreat_anticipatory_melee = "striking while falling back",
    retreat_melee = "fighting while falling back",
    retreat_shove = "pushing through",
    return_to_base = "heading back to camp",
    right_of_way_yield = "making room to pass",
    rip_clothing_for_bandage = "making a bandage",
    room_sweep = "checking the room",
    rusty_return_stage = "returning to the stage",
    saw_logs = "sawing logs",
    shove = "pushing a threat back",
    sit_ground = "resting on the ground",
    stand_ground = "getting back up",
    stair_recovery = "finding a safe way off the stairs",
    study_corpse = "studying a body",
    steer = "steering clear",
    stomp = "finishing a fallen threat",
    spiffo_pose_step = "shifting to another window",
    spiffo_relocate = "moving to a safer window",
    stress_bottle_smash = "venting my nerves",
    stress_furniture_hit = "venting my nerves",
    survival_reassess = "checking our situation",
    traversal_exit = "clearing a crossing",
    unjam = "clearing my weapon",
    virgil_route = "walking the mail route",
    window_approach = "reaching a window",
    approach_force_open = "getting into position to pry it open",
    force_open = "prying it open",
    return_force_tool = "returning a borrowed crowbar",
    pack = "stocking the first aid kit",
    shower = "taking a shower",
    pickup_view_handoff = "getting ready for the ride",
    pickup_camp_arrival = "walking in from the car",
    pickup_watch_resume = "heading back to the watch post",
    dwayne_return_to_van = "heading back to my van",
    loretta_return_to_car = "heading back to my car",
}

local doingPrefixes = {
    light_campfire_ = "lighting a cooking fire",
    light_bbq_ = "lighting the grill",
    farm_ = "tending the farm",
    field_ = "working nearby",
    logistics_ = "organizing supplies",
    faction_ = "handling household business",
    return_to_ = "heading back",
}

-- A logistics target is the item being moved, not a place. Feeding its
-- localized display name into the generic "at/near target" templates produced
-- lines such as "working on logistics pack near Bukser". The activity itself
-- is the useful answer here and remains grammatical in every generic variant.
local targetlessDoingActions = {
    api_work_steps = true,
    logistics_pack = true,
    logistics_deposit = true,
    logistics_drop = true,
    logistics_wear = true,
    tv_watch = true,
}

local function readableAction(value)
    local key = tostring(value or "idle")
    if doingLabels[key] then return doingLabels[key] end
    for prefix, label in pairs(doingPrefixes) do
        if string.sub(key, 1, #prefix) == prefix then return label end
    end
    return "busy with a job"
end
Relationship.readableAction = readableAction

local function idleAction(state)
    local order = type(state) == "table" and state.order or "idle"
    local labels = {
        follow = "staying ready to follow you",
        regroup = "moving back toward the group",
        guard = "watching this position",
        stay = "holding this position",
        retreat = "looking for a safer position",
        base_duty = "waiting for the next camp job",
    }
    return labels[order] or "keeping watch"
end

local function doingTitle(action)
    local label = action.targetLabelKey and SC.AddonText
        and SC.AddonText.resolve({ translate = action.targetLabelKey }, 48) or action.targetLabel
    if type(label) ~= "string" or label == "" then return nil end
    local stable = SC.StableValue
    if action.action == "api_work_steps" then
        return U().text("UI_SC_Base_ProductionOperationSelector", label, label)
    end
    if stable and stable.isAddonKind and stable.isAddonKind(action.action) then
        return U().text("UI_SC_Info_CurrentAction", label, label)
    end
end

local function doingResponse(actor, state, description)
    local activity = description.activity
    if activity == "climb_ladder" or activity == "climb_down_ladder" or activity == "clearing_ladder" then
        return varied(actor, "doing.active", "I'm %1 right now.",
            { readableAction(activity) }, state), "yes", false
    end
    local summary = type(description.actionSummary) == "table"
        and description.actionSummary or {}
    local actionKey = tostring(summary.action or "idle")
    local action = readableAction(actionKey)
    if summary.active == true then
        local medical = summary.owner == "medical" and SC.Medical
        local care = medical and type(medical.peek) == "function" and medical.peek(actor)
        if care and care.patient and care.patient ~= actor then
            local patientName = tostring(U().nameOf(care.patient))
            if summary.phase == "waiting" or summary.phase == "cooling_down" then
                return varied(actor, "doing.medical_waiting", "I'm waiting to finish tending %1.",
                    { patientName }, state), "undecided", false
            end
            if care.phase == "approach" or care.phase == "approaching" then
                return varied(actor, "doing.medical_approach", "I'm going to tend %1.",
                    { patientName }, state), "yes", false
            end
            if care.wholeBody then
                return varied(actor, "doing.medical_medicine", "I'm giving %1 medicine.",
                    { patientName }, state), "yes", false
            end
            return varied(actor, "doing.medical_patient", "I'm tending %1: %2.",
                { patientName, action }, state), "yes", false
        end
        local title = doingTitle(summary)
        if summary.phase == "recovering" then
            local line = varied(actor, "doing.recovering",
                "That route failed. I'm finding another way. Still %1.", { action }, state)
            return title and (line .. " " .. title) or line, "undecided", false
        end
        -- Watching an active program uses the waiting phase for its duration.
        if summary.phase == "cooling_down"
            or summary.phase == "waiting" and actionKey ~= "tv_watch" then
            local line = varied(actor, "doing.waiting",
                "I'm waiting before I can finish %1.", { action }, state)
            return title and (line .. " " .. title) or line, "undecided", false
        end
        if not title and not targetlessDoingActions[actionKey]
            and type(summary.targetLabel) == "string" and summary.targetLabel ~= "" then
            return varied(actor, "doing.target", "I'm %1 at %2.",
                { action, summary.targetLabel }, state), "yes", false
        end
        local line = varied(actor, "doing.active", "I'm %1 right now.", { action }, state)
        return title and (line .. " " .. title) or line, "yes", false
    end
    local failure = type(summary.lastFailure) == "table" and summary.lastFailure or nil
    local retry = type(summary.retry) == "table" and summary.retry or nil
    if failure and retry and (tonumber(retry.remainingMs) or 0) > 0 then
        local seconds = math.max(1, math.ceil((tonumber(retry.remainingMs) or 0) / 1000))
        local duration = tostring(seconds) .. (seconds == 1 and " second" or " seconds")
        local line = varied(actor, "doing.failed",
            "I couldn't finish %1. I'll try again in about %2.",
            { readableAction(failure.action), duration }, state)
        local title = doingTitle(failure)
        return title and (line .. " " .. title) or line, "undecided", false
    end
    return varied(actor, "doing.idle", "Nothing urgent. I'm %1.",
        { idleAction(state) }, state), "shrug", false
end

function Relationship.respond(action, actor, player, state, description)
    Relationship.initialize(actor, state)
    description = type(description) == "table" and description or {}
    local now = U().nowMs()
    if action == "power_night" then
        return SC.PowerNight and SC.PowerNight.talk(actor) or "I haven't caught a programme lately.", "undecided", false
    elseif action == "doing" then
        return doingResponse(actor, state, description)
    elseif action == "plans" then
        if SC.Objectives and type(SC.Objectives.respondPlans) == "function" then
            return SC.Objectives.respondPlans(state, actor)
        end
        return nil, nil, false, "objectives_unavailable"
    elseif action == "status" then
        local grief = type(description.grief) == "table" and description.grief or nil
        if grief and tonumber(grief.currentIntensity or 0) > 0 then
            local subject = grief.subjectDisplayName or grief.subjectName
                or "someone from our group"
            return varied(actor, "status.grief", text("IGUI_SC_Status_Grieving",
                "I am not all right yet. %1 is gone, and I need time.", subject),
                { subject }, state), "undecided", false
        end
        local need = needCode(description, state)
        if need ~= "ready" then
            local response = needResponses[need]
            return varied(actor, "status." .. tostring(need),
                text(response[1], response[2]), nil, state), response[3], false
        end
        if Relationship.mood(state) == "shaken" or Relationship.mood(state) == "uneasy" then
            return varied(actor, "status.shaken", text("IGUI_SC_Status_Shaken",
                "Physically I am okay. I am still trying to settle my nerves."),
                nil, state), "undecided", false
        end
        local voice = type(state.personalityProfile) == "table"
            and state.personalityProfile.archetype or state.personality or "practical"
        local fallbacks = {
            brave = "I am holding up. Point me where you need me.",
            cautious = "I am holding up. I am still watching our exits.",
            caring = "I am all right. How are you holding up?",
            practical = "I am holding up. Our supplies and gear are in order for now.",
        }
        return voicedReply(actor, "status.ready", text("IGUI_SC_Status_Good_" .. tostring(voice),
            fallbacks[voice] or fallbacks.practical), state, "thumbsup", false)
    elseif action == "needs" then
        local response = needResponses[needCode(description, state)]
        local need = needCode(description, state)
        return varied(actor, "status." .. tostring(need),
            voiced(state, text(response[1], response[2])), nil, state), response[3], false
    elseif action == "memory" then
        local story = latestMemory(state, function(candidate)
            return candidate.kind == "addon_story" and candidate.told ~= true
                and type(candidate.text) == "string" and candidate.text ~= ""
        end)
        if story then
            return story.text, "undecided", false, nil, { storySource = story.source, storyText = story.text }
        end
        if SC.Recall then
            local line,receipt=SC.Recall.prepare(actor,{force=true,player=player,salt="player_request"})
            if line then return line,"undecided",false,nil,receipt end
        end
        -- A story already told comes up again only when there is nothing else to say.
        local memory = latestMemory(state, function(candidate) return candidate.kind ~= "addon_story" end)
            or latestMemory(state)
        if type(memory) == "table" and memory.kind == "companion_died" then
            local subject = type(memory.subjectName) == "string"
                and memory.subjectName or "someone from our group"
            return varied(actor, "memory.companion_died",
                Relationship.memoryText(memory), { subject }, state), "undecided", false
        end
        return Relationship.memoryText(memory), "undecided", false
    elseif action == "background" then
        return backgroundResponse(actor,state)
    elseif action == "opinion" then
        local senses = SC.Senses and SC.Senses.cached and SC.Senses.cached(actor)
        local danger = tonumber(description.immediateCount or 0) > 0
            or tonumber(description.threatCount or 0) > 0
            or senses and (tonumber(senses.threatCount or 0) > 0
                or tonumber(senses.immediateCount or 0) > 0
                or type(senses.humanThreat) == "table"
                or #(senses.threats or {}) > 0)
        if danger or clamp(state.stress, 0, 100) >= 60 then
            return varied(actor, "opinion.danger", text("IGUI_SC_Opinion_Danger",
                "We are pushing our luck. I want a clear way out before we go farther."),
                nil, state), "ceasefire", false
        end
        local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active()
        local resident = base and SC.BaseLife.resident and SC.BaseLife.resident(U().idOf(actor))
        if resident and resident.baseId == base.id and (state.order == "base_duty"
            or SC.BaseLife.isInside and SC.BaseLife.isInside(actor) == true) then
            return voicedReply(actor, "opinion.camp", text("IGUI_SC_Opinion_Camp",
                "It's ours, for now. Let's keep it that way."), state, "signalok", false)
        end
        if state.order == "guard" then
            return varied(actor, "opinion.guard", text("IGUI_SC_Opinion_Guard",
                "This position can work, but I am keeping an eye on the exits."),
                nil, state), "signalok", false
        end
        if state.scavenge == true then
            return varied(actor, "opinion.scavenge", text("IGUI_SC_Opinion_Scavenge",
                "I can search as we move. I will leave anything you have already claimed alone."),
                nil, state), "signalok", false
        end
        local voice = type(state.personalityProfile) == "table"
            and state.personalityProfile.archetype or state.personality or "practical"
        local fallbacks = {
            brave = "We can handle a fight, but only if it gets us somewhere.",
            cautious = "Slow and deliberate. I want a clear way back out.",
            caring = "We stay together and avoid fights that put either of us at needless risk.",
            practical = "We conserve ammunition, keep our tools ready, and choose useful fights.",
        }
        return voicedReply(actor, "opinion.general", text("IGUI_SC_Opinion_" .. tostring(voice),
            fallbacks[voice] or fallbacks.practical), state, "yes", false)
    elseif action == "relationship" then
        local tier = Relationship.tier(state)
        local fallback = text("IGUI_SC_Relationship_" .. tier,
            tier == "family" and "You are family to me now. I am not walking away."
            or tier == "close" and "I trust you with my life. That is not something I say lightly."
            or tier == "trusted" and "We have been through enough that I know you will be there."
            or tier == "ally" and "We work well together. Trust takes time, but we are getting there."
            or "I am still getting to know you. Give me time.")
        return voicedReply(actor, "relationship." .. tostring(tier), fallback, state,
            tier == "cautious" and "undecided" or "thankyou", false)
    elseif action == "encourage" then
        local lastEncouragedAt = tonumber(state.lastEncouragedAt) or 0
        if lastEncouragedAt > 0 and now < lastEncouragedAt + 120000 then
            return varied(actor, "encourage.recent", text("IGUI_SC_Encourage_Recent",
                "I heard you. Give me a minute to breathe."), nil, state), "yes", false
        end
        if clamp(state.stress, 0, 100) < 30 and clamp(state.morale, 0, 100) > 60 then
            return varied(actor, "encourage.not_needed", text("IGUI_SC_Encourage_NotNeeded",
                "I am good. Save that speech for when one of us really needs it."),
                nil, state), "thumbsup", false
        end
        state.lastEncouragedAt = now
        state.stress = clamp((state.stress or 12) - 12, 0, 100)
        state.morale = clamp((state.morale or 55) + 8, 0, 100)
        state.bond = clamp((state.bond or 0) + 1, 0, 100)
        return voicedReply(actor, "encourage.accept", text("IGUI_SC_Encourage_Response",
            "Thank you. I needed to hear that."), state, "thankyou", true)
    elseif action == "praise" then
        local memory = latestMemory(state, function(candidate)
            return candidate.praised ~= true and (candidate.kind == "rescued_player"
                or candidate.kind == "shared_escape" or candidate.kind == "player_helped"
                or candidate.kind == "worked")
        end)
        if not memory then
            return varied(actor, "praise.none", text("IGUI_SC_Praise_NoEvent",
                "Thanks, but let us save the celebration until the work is done."),
                nil, state), "shrug", false
        end
        memory.praised = true
        state.bond = clamp((state.bond or 0) + 3, 0, 100)
        state.morale = clamp((state.morale or 55) + 6, 0, 100)
        state.care.praise = (tonumber(state.care.praise) or 0) + 1
        return voicedReply(actor, "praise.accept", text("IGUI_SC_Praise_Response",
            "That means more than you know."), state, "thankyou", true)
    end
    return nil, nil, false, "unsupported_conversation"
end

function Relationship.reset(actor)
    if actor then observations[actor] = nil else observations = setmetatable({}, { __mode = "k" }) end
    return true
end

return Relationship
