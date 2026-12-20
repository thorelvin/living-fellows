-- SPDX-License-Identifier: MIT
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.1") then return end

local lf, reason = API.addon {
    id = "example.perimeter",
    name = "Living Fellows Perimeter Walk",
    version = "1.0.0",
    api = "1.1",
}
if not lf then
    print("[LF Perimeter Walk] " .. tostring(reason))
    return
end

local defined, allClear = lf.voice.define("all_clear", { common = {
    "Quiet on this side. I'll check the next corner.",
    "Nothing moving but the weeds. Keep the lantern low.",
    "Same tracks as yesterday. Let's leave it that way.",
    "Wind's in the trees. Everything else is keeping still.",
} })
assert(defined, allClear)

local affinity = { guard = 9, generalist = 2 }
local spacing = 4

local function hasWorker(camp)
    for _, resident in ipairs(camp.residents) do
        if resident.onDuty and affinity[resident.role] then return true end
    end
    return false
end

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

local function plan(camp)
    if not camp.active or not camp.outdoorWorkAllowed or not hasWorker(camp) then return end
    local clock = getGameTime()
    local hour = clock and clock:getHour()
    if not hour or hour < 6 or hour >= 21 then return end
    local area = nearbyGroundArea(camp)
    if not area then return end

    -- Walk a short corner of the perimeter even when the camp is large.
    local x, y = area.x1 + 0.5, area.y1 + 0.5
    return { target = { camp = camp.id }, steps = {
        { "moveTo", x = x + spacing, y = y, z = area.z },
        { "moveTo", x = x, y = y, z = area.z },
        { "moveTo", x = x, y = y + spacing, z = area.z },
        { "pose", "look_around", 3000 },
        { "say", allClear },
    } }
end

local jobKind = "example.perimeter:perimeter_walk"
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
            if type(id) == "string" and type(count) == "number"
                and count >= 1 and count < math.huge and count % 1 == 0 then
                rounds[id] = count
                tracked = tracked + 1
            end
        end
    end,
})
