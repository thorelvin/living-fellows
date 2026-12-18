-- SPDX-License-Identifier: MIT
-- Downtime activity definitions. Owners are LivingFellows module names.
LivingFellows = LivingFellows or {}

local Activities = {}
LivingFellows.DowntimeActivities = Activities

Activities.contract = {
    id = "Stable runtime activity kind.",
    family = "Related downtime activities.",
    module = "Feature owner on LivingFellows, or false for the shared controller.",
    visual = "Uses the shared supervised visual action.",
    restPosture = "Counts as a resting posture.",
    sleepInterruptible = "Can yield to a bed when the companion needs sleep.",
    seatedTask = "Can use the shared sit-first task selection.",
    coolingKey = "Key checked by ambient cooling, or false.",
    coolingMs = "Ambient cooldown in milliseconds, or false.",
    probe = "Named cadence check for ambient selection, or false.",
    candidate = "Ordered provider or shared candidate selection policy, or false.",
}

local radioProbe = { key = "downtime_radio_listen_probe", intervalMs = 12000 }

local function candidate(policy)
    return {
        order = policy.order or false, factory = policy.factory or false,
        gate = policy.gate or false, early = policy.early or false,
        alternatives = policy.alternatives or false, ambientOnly = policy.ambientOnly or false,
        items = policy.items or false, inventoryCooldown = policy.inventoryCooldown or false,
        cool = policy.cool or false, hint = policy.hint or false, pending = policy.pending or false,
        setupCooling = policy.setupCooling or false, seat = policy.seat or false,
        repeatCooldown = policy.repeatCooldown or false, followCooldown = policy.followCooldown or false,
    }
end

Activities.rows = {
    { id = "sit", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "chair", repeatCooldown = true, followCooldown = true } },
    { id = "rest_bed", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "bed", early = "bed" } },
    { id = "rest_floor", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "floor" } },

    { id = "wash_self", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 4, factory = "wash", items = true,
            alternatives = { "wash_equipment", "wash_bandage" } } },
    { id = "wash_equipment", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false },
    { id = "wash_bandage", family = "washing", module = "BandageWash",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false },
    { id = "shower", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 5, factory = "showerActivity" } },

    { id = "tv_watch", family = "media", module = "TVWatching",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "tv_watch", coolingMs = 240000, probe = { key = "downtime_tv_probe", intervalMs = 12000 },
        candidate = candidate { order = 17, factory = "tv", gate = "mediaGate", cool = true, hint = "tv",
            pending = "tvSeatPendingUntil", alternatives = { "sit" } } },
    { id = "radio_listen", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "radio_listen", coolingMs = 360000, probe = radioProbe,
        candidate = candidate { order = 18, factory = "radio", gate = "mediaGate", cool = true, hint = "radio",
            pending = "radioSeatPendingUntil", setupCooling = "radio_setup",
            alternatives = { "sit", "radio_setup" } } },
    { id = "radio_setup", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_setup", coolingMs = 120000, probe = radioProbe, candidate = false },
    { id = "computer_use", family = "media", module = "ComputerUse",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "computer_use", coolingMs = 600000, probe = { key = "downtime_computer_probe", intervalMs = 15000 },
        candidate = candidate { order = 10, factory = "computer", gate = "computerGate", cool = true } },

    { id = "read", family = "reading_and_writing", module = false,
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 8, factory = "reading", items = true, repeatCooldown = true,
            alternatives = { "sit" } } },
    { id = "write_diary", family = "reading_and_writing", module = "Diary",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 22, factory = "diary", gate = "diaryGate" } },

    { id = "study_corpse", family = "the_dead", module = "DowntimeStudy",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 19, factory = "study" } },
    { id = "pay_respects", family = "the_dead", module = "DowntimeRespect",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 20, factory = "respects" } },

    { id = "repair", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "repair", coolingMs = 180000, probe = false,
        candidate = candidate { order = 6, factory = "repairActivity", gate = "repairGate", inventoryCooldown = true } },
    { id = "craft_supply", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 9, factory = "craft", items = true } },
    { id = "patch", family = "chores", module = "Tailoring",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 7, factory = "tailoring", gate = "tailoringGate", ambientOnly = true } },
    { id = "clean_base", family = "chores", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "clean_base", coolingMs = 45000, probe = { key = "downtime_clean_probe", intervalMs = 15000 },
        candidate = candidate { order = 14, factory = "clean", gate = "cleanGate" } },
    { id = "tidy_camp", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "tidy_camp", coolingMs = 600000, probe = { key = "downtime_tidy_probe", intervalMs = 15000 },
        candidate = candidate { order = 13, factory = "tidy", gate = "probe", cool = true } },
    { id = "gear_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "gear_check", coolingMs = 180000, probe = false,
        candidate = candidate { order = 11, factory = "gear", cool = true } },
    { id = "radio_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_check", coolingMs = 600000, probe = false,
        candidate = candidate { order = 12, factory = "radioCheck", gate = "radioCheckGate" } },

    { id = "smoke_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 2, factory = "habit", early = "requestedHabit", gate = "habitGate",
            ambientOnly = true, alternatives = { "drink_break" } } },
    { id = "drink_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false },

    { id = "leader_check_in", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "leader_check_in", coolingMs = 720000, probe = false,
        candidate = candidate { order = 1, factory = "leader", early = "requestedLeader" } },
    { id = "window_watch", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "window_watch", coolingMs = 180000, probe = { key = "downtime_window_probe", intervalMs = 12000 },
        candidate = candidate { order = 16, factory = "window", gate = "probe", cool = true } },
    { id = "weather_recovery", family = "other", module = "NativeCareActions",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "weather_recovery", coolingMs = 120000, probe = false,
        candidate = candidate { order = 15, factory = "weather", cool = true } },
    { id = "workout", family = "other", module = "NativeWorkout",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 21, factory = "workoutActivity", gate = "workoutGate" } },
    { id = "replace_bandage", family = "other", module = "Medical",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 3, factory = "bandage" } },
}

local byId = {}
Activities.visualActivities, Activities.restPostures, Activities.sleepInterruptible = {}, {}, {}
Activities.seatedTasks, Activities.earlyCandidate, Activities.coolingIntervals = {}, {}, {}
Activities.candidateProviders, Activities.inventoryRequests = {}, {}
Activities.chairOffer, Activities.bedOffer, Activities.floorOffer = {}, {}, {}
Activities.repeatOfferCooldown, Activities.followOfferCooldown = {}, {}
for _, row in ipairs(Activities.rows) do
    local id = row.id
    byId[id] = row
    if row.visual then Activities.visualActivities[id] = true end
    if row.restPosture then Activities.restPostures[id] = true end
    if row.sleepInterruptible then Activities.sleepInterruptible[id] = true end
    if row.seatedTask then Activities.seatedTasks[id] = true end
    if row.coolingKey then Activities.coolingIntervals[row.coolingKey] = row.coolingMs end
end

for _, row in ipairs(Activities.rows) do
    local policy, id = row.candidate, row.id
    if policy then
        if policy.seat == "chair" then Activities.chairOffer[id] = true end
        if policy.seat == "bed" then Activities.bedOffer[id] = true end
        if policy.seat == "floor" then Activities.floorOffer[id] = true end
        if policy.repeatCooldown then Activities.repeatOfferCooldown[id] = true end
        if policy.followCooldown then Activities.followOfferCooldown[id] = true end
        if policy.early then
            Activities.earlyCandidate[id] = policy.early
            for _, alternative in ipairs(policy.alternatives or {}) do
                Activities.earlyCandidate[alternative] = policy.early
            end
        end
        if policy.order then
            local requests = {}
            if not policy.ambientOnly then
                requests[id] = true
                for _, alternative in ipairs(policy.alternatives or {}) do requests[alternative] = true end
            end
            local stage = {
                row = row, requests = requests, gate = policy.gate, factory = policy.factory,
                cool = policy.cool, hint = policy.hint, pending = policy.pending,
                setupCooling = policy.setupCooling and byId[policy.setupCooling].coolingKey or false,
            }
            Activities.candidateProviders[policy.order] = stage
            if policy.inventoryCooldown then Activities.inventoryWithCooldown = stage end
            if policy.items then
                for kind in pairs(requests) do Activities.inventoryRequests[kind] = true end
            end
        end
    end
end

function Activities.of(activity)
    if type(activity) ~= "table" then return nil end
    local id = rawget(activity, "kind")
    if type(id) ~= "string" then return nil end
    return byId[id]
end

function Activities.bindActivity(activity)
    if activity and activity.definition == nil then
        activity.definition = Activities.of(activity) or false
    end
    return activity
end

return Activities
