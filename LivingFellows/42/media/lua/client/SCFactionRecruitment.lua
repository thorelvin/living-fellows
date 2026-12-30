-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.Lifecycle and type(require) == "function" then pcall(require, "SCLifecycle") end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end
SC.FactionRecruitment = SC.FactionRecruitment or {}

local Recruitment = SC.FactionRecruitment
local SCHEMA = 1
local statuses = {
    available = true, candidate = true, trial = true, joined = true,
    returned = true, declined = true, dead = true,
}

local function U()
    return SC.GameplayUtil
end

local function worldHour()
    if type(getGameTime) == "function" then
        local ok, gameTime = pcall(getGameTime)
        if ok and gameTime ~= nil then
            local value, called = U().call(gameTime, "getWorldAgeHours")
            if called and tonumber(value) then return tonumber(value) end
        end
    end
    return U().nowMs() / 3600000
end

local copyLimits = {
    origin = { maxDepth = 3, maxEntries = 32 },
    summary = { maxDepth = 4, maxEntries = 128 },
}

local function strictCopy(value, limit, path)
    if not SC.StableValue or type(SC.StableValue.copyStrict) ~= "function" then
        return nil, "stable copy unavailable at " .. tostring(path or "$.recruitment")
    end
    return SC.StableValue.copyStrict(value, {
        maxDepth = limit.maxDepth,
        maxEntries = limit.maxEntries,
        path = path or "$.recruitment",
    })
end

local function append(list, value, maximum)
    list[#list + 1] = value
    while #list > maximum do table.remove(list, 1) end
end

local function groupFor(groupOrId)
    if type(groupOrId) == "table" then return groupOrId end
    return SC.Factions and type(SC.Factions.group) == "function"
        and SC.Factions.group(groupOrId) or nil
end

local function memberFor(group, memberKey)
    return group and SC.Factions and type(SC.Factions.member) == "function"
        and SC.Factions.member(group, memberKey) or nil
end

local function memberName(member)
    local identity = type(member) == "table" and type(member.identity) == "table"
        and member.identity or {}
    local first, last = identity.forename, identity.surname
    if identity.nameText and SC.FolkIdentity then first, last = SC.FolkIdentity.nameParts(identity) end
    first, last = tostring(first or "Unknown"), tostring(last or "Survivor")
    return first .. " " .. last, first
end

local function activeRecord(member)
    if not member or type(member.actorId) ~= "string" or not SC.Registry
        or type(SC.Registry.byId) ~= "function" then return nil end
    local record = SC.Registry.byId(member.actorId)
    return record and record.actor and record or nil
end

local function completedContracts(group)
    return math.max(0, math.floor(tonumber(group and group.social and group.social.trade
        and group.social.trade.completedContracts) or 0))
end

local function unresolvedOffenses(group)
    local count = 0
    for _, offense in ipairs(group and group.offenses or {}) do
        if offense.forgiven ~= true then count = count + 1 end
    end
    return count
end

local function presentCount(group)
    return SC.Factions and type(SC.Factions.presentCount) == "function"
        and SC.Factions.presentCount(group) or 0
end

local function relationshipWeight(group, memberKey)
    local total, strongest, kind = 0, 0, nil
    for _, relation in pairs(group and group.life and group.life.relationships or {}) do
        if relation.left == memberKey or relation.right == memberKey then
            local weight = math.max(0, tonumber(relation.trust) or 0) * 0.12
                + math.max(0, tonumber(relation.affinity) or 0) * 0.08
                - math.max(0, tonumber(relation.tension) or 0) * 0.04
            total = total + weight
            if weight > strongest then strongest, kind = weight, relation.kind end
        end
    end
    return total, kind
end

local function candidateScore(group, member)
    local lifeValues = group.life and group.life.personality
        and group.life.personality.values or {}
    local ties = relationshipWeight(group, member.key)
    local score = 50
        + (tonumber(group.reputation) or -20) * 0.25
        + completedContracts(group) * 6
        + (tonumber(lifeValues.openness) or 50) * 0.20
        - (tonumber(lifeValues.solidarity) or 50) * 0.10
        - ties * 0.35
    if member.role == "leader" then score = score - 32
    elseif member.role == "watch" then score = score - 8
    elseif member.role == "resident" then score = score + 5 end
    if group.life and group.life.crisis and group.life.crisis.active then score = score - 20 end
    return math.floor(score + 0.5)
end

local function authoredCandidateKey(group)
    local story = group.oddball
    local key = type(story) == "table" and story.recruitmentCandidateKey
    if type(key) == "string" and key ~= "" then return key end
end

local function selectCandidate(group)
    if type(group.oddball) == "table" then
        local preferred = authoredCandidateKey(group)
        if preferred then
            local candidate = memberFor(group, preferred)
            if candidate and SC.Factions.memberIsPresent(candidate)
                and activeRecord(candidate) then
                return candidate, candidateScore(group, candidate),
                    "preferred_candidate_available"
            end
            return nil, nil, "candidate_not_loaded"
        end
        for _, member in ipairs(group.members or {}) do
            if (group.oddball.captives ~= true or member.role == "leader")
                and SC.Factions and SC.Factions.memberIsPresent
                and SC.Factions.memberIsPresent(member) and activeRecord(member) then
                return member, candidateScore(group, member), "candidate_available"
            end
        end
        return nil, nil, "candidate_not_loaded"
    end
    local selected, selectedScore, present, loaded = nil, nil, 0, 0
    for _, member in ipairs(group.members or {}) do
        local isPresent = SC.Factions and SC.Factions.memberIsPresent
            and SC.Factions.memberIsPresent(member)
        if isPresent then present = present + 1 end
        if isPresent and activeRecord(member) then
            loaded = loaded + 1
            local score = candidateScore(group, member)
            local essential = member.role == "leader" and presentCount(group) <= 2
            if not essential and score >= 25
                and (selected == nil or score > selectedScore
                    or score == selectedScore and tostring(member.key) < tostring(selected.key)) then
                selected, selectedScore = member, score
            end
        end
    end
    if selected then return selected, selectedScore, "candidate_available" end
    if present > 0 and loaded == 0 then return nil, nil, "candidate_not_loaded" end
    return nil, nil, "household_refused_recruitment"
end

function Recruitment.initialize(groupOrId)
    local group = groupFor(groupOrId)
    if not group then return nil, "faction_unavailable" end
    local state = type(group.recruitment) == "table" and group.recruitment or {}
    group.recruitment = state
    state.schema = SCHEMA
    state.status = statuses[state.status] and state.status or "available"
    state.history = type(state.history) == "table" and state.history or {}
    state.attempts = math.max(0, math.floor(tonumber(state.attempts) or 0))
    state.extensions = math.max(0, math.floor(tonumber(state.extensions) or 0))
    state.cooldownUntilHour = tonumber(state.cooldownUntilHour) or 0
    state.nextPulseAt = tonumber(state.nextPulseAt) or 0
    if (state.status == "candidate" or state.status == "trial")
        and not memberFor(group, state.candidateKey) then
        state.status, state.candidateKey, state.actorId = "available", nil, nil
        state.reason = "candidate_no_longer_exists"
    end
    return state
end

local function eligibility(group, forced)
    local state = Recruitment.initialize(group)
    local oddball = type(group.oddball) == "table"
    local current = worldHour()
    if state.status == "trial" then return false, "trial_already_active" end
    if state.status == "joined" then return false, "household_member_already_joined" end
    if state.status == "dead" then return false, "candidate_died" end
    if (state.status == "returned" or state.status == "declined")
        and current < state.cooldownUntilHour and forced ~= true then
        return false, "recruitment_cooldown"
    end
    if (state.status == "returned" or state.status == "declined")
        and current >= state.cooldownUntilHour then
        state.status, state.candidateKey, state.actorId = "available", nil, nil
        state.reason = nil
    end
    if forced ~= true then
        if SC.Config and U().config("factionRecruitmentEnabled") ~= true then
            return false, "faction_recruitment_disabled"
        end
        if group.discovered ~= true and not oddball then
            return false, "faction_not_discovered"
        end
        if group.standing == "Hostile" or group.lifecycle == "hostile"
            or group.permanentHostility == true then return false, "faction_hostile" end
        if unresolvedOffenses(group) > 0 then return false, "unresolved_offenses" end
        if oddball then
            if not SC.Oddballs or type(SC.Oddballs.canRecruit) ~= "function"
                or SC.Oddballs.canRecruit(group) ~= true then
                return false, "oddball_story_incomplete"
            end
        else
            if group.standing ~= "Trusted" then return false, "trusted_standing_required" end
            local required = U().config("factionRecruitmentContractsRequired")
            if completedContracts(group) < required then return false, "more_contracts_required" end
        end
    end
    if presentCount(group) <= 1 and not oddball then return false, "last_household_resident" end
    local preferred = authoredCandidateKey(group)
    -- Older offers could name a substitute while the authored recruit was
    -- unavailable. A fresh conversation names the authored recruit.
    if preferred and state.status == "candidate" and state.candidateKey ~= preferred then
        state.status, state.candidateKey, state.actorId = "available", nil, nil
        state.reason = nil
    end
    local candidate = state.status == "candidate" and memberFor(group, state.candidateKey) or nil
    if candidate and activeRecord(candidate)
        and (not preferred or SC.Factions.memberIsPresent(candidate)) then return true, candidate end
    local ignoredScore, selectionReason
    candidate, ignoredScore, selectionReason = selectCandidate(group)
    if not candidate then return false, selectionReason end
    return true, candidate
end

local function canTalk(group, player, forced)
    if forced == true then return true end
    if type(group.oddball) == "table" then
        if group.standing == "Hostile" or group.lifecycle == "hostile" then
            return false, "faction_hostile"
        end
        for _, member in ipairs(group.members or {}) do
            local record = (group.oddball.captives ~= true or member.role == "leader")
                and activeRecord(member) or nil
            if record and player and U().distance(player, record.actor) <= 6
                and (not U().canSee or U().canSee(player, record.actor) == true) then
                return true
            end
        end
        return false, "candidate_too_far_away"
    end
    if not SC.FactionContracts or type(SC.FactionContracts.canTalk) ~= "function" then
        return false, "conversation_unavailable"
    end
    return SC.FactionContracts.canTalk(group.id, player)
end

-- Rebuild voice attribution from the same member the recruitment owner
-- verified. An older trial may have no identity in its origin receipt.
local function folkOrigin(group, member, origin)
    local identity = SC.FolkIdentity
    if not identity then return origin end
    local folk = identity.fromGroup(group, member)
    if not folk and origin.folk == nil then return origin end
    local copy = {}
    for key, value in pairs(origin) do copy[key] = value end
    copy.folk = folk
    copy.folkFacts = folk and (identity.snapshot(group, folk)
        or (origin.folk == folk and identity.savedFacts(folk, origin.folkFacts))) or nil
    return copy
end

local function say(group, member, topic, key, fallback, record)
    record = record or activeRecord(member)
    if record and record.actor then
        local localized = U().text(key, fallback)
        if SC.Dialogue and type(SC.Dialogue.say) == "function" then
            local folk = SC.FolkIdentity and SC.FolkIdentity.observeCandidate(group, member, record.actor)
            SC.Dialogue.say(record.actor, topic, nil, nil, { fallback = localized, folk = folk })
        else
            U().say(record.actor, localized)
        end
    end
end

function Recruitment.ask(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local talking, talkReason = canTalk(group, player, forced)
    if not talking then return false, talkReason end
    local eligible, candidateOrReason = eligibility(group, forced)
    if not eligible then
        local state = Recruitment.initialize(group)
        state.reason = candidateOrReason
        if candidateOrReason == "household_refused_recruitment" then
            state.status = "declined"
            state.cooldownUntilHour = worldHour()
                + (U().config("factionRecruitmentCooldownHours"))
            append(state.history, {
                hour = worldHour(), kind = "household_refused",
            }, 48)
        end
        return false, candidateOrReason
    end
    local candidate = candidateOrReason
    local entry = activeRecord(candidate)
    if entry and entry.rescueLeg and (not SC.FolkRescue or not SC.FolkRescue.patient(entry, entry.actor)
        or not SC.Commands.patientAtRest(entry.actor, entry)) then return false, "candidate_unavailable" end
    local state = Recruitment.initialize(group)
    state.status = "candidate"
    state.candidateKey = candidate.key
    state.actorId = candidate.actorId
    state.offeredHour = worldHour()
    state.reason = "candidate_interested"
    state.willingness = candidateScore(group, candidate)
    state.attempts = state.attempts + 1
    local ties, tieKind = relationshipWeight(group, candidate.key)
    state.householdReaction = ties >= 16 and "worried"
        or tieKind == "Rivals" and "supportive" or "cautiously_supportive"
    append(state.history, {
        hour = worldHour(), kind = "candidate_named", memberKey = candidate.key,
        actorId = candidate.actorId, willingness = state.willingness,
    }, 48)
    local name, first = memberName(candidate)
    say(group, candidate, "faction.recruit.candidate", "IGUI_SC_FactionRecruit_Candidate",
        "I can try one run with you. Then I decide.")
    if not group.oddball and SC.FactionLife and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "recruitment_discussed", name)
    end
    return true, "candidate_named:" .. first
end

local function observePreviousOrder(actor)
    local lifecycle = SC.Lifecycle
    if lifecycle and lifecycle.has("order.changed") then return SC.Commands.peekExisting(actor) end
end

local function publishTrialOrder(record, previous)
    if previous then
        SC.Commands._publishOrderChange(record.id, previous.order, previous.commandSerial,
            SC.Commands.peekExisting(record.actor))
    end
end

function Recruitment.startTrial(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local state = Recruitment.initialize(group)
    if state.status ~= "candidate" then return false, "name_candidate_first" end
    local talking, talkReason = canTalk(group, player, forced)
    if not talking then return false, talkReason end
    local eligible, candidateOrReason = eligibility(group, forced)
    if not eligible then
        state.reason = candidateOrReason
        return false, candidateOrReason
    end
    local candidate = candidateOrReason
    if not candidate or candidate.key ~= state.candidateKey then
        return false, "named_candidate_no_longer_eligible"
    end
    local record = activeRecord(candidate)
    if not candidate or not record then return false, "candidate_not_loaded" end
    if forced ~= true then
        local maximum = (U().config("factionTradeDistance")) + 3
        if U().distance(player, record.actor) > maximum then return false, "candidate_too_far_away" end
        if U().canSee and U().canSee(player, record.actor) ~= true then
            return false, "candidate_line_of_sight_lost"
        end
    end

    if record.rescueLeg and state.actorId ~= record.id then return false, "candidate_unavailable" end
    local detached, origin = SC.Factions.detachMemberForRecruitment(group.id, candidate.key)
    if not detached then return false, origin end
    origin.factionId, origin.memberKey, origin.factionRole = group.id, candidate.key, candidate.role
    local stableOrigin, originCopyReason = strictCopy(folkOrigin(group, candidate, origin), copyLimits.origin,
        "$.recruitment.origin")
    if not stableOrigin then
        local restored, restoreReason = SC.Factions.restoreMemberFromRecruitment(
            group.id, candidate.key, record.id, "origin_copy_rollback")
        if not restored then
            return false, "recruitment_origin_copy_failed:" .. tostring(originCopyReason)
                .. ";rollback_failed:" .. tostring(restoreReason)
        end
        return false, "recruitment_origin_copy_failed:" .. tostring(originCopyReason)
    end
    local previous = observePreviousOrder(record.actor)
    -- Keep the accepted speech preference on the trial receipt. The
    -- ordinary companion gets it only when the trial completes.
    local trialOrigin = stableOrigin
    if stableOrigin.folkFacts and stableOrigin.folkFacts.voice then
        trialOrigin = U().copyShallow(stableOrigin)
        trialOrigin.folkFacts = nil
    end
    local transitioned, transitionReason = SC.Commands.beginFactionTrial(
        record.actor, trialOrigin, player)
    if not transitioned then
        SC.Factions.restoreMemberFromRecruitment(group.id, candidate.key, record.id,
            "transition_rollback")
        return false, transitionReason
    end

    local started = worldHour()
    local minimum = U().config("factionRecruitmentTrialMinHours")
    local maximum = U().config("factionRecruitmentTrialMaxHours")
    state.status = "trial"
    state.actorId = record.id
    state.origin = stableOrigin
    state.trialStartedHour = started
    state.readyHour = started + minimum
    state.deadlineHour = started + math.max(minimum, maximum)
    state.extensions = 0
    state.decision = nil
    state.reason = "trial_in_progress"
    state.missingSinceHour = nil
    append(state.history, {
        hour = started, kind = "trial_started", memberKey = candidate.key,
        actorId = record.id,
    }, 48)
    if not group.oddball and SC.FactionLife and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "member_left_on_trial", candidate.key)
    end
    if not group.oddball and SC.FactionContracts and type(SC.FactionContracts.noteAction) == "function" then
        SC.FactionContracts.noteAction(group, "recruitment_trial", candidate.key)
    end
    say(group, candidate, "faction.recruit.trial", "IGUI_SC_FactionRecruit_TrialStart",
        "One run. I am still responsible for getting myself home.")
    publishTrialOrder(record, previous)
    return true, "trial_started"
end

local function trialDecisionScore(group, state, record)
    local command = record and SC.Commands and SC.Commands.peek(record.actor) or {}
    local care = type(command.care) == "table" and command.care or {}
    local member = memberFor(group, state.candidateKey)
    local ties = member and relationshipWeight(group, member.key) or 0
    local hours = math.max(0, worldHour() - (tonumber(state.trialStartedHour) or worldHour()))
    local score = (type(group.oddball) == "table" and 82 or 38)
        + completedContracts(group) * 12
        + math.max(0, (tonumber(group.reputation) or 0) - 40) * 0.35
        + math.min(14, hours * 0.8)
        + (tonumber(command.trust) or 0) * 0.35
        + (tonumber(command.bond) or 0) * 0.30
        + ((tonumber(command.morale) or 55) - 50) * 0.12
        - math.max(0, (tonumber(command.stress) or 12) - 25) * 0.20
        + (tonumber(care.treatment) or 0) * 3
        + (tonumber(care.meals) or 0) * 1.5
        + (tonumber(care.rescues) or 0) * 5
        + (tonumber(care.goalsCompleted) or 0) * 2
        - ties * 0.30
    if member and member.role == "leader" and type(group.oddball) ~= "table" then
        score = score - 12
    end
    return math.floor(score + 0.5)
end

local function returnToHousehold(group, state, record, reason)
    local member = memberFor(group, state.candidateKey)
    if not member or not record or not record.actor then return false, "candidate_unavailable" end
    local origin = folkOrigin(group, member, state.origin or {
        factionId = group.id, memberKey = member.key, factionRole = member.role,
    })
    local previous = observePreviousOrder(record.actor)
    local transitioned, transitionReason = SC.Commands.returnFactionTrial(record.actor, origin)
    if not transitioned then return false, transitionReason end
    local restored, restoreReason = SC.Factions.restoreMemberFromRecruitment(
        group.id, member.key, record.id, reason)
    if not restored then
        SC.Commands.beginFactionTrial(record.actor, origin, nil, record.rescueLeg ~= nil)
        return false, "return_rollback:" .. tostring(restoreReason)
    end
    state.status = "returned"
    state.decision = "return"
    state.reason = reason or "returned_home"
    state.decidedHour = worldHour()
    state.cooldownUntilHour = worldHour()
        + (U().config("factionRecruitmentCooldownHours"))
    append(state.history, {
        hour = worldHour(), kind = "returned", memberKey = member.key,
        actorId = record.id, reason = state.reason,
    }, 48)
    if not group.oddball and SC.FactionLife and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "member_returned_from_trial", member.key)
    end
    say(group, member, "faction.recruit.return", "IGUI_SC_FactionRecruit_Return",
        "I am going home. This is where I belong.")
    if SC.Lifecycle then
        local story = group.oddball
        SC.Lifecycle.publishDeparture(record.id, reason == "player_ended_trial" and "dismissed" or "departed",
            record.source, type(story) == "table" and story.id or nil)
    end
    publishTrialOrder(record, previous)
    return true, "returned_home"
end

local function joinPlayer(group, state, record, player)
    local member = memberFor(group, state.candidateKey)
    if not member or not record or not record.actor then return false, "candidate_unavailable" end
    local origin = folkOrigin(group, member, state.origin or {
        factionId = group.id, memberKey = member.key, factionRole = member.role,
    })
    local previous = observePreviousOrder(record.actor)
    local transitioned, transitionReason, afterJoin = SC.Commands.completeFactionTrial(
        record.actor, origin, player)
    if not transitioned then return false, transitionReason end
    local completed, completionReason = SC.Factions.completeMemberRecruitment(
        group.id, member.key, record.id)
    if not completed then
        -- A seated trial member already belongs to the player. A ledger
        -- refusal leaves that trial intact with no join reward or departure.
        if not record.rescueLeg then SC.Commands.returnFactionTrial(record.actor, origin) end
        return false, "join_rollback:" .. tostring(completionReason)
    end
    state.status = "joined"
    state.decision = "join"
    state.reason = "joined_permanently"
    state.decidedHour = worldHour()
    state.joinedActorId = record.id
    state.actorId = record.id
    if type(afterJoin) == "function" then afterJoin() end
    -- Record the permanent choice only after both membership transitions succeed.
    if origin.folk and SC.LifeEvents and SC.LifeEvents.observed then
        SC.LifeEvents.observed("folk_joined", record.actor, {
            folkJoin = origin.folk, participants = { record.id },
            targetId = "player:local", outcome = "joined",
        })
    end
    append(state.history, {
        hour = worldHour(), kind = "joined", memberKey = member.key,
        actorId = record.id,
    }, 48)
    if not group.oddball and SC.FactionLife and type(SC.FactionLife.noteEvent) == "function" then
        SC.FactionLife.noteEvent(group, "member_joined_player", member.key)
    end
    if not group.oddball and SC.FactionContracts and type(SC.FactionContracts.noteAction) == "function" then
        SC.FactionContracts.noteAction(group, "recruitment_joined", member.key)
    end
    local nicknameSpoken = false
    if SC.NicknameLife and type(SC.NicknameLife.onRecruit) == "function" then
        local ok, spoken = pcall(SC.NicknameLife.onRecruit, record.actor, player)
        nicknameSpoken = ok and spoken == true
    end
    if not nicknameSpoken then
        -- Completion clears member.actorId before the farewell to its old
        -- faction. Keep the exact accepted actor for the spoken join line.
        say(group, member, "faction.recruit.join", "IGUI_SC_FactionRecruit_Join",
            "I have made my choice. I am staying with you.", origin.folk and record or nil)
    end
    if SC.Lifecycle then
        local story = group.oddball
        local source = SC.PeopleStrangers and SC.PeopleStrangers.source(record)
        if source == nil and SC.PeopleStrangers then
            source = SC.PeopleStrangers.folkOwner(type(story) == "table" and story.id or nil)
        end
        SC.Lifecycle.publishRecruitment(record.id, type(story) == "table" and story.id or nil, source, record.key)
    end
    publishTrialOrder(record, previous)
    return true, "joined_permanently"
end

function Recruitment.decide(groupOrId, player, forcedOutcome, automatic)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local state = Recruitment.initialize(group)
    if state.status ~= "trial" then return false, "no_active_trial" end
    local member = memberFor(group, state.candidateKey)
    local record = activeRecord(member)
    if not record or record.id ~= state.actorId then return false, "trial_actor_unavailable" end
    if forcedOutcome == nil and automatic ~= true then
        if worldHour() < (tonumber(state.readyHour) or math.huge) then
            return false, "trial_not_ready"
        end
        local maximum = (U().config("factionTradeDistance")) + 3
        if player and U().distance(player, record.actor) > maximum then
            return false, "candidate_too_far_away"
        end
    end
    local score = trialDecisionScore(group, state, record)
    state.lastDecisionScore = score
    local outcome = forcedOutcome
    if outcome == nil then
        outcome = score >= 68 and "join"
            or score >= 48 and state.extensions < 1 and "more_time" or "return"
    end
    if outcome == "join" then return joinPlayer(group, state, record, player) end
    if outcome == "return" then return returnToHousehold(group, state, record, "trial_decision") end
    if outcome ~= "more_time" then return false, "invalid_recruitment_decision" end
    state.extensions = state.extensions + 1
    state.decision = "more_time"
    state.reason = "candidate_needs_more_time"
    local extension = U().config("factionRecruitmentExtensionHours")
    state.readyHour = worldHour() + extension
    state.deadlineHour = math.max(tonumber(state.deadlineHour) or 0,
        state.readyHour + math.max(3, extension / 2))
    append(state.history, {
        hour = worldHour(), kind = "more_time", memberKey = member.key, score = score,
    }, 48)
    say(group, member, "faction.recruit.more_time", "IGUI_SC_FactionRecruit_MoreTime",
        "I need more time before I make that choice.")
    return true, "more_time_requested"
end

function Recruitment.returnNow(groupOrId, player, forced)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local state = Recruitment.initialize(group)
    if state.status ~= "trial" then return false, "no_active_trial" end
    local member = memberFor(group, state.candidateKey)
    local record = activeRecord(member)
    if not record then return false, "trial_actor_unavailable" end
    if forced ~= true and player and U().distance(player, record.actor) > 12 then
        return false, "candidate_too_far_away"
    end
    return returnToHousehold(group, state, record, "player_ended_trial")
end

function Recruitment.originForActor(actorId)
    if type(actorId) ~= "string" or not SC.Factions then return nil end
    for _, group in ipairs(SC.Factions.list(false) or {}) do
        local state = Recruitment.initialize(group)
        if state.actorId == actorId or state.joinedActorId == actorId then
            return {
                factionId = group.id, memberKey = state.candidateKey,
                status = state.status, group = group,
            }
        end
    end
    return nil
end

function Recruitment.actorDied(actorId, factionId)
    local origin = Recruitment.originForActor(actorId)
    local group = origin and origin.group or groupFor(factionId)
    if not group then return false, "recruitment_origin_unavailable" end
    local state = Recruitment.initialize(group)
    if state.actorId ~= actorId and state.joinedActorId ~= actorId then
        return false, "actor_not_recruitment_candidate"
    end
    state.status = "dead"
    state.decision = "dead"
    state.reason = "candidate_died"
    state.decidedHour = worldHour()
    append(state.history, {
        hour = worldHour(), kind = "candidate_died", memberKey = state.candidateKey,
        actorId = actorId,
    }, 48)
    return true, "candidate_death_recorded"
end

function Recruitment.pulseGroup(groupOrId, player, current)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local state = Recruitment.initialize(group)
    current = tonumber(current) or U().nowMs()
    if current < state.nextPulseAt then return true, "recruitment_pulse_throttled" end
    state.nextPulseAt = current + 2500
    if state.status ~= "trial" then return true, state.status end
    local member = memberFor(group, state.candidateKey)
    local record = activeRecord(member)
    if not record or record.id ~= state.actorId then
        if SC.Persistence and type(SC.Persistence.isPending) == "function"
            and SC.Persistence.isPending(state.actorId) then
            state.missingSinceHour = nil
            return true, "trial_actor_restoring"
        end
        state.missingSinceHour = tonumber(state.missingSinceHour) or worldHour()
        return false, "trial_actor_temporarily_unavailable"
    end
    state.missingSinceHour = nil
    if record.recruited ~= true or record.factionId ~= nil then
        local origin = folkOrigin(group, member, state.origin or {
            factionId = group.id, memberKey = member.key, factionRole = member.role,
        })
        local repaired, reason = SC.Commands.beginFactionTrial(record.actor, origin, player, record.rescueLeg ~= nil)
        if not repaired then return false, "trial_reconciliation_failed:" .. tostring(reason) end
    end
    if worldHour() >= (tonumber(state.deadlineHour) or math.huge) then
        return Recruitment.decide(group, player, nil, true)
    end
    return true, "trial_in_progress"
end

function Recruitment.summary(groupOrId)
    local group = groupFor(groupOrId)
    if not group then return nil end
    -- Eligibility normalizes recruitment state and can expire its cooldown.
    -- A UI read must do that on a projection, never on the saved household.
    local view, recruitment = {}, {}
    for key,value in pairs(group) do view[key]=value end
    for key,value in pairs(type(group.recruitment)=="table" and group.recruitment or {}) do recruitment[key]=value end
    view.recruitment=recruitment
    group=view
    local state = Recruitment.initialize(group)
    local ready, reason = eligibility(group, false)
    local member = memberFor(group, state.candidateKey)
    local name, first = memberName(member)
    local now = worldHour()
    local result = {
        schema = SCHEMA,
        status = state.status,
        reason = state.reason or (ready and "eligible" or reason),
        candidateKey = state.candidateKey,
        candidateName = member and name or nil,
        candidateFirstName = member and first or nil,
        actorId = state.actorId,
        householdReaction = state.householdReaction,
        willingness = state.willingness,
        decision = state.decision,
        decisionScore = state.lastDecisionScore,
        attempts = state.attempts,
        extensions = state.extensions,
        contractsCompleted = completedContracts(group),
        contractsRequired = U().config("factionRecruitmentContractsRequired"),
        presentResidents = presentCount(group),
        canAsk = ready == true and state.status == "available",
        canStartTrial = state.status == "candidate" and activeRecord(member) ~= nil
            and (not authoredCandidateKey(group) or ready == true),
        canDecide = state.status == "trial" and now >= (tonumber(state.readyHour) or math.huge),
        canReturn = state.status == "trial",
        hoursOnTrial = state.status == "trial"
            and math.max(0, now - (tonumber(state.trialStartedHour) or now)) or 0,
        hoursUntilDecision = state.status == "trial"
            and math.max(0, (tonumber(state.readyHour) or now) - now) or 0,
        cooldownHours = math.max(0, (tonumber(state.cooldownUntilHour) or 0) - now),
        historyCount = #state.history,
    }
    local copied, copyReason = strictCopy(result, copyLimits.summary,
        "$.recruitment.summary")
    if not copied then
        return nil, "recruitment_summary_copy_failed:" .. tostring(copyReason)
    end
    return copied
end

-- Explain all household gates together. This reads retained social state only;
-- it neither scans supplies nor advances a contract or trial.
function Recruitment.requirements(groupOrId, snapshot)
    local group = groupFor(groupOrId)
    if not group then return { "faction_unavailable" } end
    local summary, failure = snapshot, nil
    if type(summary)~="table" then summary,failure=Recruitment.summary(group) end
    if not summary then return { failure or "recruitment_summary_unavailable" } end
    local reasons, seen = {}, {}
    local function add(reason)
        if not seen[reason] then reasons[#reasons + 1] = reason; seen[reason] = true end
    end
    if summary.status == "joined" then add("household_member_already_joined")
    elseif summary.status == "dead" then add("candidate_died")
    elseif summary.status == "trial" then add("trial_already_active") end
    if SC.Config and U().config("factionRecruitmentEnabled") ~= true then add("faction_recruitment_disabled") end
    if group.discovered ~= true and not group.oddball then add("faction_not_discovered") end
    if group.standing == "Hostile" or group.lifecycle == "hostile"
        or group.permanentHostility == true then add("faction_hostile") end
    if unresolvedOffenses(group) > 0 then add("unresolved_offenses") end
    if not group.oddball then
        if group.standing ~= "Trusted" then add("trusted_standing_required") end
        if summary.contractsCompleted < summary.contractsRequired then add("more_contracts_required") end
        if summary.presentResidents <= 1 then add("last_household_resident") end
    elseif not SC.Oddballs or not SC.Oddballs.canRecruit or not SC.Oddballs.canRecruit(group) then
        add("oddball_story_incomplete")
    end
    if summary.cooldownHours > 0 then add("recruitment_cooldown") end
    if #reasons == 0 and summary.canAsk ~= true and summary.reason ~= "eligible"
        and summary.status == "available" then add(summary.reason or "no_willing_candidate") end
    return reasons
end

function Recruitment.debugPrepare(groupOrId)
    if not SC.Config or U().config("debugSpawnEnabled") ~= true then
        return false, "debug_tools_disabled"
    end
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    group.discovered = true
    group.permanentHostility = false
    group.offenses = {}
    SC.Factions.forceStanding(group.id, "Trusted")
    if SC.FactionContracts and type(SC.FactionContracts.initialize) == "function" then
        local social = SC.FactionContracts.initialize(group)
        social.trade.completedContracts = math.max(
            tonumber(social.trade.completedContracts) or 0,
            U().config("factionRecruitmentContractsRequired"))
    end
    local state = Recruitment.initialize(group)
    if state.status ~= "trial" and state.status ~= "joined" then
        state.status, state.candidateKey, state.actorId = "available", nil, nil
        state.cooldownUntilHour = 0
    end
    return true, "recruitment_requirements_met"
end

function Recruitment.debugCandidate(groupOrId, player)
    local ready, reason = Recruitment.debugPrepare(groupOrId)
    if not ready then return false, reason end
    return Recruitment.ask(groupOrId, player, true)
end

function Recruitment.debugTrial(groupOrId, player)
    local group = groupFor(groupOrId)
    if not group then return false, "faction_unavailable" end
    local state = Recruitment.initialize(group)
    if state.status ~= "candidate" then
        local named, reason = Recruitment.debugCandidate(group, player)
        if not named then return false, reason end
    end
    return Recruitment.startTrial(group, player, true)
end

function Recruitment.debugDecision(groupOrId, player, outcome)
    if not SC.Config or U().config("debugSpawnEnabled") ~= true then
        return false, "debug_tools_disabled"
    end
    return Recruitment.decide(groupOrId, player, outcome)
end

function Recruitment.validate(groupOrId)
    local group = groupFor(groupOrId)
    if not group then return false end
    local state = Recruitment.initialize(group)
    if state.schema ~= SCHEMA or not statuses[state.status]
        or type(state.history) ~= "table" or #state.history > 48
        or state.candidateKey ~= nil and type(state.candidateKey) ~= "string"
        or state.actorId ~= nil and type(state.actorId) ~= "string" then return false end
    if (state.status == "candidate" or state.status == "trial")
        and memberFor(group, state.candidateKey) == nil then return false end
    return true
end

if SC.Lifecycle then
    SC.Lifecycle.on("faction-actor-death", "recruitment", function(actorId, factionId)
        return Recruitment.actorDied(actorId, factionId)
    end)
end

return Recruitment
