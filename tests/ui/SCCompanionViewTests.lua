-- SPDX-License-Identifier: MIT
local SC, Fixture = LivingFellows, CompanionPanelFixture
local View, UI = SC.CompanionView, SC.UI
local trips = {
    UI_SC_HomeTrip_GoingHome = "going_home",
    UI_SC_HomeTrip_Walking = "walking",
    UI_SC_HomeTrip_Stopped = "stopped",
    UI_SC_HomeTrip_ComingBack = "coming_back",
    UI_SC_HomeTrip_Resuming = "resuming",
    UI_SC_HomeTrip_Holding = "holding",
    UI_SC_HomeTrip_RadioStopping = "stopping",
    UI_SC_HomeTrip_Driving = "driving",
    UI_SC_HomeTrip_BoardingShort = "boarding",
    UI_SC_HomeTrip_ParkingShort = "parking",
    UI_SC_HomeTrip_Arriving = "arriving",
    UI_SC_HomeTrip_WithGroup = "with_group",
}
local bands = { [0] = "critical", [29] = "critical", [30] = "badly_hurt", [59] = "badly_hurt",
    [60] = "hurt", [89] = "hurt", [90] = "fine", [95] = "fine", [100] = "fine" }
local fields = { id = true, name = true, nickname = true, alive = true, order = true, activity = true,
    onTrip = true, inVehicle = true, health = true, x = true, y = true, z = true }
local priorSnapshot
for _, id in ipairs(Fixture.cases) do
    local record = Fixture.selectCase(id)
    local row = UI.describeEntry(record.actor or record, Fixture.primary)
    local snapshot = assert(View.snapshot(id, Fixture.primary), id)
    assert(snapshot ~= priorSnapshot and snapshot ~= record and getmetatable(snapshot) == nil,
        "every read must allocate a fresh plain snapshot: " .. id)
    assert(snapshot.id == row.id and snapshot.name == row.name and snapshot.alive == row.alive,
        "identity and life state disagree with the panel: " .. id)
    assert(snapshot.order == (trips[row.order] or row.order),
        "known order mapping or trip projection disagrees with the panel: " .. id)
    assert(snapshot.activity == (trips[row.activity] or row.activity),
        "known activity mapping or trip projection disagrees with the panel: " .. id)
    assert(snapshot.onTrip == (row.expeditionMember == true), "trip membership disagrees with the panel: " .. id)
    local actor = record.actor ~= nil and row.actor == record.actor and row.actor or nil
    if actor ~= nil then
        local status = row.vehicleStatus and row.vehicleStatus.status
        assert(snapshot.inVehicle == (status == "in_vehicle" or status == "waiting_safe_exit"),
            "seat status disagrees with the panel: " .. id)
        assert(snapshot.health == bands[row.health], "health band disagrees with the panel: " .. id)
        assert(snapshot.x == actor:getX() and snapshot.y == actor:getY() and snapshot.z == actor:getZ(),
            "visible coordinates must use the same actor as the panel: " .. id)
    else
        assert(snapshot.health == nil and snapshot.inVehicle == nil
            and snapshot.x == nil and snapshot.y == nil and snapshot.z == nil,
            "hidden or unloaded companions must withhold live facts: " .. id)
    end
    assert(snapshot.nickname == (record.nickname and record.nickname.text),
        "nickname disagrees with the displayed identity: " .. id)
    for field, value in pairs(snapshot) do
        assert(fields[field] and (type(value) == "string" or type(value) == "boolean" or type(value) == "number"),
            "snapshot leaked a row, actor, or non-contract field: " .. tostring(field))
    end
    snapshot.id, snapshot.name, snapshot.activity = "mutated", "mutated", "mutated"
    local nextSnapshot = assert(View.snapshot(id, Fixture.primary))
    assert(record.id == id and nextSnapshot ~= snapshot and nextSnapshot.name == row.name
        and nextSnapshot.activity == (trips[row.activity] or row.activity),
        "snapshot mutation reached the record or next view: " .. id)
    priorSnapshot = nextSnapshot
end

local id = Fixture.cases[1]
local record, facts = Fixture.selectCase(id)
Fixture.settings[UI.SETTINGS_KEY] = nil
assert(View.snapshot(id).nickname == "Needle" and Fixture.settings[UI.SETTINGS_KEY] == nil,
    "default nickname lookup must leave uninitialized settings untouched")
Fixture.settings[UI.SETTINGS_KEY] = { showNicknames = false }
local plain = View.snapshot(id)
assert(plain.name == "Nora Finch" and plain.nickname == nil
    and plain.name == UI.describeEntry(record.actor, Fixture.primary).name,
    "snapshot follows the panel nickname preference")
assert(View.snapshot("sc-panel-missing", Fixture.primary) == nil and View.snapshot({}) == nil,
    "missing and malformed IDs have no view")
local logs, originalPrint = 0, print
print = function(line)
    assert(line == "[LivingFellows][companion-view] Unknown activity: fixture_unmapped")
    logs = logs + 1
end
facts.summary.activity = "fixture_unmapped"
assert(View.snapshot(id).activity == "other" and View.snapshot(id).activity == "other" and logs == 1,
    "a repeated unknown activity maps to other and is logged once")
print = originalPrint
SC_TEST_REPORT = "Companion snapshot agrees with all " .. #Fixture.cases .. " frozen panel rows"
