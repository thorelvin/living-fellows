-- SPDX-License-Identifier: MIT
-- Engine-facing stubs feed the real panel summary and travel projection.
local SC, UI = LivingFellows, LivingFellows.UI
local records, inputs, reads = {}, {}, {}
local settings = {}
local primary = {}
function primary:DistTo(subject) return subject.distance end
function primary:getModData() return settings end

local viewActor, viewLeader, viewDescription
getSpecificPlayer = function(slot)
    if slot == 0 then return primary end
    if slot == 1 then return viewActor end
end
SC.Registry = { byId = function(id) return records[id] end }
SC.Commands = { describe = function(id, viewer)
    assert(viewer == primary)
    reads[id] = (reads[id] or 0) + 1
    return inputs[id].summary
end }
SC.Expedition = {
    isMemberId = function(id) return inputs[id] ~= nil and inputs[id].trip == true end,
    playerCanObserve = function(actor, viewer) return viewer == primary and actor.observed == true end,
    memberName = function(id) return inputs[id].summary.name end,
}
SC.ViewSession = { owner = function() return "expedition" end }
SC.HomeTrip = {
    current = function() return { leader = viewLeader } end,
    isMemberId = function(id) return inputs[id] ~= nil and inputs[id].home ~= nil end,
    describe = function(viewer)
        assert(viewer == primary)
        return viewDescription
    end,
}

local function add(key, order, activity, facts)
    local id = "sc-panel-" .. key
    local name = "Nora Finch"
    facts = facts or {}
    local actor
    if facts.unloaded ~= true then
        actor = { distance = 8.5, observed = facts.observed == true }
        function actor:getFullName() return name end
        function actor:getModData() return { SC_Id = id } end
        function actor:getX() return 1041.25 end
        function actor:getY() return 2234.75 end
        function actor:getZ() return 1 end
        function actor:getBodyDamage() return { getHealth = function() return 99 end } end
    end
    records[id] = {
        id = id, actor = actor, recruited = true, group = "alpha",
        identity = { forename = "Nora", surname = "Finch" },
        nickname = key == "following" and SC.Names.make("Needle", "intro", true, 0) or nil,
    }
    facts.summary = {
        name = name, order = order, activity = activity,
        health = facts.health or 95,
        alive = facts.dead ~= true, available = facts.dead ~= true and facts.unloaded ~= true,
        vehicleStatus = actor and { status = facts.vehicle or "on_foot" } or nil,
    }
    -- Lua stand-ins also pass through copySummary; native actors do not.
    if actor ~= nil then actor.vehicleStatus = facts.summary.vehicleStatus end
    inputs[id] = facts
    return id
end

local cases = {
    add("following", "follow", "follow", { health = 100 }),
    add("staying", "stay", "stay", { health = 89 }),
    add("guarding", "guard", "guard", { health = 59 }),
    add("working", "base_duty", "base_work", { health = 29 }),
    add("downtime", "base_duty", "rest_bed", { health = 90 }),
    add("pacing", "stay", "pacing", { health = 60 }),
    add("vehicle", "follow", "vehicle", { health = 30, vehicle = "in_vehicle" }),
    add("vehicle_waiting", "follow", "vehicle", { vehicle = "waiting_safe_exit" }),
    add("expedition_observed", "follow", "follow", { trip = true, observed = true }),
    add("expedition_unobserved", "follow", "follow", { trip = true }),
    add("expedition_unloaded", "follow", "follow", { trip = true, unloaded = true }),
    add("home_walking", "follow", "follow", { trip = true, home = { observed = true }, joined = true }),
    add("home_stopped", "follow", "follow", { trip = true, home = { observed = true, state = "blocked" }, joined = true }),
    add("home_recalling", "follow", "follow", { trip = true, home = { observed = true, state = "recalling" }, joined = true }),
    add("home_resuming", "follow", "follow", { trip = true, home = { observed = true, state = "resuming" }, joined = true }),
    add("home_holding", "follow", "follow", { trip = true, home = { observed = true, state = "holding" }, joined = true }),
    add("home_stopping", "follow", "follow", { trip = true, home = { observed = true, state = "stopping" }, joined = true }),
    add("home_driving", "follow", "follow", { trip = true, home = { observed = true, vehicleState = "driving_home" },
        joined = true, vehicle = "in_vehicle" }),
    add("home_boarding", "follow", "follow", { trip = true, home = { observed = true, vehicleState = "boarding_home" }, joined = true }),
    add("home_parking", "follow", "follow", { trip = true, home = { observed = true, vehicleState = "parking_home" },
        joined = true, vehicle = "in_vehicle" }),
    add("home_arriving", "follow", "follow", { trip = true, home = { observed = true, vehicleState = "home_wait" }, joined = true }),
    add("home_with_group", "follow", "follow", { trip = true, home = { observed = true } }),
    add("home_unobserved", "follow", "follow", { trip = true, home = { observed = false } }),
    -- A still-materialized dead actor keeps its last order/activity in Commands.describe.
    add("dead", "stay", "stay", { dead = true, health = 0 }),
    add("unavailable", "unavailable", "unavailable", { dead = true, unloaded = true, health = 0 }),
}

local function selectCase(id)
    local record, facts = records[id], inputs[id]
    viewDescription = facts.home
    viewActor = facts.joined and record.actor or nil
    viewLeader = viewActor and { id = id, actor = viewActor } or nil
    return record, facts
end

local rows = {}
for _, id in ipairs(cases) do
    local record, facts = selectCase(id)
    local row = UI.describeEntry(record.actor or record, primary)
    local hidden = facts.trip == true and not facts.observed and not facts.joined
    if hidden then
        assert(reads[id] == nil and row.actor == nil and row.health == nil,
            "unobserved trip rows must not read live actor facts: " .. id)
    else
        assert(reads[id] == 1 and row.actor == (record.actor or record),
            "ordinary and observed rows must read Commands.describe: " .. id)
    end
    rows[#rows + 1] = string.sub(id, #"sc-panel-" + 1) .. " -> "
        .. "id=" .. tostring(row.id) .. " | name=" .. tostring(row.name)
        .. " | order=" .. tostring(row.order) .. " | activity=" .. tostring(row.activity)
        .. " | alive=" .. tostring(row.alive) .. " | available=" .. tostring(row.available)
        .. " | trip=" .. tostring(row.expeditionMember) .. " | away=" .. tostring(row.expeditionAway)
        .. " | health=" .. tostring(row.health)
        .. " | vehicle=" .. tostring(row.vehicleStatus and row.vehicleStatus.status)
        .. " | position=" .. (record.actor and row.actor == record.actor
            and table.concat({ row.actor:getX(), row.actor:getY(), row.actor:getZ() }, ",") or "nil")
end
SC_TEST_GOLDEN = table.concat(rows, "\n")
CompanionPanelFixture = {
    cases = cases, primary = primary, selectCase = selectCase, settings = settings,
}
