-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local planner, expedition = SC.UIExpeditions, SC.Expedition

local wall, delta, frame = 100000, 0, 0
function getTimestampMs() return wall end
function getGameTime()
    return {
        getRealworldSecondsSinceLastUpdate = function() return delta / 1000 end,
        getWorldAgeHours = function() return 12 end,
    }
end

local function positioned(x, y)
    return { x = x, y = y, z = 0,
        getX = function(self) return self.x end,
        getY = function(self) return self.y end,
        getZ = function(self) return self.z end,
    }
end

local squares, cell = {}, {}
function cell:getGridSquare(x, y, z)
    assert(z == 0)
    local key = x .. ":" .. y
    squares[key] = squares[key] or positioned(x, y)
    return squares[key]
end

local world = { getCell = function() return cell end }
function getWorld() return world end

local actor, player = positioned(10, 10), positioned(10, 13)
function actor:getCurrentSquare() return cell:getGridSquare(math.floor(self.x), self.y, self.z) end
function actor:isDead() return false end
function getSpecificPlayer(index) if index == 0 then return player end end

local place = { id = "89:9:94:15", label = "Farm", knowledge = "map_metadata_unconfirmed" }
local goal = positioned(92, 10)
local leader = { id = "leader", actor = actor, recruited = true, group = "alpha" }
SC.Config._setForTests("expeditionRoadRoutingEnabled", true)
SC.Registry = {
    byId = function(id) if id == leader.id then return leader end end,
    isActive = function(member, id) return member == actor and id == leader.id end,
}
SC.Commands = { describe = SC.Registry.byId, peek = function() return {} end }
SC.ExpeditionPlaces = {
    targetableById = function(_, _, _, id) if id == place.id then return place end end,
    plannedApproach = function() return goal end,
    loadedSiteApproach = function() return goal end,
}
SC.GameplayUtil.isSquareFree = function() return true end
SC.GameplayUtil.nameOf = function() return "Leader" end
SCSplitScreenProbe = {}

local counters, open, source, graphPending, lightPending, lightOwner
local callback, detail
local hasCamp = true
SC.BaseLife = { active = function()
    if hasCamp then return { id = "camp" } end
end }
local street = {}
SC.Factions = { streetDataApi = function() return street end }
SCBridge = { beginRoadPreparation = true }
SC.Call = { static = function(_, method, handle, _, _, _, _, _, _, answer)
    if method == "beginRoadPreparation" then
        assert(open == nil)
        counters.started = counters.started + 1
        open = counters.started
        return true, open
    end
    assert(handle == open)
    if method == "endRoadPreparation" then
        counters.ended = counters.ended + 1
        open = nil
    elseif method == "pollRoadPreparation" then
        counters.polls = counters.polls + 1
        answer.status = graphPending and "PENDING" or "READY"
        answer.geometry, answer.fingerprint, answer.roadLength = "20,10,Oak;90,10,Oak", "test", 70
    else
        assert(method == "roadPreparationIsCurrent", method)
    end
    return true, true
end }
SC.Navigation = {
    findPath = function(from, to)
        source = from
        return { from, to }
    end,
}

SC.ViewSession = {
    prepareClaim = function(owner, member)
        assert(owner == "expedition" and member == actor)
        lightOwner = member
        if lightPending then return false, "companion_view_lighting_pending" end
        return true
    end,
    cancelPreparedClaim = function(owner, member)
        assert(owner == "expedition" and member == actor)
        if lightOwner then
            counters.lightCancels = counters.lightCancels + 1
            lightOwner = nil
        end
    end,
    claim = function(owner, member)
        assert(owner == "expedition" and member == actor)
        counters.claims = counters.claims + 1
        lightOwner = nil
        return true
    end,
    slotSqlId = function() return 2 end,
}
SC.Scheduler = {
    register = function(_, _, _, pulse)
        assert(not callback, "duplicate planner scheduler task")
        callback = pulse
        return true
    end,
    unregister = function()
        assert(callback, "duplicate planner task cleanup")
        callback = nil
    end,
}

local function fresh()
    if callback then planner.cancelLaunch(detail) end
    if expedition.current() then
        expedition.current().suspended = true
        expedition.reset()
    end
    assert(open == nil and lightOwner == nil, "preparation leaked across cases")
    counters = { started = 0, ended = 0, polls = 0, lightCancels = 0, claims = 0 }
    graphPending, lightPending, source, actor.x = false, false, nil, 10
    hasCamp = true
    local root = { roster = { items = { { item = leader } } } }
    detail = { tab = "expeditions", root = root, rebuild = function() end,
        expeditionDraft = { group = "alpha", leaderId = leader.id, kind = "scout",
            travelMode = "road", placeId = place.id, places = { place } } }
    SC.UI.instance = root
end

local function click(action)
    planner.onButton(detail, { scExpeditionAction = action })
end

local function tick(ms)
    assert(callback)
    wall, delta, frame = wall + ms, ms, frame + 1
    SC.GameplayUtil.advanceActiveClock(frame)
    callback(nil, 2)
end

local function finish(move, ms)
    for i = 1, 800 do
        if not callback then return i - 1 end
        if move then actor.x = actor.x + 0.01 end
        tick(ms or 16)
    end
    error("planner did not finish")
end

local function reviewed()
    return detail.expeditionDraft.review and detail.expeditionDraft.preview
        and detail.expeditionDraft.preview.mode == "road"
end

local function launched()
    local mission = expedition.current()
    return mission and mission.leader.actor == actor and mission.scout.roadRoute
        and counters.claims == 1 and counters.started == counters.ended
end

local failures, receipts = {}, {}
local function check(label, run)
    fresh()
    local ok, reason = pcall(run)
    receipts[#receipts + 1] = "PLANNER_PREPARATION " .. (ok and "PASS " or "FAIL ") .. label
        .. (ok and "" or " - " .. tostring(reason))
    if not ok then failures[#failures + 1] = label .. " - " .. tostring(reason)
        .. " feedback=" .. tostring(detail.feedback)
        .. " preview=" .. tostring(detail.expeditionDraft.previewError)
        .. " polls=" .. counters.polls
    end
end

-- Run this case first to cover a click before the active clock's first tick.
check("review survives pause before first active tick", function()
    click("review")
    wall = wall + 15001
    finish()
    assert(reviewed() and counters.polls == 1, "Review expired in pause")
end)

check("camp is required before planning or direct dispatch", function()
    hasCamp = false
    click("review")
    assert(not callback and not reviewed() and counters.started == 0)
    local accepted, why = expedition.startAtPlace({ leader }, place.id, "scout", { travelMode = "road" })
    assert(not accepted and why == "expedition_camp_required" and not expedition.current())
    assert(counters.claims == 0)
end)

check("forage review preserves focus and the reviewed forest at dispatch", function()
    local draft = detail.expeditionDraft
    draft.kind, draft.travelMode, draft.forageFocus, draft.placeId = "forage", "straight", "medicinal", nil
    local previews, dispatches = 0, 0
    local oldPreview, oldStart = expedition.previewForage, expedition.startForage
    expedition.previewForage = function(team, options)
        assert(team[1] == leader and options.focus == "medicinal")
        previews = previews + 1
        if previews == 1 then return nil, "forest_scan_pending" end
        return { site = { id = "woods", label = "Birch forest" }, mode = "straight" }
    end
    expedition.startForage = function(team, options)
        assert(team[1] == leader and options.focus == "medicinal" and options.expectedSiteId == "woods")
        dispatches = dispatches + 1
        return true
    end
    local ok, reason = pcall(function()
        assert(planner.refreshForagePreview(detail) and not draft.foragePreviewComplete)
        assert(planner.refreshForagePreview(detail) and draft.forageSite.id == "woods")
        click("review")
        finish()
        click("launch")
        finish()
        assert(previews == 2 and dispatches == 1)
        local repeated = planner.repeatDraft({ kind = "forage", request = { focus = "food" }, intent = "automatic" })
        assert(repeated.kind == "forage" and repeated.forageFocus == "food" and not repeated.browsePlaces)
    end)
    expedition.previewForage, expedition.startForage = oldPreview, oldStart
    assert(ok, reason)
end)

check("camp removal cancels an in-flight preparation once", function()
    graphPending = true
    click("review")
    tick(16)
    tick(16)
    assert(callback and open)
    hasCamp = false
    tick(16)
    assert(not callback and not reviewed() and counters.started == 1 and counters.ended == 1)
    assert(detail.feedback == "UI_SC_Expedition_RequiresCamp")
end)

check("stationary review control", function()
    click("review")
    finish()
    assert(reviewed() and counters.polls == 1 and counters.started == counters.ended)
end)

check("moving review checks entry and settles once", function()
    click("review")
    local pulses = finish(true)
    receipts[#receipts + 1] = "MOVING_REVIEW pulses=" .. pulses .. " nativePolls=" .. counters.polls
    assert(reviewed() and counters.polls == 1 and source == actor:getCurrentSquare(),
        "moving Review failed to settle or skipped the live entry")
    assert(counters.started == 1 and counters.ended == 1 and counters.claims == 0)
end)

check("moving launch checks entry and dispatches once", function()
    click("review")
    finish()
    assert(reviewed())
    click("launch")
    finish(true)
    assert(launched(), "moving Launch failed to dispatch a road mission")
    assert(source == actor:getCurrentSquare() and counters.polls == 2)
end)

check("Search launches with the selected pack setting", function()
    local draft = detail.expeditionDraft
    draft.kind, draft.category, draft.quantity = "search", "medicine", 2
    draft.fillPacks = true
    click("review")
    finish()
    assert(reviewed())
    click("launch")
    finish()
    local mission = assert(expedition.current())
    local request = mission.scout.search.request
    assert(request.category == "medicine" and request.quantity == 2 and request.fillPacks,
        "the panel starts an ordinary Search with its requested supplies and pack option")
    local repeated = planner.repeatDraft({ kind = "search", request = request, intent = "place" })
    assert(repeated.fillPacks, "repeat trip review restores the pack option")
end)

check("launch survives pause after road work begins", function()
    click("review")
    finish()
    assert(reviewed())
    click("launch")
    tick(16)
    assert(callback and not expedition.current())
    wall = wall + 15001
    finish()
    assert(launched(), "Launch expired in pause")
end)

check("unresolved review times out after 12 seconds of active play", function()
    graphPending = true
    click("review")
    for i = 1, 120 do tick(100) end
    assert(callback and open and not reviewed())
    tick(100)
    assert(not callback and not reviewed() and counters.started == 1 and counters.ended == 1)
    assert(string.find(detail.feedback or "", "UI_SC_Expedition_LaunchTimedOut", 1, true))
end)

check("cancel during lighting preparation permits one immediate retry", function()
    click("review")
    finish()
    assert(reviewed())
    lightPending = true
    click("launch")
    for i = 1, 10 do
        if lightOwner then break end
        tick(16)
    end
    assert(lightOwner == actor and open and not expedition.current())
    click("cancel_launch")
    assert(not callback and not lightOwner and open == nil and counters.lightCancels == 1)
    lightPending = false
    click("launch")
    finish()
    assert(launched() and counters.lightCancels == 1)
end)

local function checkPanelCancellation(label, change)
    check(label, function()
        graphPending = true
        click("review")
        tick(16)
        tick(16)
        assert(open and callback)
        change()
        tick(16)
        assert(not callback and not reviewed() and counters.started == 1 and counters.ended == 1)
    end)
end

checkPanelCancellation("panel ownership change cancels pending graph work", function()
    SC.UI.instance = {}
end)
checkPanelCancellation("collapsing the panel cancels pending graph work", function()
    detail.root.collapsed = true
end)

fresh()
SC_TEST_REPORT = table.concat(receipts, "\n")
assert(#failures == 0, table.concat(failures, "\n") .. "\n" .. SC_TEST_REPORT)
