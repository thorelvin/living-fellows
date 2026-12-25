-- SPDX-License-Identifier: MIT
-- API 1.4 add-on households (lf.groups.define, kind = "household"). A bound
-- group is a template for one of LF's own barricaded households: the
-- add-on's people replace LF's generated ones, and everything else (jobs,
-- barricades, requests, trade, recruitment, refugees) is LF's household.
--
-- Each group appears once per world. A random one waits for LF's daily
-- household roll and is made first when the roll succeeds; a placed one
-- (where.at) appears at its home the first time the player comes near
-- (SCPlacedSites). Both stay away while households are turned off, before
-- firstDay and after lastDay.
--
-- The once-per-world ledger is this module's save section (addonGroups):
-- created[id] = { group = LF's group ID, day = world day }. Everything else
-- is read from LF's group record.
local SC = LivingFellows
local Groups = {}
SC.AddonGroups = Groups

local VERSION, LEDGER_LIMIT = 1, 256
local templates, byId = {}, {}
local placedList
local state = { version = VERSION, created = {} }
local ownerPresent
-- Missing add-ons: when the household was last seen (weak keys).
local unseenSince = setmetatable({}, { __mode = "k" })
local labelsShown = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function report(id, message, detail)
    local diagnostics = SC.Diagnostics
    if diagnostics and type(diagnostics.report) == "function" then
        diagnostics.report("factions", id, message, tostring(detail))
    end
end

local function worldDay()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local okay, hours = SC.Call.method(time, "getWorldAgeHours")
    if okay and SC.StableValue.isFinite(hours) and hours >= 0 then return math.floor(hours / 24) end
    return 0
end

local function displayText(value, maximumBytes)
    if type(value) == "string" then return value end
    return SC.AddonText and SC.AddonText.resolve(value, maximumBytes) or nil
end

-- A placed home must be a square the game's map has (checked once the world
-- is loaded; before that nothing can tell), as for placed Folk.
local function homeOnMap(home)
    local utility = U()
    local world = type(getWorld) == "function" and getWorld() or nil
    local grid, gridKnown = utility.call(world, "getMetaGrid")
    if not gridKnown or grid == nil then return true end
    local valid, known = utility.call(grid, "isValidSquare", home.x, home.y)
    return not known or valid ~= false
end

-- The seal-time check: everything lf.people.spawn checks against the game's
-- loaded data, member by member. spawnRule(path): the API's rule text for a
-- spawn field.
function Groups.binder(spawnRule)
    local function memberRule(path)
        return type(spawnRule) == "function" and spawnRule(path) or "is not supported"
    end
    return function(record, entry)
        if byId[entry.id] then return false, "group_name_taken", "name", "is already defined" end
        local home = entry.placed
        if home and not homeOnMap(home) then
            return false, "group_definition_invalid", "where.at", "must be inside the map"
        end
        local setups = {}
        for index, member in ipairs(entry.members) do
            local setup, _, path = SC.PeopleSetup.validate(member)
            if not setup then
                path = path or "identity"
                return false, "group_definition_invalid", "members[" .. index .. "]." .. path, memberRule(path)
            end
            setups[index] = setup
        end
        local template = {
            id = entry.id, owner = record.id, label = entry.label, setups = setups,
            placed = home, firstDay = entry.firstDay, lastDay = entry.lastDay,
        }
        templates[#templates + 1] = template
        byId[template.id] = template
        placedList = nil
        return true
    end
end

function Groups.bindOwnerCheck(check) ownerPresent = check end

function Groups.template(id)
    return byId[id]
end

-- Whether the household may appear now. day: the world day.
function Groups.ready(template, day)
    if type(template) ~= "table" or byId[template.id] ~= template then return false, "group_unknown" end
    if state.created[template.id] then return false, "group_already_created" end
    if U().config("factionEnabled") ~= true then return false, "households_disabled" end
    if ownerPresent and ownerPresent(template.owner) == false then return false, "addon_disabled" end
    day = day or worldDay()
    if template.firstDay and day < template.firstDay then return false, "first_day_not_reached" end
    if template.lastDay and day > template.lastDay then return false, "last_day_passed" end
    return true
end

-- The random household LF's daily roll makes first: the first ready one in
-- the order the add-ons defined them.
function Groups.nextRandom(day)
    for _, template in ipairs(templates) do
        if not template.placed and Groups.ready(template, day) then return template end
    end
end

function Groups.placedTemplates()
    if placedList then return placedList end
    local list = {}
    for _, template in ipairs(templates) do
        if template.placed then list[#list + 1] = template end
    end
    placedList = list
    return list
end

-- Not made yet and still able to appear: its home stays reserved from LF's
-- own groups and Folk.
function Groups.placedWaiting(template)
    if state.created[template.id] then return false end
    return not (template.lastDay and worldDay() > template.lastDay)
end

-- A member's setup for their first creation (SCFactions profileFor).
function Groups.memberSetup(group, member)
    local addon = type(group) == "table" and group.addon
    local template = type(addon) == "table" and byId[addon.id]
    local index = type(member) == "table" and tonumber(member.addonIndex)
    return template and index and template.setups[index] or nil
end

-- SCFactions createGroup, once the group is in LF's records.
function Groups.noteCreated(template, group)
    local count = 0
    for _ in pairs(state.created) do count = count + 1 end
    if count >= LEDGER_LIMIT and not state.created[template.id] then return false end
    state.created[template.id] = { group = group.id, day = worldDay() }
    return true
end

local function savedGroup(id)
    local entry = state.created[id]
    local group = entry and SC.Factions and SC.Factions.group(entry.group) or nil
    if group and (type(group.addon) ~= "table" or group.addon.id ~= id) then group = nil end
    return entry, group
end

local function joinedActor(group, member)
    for _, event in ipairs(group.history or {}) do
        if type(event) == "table" and event.kind == "member_joined_player" and event.member == member.key then
            return type(event.actorId) == "string" and event.actorId or nil
        end
    end
end

local function memberStatus(group, member)
    if type(member) ~= "table" then return { state = "left" } end
    if member.alive == false then return { state = "dead" } end
    if member.departed == true then
        local companion = joinedActor(group, member)
        if companion then return { state = "recruited", companion = companion } end
        return { state = "left" }
    end
    if type(member.actorId) ~= "string" then return { state = "waiting" } end
    return { state = "active", person = member.actorId }
end

local STANDINGS = { Wary = "wary", Tolerated = "tolerated", Trusted = "trusted", Hostile = "hostile" }
local ENDED = { destroyed = true, dispersed = true, departed = true }

-- lf.groups.get: a fresh table every read, nothing scanned.
function Groups.status(id)
    local template = byId[id]
    if not template then return nil end
    local entry, group = savedGroup(id)
    local status = { group = id, kind = "household", discovered = false, standing = "wary", members = {} }
    local home = template.placed
    if not entry then
        status.state = (template.lastDay and worldDay() > template.lastDay) and "retired" or "waiting"
        for index = 1, #template.setups do status.members[index] = { state = "waiting" } end
        if home then status.home = { x = home.x, y = home.y, z = home.z } end
        return status
    end
    if not group then
        -- LF reclaims only ended households' records.
        status.state = "dispersed"
        for index = 1, #template.setups do status.members[index] = { state = "left" } end
        return status
    end
    status.discovered = group.discovered == true
    status.standing = STANDINGS[group.standing] or "wary"
    local present, dead = 0, 0
    for index = 1, #template.setups do
        local member = memberStatus(group, group.members and group.members[index])
        status.members[index] = member
        if member.state == "active" or member.state == "waiting" then present = present + 1 end
        if member.state == "dead" then dead = dead + 1 end
    end
    if present > 0 and not ENDED[group.lifecycle] then
        status.state = "active"
    elseif dead == #template.setups then
        status.state = "destroyed"
    else
        status.state = "dispersed"
    end
    local anchor = type(group.house) == "table" and group.house.anchor
    if type(anchor) == "table" then status.home = { x = anchor.x, y = anchor.y, z = anchor.z } end
    return status
end

-- A placed household holds its house (and its home protection) while it
-- lives on with someone unrecruited at home. nil: not an add-on group.
function Groups.holding(id)
    if type(id) ~= "string" or not state.created[id] then return nil end
    local _, group = savedGroup(id)
    if not group or ENDED[group.lifecycle] then return false end
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.departed ~= true then return true end
    end
    return false
end

-- A household whose add-on is gone this session.
function Groups.isMissing(group)
    local addon = type(group) == "table" and group.addon or nil
    return type(addon) == "table" and SC.StableValue.isAddonKind(addon.id) and byId[addon.id] == nil
end

local function seenBy(group, player)
    for _, member in ipairs(group.members or {}) do
        local record = member.actorId and SC.Registry.byId(member.actorId)
        if record and record.actor and U().canSee(player, record.actor) == true then return true end
    end
    return false
end

-- SCFactions' group pulse. A missing add-on's household leaves once nobody
-- has seen its people for a while (unrecruited people only; anyone on a
-- trial with the player holds it back). A translated label follows the
-- player's language once a session.
function Groups.pulseGroup(group, player, current)
    if Groups.isMissing(group) then
        if ENDED[group.lifecycle] or player == nil then return false, "household_inactive" end
        local since, ready = U().unseenDepartureDelay(seenBy(group, player), unseenSince[group],
            tonumber(current) or U().nowMs())
        unseenSince[group] = since
        if not ready then return false, "household_waiting_unseen" end
        local retired, reason = SC.Factions.retireMissingHousehold(group, player)
        if retired == true then
            unseenSince[group] = nil
            report(group.id, "missing add-on household left", "addon_missing")
        end
        return retired, reason
    end
    local addon = group.addon
    local template = type(addon) == "table" and byId[addon.id]
    if template and type(template.label) == "table" and not labelsShown[group] then
        labelsShown[group] = true
        local text = displayText(template.label, 48)
        if text then group.name = text end
    end
    return true
end

-- Save ---------------------------------------------------------------------

function Groups.export()
    local created, count = {}, 0
    for id, entry in pairs(state.created) do
        created[id] = { group = entry.group, day = entry.day }
        count = count + 1
    end
    if count == 0 then return nil end
    return { version = VERSION, created = created }
end

local function validEntry(id, entry)
    return SC.StableValue.isAddonKind(id) and type(entry) == "table" and getmetatable(entry) == nil
        and type(entry.group) == "string" and #entry.group <= 128
        and SC.StableValue.isFinite(entry.day) and entry.day >= 0 and entry.day == math.floor(entry.day)
end

function Groups.restore(document)
    if document == nil then
        state = { version = VERSION, created = {} }
        return true
    end
    if type(document) ~= "table" or document.version ~= VERSION or type(document.created) ~= "table" then
        return false, "invalid_addon_group_state"
    end
    local created, count = {}, 0
    for id, entry in pairs(document.created) do
        count = count + 1
        if count > LEDGER_LIMIT or not validEntry(id, entry) then
            return false, "invalid_addon_group_record"
        end
        created[id] = { group = entry.group, day = entry.day }
    end
    state = { version = VERSION, created = created }
    unseenSince = setmetatable({}, { __mode = "k" })
    labelsShown = setmetatable({}, { __mode = "k" })
    return true
end

SC.SaveSections.publish("AddonGroups", Groups)

return Groups
