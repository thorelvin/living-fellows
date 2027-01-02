-- SPDX-License-Identifier: MIT
-- A camp job and a pastime. Guards walk a corner of the camp, and people whittle
-- when they have time off. Living Fellows picks who does it and when.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end

local lf, reason = API.addon {
    id = "example.perimeter",
    name = "Living Fellows Perimeter Walk",
    version = "1.0.0",
    api = "1.0",
}
if not lf then
    print("[LF Perimeter Walk] " .. tostring(reason))
    return
end

-- One line is picked each time. Several lines keep it from sounding like a tape.
local allClear = assert(lf.voice.define("all_clear", { common = {
    "Quiet on this side. I'll check the next corner.",
    "Nothing moving but the weeds. Keep the lantern low.",
    "Same tracks as yesterday. Let's leave it that way.",
    "Wind's in the trees. Everything else is keeping still.",
} }))

-- How well each camp role suits the job. Roles not listed never do it.
local affinity = { guard = 9, generalist = 2 }
local spacing = 4

-- Is there anybody for this job at all? Without one, no area is looked for.
local function hasWorker(camp)
    for _, resident in ipairs(camp.residents) do
        if resident.onDuty and affinity[resident.role] then return true end
    end
    return false
end

-- The area closest to the middle of the camp that is large enough to walk in.
local function nearbyGroundArea(camp)
    local selected, nearest
    for _, area in ipairs(camp.areas) do
        if area.z == 0 and area.x2 - area.x1 >= spacing and area.y2 - area.y1 >= spacing then
            local dx, dy = area.x1 - camp.center.x, area.y1 - camp.center.y
            local distance = dx * dx + dy * dy
            if not nearest or distance < nearest then
                selected, nearest = area, distance
            end
        end
    end
    return selected
end

-- Returns the whole walk, or nothing when it isn't the time for it. Living
-- Fellows asks again later, so nothing is no error.
local function plan(camp)
    if not camp.active or not camp.outdoorWorkAllowed or not hasWorker(camp) then return end
    local clock = getGameTime()
    local hour = clock and clock:getHour()
    -- Daylight only.
    if not hour or hour < 6 or hour >= 21 then return end
    local area = nearbyGroundArea(camp)
    if not area then return end

    -- Walk a short corner of the perimeter even when the camp is large.
    local x, y = area.x1 + 0.5, area.y1 + 0.5
    -- Steps are done in order. If one can't be done, the job ends there.
    return { target = { camp = camp.id }, steps = {
        { "move_to", x = x + spacing, y = y, z = area.z },
        { "move_to", x = x, y = y, z = area.z },
        { "move_to", x = x, y = y + spacing, z = area.z },
        { "pose", "look_around", 3000 },
        { "say", allClear },
    } }
end

local jobKind = "example.perimeter:perimeter_walk"
-- intervalMs is how often a plan is asked for. limit is how many may walk at
-- the same time. retryMs is the wait after a try that failed.
assert(lf.jobs.define {
    name = "perimeter_walk",
    label = "Walk the perimeter",
    affinity = affinity,
    outdoor = true,
    intervalMs = 120000,
    limit = 1,
    retryMs = 120000,
    plan = plan,
})

-- Something to do in a quiet moment. It needs a seat, takes eight seconds and
-- comes back after fifteen minutes at the earliest.
assert(lf.downtime.define {
    name = "whittle",
    label = "Whittling",
    family = "habits",
    place = "seat",
    pose = "work_hands",
    durationMs = 8000,
    cooldownMs = 900000,
    candidate = function(_, camp) return camp.active == true end,
})

-- Keep the root table and its rounds table inside the 512-entry save budget.
local rounds, tracked, limit = {}, 0, 510
assert(lf.events.on("job.finished", function(event)
    -- The event comes for every camp job. Count only ours, and only finished ones.
    if event.kind ~= jobKind or event.outcome ~= "completed" then return end
    local id = event.companion
    local previous = rounds[id]
    if not previous then
        if tracked >= limit then return end
        tracked = tracked + 1
    end
    rounds[id] = (previous or 0) + 1
end))

assert(lf.save.section {
    depth = 2,
    entries = 512,
    capture = function() return { rounds = rounds } end,
    restore = function(data)
        rounds, tracked = {}, 0
        if type(data) ~= "table" or type(data.rounds) ~= "table" then return end
        for id, count in pairs(data.rounds) do
            if tracked >= limit then break end
            -- Take only whole, sensible numbers from the save.
            if type(id) == "string" and type(count) == "number"
                and count >= 1 and count < math.huge and count % 1 == 0 then
                rounds[id] = count
                tracked = tracked + 1
            end
        end
    end,
})
