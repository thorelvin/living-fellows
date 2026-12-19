-- SPDX-License-Identifier: MIT
-- Demand-only companion snapshots. This module has no update hook.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.CompanionView = SC.CompanionView or {}
local View = SC.CompanionView

local orders = {
    follow = "follow",
    stay = "stay",
    guard = "guard",
    base_duty = "base_duty",
    expedition = "expedition",
    unavailable = "unavailable",
    UI_SC_HomeTrip_GoingHome = "going_home",
}

local activities = {
    follow = "follow",
    stay = "stay",
    guard = "guard",
    base_work = "base_work",
    rest_bed = "rest_bed",
    pacing = "pacing",
    vehicle = "vehicle",
    away = "away",
    unavailable = "unavailable",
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

local reportedUnknown = {}
local function stableId(values, field, value)
    if value == nil then return "other" end
    local known = type(value) == "string" and values[value] or nil
    if known ~= nil then return known end
    local description = type(value) == "string" and value or type(value)
    local key = field .. ":" .. description
    if not reportedUnknown[key] then
        reportedUnknown[key] = true
        print("[LivingFellows][companion-view] Unknown " .. field .. ": " .. description)
    end
    return "other"
end

function View.displayName(entry, actor, id, fallback, showNicknames, settingsForUI)
    local candidate
    if id and SC.Registry and type(SC.Registry.byId) == "function" then
        local ok, found = pcall(SC.Registry.byId, id)
        if ok and type(found) == "table" then candidate = found end
    end
    if candidate == nil and type(entry) == "table" then
        candidate = entry.identity and entry or entry.actor
    elseif candidate == nil then
        candidate = actor
    end
    if candidate == nil then return fallback end
    if showNicknames == nil then showNicknames = settingsForUI().showNicknames ~= false end
    local ok, name = pcall(SC.Names.displayName, candidate, showNicknames)
    return ok and type(name) == "string" and name ~= "" and name or fallback
end

-- Keep these provisional bands internal until the public API is approved.
local function healthBand(health)
    if type(health) ~= "number" or health ~= health or health == math.huge or health == -math.huge then
        return nil
    end
    if health >= 90 then return "fine" end
    if health >= 60 then return "hurt" end
    if health >= 30 then return "badly_hurt" end
    return "critical"
end

local function coordinate(actor, method)
    local ok, value = SC.Call.method(actor, method)
    if ok and type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge then return value end
    return nil
end

function View.snapshot(id, player)
    local registry, ui = SC.Registry, SC.UI
    if type(id) ~= "string" or not registry or not ui
        or type(registry.byId) ~= "function" or type(ui.describeSnapshotEntry) ~= "function" then
        return nil
    end
    local record = registry.byId(id)
    if not record then return nil end
    local row, showNicknames = ui.describeSnapshotEntry(record.actor or record, player)
    local actor = row.actor == record.actor and row.actor or nil
    local vehicle = row.vehicleStatus and row.vehicleStatus.status
    local nickname = showNicknames and SC.Config.get("nicknamesEnabled") ~= false
        and SC.Names and type(SC.Names.normalizeRecord) == "function"
        and SC.Names.normalizeRecord(record.nickname) or nil
    local snapshot = {
        id = row.id,
        name = row.name,
        nickname = nickname and nickname.text or nil,
        alive = row.alive,
        order = stableId(orders, "order", row.order),
        activity = stableId(activities, "activity", row.activity),
        onTrip = row.expeditionMember == true,
    }
    -- Unobserved and unloaded actors carry no location, health or seat facts.
    if actor ~= nil then
        snapshot.inVehicle = vehicle == "in_vehicle" or vehicle == "waiting_safe_exit"
        snapshot.health = healthBand(row.health)
        snapshot.x = coordinate(actor, "getX")
        snapshot.y = coordinate(actor, "getY")
        snapshot.z = coordinate(actor, "getZ")
    end
    return snapshot
end
