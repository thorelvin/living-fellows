-- SPDX-License-Identifier: MIT
-- Add-on groups (lf.groups.define). A bound group is a template for
-- one of LF's own groups: kind = "household" a barricaded household (jobs,
-- barricades, requests, trade, recruitment, refugees), kind = "bandits"
-- (0.27.470) a bandit camp (patrols, challenge and toll, stash, night raids,
-- extortion, surrender and prisoners). The add-on's people replace LF's
-- generated ones; everything else is LF's.
--
-- Each group appears once per world. A random one waits for LF's daily roll
-- for its kind and is made first when the roll succeeds; a placed one
-- (where.at) appears at its home the first time the player comes near
-- (SCPlacedSites), outside LF's limits for its kind. Both stay away while
-- their kind is turned off, before firstDay and after lastDay.
--
-- A camp's arms come from its people's gear (user, 2026-12-25): a firearm
-- in any kit or weapon makes an armed camp, gear without one a melee camp;
-- with no gear anywhere LF's day rule decides, as for its own camps.
--
-- The once-per-world ledger is this module's save section (addonGroups):
-- created[id] = { group = LF's group ID, day = world day, cause = why it
-- turned hostile, told = the standing its add-on last heard ("new" before the
-- first event), met and gone = those events were told, rang = their alarm has
-- gone off }. Everything else is
-- read from LF's group record. Rows stay flat: an older LF can load them.
local SC = LivingFellows
local Groups = {}
SC.AddonGroups = Groups

local VERSION, LEDGER_LIMIT = 1, 256
local templates, byId = {}, {}
local placedList
local state = { version = VERSION, created = {} }
local ownerPresent
local manualStorage, manualReady
local manualHomes = {}
Groups.manualLimits = { depth = 3, entries = 2048, stringBytes = 128, arrayLength = LEDGER_LIMIT, rowEntries = 5 }
-- Missing add-ons: when the household was last seen (weak keys).
local unseenSince = setmetatable({}, { __mode = "k" })
local labelsShown = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local KINDS = {
    household = { archetype = "barricaded_household", config = "factionEnabled", off = "households_disabled",
        firstRoll = "factionFirstEligibleDay",
        standing = "wary" },
    bandits = { archetype = "bandit_camp", config = "banditFactionEnabled", off = "bandits_disabled",
        firstRoll = "banditFactionFirstEligibleDay",
        standing = "hostile" },
}

local function report(id, message, detail)
    local diagnostics = SC.Diagnostics
    if diagnostics and type(diagnostics.report) == "function" then
        diagnostics.report("factions", id, message, tostring(detail))
    end
end

local function observedDay()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local okay, hours = SC.Call.method(time, "getWorldAgeHours")
    if okay and SC.StableValue.isFinite(hours) and hours >= 0 then return math.floor(hours / 24) end
end

local function worldDay() return observedDay() or 0 end
Groups.observedDay = observedDay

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

-- A firearm's kind for LF's camp stash: shotgun for a gun that takes
-- shotgun shells, otherwise pistol (LF's two kinds); nil for anything else.
local function firearmKind(itemType)
    if string.find(itemType, ":", 1, true) then return nil end
    local manager = type(getScriptManager) == "function" and getScriptManager() or nil
    local okay, script = SC.Call.method(manager, "FindItem", itemType)
    if not okay or script == nil or select(2, SC.Call.method(script, "isRanged")) ~= true then return nil end
    local _, ammo = SC.Call.method(script, "getAmmoType")
    local _, key = SC.Call.method(ammo, "getItemKey")
    return tostring(key) == "Base.ShotgunShells" and "shotgun" or "pistol"
end

Groups.firearmKind = firearmKind

-- A camp's arms from its people's checked setups, or nil (no one brings
-- gear: LF's day rule).
function Groups.arms(setups)
    local geared, gun
    for _, setup in ipairs(setups) do
        if setup.kit or setup.weapon then geared = true end
        for _, itemType in ipairs(setup.kit or {}) do gun = gun or firearmKind(itemType) end
        if setup.weapon then gun = gun or firearmKind(setup.weapon.type) end
    end
    if not geared then return nil end
    if gun then return { tier = "armed", firearmKind = gun } end
    return { tier = "melee" }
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
        local setups, conversations = {}, {}
        for index, member in ipairs(entry.members) do
            if member.dialogue then
                if not SC.AddonDialogue or not SC.AddonDialogue.has(record.id, member.dialogue) then
                    return false, "dialogue_not_found", "members[" .. index .. "].dialogue",
                        "must name a bound conversation of this add-on"
                end
                conversations[index] = member.dialogue
            end
            local setup, _, path = SC.PeopleSetup.validate(member, record.id)
            if not setup then
                path = path or "identity"
                return false, "group_definition_invalid", "members[" .. index .. "]." .. path, memberRule(path)
            end
            setups[index] = setup
        end
        local kind = KINDS[entry.kind] and entry.kind or "household"
        local template = {
            id = entry.id, owner = record.id, kind = kind, archetype = KINDS[kind].archetype,
            label = entry.label, setups = setups, placed = home, conversations = conversations,
            manual = entry.manual, protect = entry.protect, clear = entry.clear,
            firstDay = entry.firstDay, lastDay = entry.lastDay, visitors = entry.visitors, alarm = entry.alarm,
            arms = kind == "bandits" and Groups.arms(setups) or nil,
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

-- The template when nothing but its days can hold the group back.
function Groups.startable(id)
    local template = byId[id]
    if not template then return nil, "group_unknown" end
    if state.created[id] then return nil, "group_already_created" end
    local kind = KINDS[template.kind]
    if U().config(kind.config) ~= true then return nil, kind.off end
    if ownerPresent and ownerPresent(template.owner) == false then return nil, "addon_disabled" end
    return template
end

-- Whether the group may appear now. day: the world day.
function Groups.ready(template, day)
    if type(template) ~= "table" or byId[template.id] ~= template then return false, "group_unknown" end
    local startable, reason = Groups.startable(template.id)
    if not startable then return false, reason end
    day = day or worldDay()
    if template.firstDay and day < template.firstDay then return false, "first_day_not_reached" end
    if template.lastDay and day > template.lastDay then return false, "last_day_passed" end
    return true
end

-- The random group of a kind ("household" or "bandits") LF's daily roll
-- makes first: the first ready one in the order the add-ons defined them.
function Groups.nextRandom(day, kind)
    kind = kind or "household"
    for _, template in ipairs(templates) do
        if template.kind == kind and not template.placed and not template.manual and Groups.ready(template, day) then return template end
    end
end

function Groups.placedTemplates(readOnly)
    if placedList then return placedList end
    local list = {}
    for _, template in ipairs(templates) do
        if template.placed then list[#list + 1] = template end
    end
    if not readOnly then placedList = list end
    return list
end

-- Not made yet and still able to appear: its home stays reserved from LF's
-- own groups and Folk.
function Groups.placedWaiting(template)
    if state.created[template.id] then return false end
    return not (template.lastDay and worldDay() > template.lastDay)
end

local function manualHome(template, house)
    local anchor = house and SC.PlaceBuildings.home(house)
    if not anchor then return end
    anchor.radius = SC.GroupDefinition.defaultRadius(template.kind)
    anchor.protect, anchor.clear, anchor.place = template.protect, template.clear, house.id
    return anchor
end

-- Supplying a building previews the same home as groups.place, even when
-- the draft contains where.at. Nothing is assigned to a template or ledger.
function Groups.checkSite(draft, place)
    local buildings, sites = SC.PlaceBuildings, SC.PlacedSites
    if not buildings or not sites or not SC.Factions or not SC.Factions.placedHouseholdAt then
        return nil, "api_unavailable"
    end
    local manual = place ~= nil
    if manual and not buildings.bounds(place) then return nil, "place_invalid", "place" end
    local player = buildings.player()
    if not player or not U().cell() then return nil, "api_unavailable" end
    local home, house = draft.placed
    if manual then
        local reason
        house, reason = buildings.resolve(place, true, true)
        if not house then
            if reason then return nil, reason end
            return nil, "place_not_found", "place"
        end
        home = manualHome(draft, house)
        if not home then return nil, "place_invalid", "place" end
    end
    return sites.checkGroupSite(home, draft.owner, #draft.members, player, house)
end

function Groups.bindManualHost(field) manualStorage = field end

function Groups.startManual()
    if not manualStorage or manualReady then return end
    local rows, reason = manualStorage.read()
    if reason then return end
    for index, row in ipairs(rows or {}) do
        if type(row) == "table" and row.version == VERSION and SC.StableValue.isAddonKind(row.id)
            and SC.PlaceBuildings.bounds(row.place) and not manualHomes[row.id] then
            manualHomes[row.id] = row
            local template = byId[row.id]
            if template and template.manual then
                template.placed = manualHome(template, SC.PlaceBuildings.resolve(row.place))
            end
        else
            print("[LivingFellows] manual groups: skipped damaged entry " .. index)
        end
    end
    placedList, manualReady = nil, true
end

function Groups.resetManual()
    for id in pairs(manualHomes) do
        local template = byId[id]
        if template and template.manual then template.placed = nil end
    end
    placedList, manualHomes, manualReady = nil, {}, false
end

function Groups.manualReserves(bounds, owner)
    if not manualReady or type(bounds) ~= "table" then return false end
    local id = table.concat({ bounds.x1, bounds.y1, bounds.x2, bounds.y2 }, ":")
    for group, row in pairs(manualHomes) do
        if row.place == id and not state.created[group] and group:match("^([^:]+):") ~= owner then
            local template = byId[group]
            if not template or Groups.placedWaiting(template) then return true end
        end
    end
    return false
end

function Groups.place(owner, name, place)
    local template = SC.StableValue.isAddonName(name) and byId[owner .. ":" .. name]
    if not template then return false, "group_not_found" end
    if state.created[template.id] then return false, "group_already_created" end
    if not template.manual then return false, "place_invalid" end
    if not manualReady then return false, "api_unavailable" end
    local buildings, placed = SC.PlaceBuildings, SC.PlacedSites
    local prior = manualHomes[template.id]
    if prior then
        if prior.place == place then return true end
        local previous = buildings.resolve(prior.place, true)
        if previous and not buildings.blocked(previous, owner)
            and not (placed and placed.waitingReason(template.id, template) == "home_burned")
            and not buildings.hasBurnedSquare(previous) then return false, "place_taken" end
    end
    local house = buildings.resolve(place)
    if not house then return false, "place_invalid" end
    if buildings.blocked(house, owner) then return false, "place_taken" end
    local row = { version = VERSION, id = template.id, place = place }
    local home = manualHome(template, house)
    if not home then return false, "place_invalid" end
    local rows = {}
    for id, other in pairs(manualHomes) do
        if id ~= template.id then rows[#rows + 1] = other end
    end
    if #rows >= LEDGER_LIMIT then return false, "group_limit_reached" end
    rows[#rows + 1] = row
    if not manualStorage.write(rows) then return false, "api_unavailable" end
    template.placed, manualHomes[template.id], placedList = home, row, nil
    if prior and placed then placed.resetGroupHome(template.id) end
    return true
end

-- A member's setup for their first creation (SCFactions profileFor).
function Groups.memberSetup(group, member)
    local addon = type(group) == "table" and group.addon
    local template = type(addon) == "table" and byId[addon.id]
    local index = type(member) == "table" and tonumber(member.addonIndex)
    return template and index and template.setups[index] or nil
end

function Groups.canRecord(id)
    if state.created[id] then return true end
    local count = 0
    for _ in pairs(state.created) do count = count + 1 end
    return count < LEDGER_LIMIT
end

-- SCFactions createGroup, once the group is in LF's records.
function Groups.noteCreated(template, group)
    if not Groups.canRecord(template.id) then return false end
    state.created[template.id] = { group = group.id, day = worldDay(), told = "new" }
    -- The game's own alarm goes off for anybody indoors, its residents too.
    if template.alarm ~= nil and group.house and group.house.anchor then SC.Factions.quietHome(group.house.anchor) end
    return true
end

local function savedGroup(id)
    local entry = state.created[id]
    local group = entry and SC.Factions and SC.Factions.group(entry.group) or nil
    if group and (type(group.addon) ~= "table" or group.addon.id ~= id) then group = nil end
    return entry, group
end

-- How this household treats a player who comes near, from the definition as it
-- is now. LF's own households, and those of a missing add-on, warn.
function Groups.visitors(group)
    local addon = type(group) == "table" and group.addon
    local template = type(addon) == "table" and byId[addon.id]
    if not template or ownerPresent and not ownerPresent(template.owner) then return "warn" end
    return template.visitors or "warn"
end

-- Membership is a live fact. Check the faction index against both the
-- registered definition and the saved group before offering a talk or trade.
local function resident(id)
    if type(id) ~= "string" or not SC.Registry or not SC.Factions then return nil end
    local record = SC.Registry.byId(id)
    if not record or record.id ~= id or not record.actor or record.recruited
        or record.runtime and record.runtime.removalPending or not SC.Registry.isActive(record.actor, id)
        or U().isDead(record.actor) then return nil end
    local affiliation = SC.Factions.affiliation(record)
    local group, member = affiliation and affiliation.group, affiliation and affiliation.member
    local template = group and group.addon and byId[group.addon.id]
    if not template or template.kind ~= "household" or group.archetype ~= KINDS.household.archetype
        or group.lifecycle == "destroyed" or group.lifecycle == "dispersed" or group.lifecycle == "departed"
        or group.lifecycle == "hostile" or group.standing == "Hostile" or group.permanentHostility
        or ownerPresent and not ownerPresent(template.owner) then return nil end
    local _, saved = savedGroup(template.id)
    if saved ~= group or not SC.Factions.memberIsPresent(member) or member.actorId ~= id
        or member.hibernated then return nil end
    local index = member.addonIndex
    if not index or group.members[index] ~= member or not template.setups[index] then return nil end
    return group, record, index, template
end

function Groups.resident(owner, id)
    local group, record, index, template = resident(id)
    if template and template.owner == owner then return group, record, index end
end

function Groups.residentDialogue(id)
    local _, record, index, template = resident(id)
    local name = template and template.conversations[index]
    if name then return template.owner, name, record end
end

-- The person a member's history entry of this kind names, if any.
local function historyActor(group, member, kind)
    for _, event in ipairs(group.history or {}) do
        if type(event) == "table" and event.kind == kind and event.member == member.key then
            return type(event.actorId) == "string" and event.actorId or nil
        end
    end
end

-- A captured camp member (user, 2026-12-25): prisoner while held, recruited
-- once they join (for good, as a household's joiner), left once they walk
-- off.
local function departedStatus(group, member)
    local companion = historyActor(group, member, "member_joined_player")
        or historyActor(group, member, "prisoner_joined")
    if companion then return { state = "recruited", companion = companion } end
    local prisoner = historyActor(group, member, "bandit_captured")
    local record = prisoner and SC.Registry and SC.Registry.byId(prisoner)
    if record and record.recruited == true then return { state = "recruited", companion = prisoner } end
    if record and SC.BanditCaptivity and SC.BanditCaptivity.isPrisoner(record.formerBandit) then
        return { state = "prisoner", person = prisoner }
    end
    return { state = "left" }
end

local function memberStatus(group, member)
    if type(member) ~= "table" then return { state = "left" } end
    if member.alive == false then return { state = "dead" } end
    if member.departed == true then return departedStatus(group, member) end
    if type(member.actorId) ~= "string" then return { state = "waiting" } end
    return { state = "active", person = member.actorId }
end

local STANDINGS = { Wary = "wary", Tolerated = "tolerated", Trusted = "trusted", Hostile = "hostile" }
-- Counted as present: still with the group.
local PRESENT = { active = true, waiting = true }
local ENDED = { destroyed = true, dispersed = true, departed = true }
-- What an offense is called for an author. Anything else reads "other".
local CAUSES = { aim = "weapon", trespass = "trespass", theft = "theft", damage = "violence",
    barricade = "violence", murder = "murder", story = "story" }
local CAUSE_WORDS = { other = true }
for _, word in pairs(CAUSES) do CAUSE_WORDS[word] = true end

-- A letter or event can invite a visitor even when nobody is loaded.
-- Resolve the local name against the creation ledger, never a nearby actor.
function Groups.invite(owner, name, hours)
    local template = SC.StableValue.isAddonName(name) and byId[owner .. ":" .. name]
    if not template or template.owner ~= owner then return false, "group_not_found" end
    if ownerPresent and not ownerPresent(owner) then return false, "api_unavailable" end
    local limit = U().config("factionGuestAccessHours")
    if not SC.StableValue.isFinite(limit) then return false, "api_unavailable" end
    if not SC.StableValue.isFinite(hours) or hours < 1 / 60 or hours > limit then
        return false, "invite_hours_invalid"
    end
    local _, group = savedGroup(template.id)
    if template.kind ~= "household" or not group or group.archetype ~= KINDS.household.archetype
        or ENDED[group.lifecycle] or group.lifecycle == "hostile"
        or group.standing == "Hostile" or group.permanentHostility then
        return false, "household_invite_unavailable"
    end
    if not SC.FactionContracts then return false, "api_unavailable" end
    return SC.FactionContracts.inviteGuest(group, hours)
end

-- A story changes how its own household feels about the player. The residents
-- can be off screen. A murder is forgiven only when the add-on says so.
local WORD_STANDINGS = {}
for standing, word in pairs(STANDINGS) do WORD_STANDINGS[word] = standing end

function Groups.setStanding(owner, name, standing, options)
    local template = SC.StableValue.isAddonName(name) and byId[owner .. ":" .. name]
    if not template or template.owner ~= owner then return false, "group_not_found" end
    if ownerPresent and not ownerPresent(owner) then return false, "api_unavailable" end
    local wanted = type(standing) == "string" and WORD_STANDINGS[standing]
    local forgive = options ~= nil and type(options) == "table" and options.forgiveMurder
    if not wanted or options ~= nil and (type(options) ~= "table" or getmetatable(options) ~= nil)
        or forgive and forgive ~= true then return false, "standing_invalid" end
    for key in pairs(options or {}) do
        if key ~= "forgiveMurder" then return false, "standing_invalid" end
    end
    local _, group = savedGroup(template.id)
    if template.kind ~= "household" or not group or group.archetype ~= KINDS.household.archetype
        or Groups.status(template.id).state ~= "active" then
        return false, "household_standing_unavailable"
    end
    if wanted == "Hostile" and group.standing == "Hostile" then return true end
    if wanted ~= "Hostile" and group.permanentHostility and forgive ~= true then
        return false, "murder_not_forgiven"
    end
    return (SC.Factions.settleStanding(group, wanted))
end

-- Only a scheduler decision for this exact template can supply site facts.
-- Never start a survey, resume its cursor or write history while reading.
local function waiting(status, template, day)
    if not day then return end
    local kind = KINDS[template.kind]
    local ready, reason = Groups.ready(template, day)
    if not ready and reason ~= "first_day_not_reached" then
        if reason == kind.off then status.waitingReason = reason end
        return
    end
    -- Only groups in the daily pool wait for LF's first roll of this kind.
    local first = template.firstDay or 0
    if not template.placed and not template.manual then
        local eligibility = U().config(kind.firstRoll)
        if not SC.StableValue.isFinite(eligibility) then return end
        first = math.max(first, eligibility)
    end
    if day < first then
        if not template.lastDay or first <= template.lastDay then
            status.waitingReason, status.firstDay = "first_day_not_reached", first
        end
    elseif template.placed and SC.PlacedSites then
        status.waitingReason, status.availableSquares = SC.PlacedSites.waitingReason(template.id, template, day)
        if status.waitingReason then status.requiredSquares = #template.setups end
    end
end

-- lf.groups.get: a fresh table every read, nothing scanned.
function Groups.status(id)
    local template = byId[id]
    if not template then return nil end
    local entry, group = savedGroup(id)
    local status = { group = id, kind = template.kind, discovered = false,
        standing = KINDS[template.kind].standing, members = {} }
    local home = template.placed
    if not entry then
        local day = observedDay()
        status.state = (template.lastDay and day and day > template.lastDay) and "retired" or "waiting"
        for index = 1, #template.setups do status.members[index] = { state = "waiting" } end
        if home then status.home = { x = home.x, y = home.y, z = home.z } end
        if status.state == "waiting" then waiting(status, template, day) end
        return status
    end
    if not group then
        -- LF reclaims only ended groups' records.
        status.state = "dispersed"
        for index = 1, #template.setups do status.members[index] = { state = "left" } end
        return status
    end
    status.discovered = group.discovered == true
    status.standing = STANDINGS[group.standing] or status.standing
    if status.standing == "hostile" then status.hostileCause = entry.cause end
    local present, dead = 0, 0
    for index = 1, #template.setups do
        local member = memberStatus(group, group.members and group.members[index])
        status.members[index] = member
        if PRESENT[member.state] then present = present + 1 end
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

-- SCFactions, after each change of a group's standing. The cause is kept even
-- while the add-on is away. A murder outweighs what made them hostile before.
function Groups.noteStanding(group, before, reason)
    local entry = type(group.addon) == "table" and state.created[group.addon.id]
    if not entry or entry.group ~= group.id then return end
    if group.standing ~= "Hostile" then
        entry.cause = nil
    elseif before ~= "Hostile" or reason == "murder" then
        entry.cause = CAUSES[reason] or "other"
    end
end

-- A live burglar alarm (alarm = true). LF rings it itself, once, when the
-- player is indoors unasked and the house has power. Guests, a household that
-- minds no visitor and one that has come to like the player never ring it.
local function ringAlarm(template, entry)
    local group = SC.Factions.group(entry.group)
    local bounds = group and group.house and group.house.bounds
    local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
    if not player or type(bounds) ~= "table" or group.standing ~= "Wary" and group.standing ~= "Hostile" then return end
    local x, y, z = U().position(player)
    if not x or x < bounds.x1 or x > bounds.x2 or y < bounds.y1 or y > bounds.y2 or not z or z < 0 then return end
    local visitors = Groups.visitors(group)
    if group.standing ~= "Hostile" and (visitors == "welcome" or visitors == "ignore") then return end
    if SC.FactionContracts and SC.FactionContracts.hasAccess(group, player) == true then return end
    local square = U().gridSquare(math.floor(x), math.floor(y), math.floor(z))
    local room = square and U().call(square, "getRoom")
    if not room or U().call(square, "hasGridPower") ~= true and U().call(square, "haveElectricity") ~= true then return end
    local _, rang = U().call(room, "forceAlarm")
    if rang == true then entry.rang = true end
end

-- Tell each add-on what has happened to its own groups since it last heard:
-- group.appeared, group.met, group.changed and group.gone. What was told is
-- saved, so a load repeats nothing, and an add-on that was away hears the
-- result when it is back. A group from before these events starts from how it
-- is now, in silence.
function Groups.tell()
    for _, template in ipairs(templates) do
        local entry = state.created[template.id]
        if entry and (not ownerPresent or ownerPresent(template.owner)) then
            local status = Groups.status(template.id)
            local standing, ended = status.standing, status.state ~= "active"
            if template.alarm == true and not entry.rang and not ended then ringAlarm(template, entry) end
            if not entry.told then
                entry.told, entry.met, entry.gone = standing, status.discovered or nil, ended or nil
            elseif not entry.gone then
                local owner, name, kind = template.owner, template.id:sub(#template.owner + 2), template.kind
                if entry.told == "new" then
                    entry.told = standing
                    SC.Lifecycle.publishGroupAppeared(owner, name, kind, standing)
                end
                if status.discovered and not entry.met then
                    entry.met = true
                    SC.Lifecycle.publishGroupMet(owner, name, kind, standing)
                end
                -- A record LF has already cleared away no longer knows how they felt.
                if standing ~= entry.told and SC.Factions.group(entry.group) then
                    local previous = entry.told
                    entry.told = standing
                    SC.Lifecycle.publishGroupChanged(owner, name, kind, standing, previous, status.hostileCause)
                end
                if ended then
                    entry.gone = true
                    SC.Lifecycle.publishGroupGone(owner, name, kind, status.state)
                end
            end
        end
    end
end

-- The add-on debug menu's Remove and start over. Someone who joined the
-- player, is on trial with them or is their prisoner keeps the group as it is.
function Groups.debugStartOver(id, player)
    if not U().debugMode() then return false, "debug_mode_required" end
    if not byId[id] then return false, "group_unknown" end
    local entry, group = savedGroup(id)
    if not entry then return false, "not_appeared" end
    if group then
        for _, member in ipairs(group.members or {}) do
            local with = memberStatus(group, member).state
            if with == "recruited" or with == "prisoner" or member.away == "recruitment_trial" then
                return false, "joined_player"
            end
        end
        local removed, reason = SC.Factions.debugRemoveAddonGroup(group, player)
        if not removed then return false, reason end
    end
    state.created[id] = nil
    return true
end

-- A placed group holds its house (and its home protection) while it lives
-- on with someone unrecruited at home. nil: not an add-on group.
function Groups.holding(id)
    if type(id) ~= "string" or not state.created[id] then return nil end
    local _, group = savedGroup(id)
    if not group or ENDED[group.lifecycle] then return false end
    for _, member in ipairs(group.members or {}) do
        if member.alive ~= false and member.departed ~= true then return true end
    end
    return false
end

-- How far a placed group's people chase from home (where.radius, user,
-- 2026-12-25); nil for any other group (LF's own distance). Read from the
-- bound definition: nothing is saved, and a group whose add-on is gone is
-- leaving anyway.
function Groups.leash(group)
    local addon = type(group) == "table" and group.addon or nil
    local template = type(addon) == "table" and byId[addon.id] or nil
    return template and template.placed and template.placed.radius or nil
end

-- A placed add-on group never counts toward LF's limits for its own random
-- groups (user, 2026-12-25).
function Groups.isPlaced(group)
    return Groups.leash(group) ~= nil
end

-- A prisoner from an add-on camp who joins the player (SCPeopleStrangers'
-- recruitment note) is written to the camp's history, so the member reads
-- recruited for good. id: the new companion's ID.
function Groups.notePrisonerJoined(id)
    if type(id) ~= "string" then return false end
    for _, template in ipairs(templates) do
        local group = template.kind == "bandits" and select(2, savedGroup(template.id)) or nil
        if group then
            for _, member in ipairs(group.members or {}) do
                if historyActor(group, member, "bandit_captured") == id then
                    if historyActor(group, member, "prisoner_joined") then return false end
                    return SC.Factions.noteMemberEvent(group, member, "prisoner_joined", id)
                end
            end
        end
    end
    return false
end

-- A group whose add-on is gone this session.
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

-- SCFactions' group pulse. A missing add-on's group leaves once nobody has
-- seen its people for a while (unrecruited people only; anyone on a trial
-- with the player holds it back): a household ends, a camp disperses. A
-- translated label follows the player's language once a session.
function Groups.pulseGroup(group, player, current)
    if Groups.isMissing(group) then
        if ENDED[group.lifecycle] or player == nil then return false, "group_inactive" end
        local since, ready = U().unseenDepartureDelay(seenBy(group, player), unseenSince[group],
            tonumber(current) or U().nowMs())
        unseenSince[group] = since
        if not ready then return false, "group_waiting_unseen" end
        local retired, reason = SC.Factions.retireMissingGroup(group, player)
        if retired == true then
            unseenSince[group] = nil
            report(group.id, "missing add-on group left", "addon_missing")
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

local TOLD = { new = true }
for _, word in pairs(STANDINGS) do TOLD[word] = true end

local function copyEntry(entry)
    return { group = entry.group, day = entry.day, cause = entry.cause, told = entry.told,
        met = entry.met, gone = entry.gone, rang = entry.rang }
end

function Groups.export()
    local created, count = {}, 0
    for id, entry in pairs(state.created) do
        created[id] = copyEntry(entry)
        count = count + 1
    end
    if count == 0 then return nil end
    return { version = VERSION, created = created }
end

local function validEntry(id, entry)
    return SC.StableValue.isAddonKind(id) and type(entry) == "table" and getmetatable(entry) == nil
        and type(entry.group) == "string" and #entry.group <= 128
        and SC.StableValue.isFinite(entry.day) and entry.day >= 0 and entry.day == math.floor(entry.day)
        and (entry.cause == nil or CAUSE_WORDS[entry.cause] == true)
        and (entry.told == nil or TOLD[entry.told] == true)
        and (entry.met == nil or entry.met == true) and (entry.gone == nil or entry.gone == true)
        and (entry.rang == nil or entry.rang == true)
end

function Groups.restore(document)
    if document == nil then
        if SC.PlacedSites and SC.PlacedSites.resetGroups then SC.PlacedSites.resetGroups() end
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
        created[id] = copyEntry(entry)
    end
    if SC.PlacedSites and SC.PlacedSites.resetGroups then SC.PlacedSites.resetGroups() end
    state = { version = VERSION, created = created }
    unseenSince = setmetatable({}, { __mode = "k" })
    labelsShown = setmetatable({}, { __mode = "k" })
    return true
end

SC.SaveSections.publish("AddonGroups", Groups)

return Groups
