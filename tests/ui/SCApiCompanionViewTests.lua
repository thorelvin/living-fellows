-- SPDX-License-Identifier: MIT
local SC, fixture = LivingFellows, CompanionPanelFixture
local views = SC.ApiHost.views
local records, sorted = {}, {}
for _, id in ipairs(fixture.cases) do
    records[id] = fixture.selectCase(id)
    sorted[#sorted + 1] = records[id]
end
table.sort(sorted, function(a, b) return a.id < b.id end)
SC.Registry.snapshot = function() return sorted end

local excluded = records["sc-panel-unavailable"]
excluded.recruited = false
local ids = views.list()
assert(#ids == #sorted - 1 and views.readCompanion(excluded.id) == nil, "only recruited companions are readable")
for index = 2, #ids do assert(ids[index - 1] < ids[index], "public roster IDs must be sorted") end
local first = ids[1]
ids[1] = "mutated"
assert(views.list()[1] == first, "a caller could mutate a later roster read")
excluded.recruited = true

local function read(key)
    local id = "sc-panel-" .. key
    fixture.selectCase(id)
    return assert(views.readCompanion(id))
end

local _, following = fixture.selectCase("sc-panel-following")
following.summary.activity = "follow"
local here = read("following")
assert(here.id == "sc-panel-following" and here.name == "Nora Finch" and here.nickname == nil
    and here.alive and here.order == "follow" and here.activity == "following" and not here.onTrip
    and type(here.needs) == "table" and here.source == "builtin"
    and here.inVehicle == false and here.health == "fine"
    and here.x == 1041.25 and here.y == 2234.75 and here.z == 1, "wrong visible snapshot")
here.name, here.x = "mutated", 0
assert(read("following").name ~= here.name and read("following").x ~= here.x,
    "a caller could mutate a later snapshot")
fixture.settings[SC.UI.SETTINGS_KEY].showNicknames = true
assert(read("following").nickname == "Needle", "approved nickname should follow panel settings")
fixture.settings[SC.UI.SETTINGS_KEY].showNicknames = false
local hidden = read("home_with_group")
assert(hidden.onTrip and hidden.order == "going_home" and hidden.activity == "away"
    and hidden.alive == nil and hidden.health == nil and hidden.inVehicle == nil
    and hidden.x == nil and hidden.y == nil and hidden.z == nil, "hidden trip leaked live facts")
assert(read("expedition_observed").order == "expedition")
assert(read("home_driving").activity == "vehicle" and read("home_parking").inVehicle)
assert(read("home_stopped").activity == "idle")
assert(read("home_walking").activity == "moving")
assert(read("working").health == "critical")
assert(read("staying").health == "hurt")
assert(read("guarding").health == "badly_hurt")
assert(read("dead").alive == false and read("unavailable").inVehicle == nil)
assert(views.readCompanion("sc-missing") == nil and views.readCompanion(8) == nil and views.readCompanion({}) == nil)

local id = "sc-panel-following"
local _, facts = fixture.selectCase(id)
for value, expected in pairs({
    ["climb_ladder"] = "moving", ["depot_recovery"] = "other", ["expedition_forage"] = "working",
    ["melee"] = "combat", ["read"] = "resting", ["shower"] = "personal_care",
    ["scavenging"] = "scavenging", ["social_participant"] = "social",
}) do
    facts.summary.activity = value
    assert(views.readCompanion(id).activity == expected, "wrong category for " .. value)
end
facts.summary.activity = "farm_legacy_action"
facts.summary.actionSummary = { active = true, owner = "SCFarmWork" }
assert(views.readCompanion(id).activity == "working", "unmapped native action should use its known owner")
facts.summary.actionSummary.active = false
assert(views.readCompanion(id).activity == "other", "stale native work cannot determine the current activity")

for _, order in ipairs({ "base_duty", "check_room", "dismissed", "faction_duty", "follow", "guard",
    "interact", "move_to", "regroup", "retreat", "stay", "wander", "work" }) do
    facts.summary.order = order
    assert(views.readCompanion(id).order == order, "stock order ID leaked into other: " .. order)
end

local now, metrics = 10, 0
SC.Performance = { preciseNowMs = function() error("public queries must not enter UI timers") end }
views.setPerformance({
    preciseNowMs = function() now = now + 0.25 return now end,
    record = function(metric, companion, elapsed)
        assert(metric == "api.companions.get" and companion == nil and elapsed == 0.25)
        metrics = metrics + 1
    end,
})
assert(views.readCompanion(id) and views.readCompanion("sc-missing") == nil and metrics == 2)
views.list()
assert(metrics == 2, "list must not enter the get timing metric")
views.setPerformance(nil)
SC.Performance = nil
SC_TEST_REPORT = SC_TEST_REPORT .. " and public companion fields, categories and isolation passed"
