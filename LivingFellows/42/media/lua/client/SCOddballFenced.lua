-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Fenced = {}
SC.OddballFenced = Fenced

local ID = "fenced_rescue_otto_bryant"
local SURVEY_INTERVAL_MS = 1000
local TALK_DISTANCE = 6
local CALLOUT_INTERVAL_MS = 12000
local runtime = setmetatable({}, { __mode = "k" })

local LINES = {
    gate = {
        "There's no key on me. Take down a panel away from the gate, or cut the gate loose.",
        { "I can't climb this damn fence with them underneath me. Give me a gap.",
            clean = "I can't climb this fence with them underneath me. Give me a gap." },
        "The latch caught behind me. I oiled it every Monday. It didn't even make a sound.",
    },
    blocked = {
        { "Can't use it yet. One of the bastards is right by the gap.",
            clean = "Can't use it yet. One of them is right by the gap." },
        "I see the hole. Let them move past it and I'll come through.",
    },
    clear = {
        "That's clear enough. Give me room to get through.",
        "I can fit. Mind that cut wire when you step back.",
    },
    work = {
        "County grounds crew. If it had grass, a fence, or a busted drain, they called me.",
        "You can tell which posts I put in. Mine stayed straight after the first hard rain.",
        "I came back for the county tools. Always said I'd quit when they made me buy my own.",
    },
    machete = {
        "That machete's for briars. I put a strip of bicycle tube on the handle for wet days.",
        "I keep the edge up myself. County used to send blades out and get spoons back.",
    },
    next = {
        "Could use company. I can clear brush and keep a fence standing if you've got wire.",
        "If you've got a place, I'll do my share. Put me somewhere I can see the road.",
    },
}

local function U() return SC.GameplayUtil end
local function site() return SC.OddballFenceSite end
local function threats() return SC.OddballFenceThreats end
local function storyFor(group) return SC.OddballKit.story(group, ID) end
local function actorFor(group) return SC.OddballKit.livingActor(group) end

local function stateFor(group)
    runtime[group] = runtime[group] or {}
    return runtime[group]
end

local function sawOtto(actor, player)
    return SC.OddballKit.seenWithin(actor, player, TALK_DISTANCE)
end

local function hasMachete(actor)
    return SC.OddballKit.itemOfType(actor, "Base.Machete", 80, 5) ~= nil
end

local function answer(actor, story, pool)
    local kit = SC.OddballKit
    story.lines = type(story.lines) == "table" and story.lines or {}
    SC.Oddballs.say(actor, kit.nextLine(LINES[pool], story, pool), { id = ID, beat = pool })
end

local function callOut(actor, player, story, state, flag, line)
    local now = U().nowMs()
    if story[flag] or now < (state.nextCallout or 0) or not sawOtto(actor, player) then return false end
    story[flag], state.nextCallout = true, now + CALLOUT_INTERVAL_MS
    SC.Oddballs.say(actor, line, { id = ID, beat = flag })
    return true
end

function Fenced.siteFor(square, player, allowSeen)
    return site().find(square, player, allowSeen)
end

local function zombieNear(square)
    local x, y, z = U().position(square)
    if not x then return true end
    for dx = -1, 1 do
        for dy = -1, 1 do
            local nearby = U().gridSquare(x + dx, y + dy, z)
            local movers = select(1, U().call(nearby, "getMovingObjects"))
            local found = false
            U().each(movers, 24, function(actor)
                if U().instanceOf(actor, "IsoZombie") and not U().isDead(actor) then
                    found = true
                    return false
                end
            end)
            if found then return true end
        end
    end
    return false
end

local function release(group, layout)
    return threats().release(layout, group.id)
end

local function complete(group, story, actor)
    story.rescued, story.stage = true, "rescued"
    SC.Oddballs.markMet(group, "direct")
    runtime[group] = nil
    SC.Factions.forceStanding(group.id, "Trusted")
    SC.Oddballs.say(actor, "I was counting fence posts to stay calm. Glad I don't have to count them again.",
        { id = ID, beat = "escape" })
    return true, "fenced_survivor_rescued"
end

local function refresh(group, story, actor, player, state)
    local layout, reason = site().resolve(story.site)
    state.exit = nil
    if not layout then return false, reason or "fenced_site_unloaded" end

    if layout.opening then
        story.stage = "escaping"
        SC.Oddballs.markMet(group, "direct")
        local square = U().squareOf(actor)
        if not square then return false, "fenced_survivor_square_unavailable" end
        if not site().contains(story.site, square) then
            if not release(group, layout) then return false, "fenced_protection_cleanup_pending" end
            return complete(group, story, actor)
        end
        for _, opening in ipairs(layout.openings) do
            if not zombieNear(opening.outside) then
                local x, y, z = U().position(opening.outside)
                state.exit = { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
                break
            end
        end
        if not state.exit then callOut(actor, player, story, state, "warnedGap", LINES.blocked[1]) end
        return true, state.exit and "fenced_exit_clear" or "fenced_exit_unsafe"
    end

    if layout.blocked then return false, "fenced_site_obstructed" end
    local protected, problem = threats().protect(layout, group.id)
    if protected ~= true then return false, problem or "fenced_protection_unavailable" end
    local spawned, failure = threats().spawn(group, layout)
    if spawned ~= true then return false, failure or "fenced_gate_threats_unavailable" end
    story.stage = "trapped"
    if callOut(actor, player, story, state, "warned",
        "Otto Bryant. The gate's locked. Take a panel down where they can't reach you.") then
        SC.Oddballs.markMet(group, "direct")
    end
    return true, "fenced_survivor_waiting"
end

function Fenced.onSpawn(group, actor)
    local story = storyFor(group)
    if not story or not actor then return false, "fenced_survivor_unavailable" end
    if story.rescued then return true, "fenced_survivor_rescued" end
    local now = U().nowMs()
    local state = stateFor(group)
    state.nextSurvey = now + SURVEY_INTERVAL_MS
    return refresh(group, story, actor, nil, state)
end

function Fenced.pulse(group, player, now)
    local story, actor = storyFor(group), actorFor(group)
    if not story or not actor then return false, "fenced_survivor_unavailable" end
    if story.rescued then return true, "fenced_survivor_rescued" end
    local state = stateFor(group)
    now = tonumber(now) or U().nowMs()
    if now < (state.nextSurvey or 0) then return true, story.stage end
    state.nextSurvey = now + SURVEY_INTERVAL_MS
    return refresh(group, story, actor, player, state)
end

function Fenced.avoidsZombieCombat(_, group)
    local story = storyFor(group)
    return story ~= nil and story.rescued ~= true
end

function Fenced.intentFor(_, _, _, group)
    if not Fenced.avoidsZombieCombat(nil, group) then return nil end
    return { mode = "fenced_survivor_wait", priority = 90 }
end

function Fenced.update(actor, _, _, intent, group)
    if not Fenced.avoidsZombieCombat(nil, group) or not intent or intent.mode ~= "fenced_survivor_wait" then
        return false, "fenced_survivor_unavailable"
    end
    local state = stateFor(group)
    local destination = state.exit and U().loadedSquare(state.exit)
    if destination then
        state.holding = nil
        return SC.Navigation.request(actor, destination, "walk", {
            action = "fenced_survivor_escape", targetSquare = destination, requireSameSquare = true,
        })
    end
    if not state.holding then
        U().stop(actor)
        state.holding = true
    end
    return true, "fenced_survivor_holding"
end

function Fenced.canRecruit(group)
    local story = storyFor(group)
    if story and story.rescued == true then return true, "fenced_survivor_rescued" end
    return false, "fenced_survivor_needs_exit"
end

function Fenced.menuOptions(group, player)
    local story, actor = storyFor(group), actorFor(group)
    if not story or not sawOtto(actor, player) then return {} end
    local choices = {}
    if story.rescued then
        choices[#choices + 1] = { id = "ask_next", label = "Ask Otto what he'll do now", enabled = true }
        choices[#choices + 1] = { id = "recruit", label = "Invite Otto to join", enabled = true }
    else
        choices[#choices + 1] = { id = "ask_fence",
            label = story.stage == "escaping" and "Ask Otto if he can get through" or "Ask Otto how to get him out",
            enabled = true }
    end
    choices[#choices + 1] = { id = "ask_work", label = "Ask Otto about the county grounds crew", enabled = true }
    if hasMachete(actor) then
        choices[#choices + 1] = { id = "ask_machete", label = "Ask Otto about his machete", enabled = true }
    end
    return choices
end

function Fenced.action(group, action, player)
    local story, actor = storyFor(group), actorFor(group)
    if not story or not sawOtto(actor, player) then return false, "fenced_survivor_out_of_reach" end
    if action == "ask_fence" and not story.rescued then
        local pool = "gate"
        if story.stage == "escaping" then
            local state = runtime[group]
            pool = state and state.exit and "clear" or "blocked"
        end
        answer(actor, story, pool)
        return true, "fenced_escape_explained"
    elseif action == "ask_work" then
        answer(actor, story, "work")
        return true, "fenced_work_explained"
    elseif action == "ask_machete" then
        if not hasMachete(actor) then return false, "fenced_machete_missing" end
        answer(actor, story, "machete")
        return true, "fenced_machete_explained"
    elseif action == "ask_next" and story.rescued then
        answer(actor, story, "next")
        return true, "fenced_next_explained"
    elseif action == "recruit" and story.rescued then
        return SC.FactionRecruitment.ask(group.id, player, false)
    end
    return false, "fenced_survivor_needs_exit"
end

function Fenced.onRetire(group)
    local story = storyFor(group)
    runtime[group] = nil
    local layout = story and site().resolve(story.site)
    if layout then release(group, layout) end
    return true
end

Fenced.onMemberDeath = Fenced.onRetire

Fenced.storyRules = {
    siteKind = "fenced_rescue",
    siteFields = { { field = "fencedRescue", depth = 4, count = 512, required = true } },
    claims = { fencedRescue = true },
    acceptSite = function(candidate)
        local valid, reason = site().validate(candidate)
        if not valid then return false, reason end
        local layout, unavailable = site().resolve(candidate)
        if not layout then return false, unavailable end
        if layout.blocked or layout.opening then return false, "fenced_site_open_or_obstructed" end
        return true
    end,
    upgrade = function(story, group)
        local member = type(group.members) == "table" and group.members[1]
        -- A loaded 0.27.114 actor is restored directly from its snapshot.
        -- Hibernated members use the usual kit seeder when they wake.
        if story.spawned == true and story.kitSeeded ~= true and group.lifecycle ~= "destroyed"
            and SC.Factions.memberIsPresent(member) and type(member.actorId) == "string"
            and member.hibernated ~= true and member.oddballSetupStopped ~= true then
            member.oddballKitPending = true
        end
    end,
    validate = function(story, path, kit)
        local count = story.fenceSpawnCount
        if count ~= nil and (not kit.finite(count) or count < 0 or count > 3 or count % 1 ~= 0) then
            return kit.fail(path .. ".fenceSpawnCount", "invalid gate zombie count")
        end
        if story.rescued ~= nil and type(story.rescued) ~= "boolean"
            or story.warned ~= nil and type(story.warned) ~= "boolean"
            or story.warnedGap ~= nil and type(story.warnedGap) ~= "boolean" then
            return kit.fail(path, "invalid fenced survivor receipt")
        end
        local okay, reason = site().validate(story.site)
        if not okay then return kit.fail(path .. ".site.fencedRescue", reason) end
        return true
    end,
}

return Fenced
