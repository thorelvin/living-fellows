-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local AddonFolk = {}
SC.AddonFolk = AddonFolk

local ASK_TO_JOIN = ":recruitment_ask"
local START_TRIAL = ":recruitment_trial"
local TALK_RADIUS = 6
local GREETING_RETRY_MS = 2000

-- Author callbacks can call back into LF before their result has committed.
-- Recruitment summaries may project a new group around the same story.
local deciding = setmetatable({}, { __mode = "k" })

function AddonFolk.busy(group)
    return group and deciding[group.oddball] == true
end

local function decide(story, fn, ...)
    if deciding[story] then return false end
    deciding[story] = true
    local called, ok, result, detail = pcall(fn, ...)
    deciding[story] = nil
    if not called then error(ok, 0) end
    return ok, result, detail
end

local function moving(id)
    local control = SC.CompanionControl
    return control and control.movingPerson and control.movingPerson(id)
end

local function activeStory(group, id)
    local story = SC.OddballKit.story(group, id)
    if not story or story.addonLeaving or group.lifecycle == "destroyed" then return nil end
    local recruitment = group.recruitment
    local status = recruitment and recruitment.status
    if status == "trial" or status == "joined" or status == "dead" then return nil end
    return story
end

local function interaction(group, player, id, sourceActor)
    local story = activeStory(group, id)
    if not story or not player or group.standing == "Hostile"
        or group.lifecycle == "hostile" or group.permanentHostility == true then return nil end
    local actor = SC.OddballKit.livingActor(group)
    if not actor or (sourceActor and sourceActor ~= actor) then return nil end
    local utility = SC.GameplayUtil
    local _, _, playerZ = utility.position(player)
    local _, _, actorZ = utility.position(actor)
    if playerZ == nil or playerZ ~= actorZ or utility.isDead(player)
        or not SC.OddballKit.seenWithin(actor, player, TALK_RADIUS) then return nil, nil, true end
    return story, actor
end

local function snapshot(story)
    -- Stage is the public story. Placement, setup, and recovery receipts stay
    -- with their owners even when the add-on mutates the callback argument.
    return { stage = story.stage or "unmet" }
end

local function context(group)
    local age = SC.OddballKit.ageHours() or 0
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local hour = time and select(1, SC.GameplayUtil.call(time, "getTimeOfDay"))
    if not SC.StableValue.isFinite(age) or age < 0 then age = 0 end
    if not SC.StableValue.isFinite(hour) or hour < 0 or hour >= 24 then hour = age % 24 end
    local standing = group.standing
    if standing ~= "Tolerated" and standing ~= "Trusted" and standing ~= "Hostile" then
        standing = "Wary"
    end
    return { near = true, day = math.floor(age / 24), hour = hour, standing = standing:lower() }
end

local function displayText(value, maximumBytes, preserveSlots)
    if type(value) == "string" then return value end
    return SC.AddonText and SC.AddonText.resolve(value, maximumBytes, preserveSlots)
end

local function speak(id, beat, pool, story, actor)
    local counters = story.lines or {}
    local next = { lines = { [beat] = counters[beat] } }
    local entry = SC.OddballKit.nextLine(pool, next, beat)
    local line = displayText(entry, 189, true)
    if not line then return false, "text_key_not_found" end
    local accepted, reason = SC.Oddballs.say(actor, line, { id = id, beat = beat })
    if accepted then
        story.lines = counters
        counters[beat] = next.lines[beat]
    end
    return accepted, reason
end

local function reportChoice(id, group, choice, reason)
    local diagnostics = SC.Diagnostics
    if diagnostics and type(diagnostics.report) == "function" then
        diagnostics.report("oddballs", group.id, "add-on Folk choice rejected",
            id .. "." .. choice .. " " .. tostring(reason))
    end
end

local function template(definition)
    local where = definition.where
    local rooms
    if where.rooms then
        rooms = {}
        for _, name in ipairs(where.rooms) do rooms[name] = true end
    end
    local outside = where.landmark == true or where.roadside == true
    local identity = definition.identity
    local placed = definition.placed
    return {
        id = definition.id,
        name = identity.forename .. " " .. identity.surname,
        identity = identity,
        archetype = outside and "oddball_roamer" or "oddball_resident",
        kind = outside and "roamer" or "resident",
        rooms = rooms, roomContains = where.roomContains, outdoorSite = outside,
        firstEligibleWorldDay = definition.firstDay,
        recruitment = definition.canRecruit ~= nil, recruitedVoice = definition.voice,
        kit = #definition.kit > 0 and { items = definition.kit } or nil,
        placed = placed and { x = placed.x, y = placed.y, z = placed.z, radius = placed.radius,
            protect = placed.protect, clear = placed.clear } or nil,
    }
end

-- A placed home must be a square the game's map has (checked once the world
-- is loaded; before that nothing can tell).
local function homeOnMap(home)
    local utility = SC.GameplayUtil
    local world = type(getWorld) == "function" and getWorld() or nil
    local grid, gridKnown = utility.call(world, "getMetaGrid")
    if not gridKnown or grid == nil then return true end
    local valid, known = utility.call(grid, "isValidSquare", home.x, home.y)
    return not known or valid ~= false
end

local clothingStylesById = {}
-- Background, skills and starting relationship, for the person's
-- first creation (SCFactions profileFor).
local startById = {}

function AddonFolk.clothingStyles(id)
    return clothingStylesById[id]
end

function AddonFolk.startingProfile(id)
    return startById[id]
end

local function recruitmentPerson(group, id)
    local member = group.members and group.members[1]
    if not member or group.members[2] ~= nil or not member.actorId
        or member.alive == false or member.hibernated or member.departed then return nil end
    local record = SC.Registry.byId(member.actorId)
    local actor = record and record.actor
    if not actor or record.id ~= member.actorId or record.recruited ~= false
        or actor ~= SC.OddballKit.livingActor(group)
        or not SC.Registry.isActive(actor, record.id)
        or (record.runtime and record.runtime.removalPending) then return nil end
    local affiliation = SC.Factions.affiliation(record)
    local currentGroup = affiliation and affiliation.group
    -- Recruitment.summary projects the recruitment state for menu reads.
    -- Its group still points to the live story and member.
    if not currentGroup or currentGroup.id ~= group.id or currentGroup.oddball ~= group.oddball
        or affiliation.member ~= member or group.oddball.id ~= id then return nil end
    return record, actor
end

-- conversations: the API's dialogue side (readiness, open), for menu
-- choices that open one of the add-on's conversations.
function AddonFolk.binder(guard, conversations)
    return function(record, definition)
        local id = definition.id
        local function resolveNote(name)
            return SC.Notes and SC.Notes.reference(record.id, name)
        end
        for index, entry in ipairs(definition.kit) do
            if type(entry) == "table" then
                local key = resolveNote(entry.note)
                if not key then return false, "folk_definition_invalid", "kit[" .. index .. "]",
                    "must name a ready note from this add-on" end
                definition.kit[index] = key
            end
        end
        local home = definition.placed
        if home and not homeOnMap(home) then
            return false, "folk_definition_invalid", "where.at", "must be inside the map"
        end
        -- A route stop's emote is checked now that the game's emote names
        -- (SCRelationship, client code) are loaded.
        if definition.route then
            for index, point in ipairs(definition.route.points) do
                if point.emote ~= nil and not (SC.Relationship and SC.Relationship.isEmote(point.emote)) then
                    return false, "folk_definition_invalid", "route.points[" .. index .. "].emote",
                        "must be one of the game's emote names"
                end
            end
        end
        -- A placed Folk's post is their home square (post holds it, pace walks
        -- the room around it, route walks the round and holds it off hours).
        local homePost = home and { x = home.x, y = home.y, z = home.z } or nil
        local moves = SC.FolkMoves.style(definition.moves, homePost and {
            post = function() return homePost end, anyArea = true, route = definition.route,
            folk = id, say = function(actor, index, entry)
                local line = displayText(entry, 189, true)
                if not line then return false, "text_key_not_found" end
                return SC.Oddballs.say(actor, line, { id = id, beat = "route" .. index })
            end } or nil)
        if not moves then return false, "folk_movement_unavailable" end
        -- The same background IDs as lf.people.spawn, checked now that
        -- Living Fellows' backgrounds are loaded.
        local background
        if definition.background ~= nil then
            background = SC.Background and SC.Background.normalizeProfession(definition.background)
            if not background then
                return false, "folk_definition_invalid", "identity.background", "must be a Living Fellows background ID"
            end
        end
        local choices = {}
        for _, choice in ipairs(definition.menu) do choices[choice.id] = choice end
        local nextGreeting = setmetatable({}, { __mode = "k" })
        local behavior = { siteFor = moves.siteFor }

        local function allows(choice, story, group)
            if not choice.enabled then return true end
            local ok, available = decide(story, guard, record, "folk", id .. "." .. choice.id .. ".enabled",
                choice.enabled, snapshot(story), context(group))
            return ok and available == true
        end

        function behavior.intentFor(actor, player, perception, group)
            if group.oddball.addonLeaving and group.oddball.addonLeaving == SC.Registry.idOf(actor) then
                return { mode = "folk_leave" }
            end
            if activeStory(group, id) then return moves.intentFor(actor, player, perception, group) end
        end

        function behavior.update(actor, player, runtime, intent, group)
            if group.oddball.addonLeaving and group.oddball.addonLeaving == SC.Registry.idOf(actor) then
                return SC.BanditCaptivity.walkAway(actor, player, "person_leave")
            end
            if not activeStory(group, id) then return false, "folk_inactive" end
            return moves.update(actor, player, runtime, intent, group)
        end

        function behavior.canRecruit(group)
            local story = activeStory(group, id)
            if not story or not definition.canRecruit or SC.FolkExchange.blocked(group) then return false end
            local companion, actor = recruitmentPerson(group, id)
            if not companion or AddonFolk.busy(group) or moving(companion.id) then return false end
            local arguments = snapshot(story)
            arguments.person = companion.id
            local ok, allowed = decide(story, guard, record, "folk", id .. ".canRecruit",
                definition.canRecruit, arguments)
            if not ok or allowed ~= true or activeStory(group, id) ~= story or SC.FolkExchange.blocked(group) then
                return false
            end
            local current, currentActor = recruitmentPerson(group, id)
            return current == companion and currentActor == actor and not moving(companion.id)
        end

        -- A conversation choice is listed while its conversation is
        -- bound, and enabled only while it could open now.
        local function conversation(choice, actor)
            local dialogue = SC.AddonDialogue
            if not conversations or not dialogue or not dialogue.has(record.id, choice.dialogue) then return nil end
            return conversations.readiness(record, SC.Registry.idOf(actor), choice.dialogue) == nil
        end

        function behavior.menuOptions(group, player, sourceActor)
            local story, actor = interaction(group, player, id, sourceActor)
            if not story or SC.FolkExchange.blocked(group) then return {} end
            local options = {}
            for _, choice in ipairs(definition.menu) do
                local label = displayText(choice.label, 48)
                local ready = true
                if choice.dialogue then ready = conversation(choice, actor) end
                if label and ready ~= nil then
                    options[#options + 1] = {
                        id = choice.id, label = label, enabled = ready and allows(choice, story, group) == true,
                    }
                end
            end
            local recruitment = definition.canRecruit and SC.FactionRecruitment.summary(group)
            if recruitment and recruitment.canAsk then
                options[#options + 1] = { id = ASK_TO_JOIN, enabled = true,
                    label = SC.GameplayUtil.text("UI_SC_Faction_RecruitmentAsk") }
            elseif recruitment and recruitment.canStartTrial then
                options[#options + 1] = { id = START_TRIAL, enabled = true,
                    label = SC.GameplayUtil.text("UI_SC_Faction_RecruitmentStartTrial") }
            end
            return options
        end

        function behavior.action(group, choiceId, player)
            local story, actor, distant = interaction(group, player, id)
            if not story then
                return false, "folk_unreachable", false, distant and "folk_out_of_reach" or nil
            end
            local exchange = SC.FolkExchange
            if not exchange.settled(group, actor, player) then return false, "folk_trade_recovery_pending" end
            if choiceId == ASK_TO_JOIN then return SC.FactionRecruitment.ask(group, player, false) end
            if choiceId == START_TRIAL then return SC.FactionRecruitment.startTrial(group, player, false) end
            local choice = choices[choiceId]
            if not choice or not allows(choice, story, group) then return false, "folk_choice_unavailable" end
            if choice.dialogue then
                if not conversations then return false, "folk_choice_unavailable" end
                local opened, why = conversations.open(record, SC.Registry.idOf(actor), choice.dialogue)
                if opened ~= true then
                    reportChoice(id, group, choice.id, why)
                    return false, why
                end
                SC.Oddballs.markMet(group, "faction", actor)
                return true
            end
            local ok, raw = decide(story, guard, record, "folk", id .. "." .. choice.id .. ".choose",
                choice.choose, snapshot(story), context(group))
            if not ok then return false, raw, false, "folk_choice_callback_failed" end
            local result, reason, path = SC.FolkDefinition.choiceResult(raw, definition.lines, resolveNote)
            if not result then
                if reason then reportChoice(id, group, choice.id, reason .. (path and " (" .. path .. ")" or "")) end
                return false, reason or "folk_choice_declined", false, path
            end
            local spoke
            local accepted, detail = decide(story, exchange.run, group, actor, player, result, result.say and function()
                local spoken, reason = speak(id, result.say, definition.lines[result.say], story, actor)
                spoke = spoken == true
                return spoken, reason
            end or nil)
            if accepted == true then SC.Oddballs.markMet(group, "faction", actor)
            else reportChoice(id, group, choice.id, detail) end
            return accepted, detail, spoke
        end

        function behavior.pulse(group, player, current)
            local exchange = SC.FolkExchange
            local blocked = exchange.blocked(group)
            local story = activeStory(group, id)
            local greet = story and definition.lines.greet and story.greeted ~= true
            if not story or (group.discovered == true and not greet and not blocked) then return true end
            local _, actor = interaction(group, player, id)
            if not actor then return true end
            if blocked and not exchange.settled(group, actor, player) then return true end
            if group.discovered ~= true then SC.Oddballs.markMet(group, "faction", actor) end
            if greet
                and current >= (nextGreeting[group] or 0) then
                nextGreeting[group] = current + GREETING_RETRY_MS
                if speak(id, "greet", definition.lines.greet, story, actor) then
                    story.greeted, nextGreeting[group] = true, nil
                end
            end
            return true
        end

        local accepted, reason = SC.Oddballs.add(template(definition), behavior)
        if accepted then
            clothingStylesById[id] = definition.clothingStyles
            if background or definition.skills or definition.relationship then
                startById[id] = { background = background, skills = definition.skills,
                    relationship = definition.relationship }
            end
        end
        return accepted, reason
    end
end

-- lf.folk.get. Built from the saved Folk record alone: whether
-- the Folk has appeared, how its story ended, and its group. Nothing is
-- scanned, and the caller gets a fresh copy.
local LEFT = { left = true, addon_missing = true }

local function savedId(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- Require the same unrecruited person in one authoritative location. A
-- faction member ID alone survives even a lost or quarantined actor save.
local function ownedActor(group, member, actorId, finishing)
    local record = SC.Registry.byId(actorId)
    local pending = SC.Persistence.isPending(actorId)
    local restore = SC.Persistence.pendingRestoreStatus(actorId)
    if member.waking or member.spawnQueued or restore == "quarantined"
        or restore == "spawn_pending" then return false end
    if record then
        local actor = record.actor
        local affiliation = actor and SC.Factions.affiliation(record)
        local retry = finishing and record.runtime and record.runtime.removalPending
        return not pending and not member.hibernated and record.id == actorId
            and record.recruited == false and record.factionId == group.id
            and affiliation and affiliation.group == group and affiliation.member == member
            and SC.Registry.idOf(actor) == actorId and not SC.GameplayUtil.isDead(actor)
            and (retry or SC.Registry.isActive(actor, actorId)
                and not (record.runtime and record.runtime.removalPending)), actor
    end
    if pending then
        return not member.hibernated and SC.Persistence.pendingFactionPosition(actorId, group.id) ~= nil
    end
    local saved = member.hibernated and member.snapshot
    local position = saved and saved.position
    return position and saved.id == actorId and saved.factionId == group.id
        and saved.recruited == false and SC.Factions.retainsActor(actorId)
        and SC.StableValue.isFinite(position.x) and SC.StableValue.isFinite(position.y)
        and SC.StableValue.isFinite(position.z)
end

local function subject(id, leaving, finishing)
    local saved = SC.Oddballs.folkRecord(id)
    if not saved then return nil, "folk_not_found" end
    local group = saved.group
    local story = group and group.oddball
    local member = group and group.members and group.members[1]
    local actorId = member and member.actorId
    local recruitment = group and group.recruitment
    local status = recruitment and recruitment.status
    if not saved.appeared or saved.ended or not story or not story.spawned or story.id ~= id
        or not SC.Factions.isActiveGroup(group) or not SC.Factions.memberIsPresent(member)
        or group.members[2] or not SC.Registry.isValidId(actorId)
        or story.addonActorId and story.addonActorId ~= actorId
        or status == "trial" or status == "joined" or status == "dead"
        or recruitment and recruitment.joinedActorId then return nil, "folk_unavailable" end
    if finishing then
        if group ~= finishing or story.addonLeaving ~= actorId then return nil, "folk_unavailable" end
    elseif story.addonLeaving then return nil, "folk_busy" end
    local matches, actor = ownedActor(group, member, actorId, finishing)
    if not matches then return nil, "folk_unavailable" end
    if leaving and (status == "candidate" or AddonFolk.busy(group) or moving(actorId)
        or SC.FolkExchange.blocked(group) or SC.Trade.hasPendingActor(actorId)
        or SC.AddonScenes.hasPerson(actorId)
        or SC.AddonDialogue.inPlayerConversation(actorId, actor)
        or SC.Expedition.isMemberId(actorId) or SC.HomeTrip.isMemberId(actorId)
        or SC.Vehicle.contains(actorId)) then return nil, "folk_busy" end
    return story, actorId, group
end

-- Movement owns its own admission checks, including a route already underway.
function AddonFolk.movementSubject(id, actorId)
    local story, person, group = subject(id)
    if not story then return nil, person end
    if person == actorId then return group end
    return nil, "folk_unavailable"
end

function AddonFolk.setStage(id, stage)
    local story, reason = subject(id)
    if not story then return false, reason end
    if not SC.FolkDefinition.validStage(stage) then return false, "folk_stage_invalid" end
    story.stage = stage
    return true
end

function AddonFolk.leave(id)
    local story, actorId = subject(id, true)
    if not story then return false, actorId end
    story.addonLeaving = actorId
    return true
end

function AddonFolk.readyToLeave(group)
    return subject(group.oddball.id, true, group) ~= nil
end

function AddonFolk.status(id)
    local saved = SC.Oddballs.folkRecord(id)
    if not saved then return nil end
    local group, ended = saved.group, saved.ended
    local story = group and group.oddball
    local members = group and type(group.members) == "table" and group.members or nil
    local member = members and type(members[1]) == "table" and members[1] or nil
    local recruitment = group and type(group.recruitment) == "table" and group.recruitment or nil
    local joined = recruitment and savedId(recruitment.joinedActorId)
    local status = {
        folk = id,
        stage = story and type(story.stage) == "string" and story.stage or "unmet",
        met = group ~= nil and group.discovered == true,
    }
    if ended == "dead" or (member and member.alive == false)
        or (recruitment and recruitment.status == "dead") then
        status.state = "dead"
    elseif ended == "left" then
        status.state = "left"
    elseif ended == "recruited" or (recruitment and recruitment.status == "joined") then
        status.state = "recruited"
    elseif ended ~= nil then
        status.state = LEFT[ended] and "left" or "retired"
    elseif saved.appeared and group and group.lifecycle ~= "destroyed" then
        -- A trial still counts: they can go home again until they join.
        status.state = "active"
        status.person = member and savedId(member.actorId)
    else
        status.state = saved.appeared and "retired" or "waiting"
    end
    if joined and status.state ~= "active" then status.companion = joined end
    local home = SC.Oddballs.placedHome(id)
    if home then status.home = { x = home.x, y = home.y, z = home.z } end
    return status
end

-- A joined Folk who later leaves the player (dismissed, sent away) is
-- written onto the Folk's record; "retired" is the cleanup of a dead
-- companion. Deaths are already recorded by SCFactions.memberDied.
if SC.Lifecycle then
    SC.Lifecycle.on("companion-departure", "addon-folk", function(_, reason, definitionId)
        if SC.Oddballs and SC.StableValue.isAddonKind(definitionId) then
            SC.Oddballs.noteCompanionEnded(definitionId, reason == "retired" and "dead" or "left")
        end
    end)
end

return AddonFolk
