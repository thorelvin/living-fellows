-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Fenced = {}
SC.OddballFenced = Fenced

local ID = "fenced_rescue_otto_bryant"
local SURVEY_INTERVAL_MS = 1000
local TALK_DISTANCE = 6
local runtime = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end
local function site() return SC.OddballFenceSite end
local function threats() return SC.OddballFenceThreats end
local function storyFor(group) return SC.OddballKit.story(group, ID) end
local function actorFor(group) return SC.OddballKit.livingActor(group) end

local function stateFor(group)
    runtime[group] = runtime[group] or {}
    return runtime[group]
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
    story.rescued, story.stage, group.discovered = true, "rescued", true
    runtime[group] = nil
    SC.Factions.forceStanding(group.id, "Trusted")
    U().say(actor, "I shut the gate to keep them out. Didn't think about getting myself back out.")
    return true, "fenced_survivor_rescued"
end

local function refresh(group, story, actor, player, state)
    local layout, reason = site().resolve(story.site)
    state.exit = nil
    if not layout then return false, reason or "fenced_site_unloaded" end

    if layout.opening then
        story.stage, group.discovered = "escaping", true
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
        return true, state.exit and "fenced_exit_clear" or "fenced_exit_unsafe"
    end

    if layout.blocked then return false, "fenced_site_obstructed" end
    local protected, problem = threats().protect(layout, group.id)
    if protected ~= true then return false, problem or "fenced_protection_unavailable" end
    local spawned, failure = threats().spawn(group, layout)
    if spawned ~= true then return false, failure or "fenced_gate_threats_unavailable" end
    story.stage = "trapped"
    if not story.warned and SC.OddballKit.seenWithin(actor, player, TALK_DISTANCE) then
        story.warned, group.discovered = true, true
        U().say(actor, "The gate's locked. Take a panel down where they can't reach you.")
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
    if not story or not SC.OddballKit.seenWithin(actor, player, TALK_DISTANCE) then return {} end
    if story.rescued then
        return { { id = "recruit", label = "Invite Otto to join", enabled = true } }
    end
    return { { id = "ask_fence", label = "Ask Otto how to get him out", enabled = true } }
end

function Fenced.action(group, action, player)
    local story, actor = storyFor(group), actorFor(group)
    if not story or not SC.OddballKit.seenWithin(actor, player, TALK_DISTANCE) then
        return false, "fenced_survivor_out_of_reach"
    end
    if action == "ask_fence" and not story.rescued then
        U().say(actor, "Can't climb this with them below me. Open a gap, and I'll wait till it's clear.")
        return true, "fenced_escape_explained"
    end
    if action == "recruit" and story.rescued then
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
    validate = function(story, path, kit)
        local count = story.fenceSpawnCount
        if count ~= nil and (not kit.finite(count) or count < 0 or count > 3 or count % 1 ~= 0) then
            return kit.fail(path .. ".fenceSpawnCount", "invalid gate zombie count")
        end
        if story.rescued ~= nil and type(story.rescued) ~= "boolean"
            or story.warned ~= nil and type(story.warned) ~= "boolean" then
            return kit.fail(path, "invalid fenced survivor receipt")
        end
        local okay, reason = site().validate(story.site)
        if not okay then return kit.fail(path .. ".site.fencedRescue", reason) end
        return true
    end,
}

return Fenced
