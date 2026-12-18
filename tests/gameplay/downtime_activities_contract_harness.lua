-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Activities = assert(SC.DowntimeActivities)

local expected = {
    { family = "rest", kinds = { "sit", "rest_bed", "rest_floor" } },
    { family = "washing", kinds = { "wash_self", "wash_equipment", "wash_bandage", "shower" } },
    { family = "media", kinds = { "tv_watch", "radio_listen", "radio_setup", "computer_use" } },
    { family = "reading_and_writing", kinds = { "read", "write_diary" } },
    { family = "the_dead", kinds = { "study_corpse", "pay_respects" } },
    { family = "chores", kinds = { "repair", "craft_supply", "patch", "clean_base", "tidy_camp",
        "gear_check", "radio_check" } },
    { family = "habits", kinds = { "smoke_break", "drink_break" } },
    { family = "other", kinds = { "leader_check_in", "window_watch", "weather_recovery", "workout",
        "replace_bandage" } },
}

local owners = {
    wash_self = "NativeCareActions", wash_equipment = "NativeCareActions",
    wash_bandage = "BandageWash", shower = "NativeCareActions",
    tv_watch = "TVWatching", radio_listen = "RadioListening", radio_setup = "RadioListening",
    computer_use = "ComputerUse", write_diary = "Diary",
    study_corpse = "DowntimeStudy", pay_respects = "DowntimeRespect", repair = "NativeCareActions",
    craft_supply = "NativeCareActions", patch = "Tailoring", smoke_break = "Habits",
    drink_break = "Habits", weather_recovery = "NativeCareActions", workout = "NativeWorkout",
    replace_bandage = "Medical",
}

local flags = {
    visual = {
        read = true, study_corpse = true, pay_respects = true, write_diary = true, gear_check = true,
        radio_check = true, tidy_camp = true, weather_recovery = true, computer_use = true,
    },
    restPosture = { sit = true, rest_bed = true, rest_floor = true },
    sleepInterruptible = { sit = true, rest_floor = true, read = true, write_diary = true,
        tv_watch = true, radio_listen = true, computer_use = true },
    seatedTask = { read = true, write_diary = true },
}
local projections = {
    visual = assert(Activities.visualActivities),
    restPosture = assert(Activities.restPostures),
    sleepInterruptible = assert(Activities.sleepInterruptible),
}
local cooling = {
    repair = true, computer_use = true, gear_check = true, radio_check = true, tidy_camp = true,
    clean_base = true, weather_recovery = true, window_watch = true, tv_watch = true,
    radio_listen = true, radio_setup = true, leader_check_in = true,
}
local probes = {
    computer_use = { "downtime_computer_probe", 15000 },
    tidy_camp = { "downtime_tidy_probe", 15000 },
    clean_base = { "downtime_clean_probe", 15000 },
    window_watch = { "downtime_window_probe", 12000 },
    tv_watch = { "downtime_tv_probe", 12000 },
    radio_listen = { "downtime_radio_listen_probe", 12000 },
    radio_setup = { "downtime_radio_listen_probe", 12000 },
}

local function checkProbe(row, expectedProbe)
    if not expectedProbe then
        assert(row.probe == false, row.id .. " has an unexpected cadence")
        return
    end
    assert(type(row.probe) == "table", row.id .. " is missing its cadence")
    assert(row.probe.key == expectedProbe[1] and row.probe.intervalMs == expectedProbe[2],
        row.id .. " changed cadence")
    for field in pairs(row.probe) do
        assert(field == "key" or field == "intervalMs", row.id .. " has an undeclared cadence field " .. field)
    end
end

for _, field in ipairs({ "id", "family", "module", "visual", "restPosture", "sleepInterruptible",
        "seatedTask", "coolingKey", "probe" }) do
    assert(type(Activities.contract[field]) == "string", "missing required contract field " .. field)
end

local index, seen = 0, {}
for _, group in ipairs(expected) do
    for _, id in ipairs(group.kinds) do
        index = index + 1
        local row = Activities.rows[index]
        assert(row and row.id == id and row.family == group.family, "changed order, ID or family for " .. id)
        assert(not seen[id], "duplicate activity " .. id)
        seen[id] = true
        assert(Activities.of({ kind = id }) == row, id .. " has no identity lookup")
        for field in pairs(Activities.contract) do
            assert(row[field] ~= nil, id .. " is missing contract field " .. field)
        end
        for field in pairs(row) do
            assert(Activities.contract[field], id .. " has an undeclared field " .. field)
        end
        assert(row.module == (owners[id] or false), id .. " changed feature owner")
        assert(not row.module or type(SC[row.module]) == "table", id .. " feature owner did not load")
        for field, membership in pairs(flags) do
            assert(row[field] == (membership[id] == true), id .. " changed " .. field)
        end
        assert(row.coolingKey == (cooling[id] and id or false), id .. " changed ambient cooling key")
        checkProbe(row, probes[id])
    end
end
assert(#Activities.rows == index, "every downtime activity needs an expected definition")
for field, projection in pairs(projections) do
    assert(type(projection) == "table", "missing " .. field .. " projection")
    for id in pairs(seen) do
        assert(projection[id] == flags[field][id], id .. " has a different projected " .. field)
    end
    for id, value in pairs(projection) do
        assert(seen[id] and value == true, "unexpected " .. field .. " projection for " .. tostring(id))
    end
end
SC_TEST_REPORT = "DOWNTIME_ACTIVITIES_CONTRACT_PASS rows=" .. index
