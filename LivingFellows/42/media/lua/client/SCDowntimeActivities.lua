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
    probe = "Named cadence check for ambient selection, or false.",
}

local radioProbe = { key = "downtime_radio_listen_probe", intervalMs = 12000 }

Activities.rows = {
    { id = "sit", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "rest_bed", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "rest_floor", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, probe = false },

    { id = "wash_self", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "wash_equipment", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "wash_bandage", family = "washing", module = "BandageWash",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "shower", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },

    { id = "tv_watch", family = "media", module = "TVWatching",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "tv_watch", probe = { key = "downtime_tv_probe", intervalMs = 12000 } },
    { id = "radio_listen", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "radio_listen", probe = radioProbe },
    { id = "radio_setup", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_setup", probe = radioProbe },
    { id = "computer_use", family = "media", module = "ComputerUse",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "computer_use", probe = { key = "downtime_computer_probe", intervalMs = 15000 } },

    { id = "read", family = "reading_and_writing", module = false,
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, probe = false },
    { id = "write_diary", family = "reading_and_writing", module = "Diary",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, probe = false },

    { id = "study_corpse", family = "the_dead", module = "DowntimeStudy",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "pay_respects", family = "the_dead", module = "DowntimeRespect",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },

    { id = "repair", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "repair", probe = false },
    { id = "craft_supply", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "patch", family = "chores", module = "Tailoring",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "clean_base", family = "chores", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "clean_base", probe = { key = "downtime_clean_probe", intervalMs = 15000 } },
    { id = "tidy_camp", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "tidy_camp", probe = { key = "downtime_tidy_probe", intervalMs = 15000 } },
    { id = "gear_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "gear_check", probe = false },
    { id = "radio_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_check", probe = false },

    { id = "smoke_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "drink_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },

    { id = "leader_check_in", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "leader_check_in", probe = false },
    { id = "window_watch", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "window_watch", probe = { key = "downtime_window_probe", intervalMs = 12000 } },
    { id = "weather_recovery", family = "other", module = "NativeCareActions",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "weather_recovery", probe = false },
    { id = "workout", family = "other", module = "NativeWorkout",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
    { id = "replace_bandage", family = "other", module = "Medical",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, probe = false },
}

local byId = {}
Activities.visualActivities, Activities.restPostures, Activities.sleepInterruptible = {}, {}, {}
for _, row in ipairs(Activities.rows) do
    local id = row.id
    byId[id] = row
    if row.visual then Activities.visualActivities[id] = true end
    if row.restPosture then Activities.restPostures[id] = true end
    if row.sleepInterruptible then Activities.sleepInterruptible[id] = true end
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
