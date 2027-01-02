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

local publicOrders = {
    base_duty = "base_duty", check_room = "check_room", dismissed = "dismissed",
    expedition = "expedition", faction_duty = "faction_duty", follow = "follow",
    UI_SC_HomeTrip_GoingHome = "going_home", guard = "guard", interact = "interact",
    move_to = "move_to", regroup = "regroup", retreat = "retreat", stay = "stay",
    unavailable = "unavailable", wander = "wander", work = "work",
}

-- Internal activity names can change without changing the add-on vocabulary.
local publicActivities = {}
for category, names in pairs({
    idle = "idle stay purposeful_idle UI_SC_HomeTrip_Stopped UI_SC_HomeTrip_Holding",
    following = "follow regroup",
    guarding = "guard alert base_alert tactical window_watch",
    moving = "move_to movement wander check_room pacing climb_ladder climb_down_ladder clearing_ladder "
        .. "climb_window leave_base leave_group walk_to_square ordered_move UI_SC_HomeTrip_Walking "
        .. "UI_SC_HomeTrip_ComingBack UI_SC_HomeTrip_Resuming UI_SC_HomeTrip_Arriving",
    working = "base_duty base_work work faction faction_duty interact departure_preparation expedition_delivery "
        .. "expedition_forage expedition_force_entry expedition_fuel expedition_trap_line field_work fishing "
        .. "fishing_preparation force_tool_return generator_service logistics water_refill wood wood_preparation "
        .. "radio_setup study_corpse repair craft_supply patch clean_base tidy_camp gear_check "
        .. "radio_check dig_grave fill_grave grab_body drop_body burn_body bury_body chop_tree "
        .. "saw_logs barricade dismantle force_open refill_drinking_water",
    scavenging = "scavenging scavenge encounter loot_container",
    resting = "downtime rest_bed rest_floor sit sit_ground tv_watch radio_listen computer_use read "
        .. "write_diary weather_recovery smoke_break drink_break",
    personal_care = "medical needs infection_crisis wash_self wash_equipment wash_bandage shower "
        .. "replace_bandage workout recover_from_downed eat_food drink_item drink_source",
    social = "conversation grief_response joy_response mental_episode ritual social_participant "
        .. "pay_respects leader_check_in social_gift",
    combat = "combat retreat approach backstep escape hold_range kite melee reload shoot shove "
        .. "stomp unjam attack_firearm attack_melee combat_approach combat_retreat corner_escape "
        .. "human_threat_retreat ordered_retreat suppress_fire",
    vehicle = "vehicle driving approach_vehicle board_vehicle exit_vehicle drive_route steer collision_recovery "
        .. "UI_SC_HomeTrip_Driving UI_SC_HomeTrip_BoardingShort UI_SC_HomeTrip_ParkingShort "
        .. "UI_SC_HomeTrip_RadioStopping",
    away = "away UI_SC_HomeTrip_WithGroup",
    unavailable = "unavailable dead dismissed",
}) do
    for name in string.gmatch(names, "%S+") do publicActivities[name] = category end
end

local publicActionOwners = {
    camp_fire = "working", ["chef-heat"] = "working", ["combat-loadout"] = "combat",
    downtime = "resting", drive = "vehicle", encounter = "scavenging",
    farming = "working", fishing_net = "working", locomotion = "moving",
    logistics = "working", managed_recovery = "personal_care", medical = "personal_care",
    pickup = "vehicle", radio_work = "working", vehicle = "vehicle", work = "working",
    SCBandageWashing = "personal_care", SCBaseFuel = "working", SCBaseWork = "working",
    SCChefWork = "working", SCCombat = "combat", SCDowntime = "resting",
    SCEncounter = "scavenging", SCExpeditionFuel = "working", SCExpeditionWood = "working",
    SCFactionContracts = "working", SCFarmWork = "working", SCFieldWork = "working",
    SCFloorSort = "working", SCForage = "working", SCForceEntry = "working",
    SCLogistics = "working", SCLogYard = "working", SCMedicKit = "personal_care",
    SCNativeWorkout = "personal_care", SCPersonalItems = "personal_care", SCPreserve = "working",
    SCProduction = "working", SCRelationshipHelp = "social", SCTailoring = "working",
    SCTaxiFares = "vehicle", SCTrade = "social", SCTraderVisits = "social",
    SCTrapCraftWork = "working", SCTrapperWork = "working", SCVehicleUnload = "working",
    SCWorkTransport = "working",
}

function View.activityId(activity)
    return publicActivities[activity] or "other"
end

local function publicActivity(row)
    if row.expeditionAway == true then return "away" end
    local activity = publicActivities[row.activity]
    if activity then return activity end
    local action = row.actionSummary
    return action and action.active == true and publicActionOwners[action.owner] or "other"
end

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

-- Health bands are shared by the private view and the public contract.
local function healthBand(health)
    if type(health) ~= "number" or health ~= health or health == math.huge or health == -math.huge then
        return nil
    end
    if health >= 90 then return "fine" end
    if health >= 60 then return "hurt" end
    if health >= 30 then return "badly_hurt" end
    return "critical"
end

-- health.changed: a companion or an add-on's own person moved to another health
-- band and stayed there for two looks, so a value on the edge tells nothing.
-- The first look at somebody is silent. Somebody away keeps the band last seen.
local HEALTH_LOOK_MS = 1000
local healthSeen, healthLookedAt

function View.pulseHealth(current)
    local lifecycle, registry, strangers = SC.Lifecycle, SC.Registry, SC.PeopleStrangers
    if not lifecycle.has("health.changed") then
        healthSeen, healthLookedAt = nil, nil
        return
    end
    if healthLookedAt and current >= healthLookedAt and current - healthLookedAt < HEALTH_LOOK_MS then return end
    healthLookedAt = current
    local before, now = healthSeen or {}, {}
    healthSeen = now
    for _, record in ipairs(registry.snapshot()) do
        local row = before[record.id]
        if record.recruited == true or strangers and strangers.source(record) then
            local actor = record.actor
            local damage = actor and not SC.GameplayUtil.isDead(actor) and SC.Call.value(actor, "getBodyDamage")
            local band = damage and healthBand(SC.Call.value(damage, "getHealth"))
            if band and not row then
                row = { told = band }
            elseif band and band == row.told then
                row.next = nil
            elseif band and band ~= row.next then
                row.next = band
            elseif band then
                lifecycle.publishHealth(record.id, band, row.told)
                row.told, row.next = band, nil
            end
            now[record.id] = row
        end
    end
end

local function coordinate(actor, method)
    local ok, value = SC.Call.method(actor, method)
    if ok and type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge then return value end
    return nil
end

function View.listIds()
    local ids = {}
    local registry = SC.Registry
    if registry and type(registry.snapshot) == "function" then
        for _, record in ipairs(registry.snapshot()) do
            if record.recruited == true and not (SC.PeopleEscort and SC.PeopleEscort.isEscorted(record)) then
                ids[#ids + 1] = record.id
            end
        end
    end
    return ids
end

local function statBand(value)
    if not SC.StableValue.isFinite(value) or value < 0 or value > 1 then return nil end
    if value >= 0.75 then return "severe" end
    if value >= 0.50 then return "high" end
    if value >= 0.25 then return "some" end
    return "fine"
end

local function readNeeds(actor)
    local needs = SC.Vitals.readNeeds(actor)
    for name, amount in pairs(needs) do needs[name] = statBand(amount) end
    return needs
end

local function readSkills(actor)
    local skills = {}
    local bridge = rawget(_G, "SCBridge")
    if bridge then
        -- Native PerkInfo fields aren't exposed to Lua in Build 42.23.
        local ok, filled = SC.Call.static(bridge, "readCompanionSkillLevels", actor, skills)
        if ok and filled == true then return skills end
        skills = {}
    end

    local perks = SC.Call.value(actor, "getPerkList")
    local list = SC.NativeList
    if not perks or not list then return skills end
    for index = 0, list.size(perks) - 1 do
        local info = list.get(perks, index)
        local level = SC.Call.value(info, "getLevel")
        if type(level) == "number" and level > 0 and level <= 10 and math.floor(level) == level then
            local id = SC.Call.value(info.perk, "getId")
            if type(id) == "string" and id ~= "" then skills[id] = level end
        end
    end
    return skills
end

local function readPersonality(live, saved, folk)
    local voice = folk and type(saved.folkFacts) == "table" and saved.folkFacts.voice
    if not SC.FolkDefinition or not SC.FolkDefinition.isPersonality(voice) then
        local definition = folk and SC.Oddballs and SC.Oddballs.definition(folk)
        voice = definition and definition.recruitedVoice
    end
    if SC.FolkDefinition and SC.FolkDefinition.isPersonality(voice) then return voice end
    local trait = live and live.personalityProfile or saved.personality
    if SC.Personality then return SC.Personality.voice(trait) end
    return "practical"
end

local emptyState = {}
local function readRelationship(live, saved)
    local state = live or saved.personality
    if type(state) ~= "table" or not SC.Relationship then return nil end
    local trust, bond = tonumber(state.trust) or 0, tonumber(state.bond) or 0
    local values = { trust = math.max(0, math.min(100, trust)), bond = math.max(0, math.min(100, bond)) }
    values.score, values.tier = SC.Relationship.score(values), SC.Relationship.tier(values)
    return values
end

local function addDetails(snapshot, record, actor, source, folk)
    local saved = record.state or emptyState
    local live = actor and SC.Commands and SC.Commands.peekExisting and SC.Commands.peekExisting(actor)
    if record.recruited == true then snapshot.relationship = readRelationship(live, saved) end
    snapshot.source = source or record.source or "builtin"
    snapshot.key = record.key
    snapshot.personality = readPersonality(live, saved, folk)
    if record.recruited and SC.BaseLife and SC.BaseLife.readRole then
        snapshot.role = SC.BaseLife.readRole(record.id)
    end
    if actor then
        snapshot.skills = readSkills(actor)
        snapshot.needs = readNeeds(actor)
        if SC.Relationship then snapshot.mood = SC.Relationship.mood(live or saved.personality) end
    end
end

function View.snapshot(id, player, public, includePeople, details)
    local registry, ui = SC.Registry, SC.UI
    if type(id) ~= "string" or not registry or not ui
        or type(registry.byId) ~= "function" or type(ui.describeSnapshotEntry) ~= "function" then
        return nil
    end
    local record = registry.byId(id)
    if not record then return nil end
    -- Someone on an add-on's escort is still a person to add-ons.
    local escorted = SC.PeopleEscort and SC.PeopleEscort.isEscorted(record) or false
    local recruited = record.recruited == true and not (public and escorted)
    local strangers = SC.PeopleStrangers
    if public and not recruited and (not includePeople or not strangers
        or not (escorted or strangers.is(record) or strangers.isFolk(record))) then return nil end
    local row, showNicknames = ui.describeSnapshotEntry(record.actor or record, player, public)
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
        order = public and (publicOrders[row.order] or "other") or stableId(orders, "order", row.order),
        activity = public and publicActivity(row) or stableId(activities, "activity", row.activity),
        onTrip = row.expeditionMember == true,
    }
    if actor ~= nil then
        snapshot.inVehicle = vehicle == "in_vehicle" or vehicle == "waiting_safe_exit"
        snapshot.health = healthBand(row.health)
        snapshot.x = coordinate(actor, "getX")
        snapshot.y = coordinate(actor, "getY")
        snapshot.z = coordinate(actor, "getZ")
    end
    if details then
        if SC.OrderRegistry and SC.OrderRegistry.isAddonOrderRegistered
            and SC.OrderRegistry.isAddonOrderRegistered(row.order) then snapshot.order = row.order end
        local source, folk
        if strangers and strangers.source then source, folk = strangers.source(record) end
        addDetails(snapshot, record, actor, source, folk)
    end
    if includePeople then
        snapshot.recruited = recruited
        if not recruited then snapshot.order, snapshot.activity, snapshot.role = nil, nil, nil end
    end
    return snapshot
end
