-- SPDX-License-Identifier: MIT
-- API 1.0 step Q9a: add-on story starts (lf.scenarios.define,
-- lf.scenarios.current, scenario.started). The definitions, the answer in
-- LF_AddonsV1, the arrivals (SCPeople and its saved ledger), the events and
-- LF's first visitor are the real modules; the map, the clock and the native
-- actor bridge are substituted.
local SC = LivingFellows
local API, Host, S, P, F = SC.API, SC.ApiHost, SC.Scenarios, SC.People, SC.FirstMeeting
local U = SC.GameplayUtil
local checks = 0
local realPrint, logs = print, {}
print = function(line) logs[#logs + 1] = tostring(line) end
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api scenarios check " .. tostring(checks) .. ": " .. message)
end
local function count(map)
    local total = 0
    for _ in pairs(map) do total = total + 1 end
    return total
end
local function logged(fragment)
    return table.concat(logs, "\n"):find(fragment, 1, true) ~= nil
end

-- The map: one floor, a closed room x 0..6, y 0..6 around the player at
-- 3,3, and open ground outside it. The site-specific cases also stream
-- an upstairs room, first with and then without the surrounding loaded tiles.
local ROOM, upstairs = 6, false
local cell, squares = {}, {}
local function indoors(x, y) return x >= 0 and x <= ROOM and y >= 0 and y <= ROOM end
function cell:getGridSquare(x, y, z)
    local key = x .. ":" .. y .. ":" .. z
    if z ~= 0 and not (upstairs and z == 1 and (upstairs == "loaded" or indoors(x, y))) then return nil end
    if math.abs(x) > 60 or math.abs(y) > 60 then return nil end
    if not squares[key] then
        local square = { x = x, y = y, z = z, movers = {}, seen = indoors(x, y) }
        function square:getX() return self.x end
        function square:getY() return self.y end
        function square:getZ() return self.z end
        function square:getCell() return cell end
        function square:getChunk() return cell end
        function square:isSolid() return self.solid == true end
        function square:isSolidTrans() return false end
        function square:isFree(movers) return self.solid ~= true and (not movers or #self.movers == 0) end
        function square:TreatAsSolidFloor() return true end
        function square:isSafeToSpawn() return true end
        function square:getVehicleContainer() return nil end
        function square:isCanSee() return self.seen end
        function square:isBlockedTo(other) return indoors(self.x, self.y) ~= indoors(other.x, other.y) end
        function square:getMovingObjects()
            local movers = self.movers
            return { size = function() return #movers end, get = function(_, index) return movers[index + 1] end }
        end
        squares[key] = square
    end
    return squares[key]
end
U.gridSquare = function(x, y, z) return cell:getGridSquare(x, y, z) end
U.squareOccupyingObject = function(square) return square.furniture end
U.isZombie = function(subject) return subject.zombie == true end
U.isDead = function(subject) return subject.dead == true end

local clock, hours, startHour = 100000, 2, 9
U.nowMs = function() return clock end
local gameTime = {
    getWorldAgeHours = function() return hours end,
    getTimeOfDay = function() return 12 end,
    getStartTimeOfDay = function() return startHour end,
}
function getGameTime() return gameTime end

local limit = 16
local config = { productionEncounterEnabled = true, firstMeetingEnabled = true }
U.config = function(key)
    if key == "maxCompanions" then return limit end
    return config[key]
end

local player = { x = 3, y = 3 }
function player:getSquare() return cell:getGridSquare(self.x, self.y, self:getZ()) end
player.getCurrentSquare = player.getSquare
function player:getX() return self.x end
function player:getY() return self.y end
function player:getZ() return self.z or 0 end
function player:getPlayerNum() return 0 end
function player:getVehicle() return self.vehicle end
function getSpecificPlayer(index) if index == 0 then return player end end
U.squareOf = function(subject) return subject.getSquare and subject:getSquare() or subject.square end

local clothing = { ["Base.Shirt_FormalWhite"] = "base:shirt", ["Base.Trousers_Denim"] = "base:pants",
    ["Base.Shoes_TrainerTINT"] = "base:shoes", ["Base.Shirt_Denim"] = "base:shirt" }
local function looks()
    return { player = "A white shirt and jeans.", partner = "A denim shirt.",
        clothes = { "Base.Shirt_FormalWhite", "Base.Trousers_Denim", "Base.Shoes_TrainerTINT" } }
end
function getScriptManager()
    return { FindItem = function(_, kind)
        if kind ~= "Base.Bandage" and not clothing[kind] then return nil end
        return { getFullName = function() return kind end, getBodyLocation = function() return clothing[kind] end }
    end }
end

-- The native bridge: a ticket stays pending until the test settles it.
local people, tickets, document, journal
SC.Registry = {
    byId = function(id) return people[id] end,
    isValidId = function(id) return type(id) == "string" and id:sub(1, 3) == "sc-" end,
    idOf = function(actor) return actor.id end,
    isActive = function(actor, id) return people[id] ~= nil and people[id].actor == actor end,
    living = function()
        local list = {}
        for _, row in pairs(people) do list[#list + 1] = row.actor end
        return list
    end,
    records = function()
        local list = {}
        for _, row in pairs(people) do list[#list + 1] = row end
        return list
    end,
}
local restored = true
SC.Persistence = {
    restoreStatus = function() return restored end,
    lastDocument = function() return document end,
    hasWorldHistory = function() return false end,
    stagePeopleJournal = function(value)
        journal = assert(SC.StableValue.copyStrict(value))
        return true
    end,
    readPeopleJournal = function() return journal end,
    pendingSnapshot = function() return {} end,
    isPending = function() return false end,
}
SC.PeopleSetup.profile = function(id, recruited, source, key, setup)
    return { id = id, recruited = recruited, source = source, key = key, setup = setup }
end
local autoSettle = true
SC.Actor = {
    checkBridge = function() return true end,
    beginSpawn = function(square, profile)
        local ticket = { square = square, profile = profile }
        tickets[#tickets + 1] = ticket
        return ticket
    end,
    pollSpawn = function(ticket)
        if not autoSettle and not ticket.settle then return nil, "spawn_pending" end
        if ticket.reject then return nil, ticket.reject end
        local profile = ticket.profile
        local actor = { id = profile.id, square = ticket.square }
        local row = { id = profile.id, actor = actor, recruited = profile.recruited,
            source = profile.source, key = profile.key }
        local ready, why = profile.initialize(actor, row)
        if not ready then return nil, why end
        people[profile.id] = row
        ticket.square.movers[1] = actor
        return actor
    end,
    cancelSpawn = function() return true end,
}
local walked = {}
SC.Navigation = {
    beginBoundedPathSearch = function(from, to) return { from, to } end,
    resumeBoundedPathSearch = function(job) return "complete", job end,
}
SC.Commands = { issue = function(id, order, at)
    walked[#walked + 1] = { id = id, order = order, at = at }
    return true
end }
SC.BaseLife, SC.Guidance = nil, nil

-- LF_AddonsV1, kept as the game keeps it: whatever was added last.
local modData, refuseWrites = {}, false
ModData = {
    get = function(key) return modData[key] end,
    add = function(key, value)
        if refuseWrites then return false end
        modData[key] = value
        return true
    end,
}
local function saved()
    local store = modData.LF_AddonsV1
    return store and store.scenario
end

check(#S.preview() == 0, "without the registration host the menu has no stories")
S.bindPreview(Host.previewScenarios)
check(#S.preview() == 0, "no declarations give no preview")

-- Definitions.
local one = assert(API.addon({ id = "sc.one", name = "Stories one", version = "1", api = "1.0" }))
local two = assert(API.addon({ id = "sc.two", name = "Stories two", version = "1", api = "1.0" }))
check(type(one.scenarios) == "table" and type(one.scenarios.define) == "function"
    and type(one.scenarios.current) == "function", "a 1.0 add-on has lf.scenarios.define and lf.scenarios.current")

local function person(key, more)
    local row = { key = key, identity = { gender = "male", forename = "Lowell", surname = "Embry" } }
    for field, value in pairs(more or {}) do row[field] = value end
    return row
end
local function story(name, more)
    local row = { name = name, label = "Old friends", description = "Three people you know from town." }
    for field, value in pairs(more or {}) do row[field] = value end
    return row
end
local function refused(definition, path, code)
    local okay, reason, field = one.scenarios.define(definition)
    check(okay == false and reason == (code or "scenario_invalid") and field == path,
        "expected " .. (code or "scenario_invalid") .. " at " .. tostring(path) .. ", got " .. tostring(reason)
            .. " at " .. tostring(field))
end
refused("old_friends", "definition")
refused(story("x", { window = true }), "window")
refused(story("Bad Name"), "name")
refused({ name = "x", description = "Text." }, "label")
refused(story("x", { label = string.rep("a", 49) }), "label")
refused({ name = "x", label = "Label" }, "description")
refused(story("x", { description = string.rep("a", 401) }), "description")
refused(story("x", { run = "later" }), "run")
refused(story("x", { people = "lowell" }), "people")
refused(story("x", { people = { [2] = person("lowell") } }), "people")
refused(story("x", { people = { person("a"), person("b"), person("c"), person("d"), person("e") } }), "people")
refused(story("x", { people = { { key = "lowell" } } }), "people[1].identity")
refused(story("x", { people = { person("lowell", { identity = { gender = "male", forename = "Lowell" } }) } }),
    "people[1].identity.surname")
refused(story("x", { people = { person(nil) } }), "people[1].key")
refused(story("x", { people = { person("lowell"), person("lowell") } }), "people[2].key")
refused(story("x", { people = { person("lowell", { how = "radio" }) } }), "people[1].how")
refused(story("x", { people = { person("lowell", { recruited = false }) } }), "people[1].recruited")
refused(story("x", { people = { person("lowell", { relationship = { trust = 51 } }) } }), "people[1].relationship.trust")
refused(story("x", { people = { person("a", { relationship = "trusted" }) } }), "people[1].relationship")
refused(story("x", { people = { person("a", { relationship = { bond = 80 } }) } }), "people[1].relationship.bond")
do
    local family = person("a", { relationship = "family" })
    local group = SC.GroupDefinition.copyPerson(family, "member", nil, { key=true, identity=true, relationship=true })
    check(not group and not SC.FolkDefinition.copyRelationship("family"),
        "groups and Folk keep their own starting limits")
    local setup, _, bad = SC.PeopleSetup.validate(family, "sc.one")
    check(not setup and bad == "relationship", "the family preset needs a story start")
end

local names = {
    "strangeFolk", "survivors", "firstMeeting", "households", "bandits", "emma",
    "lockedComputers", "rareComputers", "diaries", "nicknames", "famousNames", "intrusiveThoughts",
}
local switches = {}
for _, name in ipairs(names) do switches[name] = false end
local contentOwner, startedWith
local function rememberStart() startedWith = contentOwner.content.get("emma") end
refused(story("x", { content = "all" }), "content")
refused(story("x", { content = { [1] = false } }), "content")
refused(story("x", { content = setmetatable({}, {}) }), "content")
refused(story("x", { content = { ghosts = false } }), "content.ghosts")
refused(story("x", { content = { bandits = 0 } }), "content.bandits")
refused(story("x", { content = { emma = "false" } }), "content.emma")
local valid, invalid, issue = one.definitions.validate("scenarios", story("draft", { content = { typo = true } }))
check(valid == false and invalid == "scenario_invalid" and issue == "content.typo", "the draft identifies a bad switch")
check(one.definitions.validate("scenarios", story("draft", { content = switches })), "all twelve switches validate")

-- A location is a declaration. Drafting and previewing one need no loaded map.
do
    local definitions, owner = SC.ApiScenarioDefinitions, { id = "sc.one" }
    local oldCell, oldPlayer, reads = getCell, getSpecificPlayer, 0
    local function unavailable() reads = reads + 1 end
    getCell, getSpecificPlayer = unavailable, unavailable
    local function home()
        return { label = "Upstairs", building = "10744:9407:10754:9417", room = "BedRoom",
            at = { x = 10748, y = 9414, z = 1 }, approach = { x = 10748, y = 9436, z = 0 } }
    end
    local function invalidOutfit(change, path)
        local draft = story("home", { site = home(), outfit = looks() })
        change(draft)
        local ok, why, field = one.definitions.validate("scenarios", draft)
        check(not ok and why == "scenario_invalid" and field == path, "outfit draft rejects " .. path)
        refused(draft, path)
    end
    invalidOutfit(function(d) d.site = nil end, "outfit")
    invalidOutfit(function(d) d.outfit = false end, "outfit")
    invalidOutfit(function(d) d.outfit.force = true end, "outfit.force")
    invalidOutfit(function(d) d.outfit.player = string.rep("x", 121) end, "outfit.player")
    invalidOutfit(function(d) d.outfit.partner = nil end, "outfit.partner")
    invalidOutfit(function(d) d.outfit.clothes = {} end, "outfit.clothes")
    invalidOutfit(function(d) d.outfit.clothes[2] = nil end, "outfit.clothes")
    invalidOutfit(function(d) for n = 4, 9 do d.outfit.clothes[n] = "Base.Item" .. n end end, "outfit.clothes")
    invalidOutfit(function(d) d.outfit.clothes[1] = "Mod.Skirt" end, "outfit.clothes[1]")
    invalidOutfit(function(d) d.outfit.clothes[1] = { type = "Base.Shirt_Denim" } end, "outfit.clothes[1]")
    invalidOutfit(function(d) d.outfit.clothes[2] = d.outfit.clothes[1] end, "outfit.clothes[2]")
    local candidate = story("home", { site = home(), outfit = looks() })
    candidate.outfit.player = { translate = "UI_LFLook" }
    local copied = assert(definitions.copy(Host, owner, candidate))
    local catalog = getTextOrNull
    getTextOrNull = function() return nil end
    check(not definitions.preview(copied), "a missing outfit translation cannot be previewed")
    getTextOrNull = function() return string.rep("x", 120) end
    check(#definitions.preview(copied).outfit.player == 120, "outfit preview admits the text limit")
    getTextOrNull = catalog
    local function invalidSite(site, path, guests)
        local draft = story("home", { site = site, people = guests })
        local ok, why, field = one.definitions.validate("scenarios", draft)
        check(ok == false and why == "scenario_invalid" and field == path,
            "invalid location draft at " .. path .. ", got " .. tostring(why) .. " at " .. tostring(field))
        refused(draft, path)
    end
    local function bad(field, value, path)
        local site = home()
        site[field] = value
        invalidSite(site, path or "site." .. field)
    end
    invalidSite(false, "site")
    invalidSite(setmetatable(home(), {}), "site")
    bad(1, "unknown", "site")
    bad("definition", true)
    bad("radius", 1)
    bad("label", nil)
    bad("label", string.rep("a", 49))
    bad("label", { translate = "UI_Home", extra = true })
    bad("building", nil)
    bad("building", 1)
    for _, id in ipairs({ "near", "10744:9407:10754", "010744:9407:10754:9417", "8:1:8:4", "1:8:4:8",
        "10744:9407:10785:9417", "10744:9407:10754:9448", "29980:1:30001:3", "1:29980:3:30001",
        "10744:9407:10754:9417:0", string.rep("9", 33) }) do
        bad("building", id)
    end
    bad("room", nil)
    bad("room", "   ")
    bad("room", "bed\nroom")
    bad("room", string.rep("r", 65))
    for _, name in ipairs({ "at", "approach" }) do
        bad(name, nil)
        bad(name, setmetatable(home()[name], {}))
        bad(name, { x = 10748, y = home()[name].y, z = 0, other = true })
        for _, coordinate in ipairs({ "x", "y", "z" }) do
            local site = home()
            site[name][coordinate] = 1.5
            invalidSite(site, "site." .. name .. "." .. coordinate)
        end
    end
    bad("at", { x = 10743, y = 9414, z = 1 })
    bad("at", { x = 10748, y = 9406, z = 1 })
    bad("at", { x = 10754, y = 9414, z = 1 })
    bad("at", { x = 10748, y = 9417, z = 1 })
    bad("at", { x = 10748, y = 9414, z = -1 }, "site.at.z")
    bad("at", { x = 10748, y = 9414, z = 32 }, "site.at.z")
    bad("approach", { x = 10748, y = 9436, z = 1 }, "site.approach.z")
    bad("approach", { x = 10737, y = 9414, z = 0 })
    bad("approach", { x = 10748, y = 9423, z = 0 })
    bad("approach", { x = 10778, y = 9414, z = 0 })
    bad("approach", { x = 10748, y = 9382, z = 0 })
    invalidSite(home(), "people[2].how", { person("a"), person("b", { how = "walk_in" }) })

    local bridge, ui = SCBridge, getTextOrNull
    SCBridge = { addonEnglishText = function() return nil end }
    local missing = home()
    missing.label = { translate = "UI_TestHome" }
    local translated = story("home", { site = missing })
    check(one.definitions.validate("scenarios", translated), "a draft never looks up the English site label")
    refused(translated, "site.label", "text_key_not_found")
    local before = #logs
    SCBridge, getTextOrNull = nil, nil
    local site = home()
    site.label = { translate = "UI_TestHome" }
    local draft = story("home", { site = site, people = { person("a"), person("b", { how = "appear" }) } })
    check(one.definitions.validate("scenarios", draft), "a site draft validates without a map or catalog")
    local entry = definitions.copy(Host, owner, draft)
    check(entry and entry.site and entry.site.room == "bedroom" and site.room == "BedRoom"
        and entry.people[1].how == "appear" and entry.people[2].how == "appear", "a required room is copied and normalized")
    check(entry.translationChecks and #entry.translationChecks == 1 and entry.translationChecks[1].path == "site.label"
        and entry.translationChecks[1].maximumBytes == 48, "a pending site translation retains its field and limit")
    site.at.z, site.approach.y, site.label.translate = 0, 9424, "Changed"
    local key = "10744:9407:10754:9417:10748:9414:1:10748:9436:bedroom"
    check(definitions.siteKey(entry.site) == key and entry.site.label.translate == "UI_TestHome",
        "the site copy owns both positions and the label")
    check(definitions.preview(entry) == nil, "a missing location catalog hides this preview")
    getTextOrNull = function(name) return name end
    check(definitions.preview(entry) == nil, "a raw location key stays out of the menu")
    getTextOrNull = function() return string.rep("a", 49) end
    check(definitions.preview(entry) == nil, "an overlong location translation stays out of the menu")
    getTextOrNull = function(name) if name == "UI_TestHome" then return "Upstairs" end end
    local row = definitions.preview(entry)
    check(row and row.site == "Upstairs" and row.siteKey == key and row.people == 2
        and row.id == "sc.one:home" and row.at == nil and row.approach == nil, "a preview carries the location label and key")
    row.site, row.siteKey = "Changed", "elsewhere"
    local again = definitions.preview(entry)
    check(again.site == "Upstairs" and again.siteKey == key, "a preview cannot change the declaration")
    SCBridge, getTextOrNull = bridge, ui

    local edge = home()
    edge.label, edge.room = string.rep("A", 48), string.rep("r", 64)
    edge.building = "29960:29960:30000:30000"
    edge.at = { x = 29960, y = 29960, z = 0 }
    edge.approach = { x = 29952, y = 29952, z = 0 }
    check(one.definitions.validate("scenarios", story("edge", { site = edge })), "the near corner and gap eight are valid")
    edge.building = "100:100:140:140"
    edge.at = { x = 139, y = 139, z = 31 }
    edge.approach = { x = 163, y = 163, z = 0 }
    check(one.definitions.validate("scenarios", story("edge", { site = edge })), "the last indoor tile and gap 24 are valid")
    local plain = definitions.preview(definitions.copy(Host, owner, story("plain")))
    check(plain and plain.site == nil and plain.siteKey == nil, "ordinary previews keep no location fields")
    check(#logs == before and #S.preview() == 0, "copying and previewing locations never log or register them")
    getCell, getSpecificPlayer = oldCell, oldPlayer
    check(reads == 0, "the site declaration and preview never query a player or cell")
end

local order = {}
local quietContext, quietCurrent, runFails
local authored = story("old_friends", { people = {
    person("lowell", { kit = { "Base.Bandage" }, relationship = { trust = 40, bond = 20 }, health = 80,
        needs = { hunger = 0.4 } }),
    person("beverly", { how = "walk_in", relationship = "family" }), person("roy"), person("dot"),
} })
check(one.scenarios.define(authored) == true, "a story with four people queues")
check(#S.preview() == 1, "preview sees the first registration and leaves registration open")
authored.label = "Changed"
authored.people[1].key = "changed"
authored.people[2].relationship = nil
refused(story("old_friends"), "name", "scenario_name_taken")
check(one.scenarios.define(story("quiet", { label = "On your own", run = function(context)
    order[#order + 1] = "quiet"
    quietContext = context
    quietCurrent = { one.scenarios.current() }
end })) == true, "a story without people queues")
refused(story("third"), "name", "scenario_limit_reached")
check(two.scenarios.define(story("pair", { people = { person("ada"), person("sam") }, run = function()
    order[#order + 1] = "pair"
    if runFails then error("the add-on's own mistake") end
end })) == true, "another add-on's story queues")
check(two.scenarios.define(story("hurt", { people = { person("ada", { health = 5 }) } })) == true,
    "a value only the game's data can check queues")
local siteOwner, siteStart, siteEvent
local function startSite(context)
    local name, state = siteOwner.scenarios.current()
    siteStart = { name = name, state = state, context = context.name, saved = saved().state,
        calls = siteStart and siteStart.calls + 1 or 1 }
end
for index = 3, 6 do
    local handle = assert(API.addon({ id = "sc.x" .. index, name = "Stories " .. index, version = "1", api = "1.0" }))
    local first, second = { people = { person("solo") } }, {}
    if index == 3 then
        contentOwner = handle
        first = { people = { person("a"), person("b"), person("c"), person("d") },
            content = switches, run = rememberStart }
        second.content = { households = false, bandits = true }
    elseif index == 4 then
        siteOwner = handle
        first = { site = { label = "Upstairs", building = "0:0:7:7", room = "BedRoom",
            at = { x = 3, y = 3, z = 1 }, approach = { x = 3, y = 15, z = 0 } },
            people = { person("a", { appearance = { clothes = { "Base.Shirt_Denim" } } }),
                person("b"), person("c"), person("d") },
            outfit = looks(), content = {}, run = startSite }
        for _, name in ipairs(names) do first.content[name] = false end
        assert(handle.events.on("scenario.started", function(event)
            if event.name == "first" then siteEvent = { event = event, calls = siteEvent and siteEvent.calls + 1 or 1 } end
        end))
        second.label = { translate = "UI_LFSetupName" }
        second.description = { translate = "UI_LFSetupDescription" }
    end
    check(handle.scenarios.define(story("first", first)) == true
        and handle.scenarios.define(story("second", second)) == true, "add-on " .. index .. " queues two")
    if index == 3 then switches.emma = true end
    if index == 4 then
        first.site.label, first.site.at.x, first.site.approach.y = "Changed", 1, 19
        first.outfit.player, first.outfit.clothes[1] = "Changed", "Base.Bandage"
    end
end

local heard = {}
for name, handle in pairs({ one = one, two = two }) do
    check(handle.events.on("scenario.started", function(event) heard[#heard + 1] = { to = name, event = event } end),
        "a 1.0 add-on can listen for scenario.started")
end

-- Preview the registration copies before the bridge or a world exists.
local menuRows, previousBridge
do
    local ui, before = getTextOrNull, #logs
    previousBridge = SCBridge
    local catalog = { UI_LFSetupName = "Safe house", UI_LFSetupDescription = "Through the back door." }
    local function translate(key) return catalog[key] end
    getTextOrNull = nil
    check(S.preview()[8].id == "sc.x5:first", "a missing catalog leaves translated stories for the in-world offer")
    getTextOrNull = function(key) return key end
    check(S.preview()[8].id == "sc.x5:first", "the menu never shows raw translation keys")
    getTextOrNull = function() return string.rep("x", 49) end
    check(S.preview()[8].id == "sc.x5:first", "the menu skips an overlong translation")
    getTextOrNull = translate
    limit = 1
    local stale = S.preview()
    check(#stale == 8 and stale[1].id == "sc.one:old_friends" and stale[2].id == "sc.one:quiet"
        and stale[3].id == "sc.two:pair" and stale[4].id == "sc.two:hurt" and stale[5].id == "sc.x3:first"
        and stale[6].id == "sc.x3:second" and stale[7].id == "sc.x4:first" and stale[8].id == "sc.x4:second",
        "the menu lists eight qualified declarations before world validation")
    check(stale[1].label == "Old friends" and stale[1].people == 4 and stale[1].reason == nil
        and stale[2].run == nil and stale[8].label == catalog.UI_LFSetupName
        and stale[8].description == catalog.UI_LFSetupDescription, "preview resolves menu text without evaluating Sandbox limits")
    stale[1].label, stale[5].content[1] = "Changed", "changed"
    stale[7].outfit.clothes[1] = "Base.Bandage"
    menuRows = S.preview()
    check(menuRows[7].outfit.clothes[1] == looks().clothes[1] and menuRows[7].outfit.player == looks().player,
        "registration and preview detach outfit descriptions and items")
    check(menuRows[1].label == "Old friends" and table.concat(menuRows[5].content, ",") == table.concat(names, ",")
        and table.concat(menuRows[6].content, ",") == "households", "preview returns fresh rows and ordered restrictions")
    check(#logs == before and count(modData) == 0 and #order == 0 and #heard == 0 and startedWith == nil
        and not tickets, "preview runs no story, reserves nobody and writes nothing")
    limit, getTextOrNull = 16, ui
    SCBridge = { addonEnglishText = translate, addonLocaleText = translate }
end

SC.State = { active = false }
check(Host.seal(), "the add-ons seal")
S.bindHost(Host.save.field("scenario", { depth = 4, entries = 64 }), Host.peopleOwnerPresent)
local none, why = one.scenarios.current()
check(none == nil and why == "api_unavailable", "current waits for the world")
check(select(2, one.content.get("emma")) == "api_unavailable"
    and select(2, one.content.set("emma", true)) == "api_unavailable", "content waits for the world")
SC.State.active = true
refused(story("late"), nil, "api_sealed")
check(logged("2 of 2 definitions ready") and logged("1 of 2 definitions ready, refused: scenarios hurt"
    .. " (scenario_invalid at people[1].health)"), "the seal summary counts bound and refused stories")
check(logged("sc.two:hurt: people[1].health must"), "a refused story names the field at fault and its rule")
check(logged("sc.x6:second: name allows up to eight scenarios across add-ons"), "stories past the eighth are refused at the seal")
local support = {}
Host.appendSupportSummary(support)
support = table.concat(support, "\n")
check(support:find("API definitions sc.two: 1 of 2 definitions ready", 1, true)
    and support:find("API definition refused: scenarios hurt", 1, true), "the support summary counts them")

-- One world after another. world(): a fresh one; reload(): the same world,
-- read back from what was saved.
local events = {}
Host.events.startRuntime({
    register = function(_, _, _, run) events.run = run return true end,
    unregister = function() events.run = nil end,
    lowestStockPriority = function() return 20 end,
})
local function deliver() if events.run then events.run(clock, 3) end end
local function load(ledger)
    F.reset()
    P.reset()
    walked, heard, order, logs = {}, {}, {}, {}
    assert(P.restore(ledger))
    SC.Lifecycle.notify("persistence-after-restore")
    S.start()
end
local function world(options)
    options = options or {}
    people, tickets, squares, journal = {}, {}, {}, nil
    modData, document, restored = options.modData or {}, options.document, options.restored ~= false
    hours, startHour, limit, autoSettle, refuseWrites = options.hours or 2, options.startHour or 9, 16, true, false
    player.x, player.y, player.vehicle, player.dead = 3, 3, nil, nil
    load(nil)
end
local function reload()
    local ledger = P.export()
    document = { companions = {} }
    modData = assert(SC.StableValue.copyStrict(modData))
    load(ledger)
end
local function pulse(times, ms)
    for _ = 1, times or 1 do
        clock = clock + (ms or 1000)
        P.pulse()
        S.pulse()
    end
    deliver()
end
local function state(handle)
    local id, what = handle.scenarios.current()
    return id, what
end
local function joined()
    local rows = {}
    for _, row in pairs(people) do rows[row.key] = row end
    return rows
end

-- The offer, the owner's two handles, and a fresh copy of the actual
-- scenario save field. Only the terminal services are stand-ins here.
local function contentCases()
    local get, set = contentOwner.content.get, contentOwner.content.set
    local settings = {
        strangeFolk = "oddballsEnabled",
        survivors = "productionEncounterEnabled",
        firstMeeting = "firstMeetingEnabled",
        households = "factionEnabled",
        bandits = "banditFactionEnabled",
        diaries = "diaryEnabled",
        nicknames = "nicknamesEnabled",
        famousNames = "famousNamesakes",
        intrusiveThoughts = "intrusiveThoughtsEnabled",
    }
    local computers = { emma = true, lockedComputers = true, rareComputers = true }
    SC.EmmaAccess = { enabled = function() return computers.emma end }
    SC.TerminalSystem = { lockPercent = function() return computers.lockedComputers and 40 or 0 end }
    SC.TerminalPersonaDiscovery = { level = function() return computers.rareComputers and 2 or 1 end }
    local function configure(name, value)
        if settings[name] then SC.Config._setForTests(settings[name], value) else computers[name] = value end
    end
    local function denied(owner, code)
        local got, whyRead = owner.content.get("diaries")
        local wrote, whyWrite = owner.content.set("diaries", false)
        check(got == nil and whyRead == code and wrote == false and whyWrite == code, "both calls refuse " .. code)
    end
    for _, name in ipairs(names) do configure(name, true) end
    world()
    denied(contentOwner, "scenario_not_chosen")
    local offered = S.offer()
    check(#offered[1].content == 0 and #offered[4].content == 12, "only the story with restrictions lists them")
    for index, name in ipairs(names) do
        check(offered[4].content[index] == name and not S.blocks(name), name .. " shown without activation")
    end
    offered[4].content[1] = "changed"
    check(S.offer()[4].content[1] == "strangeFolk", "fresh offer ignores changes to the previous list")
    check(S.choose(nil) and SC.Config.get("diaryEnabled"), "no story activates no restrictions")
    denied(contentOwner, "scenario_not_chosen")
    world()
    refuseWrites = true
    check(not S.choose("sc.x3:first") and not S.blocks("emma") and startedWith == nil, "failed choice has no effect")
    refuseWrites = false
    check(S.choose("sc.x3:first") and startedWith == false, "run sees the initial choice")
    denied(one, "scenario_not_chosen")
    local value, why = get("ghosts")
    check(value == nil and why == "content_name_invalid", "do not guess an unknown setting")
    check(select(2, set("ghosts", false)) == "content_name_invalid"
        and select(2, get({})) == "content_name_invalid", "validate both names")
    check(select(2, set("emma", 0)) == "content_value_invalid" and select(2, set("emma")) == "content_value_invalid",
        "only a boolean can change a switch")
    check(not SC.Config.get("diaryEnabled") and not SC.Config.get("nicknamesEnabled")
        and not SC.Config.get("famousNamesakes") and not SC.Config.get("intrusiveThoughtsEnabled"),
        "LF dialogue, diary and name readers see the suspension")
    check(SC.Config.get("oddballsEnabled") and SC.Config.get("productionEncounterEnabled")
        and SC.Config.get("firstMeetingEnabled") and SC.Config.get("factionEnabled")
        and SC.Config.get("banditFactionEnabled") and SC.Config.blocksArrival(true) and SC.Config.blocksArrival(false),
        "the story blocks both LF arrival paths while authored arrivals still see player settings")
    for _, name in ipairs(names) do
        local on, failure = get(name)
        check(on == false and failure == nil and S.blocks(name) and saved().content[name] == false,
            name .. " off is a value, not an error")
    end
    pulse(12)
    check(count(people) == 4 and saved().told and #saved().people == 4, "the story still brings its full party")
    refuseWrites = true
    check(select(2, set("emma", true)) == "save_storage_unavailable"
        and get("emma") == false and saved().content.emma == false, "failed release keeps EMMA off")
    refuseWrites = false
    for _, name in ipairs(names) do
        configure(name, false)
        check(set(name, true) and get(name) == false and not S.blocks(name) and saved().content[name] == nil,
            name .. " respects the player's veto")
        configure(name, true)
        check(get(name) == true, name .. " follows a new player setting")
    end
    refuseWrites = true
    check(select(2, set("diaries", false)) == "save_storage_unavailable" and get("diaries")
        and saved().content.diaries == nil, "failed suspension leaves diaries on")
    refuseWrites = false
    check(set("diaries", false) and set("bandits", false) and set("lockedComputers", false), "save three runtime changes")
    check(set("diaries", false) and not get("diaries"), "repeating a choice is harmless")
    reload()
    check(not get("diaries") and not get("bandits") and not get("lockedComputers")
        and get("emma") and get("rareComputers") and get("nicknames"), "saved choices override story defaults")
    check(count(people) == 4 and #tickets == 4 and saved().told, "continued story keeps all four actors")
    local field = Host.save.field("scenario", { depth = 4, entries = 64 })
    S.bindHost(field, function() return false end)
    check(not S.blocks("diaries") and SC.Config.get("diaryEnabled")
        and not SC.Config.blocksArrival(true) and not SC.Config.blocksArrival(false),
        "a missing owner releases settings immediately")
    reload()
    denied(contentOwner, "scenario_not_chosen")
    check(saved().content.diaries == false and not S.blocks("bandits"), "a save with the owner away retains the choices")
    S.bindHost(field, Host.peopleOwnerPresent)
    reload()
    check(S.blocks("bandits") and not get("diaries") and get("emma"), "returning owner recovers the saved choices")
    world()
    check(S.choose("sc.x3:second") and get("bandits") and not get("households") and get("emma"), "second story has separate defaults")
    check(#saved().people == 0 and count(saved().content) == 1, "only restrictions are saved")
    world()
    check(S.choose("sc.x3:first") and not get("emma") and not get("nicknames"), "new world starts from the original definition")
    SC.Config._resetForTests()
    SC.EmmaAccess, SC.TerminalSystem, SC.TerminalPersonaDiscovery = nil, nil, nil
end
contentCases()

-- When the question is asked.
local function asked(options)
    world(options)
    local id, what = state(one)
    check(id == nil and (what == "waiting" or what == "not_offered"), "current reads the question's state")
    check((saved() ~= nil) == (what == "waiting") and (S.offer() ~= nil) == (what == "waiting"),
        "only an asked world keeps a record and has stories to show")
    return what == "waiting"
end
check(asked({ hours = 2 }), "a world that starts at nine reads two hours old and is new")
check(asked({ hours = 3 }), "one game hour after the start is still new")
check(not asked({ hours = 3.1 }), "after the first game hour it isn't")
check(asked({ hours = 0.5, startHour = 7 }), "a seven o'clock start counts from zero")
check(not asked({ hours = 2, startHour = 7 }), "and is two hours old at two")
check(asked({ hours = 19.5, startHour = 2 }), "a start before seven counts from the evening before")
check(not asked({ hours = 20.5, startHour = 2 }), "and is over an hour old at 20.5")
check(not asked({ hours = 2, document = { companions = {} } }), "a world Living Fellows has saved before is not new")
check(not asked({ hours = 2, restored = false }), "nothing is asked while the save isn't read")
local startOf = gameTime.getStartTimeOfDay
gameTime.getStartTimeOfDay = nil
check(not asked({ hours = 2 }), "without the world's start hour nothing is asked")
gameTime.getStartTimeOfDay = startOf

-- The stories, the greyed one, and answers that don't count.
world()
local offer = S.offer()
check(#offer == 8 and offer[1].id == "sc.one:old_friends" and offer[2].id == "sc.one:quiet"
    and offer[3].id == "sc.two:pair" and offer[8].id == "sc.x5:first", "stories are listed in add-on load order")
check(offer[1].label == "Old friends" and offer[1].description == "Three people you know from town."
    and offer[1].people == 4 and offer[1].reason == nil, "a row shows the text as it was defined")
limit = 3
offer = S.offer()
check(offer[1].reason == "companion_limit_reached" and offer[2].reason == nil and offer[3].reason == nil,
    "a story with more people than the companion limit is greyed with the reason")
local okay, reason = S.choose("sc.one:old_friends")
check(okay == false and reason == "companion_limit_reached" and saved().state == "waiting", "and can't be picked")
limit = 16
okay, reason = S.choose("sc.two:hurt")
check(okay == false and reason == "scenario_not_found", "a refused story can't be picked")
check(not F.wants() and F.export().phase == "new", "Living Fellows' first visitor waits for the answer")
refuseWrites = true
okay, reason = S.choose("sc.one:quiet")
check(okay == false and reason == "save_storage_unavailable" and #order == 0
    and select(2, state(one)) == "waiting", "an answer that can't be saved is no answer")
okay, reason = S.choose(nil)
check(okay == false and reason == "save_storage_unavailable" and select(2, state(one)) == "waiting",
    "neither is no story")
refuseWrites = false

-- No answer yet: asked again on every load, whatever the world's age.
hours = 700
reload()
check(select(2, state(one)) == "waiting" and #S.offer() == 8, "an unanswered question is asked again much later")

-- No story.
check(S.choose(nil) == true and select(2, state(one)) == "none" and S.offer() == nil, "no story is an answer")
check(F.wants(), "a world without a story keeps the first visitor")
reload()
check(select(2, state(one)) == "none" and S.offer() == nil, "and it is never asked again")
okay, reason = S.choose("sc.one:quiet")
check(okay == false and reason == "scenario_not_waiting", "a second answer is refused")
pulse(2)
check(#heard == 0, "no story sends no event")

-- A story without people.
world()
check(S.choose("sc.one:quiet") == true, "a story is chosen")
check(#order == 1 and quietContext.name == "quiet" and quietCurrent[1] == "quiet" and quietCurrent[2] == "chosen",
    "its run gets the story's name once the answer reads as chosen")
check(state(one) == "quiet" and state(two) == "sc.one:quiet" and select(2, state(two)) == "chosen",
    "the owner reads its own name, another add-on the full ID")
pulse()
check(#heard == 1 and heard[1].to == "one" and heard[1].event.name == "quiet" and #heard[1].event.people == 0,
    "scenario.started reaches the story's add-on alone")
check(F.wants(), "a story without people keeps the first visitor")
reload()
pulse(3)
check(#heard == 0 and #order == 0 and state(one) == "quiet", "a reload neither tells nor runs it again")
SC.Lifecycle.notify("persistence-after-save")
check(saved().state == "chosen" and saved().id == "sc.one:quiet", "a later save keeps the answer")

-- A story's people: all four join, two arrivals at a time.
world()
check(S.choose("sc.one:old_friends") == true, "the story with four people is chosen")
check(count(people) == 0 and #tickets == 0, "nobody arrives inside the click")
autoSettle = false
pulse()
check(#tickets == 1, "one arrival starts a second")
pulse(4)
check(#tickets == 2 and not F.wants(), "at most two are on the way at once, and the first visitor still waits")
tickets[1].settle = true
pulse()
check(joined().lowell ~= nil and F.export().phase == "done", "the first to join ends the first visitor for good")
check(#heard == 0, "the add-on isn't told before everyone has settled")
check(#tickets == 3, "the third starts as soon as the first is through")
autoSettle = true
pulse(6)
local rows = joined()
check(count(people) == 4 and rows.lowell and rows.beverly and rows.roy and rows.dot, "all four join")
for _, ticket in ipairs(tickets) do
    local x, y, key = ticket.square.x, ticket.square.y, ticket.profile.key
    local far = math.max(math.abs(x - 3), math.abs(y - 3))
    if key == "beverly" then
        check(not ticket.square.seen and far >= 9, "a walk-in starts out of sight")
        local family = ticket.profile.setup.relationship
        check(family and family.trust == 80 and family.bond == 80, "a story relative starts at Family")
    else
        check(indoors(x, y) and far >= 2, key .. " appears in the player's own room, a couple of squares off")
    end
end
check(#walked == 1 and walked[1].id == rows.beverly.id and walked[1].order == "move_to"
    and indoors(walked[1].at.x, walked[1].at.y), "and walks up to the player")
local setup = tickets[1].profile.setup
check(rows.lowell.recruited == true and rows.lowell.source == "sc.one" and setup.health == 80
    and setup.needs.hunger == 0.4 and setup.relationship.trust == 40 and setup.kit[1] == "Base.Bandage",
    "they are companions with what the story gave them")
check(P.find("sc.one", "lowell") == rows.lowell.id, "and lf.people.find reads them by key")
check(#heard == 1 and heard[1].to == "one" and heard[1].event.name == "old_friends", "the add-on is told once")
local told = heard[1].event.people
check(#told == 4 and told[1].key == "lowell" and told[1].outcome == "spawned" and told[1].id == rows.lowell.id
    and told[1].reason == nil and told[2].key == "beverly" and told[4].key == "dot", "with everyone in the story's order")
pulse(5)
check(#heard == 1 and #tickets == 4, "and nothing more happens")
local places = {}
for _, ticket in ipairs(tickets) do places[ticket.square.x .. "," .. ticket.square.y] = true end
check(count(places) == 4, "nobody shares a square")

-- The add-on's own mistake doesn't take the people away.
world()
runFails = true
check(S.choose("sc.two:pair") == true and #order == 1, "a story whose run fails is still chosen")
runFails = false
check(logged("scenario.run failed"), "the failure is logged for the add-on")
pulse(6)
check(count(people) == 2 and #heard == 1 and heard[1].to == "two", "and its people come")

-- Two on the way at once head for different squares.
world()
S.choose("sc.two:pair")
autoSettle = false
pulse(2)
check(#tickets == 2 and tickets[1].square ~= tickets[2].square, "a square somebody is on the way to is taken")

-- By the east wall, the nearest open ground is outside: that isn't it.
world()
player.x = ROOM
S.choose("sc.two:pair")
pulse(6)
check(#tickets == 2 and indoors(tickets[1].square.x, tickets[1].square.y)
    and indoors(tickets[2].square.x, tickets[2].square.y), "nobody appears on the far side of a wall")

-- The nearest square is unsafe, the next one isn't.
do
    world()
    S.choose("sc.two:pair")
    local real, first = SC.SpawnSafety.checkArrival, nil
    SC.SpawnSafety.checkArrival = function(square)
        first = first or square
        if square == first then return false, "square_unsafe" end
        return real(square)
    end
    pulse()
    SC.SpawnSafety.checkArrival = real
    check(#tickets == 1 and tickets[1].square ~= first, "an unsafe square is passed over for the next one")
end

-- A refusal another try can't change ends it at once.
do
    world()
    S.choose("sc.two:pair")
    local real = P.spawn
    P.spawn = function() return nil, "spawn_invalid" end
    pulse(3)
    P.spawn = real
    check(#heard == 1 and heard[1].event.people[1].reason == "spawn_invalid"
        and heard[1].event.people[2].outcome == "failed", "a person who can never be made has failed at once")
end

-- A small room: only the squares next to the player are free.
world()
for x = 0, ROOM do
    for y = 0, ROOM do
        if math.max(math.abs(x - 3), math.abs(y - 3)) > 1 then cell:getGridSquare(x, y, 0).furniture = {} end
    end
end
S.choose("sc.two:pair")
pulse(6)
check(count(people) == 2, "in a small room they stand right beside the player")

-- No safe spot: tried again for a game day, then the person has failed.
local walker = { zombie = true }
local function fillRoom()
    for x = 0, ROOM, 2 do
        for y = 0, ROOM, 2 do cell:getGridSquare(x, y, 0).movers[1] = walker end
    end
end
world()
fillRoom()
S.choose("sc.two:pair")
pulse()
check(#tickets == 0 and saved().people[1].reason == "square_unsafe", "zombies in the room keep people away")
local scans, realCheck = 0, SC.SpawnSafety.checkArrival
SC.SpawnSafety.checkArrival = function(square)
    scans = scans + 1
    return realCheck(square)
end
pulse(4)
check(scans == 0, "no new search for five seconds")
pulse(1)
check(scans > 0 and scans <= 4, "then a bounded one: " .. scans)
SC.SpawnSafety.checkArrival = realCheck
hours = 25.9
pulse(3, 5000)
check(select(2, state(two)) == "chosen" and #heard == 0 and not F.wants(), "still trying just before a day has passed")
reload()
hours = 26
pulse()
check(#heard == 1 and heard[1].event.people[1].outcome == "failed" and heard[1].event.people[1].reason == "square_unsafe"
    and heard[1].event.people[1].id == nil and heard[1].event.people[2].outcome == "failed",
    "after a game day, also across a reload, they count as failed")
check(F.wants(), "a story that brought nobody keeps the first visitor")
hours = 30
for _, square in pairs(squares) do square.movers = {} end
pulse(3, 5000)
check(count(people) == 0 and #heard == 1, "and nobody comes after that")

world()
fillRoom()
S.choose("sc.two:pair")
pulse()
for _, square in pairs(squares) do square.movers = {} end
pulse(8)
check(count(people) == 2 and #heard == 1 and saved().people[1].reason == nil, "once the room is clear they come")

-- Nobody arrives while the player drives, or for a dead player.
world()
S.choose("sc.two:pair")
player.vehicle = {}
pulse(2, 5000)
check(#tickets == 0, "people wait while the player is in a vehicle")
player.vehicle, player.dead = nil, true
pulse(2, 5000)
check(#tickets == 0, "and while there is no living player")
player.dead = nil
pulse(4, 5000)
check(count(people) == 2, "then they come")

-- A reload with someone on the way: the arrival is lost and tried again.
world()
S.choose("sc.two:pair")
autoSettle = false
pulse()
check(saved().people[1].state == "arriving", "an arrival under way is saved")
reload()
check(state(two) == "pair" and #order == 0, "after a reload the story is still chosen and run isn't called again")
autoSettle = true
pulse(8, 5000)
check(count(people) == 2 and #heard == 1, "the lost arrival is made again")

-- The same, but the person was already in the save.
world()
S.choose("sc.two:pair")
autoSettle = false
pulse()
local id = tickets[1].profile.id
people[id] = { id = id, recruited = true, source = "sc.two", key = "ada",
    actor = { id = id, square = tickets[1].square } }
reload()
autoSettle = true
pulse(8, 5000)
check(count(people) == 2 and #tickets == 2 and heard[1].event.people[1].id == id, "someone already saved isn't made twice")

-- A refused arrival is tried again; one nothing can change is not.
world()
S.choose("sc.two:pair")
autoSettle = false
pulse()
tickets[1].reject, tickets[1].settle = "square_unsafe", true
pulse()
check(saved().people[1].state == "waiting" and saved().people[1].reason == "square_unsafe",
    "an arrival refused at the last moment waits again")
autoSettle = true
pulse(6, 5000)
check(count(people) == 2 and #heard == 1, "and is tried again")
world()
S.choose("sc.two:pair")
people["sc-stranger"] = { id = "sc-stranger", recruited = false, source = "sc.two", key = "stranger",
    actor = { id = "sc-stranger" } }
local realFind = P.find
P.find = function(owner, key)
    if key == "ada" then return "sc-stranger" end
    return realFind(owner, key)
end
pulse(6)
P.find = realFind
check(#heard == 1 and heard[1].event.people[1].reason == "spawn_key_taken"
    and heard[1].event.people[2].outcome == "spawned", "a stranger with the same key fails that person alone")

-- The companion limit is full by the time they come.
world()
S.choose("sc.two:pair")
limit = 1
pulse(4, 5000)
check(count(people) == 1 and #heard == 0 and saved().people[2].reason == "companion_limit_reached",
    "a full roster keeps the rest waiting")
limit = 2
pulse(2, 5000)
check(count(people) == 2 and #heard == 1, "until there is room")

-- The add-on removed after the choice, and back again.
local function chosen(story1, keys, at)
    local list = {}
    for index, key in ipairs(keys) do list[index] = { key = key, state = "waiting" } end
    return { LF_AddonsV1 = { schema = 1, addons = {}, scenario = { version = 1, state = "chosen",
        id = story1, at = at or 2, people = list } } }
end
world({ modData = chosen("sc.gone:story", { "ada" }), document = { companions = {} } })
pulse(3, 5000)
check(state(one) == "sc.gone:story" and #tickets == 0 and saved().people[1].state == "waiting" and #heard == 0,
    "a removed add-on's story stays chosen and its people wait")
hours = 27
pulse(2)
check(saved().people[1].state == "failed" and saved().told == nil and S.offer() == nil,
    "after a day they have failed, and its add-on is told if it returns")
world({ modData = chosen("sc.two:pair", { "ada", "renamed" }), document = { companions = {} } })
pulse(4)
check(#heard == 1 and heard[1].event.people[1].outcome == "spawned"
    and heard[1].event.people[2].reason == "spawn_invalid", "a person an update took out of the story has failed")

-- A saved answer predating the new switches is never reinterpreted.
world({ modData = chosen("sc.x3:first", {}), document = {} })
check(not S.blocks("emma") and saved().content == nil, "no restrictions are invented for an old choice")
local unregistered = chosen("sc.x3:removed", {})
unregistered.LF_AddonsV1.scenario.content = { emma = false }
world({ modData = unregistered, document = {} })
check(not S.blocks("emma") and saved().content.emma == false, "an absent story releases its settings")
for _, bad in ipairs({ "no", { emma = true }, { [1] = false }, { other = false } }) do
    local broken = chosen("sc.x3:first", {})
    broken.LF_AddonsV1.scenario.content = bad
    world({ modData = broken, document = {} })
    check(not S.blocks("emma") and select(2, state(one)) == "not_offered"
        and saved().content == bad, "never apply or replace malformed settings")
end

-- A record this version can't read stays as it is.
for _, damaged in ipairs({ { version = 2, state = "chosen" }, { version = 1, state = "asked" }, "chosen",
    { version = 1, state = "chosen", id = "sc.two:pair", at = 2, people = { { key = "ada", state = "arriving" } } },
    { version = 1, state = "chosen", id = "sc.two:pair", at = 2, people = { { key = "ada", state = "joined" } } },
    { version = 1, state = "chosen", id = "sc.two:pair", at = 2, people = { { key = "ada", state = "lost" } } },
    { version = 1, state = "chosen", id = "sc.two:pair", at = 2,
        people = { { key = "ada", state = "waiting" }, { key = "ada", state = "waiting" } } } }) do
    world({ modData = { LF_AddonsV1 = { schema = 1, addons = {}, scenario = damaged } } })
    pulse(2)
    check(not S.applySetup(menuRows, nil) and select(2, state(one)) == "not_offered" and saved() == damaged and #tickets == 0 and not S.offer(),
        "an unreadable record is left alone and nothing is asked")
end
world({ modData = { LF_AddonsV1 = { schema = 9, addons = {} } } })
check(select(2, state(one)) == "not_offered" and modData.LF_AddonsV1.schema == 9 and saved() == nil,
    "neither is anything asked when the add-on store is unreadable")

-- Commit only the answer to this start's question. After the seal one
-- declaration is refused, so the remaining stories have changed positions.
do
    world()
    check(S.applySetup(menuRows, nil) and saved().state == "none" and not S.offer() and #order == 0,
        "Normal saves no story through the regular choice")
    reload()
    check(not S.applySetup(menuRows, "sc.one:quiet") and saved().state == "none", "Normal survives a cold start")
    world()
    check(S.applySetup(menuRows, "sc.one:quiet") and state(one) == "quiet" and #order == 1
        and quietCurrent[1] == "quiet" and quietCurrent[2] == "chosen", "the owner sees the committed story in its callback")
    pulse()
    check(#heard == 1 and heard[1].to == "one" and heard[1].event.name == "quiet", "setup delivers one story event")
    reload()
    pulse()
    check(not S.applySetup(menuRows, nil) and state(one) == "quiet" and #order == 0 and #heard == 0,
        "a saved answer cannot be replaced or run twice")
    world()
    check(S.applySetup(menuRows, "sc.x4:second") and saved().id == "sc.x4:second",
        "a translated story can move in the list without changing its ID")
    world()
    startedWith = nil
    check(S.applySetup(menuRows, "sc.x3:first") and startedWith == false and saved().content.emma == false
        and #saved().people == 4 and count(tickets) == 0, "setup activates the bound restrictions and queues the right party")

    local function reject(rows, id, reason, message)
        local accepted, code = S.applySetup(rows, id)
        check(accepted == false and code == reason and saved().state == "waiting" and S.offer()
            and #order == 0 and #heard == 0 and count(tickets) == 0 and not S.blocks("emma"), message)
    end
    world()
    reload()
    reject(menuRows, "sc.one:quiet", "scenario_not_waiting", "an earlier saved question stays available in-world")
    world({ document = { companions = {} } })
    check(not S.applySetup(menuRows, nil) and saved() == nil, "setup does not create a question in an existing world")
    world()
    reject(menuRows, "sc.two:hurt", "scenario_not_found", "a story refused at the seal cannot start")
    world()
    reject(menuRows, "sc.x5:first", "scenario_not_found", "a story first listed at the seal cannot start from setup")
    world()
    limit = 3
    reject(menuRows, "sc.x3:first", "companion_limit_reached", "setup rechecks the final companion limit")
    check(not S.applySetup(menuRows, nil) and S.choose(nil), "setup is spent after a refusal and the fallback still works")
    world()
    refuseWrites = true
    reject(menuRows, "sc.one:quiet", "save_storage_unavailable", "a failed write leaves the story unstarted")
    world()
    local field = Host.save.field("scenario", { depth = 4, entries = 64 })
    S.bindHost(field, function() return false end)
    reject(menuRows, "sc.one:quiet", "scenario_not_found", "a missing owner cannot start from setup")
    S.bindHost(field, Host.peopleOwnerPresent)

    local function changed(name, edit)
        world()
        local rows = assert(SC.StableValue.copyStrict(menuRows))
        edit(rows[5], rows)
        reject(rows, "sc.x3:first", "scenario_not_found", "setup rejects a changed " .. name)
    end
    changed("label", function(row) row.label = "Someone else" end)
    changed("description", function(row) row.description = "Different plans." end)
    changed("party size", function(row) row.people = 2 end)
    changed("restriction", function(row) row.content[1] = "households" end)
    changed("restriction count", function(row) row.content[13] = "emma" end)
    changed("row shape", function(row) row.other = true end)
    changed("list with duplicate ID", function(row, rows) rows[1] = row end)
end

-- The add-on debug menu's Offer the story choice again (0.27.477).
local debugMode = false
function isDebugEnabled() return debugMode end
world({ document = { companions = {} } })
check(select(2, state(one)) == "not_offered" and select(2, S.debugOffer()) == "debug_mode_required"
    and saved() == nil and not S.offer(), "outside debug mode an old world isn't asked")
debugMode = true
check(S.count() == 8 and S.debugOffer() == true and S.offer() and saved().state == "waiting"
    and select(2, state(one)) == "waiting", "in debug mode it is, at once: " .. S.count())
check(S.choose("sc.two:pair") == true and select(2, S.debugOffer()) == "story_starting"
    and saved().state == "chosen", "not again while the story's people are on the way")
pulse(6, 5000)
check(count(people) == 2 and #heard == 1, "they come")
local second = count(tickets)
check(S.debugOffer() == true and saved().state == "waiting" and saved().people == nil and S.offer(),
    "then the question can come again")
check(S.choose("sc.two:pair") == true, "and the same story picked")
pulse(6, 5000)
check(count(people) == 2 and count(tickets) == second and #heard == 2
    and heard[2].event.people[1].outcome == "spawned", "the people who are here already are not made twice: "
    .. count(people) .. " " .. count(tickets) .. " " .. #heard)
check(S.debugOffer() == true and S.choose(nil) == true and saved().state == "none" and S.debugOffer() == true
    and S.offer(), "also after choosing none")
world({ modData = { LF_AddonsV1 = { schema = 9, addons = {} } } })
check(select(2, S.debugOffer()) == "save_storage_unavailable" and not S.offer(), "not when the answer couldn't be saved")

-- A real story and asynchronous choice. Substitute only the final physical
-- house check and the native item, inventory and worn-location interfaces.
local function clothingCases()
    local id = "sc.x4:first"
    check(SC.StoryOutfit.invalidItem({ "Base.Bandage" }) == 1
        and SC.StoryOutfit.invalidItem({ "Base.Shirt_Denim", "Base.Shirt_FormalWhite" }) == 2,
        "reject a non-garment or repeated slot at bind")
    local admission, factory, previous = SC.StoryAdmission, instanceItem, getSpecificPlayer
    local pending, active
    SC.StoryAdmission = {
        begin = function(entry, commit, reject)
            pending = { commit = commit, reject = reject }
            return true
        end,
        recover = function() end, reset = function() pending = nil end,
        busy = function() return pending ~= nil end,
    }
    local function finish()
        local commit = pending.commit
        pending = nil
        return commit({ people = { { x = 2, y = 3, z = 1 }, { x = 3, y = 2, z = 1 },
            { x = 4, y = 3, z = 1 }, { x = 3, y = 4, z = 1 } } })
    end
    local function item(kind, location)
        return {
            getFullType = function() return kind end, getBodyLocation = function() return location end,
            IsClothing = function() return location ~= "base:back" end,
            getContainer = function(self) return self.root end,
        }
    end
    local function wardrobe(fault)
        local player = { made = 0, adds = 0, writes = 0 }
        local root, worn, held, contents = {}, {}, {}, {}
        player.root, player.worn = root, worn
        local function put(kind, location, equipped)
            local v = item(kind, location)
            root[v], v.root = true, root
            if equipped then worn[location] = v end
            return v
        end
        player.pants = put("Base.Trousers", "base:pants", true)
        player.top = put("Base.Tshirt", "base:tshirt", true)
        player.bag = put("Base.Bag", "base:back", true)
        player.bag.contents = { contents }
        player.shoes = put("Base.Shoes_TrainerTINT", "base:shoes", true)
        player.loose = put("Base.Shirt_FormalWhite", "base:shirt", false)
        function root:contains(v) return self[v] == true end
        function root:getFirstTypeRecurse(kind)
            if fault == "nested" then return item(kind, clothing[kind]) end
            for v in pairs(root) do if type(v) == "table" and v:getFullType() == kind then return v end end
        end
        function root:AddItem(v)
            player.adds = player.adds + 1
            v.root, self[v] = self, true
            if fault == "add" then error("after addition") end
            return v
        end
        function root:Remove(v) self[v], v.root = nil, nil end
        function root:setDrawDirty() end
        function player:getInventory() return root end
        function player:isDead() return false end
        function player:getPrimaryHandItem() return fault == "held" and self.pants or held end
        function player:getSecondaryHandItem() end
        function player:getWornItem(location) return worn[location] end
        function player:isEquippedClothing(v) return worn[v:getBodyLocation()] == v end
        function player:getWornItems()
            local rows = {}
            for _, v in pairs(worn) do rows[#rows + 1] = v end
            local group = { isExclusive = function(_, a, b)
                return a == "base:shirt" and (b == "base:tshirt" or fault == "bag" and b == "base:back")
            end }
            return { getBodyLocationGroup = function() return group end, size = function() return #rows end,
                get = function(_, index)
                    local v = rows[index + 1]
                    return { getLocation = function() return v:getBodyLocation() end, getItem = function() return v end }
                end }
        end
        function player:removeWornItem(v)
            self.writes = self.writes + 1
            worn[v:getBodyLocation()] = nil
        end
        function player:setWornItem(location, v)
            self.writes = self.writes + 1
            if fault == "silent" and v == self.loose then return end
            worn[location] = v
            if fault == "wear" and v == self.created then error("after wearing") end
        end
        function player:resetModelNextFrame() end
        instanceItem = function(kind)
            player.duringCommit = saved().state == "chosen" and not siteStart
            player.made = player.made + 1
            player.created = item(kind, clothing[kind])
            return player.created
        end
        function player:originals()
            return root[self.top] and root[self.pants] and root[self.bag] and root[self.loose] and root[self.shoes]
                and worn["base:back"] == self.bag and self.bag.contents[1] == contents and worn["base:shoes"] == self.shoes
        end
        function player:unchanged()
            return self:originals() and worn["base:pants"] == self.pants and worn["base:tshirt"] == self.top
                and not worn["base:shirt"] and (not self.created or not root[self.created])
        end
        return player
    end
    local function begin(fault)
        world()
        active = wardrobe(fault)
        getSpecificPlayer = function(index) if index == 0 then return active end end
        siteStart = nil
    end
    for _, name in ipairs({ "player", "partner", "clothes" }) do
        begin()
        local rows = assert(SC.StableValue.copyStrict(menuRows))
        if name == "clothes" then rows[7].outfit.clothes[1] = "Base.Shirt_Denim"
        else rows[7].outfit[name] = "Something else" end
        check(not S.applySetup(rows, id, true) and not pending and not active.created, "different outfit " .. name)
    end
    begin()
    check(S.applySetup(menuRows, nil, true) and active:unchanged() and active.made == 0,
        "normal play cannot wear a story outfit")
    for _, path in ipairs({ "keep", "fallback", "decline", "store", "reset", "replacement" }) do
        begin()
        local original = active
        if path == "fallback" then assert(S.choose(id, true)) else assert(S.applySetup(menuRows, id, path ~= "keep")) end
        check(active:unchanged() and active.made == 0, "choosing never dresses before admission")
        if path == "decline" then pending.reject(id, "site_unsafe")
        elseif path == "reset" then reload()
        elseif path == "store" then refuseWrites = true; assert(not finish())
        else
            if path == "replacement" then active = wardrobe() end
            assert(finish())
        end
        check(original:unchanged() and original.made == 0 and active:unchanged() and active.made == 0,
            "preserve clothes on " .. path)
    end
    for _, fault in ipairs({ "nested", "held", "bag", "add", "silent", "wear" }) do
        begin(fault)
        assert(S.applySetup(menuRows, id, true))
        check(finish() and active:unchanged() and saved().state == "chosen" and siteStart.calls == 1,
            "keep the story and restore exact gear after " .. fault)
        if fault == "bag" or fault == "nested" or fault == "held" then
            check(active.adds == 0 and active.writes == 0, "preflight avoids touching " .. fault)
        else
            check(active.adds == 1 and (fault == "add" or active.writes > 0), "fault actually reached " .. fault)
        end
    end
    begin()
    assert(S.applySetup(menuRows, id, true))
    check(finish() and active:originals() and active.made == 1 and active.adds == 1
        and active.worn["base:pants"] == active.created and active.worn["base:shirt"] == active.loose
        and not active.worn["base:tshirt"] and siteStart.calls == 1, "only missing clothing created after consent")
    check(active.duringCommit, "dressing occurs after recording the answer and before the story callback")
    active:removeWornItem(active.created)
    active:setWornItem("base:pants", active.pants)
    local writes = active.writes
    for n = 1, 2 do
        reload()
        check(active.writes == writes and active.made == 1 and active.worn["base:pants"] == active.pants
            and not S.applySetup(menuRows, id, true), "manual clothing change survives reload " .. n)
    end
    SC.StoryAdmission, instanceItem, getSpecificPlayer, siteStart = admission, factory, previous, nil
end
clothingCases()

-- Only the physical check is substituted. Registration, persistence,
-- scenario commitment, person requests and delivery use the real modules.
local function siteCases()
    local id, pending, denied, resume, explained = "sc.x4:first"
    local begins, recoveries, resets = 0, 0, 0
    local admission, ui = SC.StoryAdmission, SC.ScenarioUI
    SC.ScenarioUI = { explainRejection = function(which) explained = which end }
    SC.StoryAdmission = {
        begin = function(entry, commit, reject)
            begins = begins + 1
            if denied then return false, denied end
            assert(not pending)
            pending = { entry = entry, commit = commit, reject = reject }
            return true
        end,
        recover = function(reject)
            recoveries = recoveries + 1
            if resume then reject(id, resume) end
        end,
        busy = function() return pending ~= nil end,
        reset = function() resets, pending = resets + 1, nil end,
    }
    local function row()
        for _, item in ipairs(S.offer() or {}) do if item.id == id then return item end end
    end
    local function plan()
        return { people = { { x = 2, y = 3, z = 1 }, { x = 3, y = 2, z = 1 },
            { x = 4, y = 3, z = 1 }, { x = 3, y = 4, z = 1 } } }
    end
    local function waiting()
        return saved().state == "waiting" and select(2, state(siteOwner)) == "waiting"
            and not siteStart and not siteEvent and not S.blocks("emma") and #tickets == 0
    end
    world()
    local live = row()
    check(live and live.site == "Upstairs" and live.siteKey == "0:0:7:7:3:3:1:3:15:bedroom"
        and live.siteKey == menuRows[7].siteKey and menuRows[7].site == live.site and not live.reason,
        "the bound offer retains the original house, approach and translated label")
    for _, name in ipairs({ "site", "siteKey" }) do
        world()
        local rows = assert(SC.StableValue.copyStrict(menuRows))
        rows[7][name] = "different"
        local accepted, why = S.applySetup(rows, id)
        check(not accepted and why == "scenario_not_found" and waiting() and begins == 0,
            "setup rejects changed " .. name .. " before moving")
    end
    world()
    denied = "home_not_a_house"
    local ok, why = S.choose(id)
    check(not ok and why == denied and explained == id and row().reason == denied and waiting(),
        "an immediate refusal explains and blocks the house")
    denied, explained = nil, nil
    check(not S.choose(id) and begins == 1 and S.choose(nil), "a blocked site cannot loop and normal play still works")

    world()
    check(S.applySetup(menuRows, id) and pending and pending.entry.id == id and pending.entry.site.at.x == 3
        and pending.entry.site.approach.y == 15 and pending.entry.site.room == "bedroom",
        "the actual queued entry owns both copied site positions")
    pulse(2)
    check(waiting() and S.offer() == nil and S.keepsVisitorAway(), "an inspection publishes no offer, answer, people or switches")
    check(select(2, siteOwner.content.get("emma")) == "scenario_not_chosen"
        and select(2, siteOwner.content.set("emma", true)) == "scenario_not_chosen",
        "no content control is active during the house check")
    check(select(2, S.choose(nil)) == "scenario_not_waiting" and not S.choose(id)
        and select(2, S.debugOffer()) == "story_starting" and not S.applySetup(menuRows, nil)
        and begins == 2 and waiting(), "a running inspection cannot be replaced by another choice")
    pending.reject(id, "site_unsafe")
    pending = nil
    check(explained == id and row().reason == "site_unsafe" and not S.choose(id)
        and waiting() and S.choose("sc.one:quiet"), "a refused inspection leaves other stories usable")

    world()
    local before = begins
    reload()
    check(recoveries == 1 and row().reason == "site_interrupted" and select(2, S.choose(id)) == "site_interrupted"
        and begins == before and waiting(), "a saved question never starts a new site transfer")
    world({ document = { companions = {} } })
    check(S.debugOffer() and row().reason == "site_interrupted" and not S.choose(id)
        and begins == before and waiting(), "a debug question in an existing world cannot move anyone")
    world()
    assert(S.choose(id))
    resume, explained = "site_explored", nil
    local resetBefore = resets
    reload()
    check(not pending and resets == resetBefore + 1 and recoveries == 2 and explained == id
        and row().reason == resume and not S.choose(id) and waiting(), "reset releases the prior check and recovery explains the saved refusal")
    resume = nil

    world()
    assert(S.choose(id))
    pending.reject(id, "site_interrupted", true)
    pending = nil
    check(waiting() and not S.offer() and not S.choose(nil) and not S.debugOffer(),
        "an unresolved return keeps the picker closed even after inspection stops")

    local field = Host.save.field("scenario", { depth = 4, entries = 64 })
    local function refusedCommit(label, reason, edit)
        world()
        assert(S.choose(id))
        local entry, approved = pending.entry, plan()
        local disabled = edit(entry, approved)
        local accepted, code = pending.commit(approved)
        if disabled then disabled.disabled.scenarios = nil end
        refuseWrites, limit = false, 16
        S.bindHost(field, Host.peopleOwnerPresent)
        pending = nil
        check(not accepted and code == reason and waiting(), "site commit rechecks " .. label)
    end
    refusedCommit("enabled", "scenario_not_found", function(entry)
        for _, owner in ipairs(Host.ordered()) do
            if owner.id == entry.owner then
                Host.disable(owner, "scenarios", "test")
                return owner
            end
        end
    end)
    refusedCommit("owner", "scenario_not_found", function() S.bindHost(field, function() return false end) end)
    refusedCommit("companion limit", "companion_limit_reached", function() limit = 3 end)
    refusedCommit("storage", "save_storage_unavailable", function() refuseWrites = true end)
    refusedCommit("missing plan", "site_unsafe", function(_, p) p.people = nil end)
    refusedCommit("missing post", "site_unsafe", function(_, p) p.people[4] = nil end)
    refusedCommit("extra post", "site_unsafe", function(_, p) p.people[5] = { x = 2, y = 4, z = 1 } end)
    refusedCommit("whole coordinates", "site_unsafe", function(_, p) p.people[4].x = 3.5 end)

    -- Another arrival can claim a key after the question but before the site commits.
    world()
    assert(S.choose(id))
    do
        local who = person("relative", { how="appear", recruited=true, at={ x=2, y=3, z=0 }, relationship="family" })
        local made, code, why = siteOwner.people.spawn(who)
        check(not made and code == "spawn_invalid" and why == "relationship" and #tickets == 0,
            "ordinary public spawns cannot claim a story family bond")
        who.storyStart = true
        made, code, why = siteOwner.people.spawn(who)
        check(not made and code == "spawn_invalid" and why == "storyStart" and #tickets == 0,
            "a request field cannot opt into story-only relationships")
    end
    local request = assert(siteOwner.people.spawn(person("d", { how = "appear",
        recruited = true, at = { x = 2, y = 3, z = 0 } })))
    P.pulse()
    local already = P.find("sc.x4", "d")
    check(already and P.spawnStatus(request) == "spawned" and joined().d.id == already,
        "the owner's other arrival really holds the last party key")
    local used, reason = pending.commit(plan())
    pending = nil
    check(not used and reason == "spawn_key_taken" and saved().state == "waiting" and not siteStart
        and not S.blocks("emma") and #tickets == 1 and P.find("sc.x4", "d") == already,
        "a claimed key refuses the site without adopting or replacing an existing person")

    world()
    upstairs, player.z = "loaded", 1
    assert(S.choose(id))
    local accepted, approved = pending.commit, plan()
    check(accepted(approved) and siteStart and siteStart.calls == 1 and siteStart.name == "first"
        and siteStart.state == "chosen" and siteStart.context == "first" and siteStart.saved == "chosen",
        "the site callback sees the saved, committed answer exactly once")
    pending = nil
    approved.people[1].x = 6
    check(not accepted(plan()) and siteStart.calls == 1 and not siteEvent and #tickets == 0,
        "the commit is single-use and arrivals wait for a pulse")
    local function protected()
        local handle, code, path = siteOwner.people.spawn(person("d", { how = "appear",
            recruited = true, at = { x = 5, y = 3, z = 1 } }))
        return not handle and code == "spawn_key_taken" and path == "key" and #tickets == 0
    end
    check(protected() and not S.reservesPerson("sc.one", "d") and not S.reservesPerson("sc.x4", "other"),
        "the public spawn call cannot claim an owner's pending site key")
    local record = assert(field.read())
    check(record.site == true and #record.people == 4 and record.people[1].at.x == 2
        and count(record.content) == 12 and S.blocks("emma"), "all four nested posts and twelve restrictions fit the real field")
    local original = assert(SC.StableValue.copyStrict(modData))
    local square = cell:getGridSquare(2, 3, 1)
    square.solid = true
    pulse()
    check(#tickets == 0 and saved().people[1].reason == "square_unsafe" and saved().people[1].at.x == 2,
        "a blocked saved post waits without falling back near the player")
    reload()
    check(recoveries == 2 and S.current() == id and not S.offer() and siteStart.calls == 1,
        "a committed site does not repeat admission or its callback")
    check(protected(), "the key remains reserved after reload before arrivals")
    upstairs, square.solid = true, false
    pulse(1, 5000)
    check(#tickets == 0 and saved().people[1].reason == "square_unsafe",
        "an incomplete three-tile radius around the upstairs post cannot admit a person")
    upstairs = "loaded"
    pulse(12, 5000)
    check(#tickets == 4 and count(people) == 4 and siteEvent and siteEvent.calls == 1 and #siteEvent.event.people == 4
        and saved().told and not walked[1], "the exact party arrives with one event and no walk-ins")
    check(tickets[1].profile.setup.appearance.clothes[1].type == "Base.Shirt_Denim",
        "the companion receives the declared clothing independently of player consent")
    check(not S.reservesPerson("sc.x4", "d"), "the registry owns each key after joining")
    for index, at in ipairs(plan().people) do
        local person = saved().people[index]
        local actor = joined()[person.key].actor
        check(actor.square == cell:getGridSquare(at.x, at.y, at.z) and person.at.x == at.x
            and person.at.y == at.y and person.at.z == at.z and person.state == "joined",
            "the person retains the precise upstairs tile " .. index)
    end
    reload()
    pulse(2)
    check(siteStart.calls == 1 and siteEvent.calls == 1 and #tickets == 4 and saved().told,
        "the site event and people stay settled after another cold load")

    local function malformed(label, change)
        local copy = assert(SC.StableValue.copyStrict(original))
        local answer = copy.LF_AddonsV1.scenario
        change(answer, answer.people[4].at)
        world({ modData = copy, document = {} })
        pulse(4)
        check(select(2, S.current()) == "not_offered" and #tickets == 0 and saved() == answer
            and not S.blocks("emma"), "damaged site record stays untouched with " .. label)
    end
    malformed("a missing post", function(answer) answer.people[4].at = nil end)
    malformed("a non-table post", function(answer) answer.people[4].at = "north" end)
    malformed("a fractional coordinate", function(_, at) at.y = 2.5 end)
    malformed("an invalid floor", function(_, at) at.z = 32 end)
    malformed("an unexpected key", function(_, at) at.spare = true end)
    malformed("no site marker", function(answer) answer.site = nil end)
    malformed("a malformed site marker", function(answer) answer.site = 1 end)
    upstairs, player.z, SC.StoryAdmission, SC.ScenarioUI = false, nil, admission, ui
end
siteCases()

-- A disabled add-on's stories are not listed; with none left, no question.
world()
local function recordOf(wanted)
    for _, candidate in ipairs(Host.ordered()) do if candidate.id == wanted then return candidate end end
end
Host.disable(recordOf("sc.one"), "scenarios", "test")
check(not S.applySetup(menuRows, "sc.one:quiet") and saved().state == "waiting" and #order == 0,
    "disabling the owner after setup leaves the in-world choice open")
offer = S.offer()
check(#offer == 6 and offer[1].id == "sc.two:pair" and S.choose("sc.one:quiet") == false,
    "a disabled add-on's stories are neither listed nor picked")
check(select(2, one.scenarios.current()) == "api_unavailable", "and it can't read the answer")
check(S.choose("sc.x3:first") and S.blocks("emma"), "story active before disabling")
Host.disable(recordOf("sc.x3"), "scenarios", "test")
check(not S.blocks("emma") and select(2, contentOwner.content.get("emma")) == "api_unavailable"
    and saved().content.emma == false, "scope disable pauses without clearing the choice")
world()
for index = 3, 6 do Host.disable(recordOf("sc.x" .. index), "scenarios", "test") end
Host.disable(recordOf("sc.two"), "scenarios", "test")
check(S.offer() == nil and select(2, S.current()) == "not_offered" and F.wants(),
    "with no story left there is no question, and the first visitor doesn't wait")
check(S.count() == 0 and select(2, S.debugOffer()) == "no_stories", "nor from the debug menu")
do
    F.reset()
    local original, restoring = SC.StoryAdmission, true
    SC.StoryAdmission = { busy = function() return restoring end, reset = function() end,
        recover = function(refuse) refuse(nil, "site_interrupted", true) end }
    check(not F.wants(), "a first visitor waits during a return even without a story owner")
    restoring = false
    S.start()
    check(not F.wants(), "a first visitor waits if recovery must resume later")
    SC.StoryAdmission = original
end
-- LF's own stories: offered in the new-game menu, never asked about.
do
    local original, asked, back = SC.StoryAdmission, nil, nil
    SC.StoryAdmission = { busy = function() return asked ~= nil end, reset = function() asked = nil end,
        recover = function() back = true end,
        begin = function(entry, commit, refuse) asked = { entry = entry, commit = commit, refuse = refuse } return true end }
    local wing, runs, id = {}, 0, "living-fellows:own"
    local function own(name)
        return { own = true, id = "living-fellows:" .. name, owner = Host.STORY_OWNER, name = name, label = "Own", description = "Words.",
            people = { { key = "marla", how = "appear", identity = { gender = "female" } } }, content = { survivors = false },
            site = { label = "There", at = { x = 1, y = 1, z = 1 }, approach = { x = 9, y = 9, z = 1 }, wing = wing },
            siteKey = "there", enabled = function() return true end, run = function() runs = runs + 1 end }
    end
    local row = { id = id, label = "Own", description = "Words.", people = 1, content = { "survivors" }, site = "There", siteKey = "there" }
    SC.BroadcastStory = { rows = function() return { row } end }
    check(S.define(own("own")), "an own story has room beside eight from add-ons")
    check(S.define(own("second")) and select(2, S.define(own("third"))) == "scenario_limit_reached", "two at most")
    world()
    local rows = S.preview()
    check(rows[#rows] == row, "the menu lists it last")
    check(saved() == nil and not S.offer() and select(2, S.current()) == "not_offered" and F.wants()
        and S.count() == 0, "a world that didn't pick it is not asked, keeps nothing and has its visitor")
    check(S.applySetup(rows, nil) and saved() == nil and not S.offer(), "normal play leaves no trace")
    world()
    check(S.applySetup(rows, id) and saved().state == "waiting" and asked.entry.site.wing == wing and not F.wants(),
        "a choice is saved before the journey, with its own check")
    reload()
    check(back == true, "an interrupted journey finds its way back after a reload")
    world()
    assert(S.applySetup(rows, id))
    local refuse = asked.refuse asked = nil refuse(id, "home_unloaded")
    check(S.offer() and S.offer()[1].reason == "home_unloaded", "a refusal is explained and asks again")
    check(S.choose(nil) and saved().state == "none", "then normal play can be picked")
    world()
    assert(S.applySetup(rows, id))
    local commit = asked.commit asked = nil
    check(commit({ player = { x = 1, y = 1, z = 1 }, people = { { x = 2, y = 1, z = 1 } } }) and saved().id == id
        and runs == 1 and S.blocks("survivors") and not S.blocks("bandits"), "the story begins and keeps the others away")
    check(Host.peopleOwnerPresent(Host.STORY_OWNER) == true, "its people always have an owner")
    SC.StoryAdmission, SC.BroadcastStory = original, nil
end
debugMode = false
world()
check(saved() == nil, "and a new world without stories keeps no record")

SCBridge = previousBridge
print = realPrint
print("API_SCENARIOS_PASS checks=" .. checks)
