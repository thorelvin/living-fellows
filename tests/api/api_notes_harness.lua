-- SPDX-License-Identifier: MIT
-- Stock Kahlua with fixture items, the public facade, real custody and real trade.
local SC = LivingFellows
local H, F, N = SC.ApiHost, SC.TestFixture, SC.Notes
local store, written, hours = {}, 0, 122.5
local read, visits = {}, 0
local square = F.makeSquare(10620, 9800, 0)
local player = F.actor("player", 10620, 9800, { className = "IsoPlayer" })
local mate = F.actor("sc-note-mate", 10620, 9800)
local P, M = player:getInventory(), mate:getInventory()
function getGameTime() return { getWorldAgeHours = function() return hours end } end
function getSpecificPlayer() return player end
function getPlayer() return player end
function player:isPrintMediaRead(id)
    visits = visits + 1
    return read[id] == true
end
function require(name) if name == "LivingFellowsAPI" then return SC.API end end
ModData = {
    get = function(key) return store[key] end,
    add = function(key, value)
        store[key], written = value, written + 1
    end,
}

local formats = { ["Base.Note"] = true, ["Base.LetterHandwritten"] = true, ["Base.Photo"] = true,
    ["Base.Notebook"] = true, ["Base.Magazine"] = true }
local nextNativeId = 1
local function material(kind)
    if not formats[kind] and kind ~= "Base.Apple" then return nil end
    local value = F.item(kind, formats[kind] and "Literature" or "Food")
    local nativeId = nextNativeId
    nextNativeId = nextNativeId + 1
    function value:getID() return nativeId end
    function value:setID(id) nativeId = id end
    function value:canBeWrite() return kind == "Base.Notebook" end
    function value:getCategory() return formats[kind] and "Literature" or "Food" end
    function value:setName(name) self.name = name end
    function value:setCustomName(flag) self.customName = flag end
    function value:getName() return self.name end
    function value:getDisplayName() return self.name end
    function value:getLvlSkillTrained() return 0 end
    function value:getLearnedRecipes() return {} end
    function value:getNumberOfPages() return 8 end
    function value:getSkillTrained() return nil end
    value.name = "Original"
    value:getModData().literatureTitle = "Original"
    return value
end
instanceItem = material
InventoryItemFactory = { CreateItem = material }
function getScriptManager()
    return { FindItem = function(_, kind)
        if not formats[kind] and kind ~= "Base.Apple" then return nil end
        return { getFullName = function() return kind end }
    end }
end
UIFont = { FromString = function(font) return font end }
function getTextManager()
    return {
        MeasureStringX = function(_, font, text) return #text * (font == "SdfCaveat" and 19 or 23) end,
        getFontHeight = function() return 42 end,
    }
end
function getText(text) return (text:gsub("%%%%", "%%"):gsub("<br>", "\n"):gsub("<BR>", "\n")) end

local function denied(code, path, result, reason, field)
    assert(not result and reason == code and field == path, "expected " .. code .. "/" .. tostring(path)
        .. " but got " .. tostring(reason) .. "/" .. tostring(field))
end
local function addon(name, version)
    return assert(SC.API.addon { id = "note." .. name, name = name, version = "1", api = version or "1.4" })
end
local owner, other, old = addon("first"), addon("other"), addon("old", "1.3")
assert(not old.notes and not old.events.on("note.read", function() end))
local events, foreign = {}, {}
assert(owner.events.on("game.ready", function() events[#events + 1] = "ready" end))
assert(owner.events.on("note.read", function(event) events[#events + 1] = event end))
assert(other.events.on("note.read", function(event) foreign[#foreign + 1] = event end))

local cyrillic = string.char(1071)
local authored = "UI_The road is 100% clear. <east> ^ north, south: stop.\r\n\r\n"
    .. string.char(1044, 1086, 32, 1074, 1089, 1090, 1088, 1077, 1095, 1080, 33)
local function definition(name, item, body, look)
    return { name = name, title = "100% certain", text = body or authored, item = item, look = look }
end

local function queue(handle, value) return handle.notes.define(value) end
denied("note_invalid", "definition", queue(owner, true))
denied("note_invalid", "definition", queue(owner, setmetatable({}, {})))
local invalid = {
    { "name", "Wrong" }, { "title", string.rep("x", 81) }, { "title", "a\nb" },
    { "text", string.rep(cyrillic, 1501) }, { "text", "\n\r\n " }, { "text", "a\tb" },
    { "look", "printed" }, { "item", "Apple" }, { "extra", false },
}
for _, row in ipairs(invalid) do
    local value = definition("bad")
    value[row[1]] = row[2]
    local result, reason, path = queue(owner, value)
    assert(not result, "accepted invalid " .. row[1] .. " of length " .. tostring(#tostring(row[2]))
        .. " first unit " .. tostring(string.byte(tostring(row[2]), 1)))
    denied("note_invalid", row[1], result, reason, path)
end
assert(not SC.StableValue.isAddonText("a\nb", 80))
local first = definition("letter", "Base.LetterHandwritten")
assert(queue(owner, first))
first.text = "A mutation after registration"
assert(queue(other, definition("letter", nil, "Another note.", "typed")))
assert(queue(owner, definition("late", nil, "Read while the definition was away.")))
assert(queue(owner, definition("book", "Base.Magazine")))
assert(queue(owner, definition("photo", "Base.Photo")))
assert(queue(owner, definition("full", nil, string.rep(cyrillic, 1500))))
assert(queue(owner, definition("lines", nil, string.rep("short line\n", 79) .. "short line")))
assert(queue(owner, definition("long", nil, string.rep("W", 3000))))
local pair = string.char(55357, 56832)
-- A supplementary code point occupies two UTF-16 units and four UTF-8 bytes.
denied("note_invalid", "text", queue(owner, definition("wide_over", nil, string.rep(pair, 751))))
denied("note_invalid", "text", queue(owner, definition("wide_double", nil, string.rep(pair, 1500))))
assert(queue(owner, definition("wide", nil, string.rep(pair, 750))))
assert(queue(owner, { name = "odd_title", title = "Turn here <br> now", text = "Body" }))
assert(queue(owner, definition("writable", "Base.Notebook")))
assert(queue(owner, definition("other_item", "Base.Apple")))
assert(queue(owner, definition("missing_item", "Base.NoSuchItem")))
assert(queue(owner, definition("markup", nil, "This stock escape becomes a line break: <br>")))
assert(queue(owner, definition("missing_key", nil, { translate = "MISSING" })))
assert(queue(owner, definition("translated", nil, { translate = "NOTE_TEXT" })))
SCBridge = { addonEnglishText = function(key) if key == "NOTE_TEXT" then return "One\nTwo" end end,
    addonLocaleText = function(key) if key == "NOTE_TEXT" then return "Uno\nDos" end end }
denied("text_key_not_found", "title", queue(owner, {
    name = "bad_title", title = { translate = "MISSING" }, text = "Body",
}))
denied("note_taken", "name", queue(owner, definition("letter")))
local overflow
for index = 1, 5 do
    local bulk = assert(SC.API.addon { id = "zzz.notes" .. index, name = "Bulk " .. index, version = "1", api = "1.4" })
    for n = 1, 64 do assert(queue(bulk, definition("n" .. n))) end
    denied("note_limit_reached", "name", queue(bulk, definition("n65")))
    overflow = bulk
end
denied("note_not_ready", nil, owner.notes.create("letter"))
denied("note_not_found", nil, owner.notes.create("missing"))
LFGuideExamples.note()

local person = { identity = { gender = "female" }, kit = { "Base.Apple", { note = "letter" } } }
local function group(name, member)
    return { name = name, kind = "household", label = "The family", members = { member } }
end
local function story(name, kit)
    return { name = name, label = "A start", description = "Start here.", people = {
        { key = "visitor", identity = person.identity, kit = kit },
    } }
end
local function folk(name, kit)
    return { name = name, where = { roadside = true }, moves = "roadside", appearance = { outfit = "Tourist" },
        identity = { gender = "female", forename = "Jean", surname = "Dunn" }, kit = kit }
end
local goodGroup = group("house", person)
local goodStory = story("start", person.kit)
local missingPerson = { identity = person.identity, kit = { { note = "missing" } } }
local cleanGroup = assert(SC.GroupDefinition.copy(goodGroup, "note.first"))
assert(cleanGroup.members[1].kit[2].note == "letter")
assert(owner.groups.define(goodGroup))
assert(other.groups.define(group("missing", missingPerson)))
assert(owner.scenarios.define(goodStory))
assert(other.scenarios.define(story("missing", missingPerson.kit)))
assert(not old.scenarios)
assert(owner.folk.define(folk("road", person.kit)))
denied("folk_definition_invalid", "kit[2]", old.folk.define(folk("road", person.kit)))
assert(other.folk.define(folk("missing", missingPerson.kit)))

-- Bind real grouped definitions and inspect the paths reported by the ledger.
H.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
H.bindFolk(SC.AddonFolk.binder(H.guard, H.isPublic13, SC.ApiDialogue, H.isPublic14))
assert(H.seal())
local function status(handle, kind, name, state, reason, path)
    local row = assert(handle.definitions.get(kind, name), kind .. "/" .. name)
    assert(row.state == state and row.reason == reason and row.fieldPath == path,
        name .. " " .. tostring(row.state) .. " " .. tostring(row.reason) .. " " .. tostring(row.fieldPath))
end
status(owner, "note", "letter", "ready")
status(owner, "note", "writable", "refused", "note_invalid", "item")
status(owner, "note", "other_item", "refused", "note_invalid", "item")
status(owner, "note", "missing_item", "refused", "note_invalid", "item")
status(owner, "note", "markup", "refused", "note_invalid", "text")
status(owner, "note", "odd_title", "refused", "note_invalid", "title")
status(owner, "note", "missing_key", "refused", "text_key_not_found", "text")
status(overflow, "note", "n64", "refused", "note_limit_reached", "name")
status(owner, "groups", "house", "ready")
status(other, "groups", "missing", "refused", "group_definition_invalid", "members[1].kit[1]")
status(owner, "folk", "road", "ready")
status(other, "folk", "missing", "refused", "folk_definition_invalid", "kit[1]")
status(owner, "scenarios", "start", "ready")
status(other, "scenarios", "missing", "refused", "scenario_invalid", "people[1].kit[1]")
denied("api_sealed", nil, queue(owner, definition("post")))
denied("note_not_ready", nil, owner.notes.create("letter"))
denied("note_not_ready", nil, owner.notes.create("writable"))
for _, record in ipairs(H.ordered()) do
    if record.id == "note.other" then
        H.disable(record, "notes", "fixture")
        denied("api_unavailable", nil, other.notes.create("letter"))
        record.disabled.notes = nil
    end
end

SC.State.active = true
SC.ApiNotes.bindHost()
N.start()
local one, copy, second = assert(owner.notes.create("letter")), assert(owner.notes.create("letter")),
    assert(other.notes.create("letter"))
local media, typed = one:getModData().printMedia, second:getModData().printMedia
assert(SC.Custody.noteProtected(second, "authored_note_handover", "note.first:letter")
    and not SC.Custody.noteProtected(one, "authored_note_handover", "note.first:letter"),
    "only the named owner may hand over a note")
assert(one ~= copy and one:getContainer() == nil and one.name == "100% certain" and one.customName
    and one:getModData().literatureTitle == nil)
assert(media ~= copy:getModData().printMedia and media.id == copy:getModData().printMedia.id
    and media.id ~= typed.id and media.id:match("^[A-Za-z0-9_]+$"))
assert(getText(media.text) == authored and getText(media.title) == "100% certain")
assert(media.text:find("100%%", 1, true) and media.title:find("100%%", 1, true)
    and media.info:find("100%%", 1, true), "stock String.format receives only escaped percent signs")
assert(media.info:find("font:SdfCaveat", 1, true) and media.info:find("paper_wrinkles_1", 1, true))
assert(typed.info:find("font:SdfRegular", 1, true) and typed.info:find("paper_stains_1", 1, true))
ItemTag = ItemTag or {}
ItemTag.UNINTERESTING, ItemTag.PICTURE, ItemTag.PICTUREBOOK = "blank", "picture", "picturebook"
function one:hasTag(tag) return tag == ItemTag.UNINTERESTING end
function player:tooDarkToRead() return false end
function player:isAsleep() return false end
local illiterate = false
function player:hasTrait() return illiterate end
CharacterTrait = CharacterTrait or {}
CharacterTrait.ILLITERATE = CharacterTrait.ILLITERATE or "illiterate"
local inspected
local stockSelect = function() error("stock skips this blank-paper item") end
ISInventoryPane = { getActualUniqueItems = function(items) return items end }
ISInventoryPaneContextMenu = { onLiteratureItems = stockSelect, readItem = function(item, index)
    assert(index == 0)
    inspected = item
end }
local menuOption = { target = { one }, onSelect = stockSelect }
N.routeInspect({ options = { menuOption } })
assert(menuOption.onSelect ~= stockSelect and ISInventoryPaneContextMenu.onLiteratureItems == stockSelect,
    "the stock option for authored blank paper uses the stock single-item action")
illiterate = true
menuOption.onSelect(menuOption.target, 0)
assert(inspected == nil, "the stock illiteracy check still applies")
illiterate = false
menuOption.onSelect(menuOption.target, 0)
assert(inspected == one, "the exact authored item was handed to the native reader")
local protectedText = string.char(8249) .. "east" .. string.char(8250) .. " " .. string.char(710) .. " north, south:"
assert((getText(media.info):gsub("%^", "")):find(protectedText, 1, true), "picture delimiters are escaped")
local function richBody(item)
    local info = getText(item:getModData().printMedia.info)
    local body
    for tag, value in info:gmatch("<([^>]+)>([^<]*)") do
        for pair in tag:gmatch("[^,]+") do assert(pair:match("^[^:]+:[^:]+$"), pair) end
        if tag:find("type:text", 1, true) then body = value end
    end
    return assert(body)
end
assert((richBody(assert(owner.notes.create("full"))):gsub("%^", "")) == string.rep(cyrillic, 1500))
local lines = richBody(assert(owner.notes.create("lines")))
local _, breaks = lines:gsub("%^", "")
assert(breaks == 79)
local long = richBody(assert(owner.notes.create("long")))
assert(long:find("^", 1, true) and (long:gsub("%^", "")) == string.rep("W", 3000))
local wide = richBody(assert(owner.notes.create("wide")))
assert((wide:gsub("%^", "")) == string.rep(pair, 750) and wide:find("^", 1, true)
    and not wide:find(string.char(55357) .. "^", 1, true), "a two-part character stays on one line")
assert(getText(assert(owner.notes.create("translated")):getModData().printMedia.text) == "Uno\nDos")

-- Only the authored version admits note references into a kit.
local originalActor = SC.Actor
SC.Actor = SC.Actor or {}
local restoreStatus, checkBridge = SC.Persistence.restoreStatus, SC.Actor.checkBridge
SC.Persistence.restoreStatus = function() return true end
SC.Actor.checkBridge = function() return true end
local arrival = { how = "appear", recruited = true, identity = person.identity, kit = person.kit,
    at = { x = 10620, y = 9800, z = 0 } }
denied("spawn_invalid", "kit[2]", SC.PeopleSetup.validate(person))
denied("spawn_invalid", "kit[2]", old.people.spawn(arrival))
arrival.kit = missingPerson.kit
denied("spawn_invalid", "kit[1]", owner.people.spawn(arrival))
SC.Persistence.restoreStatus, SC.Actor.checkBridge = restoreStatus, checkBridge
SC.Actor = originalActor
denied("spawn_invalid", "kit[1]", SC.PeopleSetup.validate(missingPerson, "note.first"))
local bound = assert(SC.PeopleSetup.validate(person, "note.first"))
assert(SC.PeopleSetup.apply(mate, bound, true))
assert(M.items[1]:getFullType() == "Base.Apple" and N.itemKey(M.items[2]) == "note.first:letter")
local traveller = F.actor("sc-visitor-note", 10620, 9800)
local travelKit = { oddball = { id = "note.first:road" } }
assert(SC.Oddballs._seedPersonalKitForTests(travelKit, traveller))
local carried = traveller:getInventory().items
assert(#carried == 2 and carried[1]:getFullType() == "Base.Apple"
    and N.itemKey(carried[2]) == "note.first:letter", "Folk receive the authored kit alongside ordinary stock")
assert(SC.Oddballs._seedPersonalKitForTests(travelKit, traveller) and #carried == 2)
local resolve = function(name) return N.reference("note.first", name) end
local C = SC.FolkDefinition
local offered = C.choiceResult({ give = { { note = "letter" } } }, {}, resolve)
assert(offered and offered.give and offered.give[1] == "note.first:letter", "the exact note is offered")
denied("folk_choice_invalid", "give[1]", C.choiceResult({ give = { { note = "absent" } } }, {}, resolve))
denied("folk_choice_invalid", "ask[1]", C.choiceResult({ ask = { { note = "letter" } } }, {}, resolve))
denied("folk_choice_invalid", nil, C.choiceResult({ give = { { note = "letter" } } }, {}))
assert(C.choiceResult({ give = { "Base.Apple" }, ask = { "Base.Apple" } }, {}))

-- The native read flag is per player. The public receipt is per world.
local task
H.events.startRuntime({ lowestStockPriority = function() return 2 end,
    register = function(_, _, _, fn) task = fn end, unregister = function() task = nil end }, function() return 0 end)
local function drain()
    for _ = 1, 20 do
        if not task then return end
        local _, _, more = task(nil, 1000)
        if not more then return end
    end
    error("events did not drain")
end
SC.Lifecycle.notify("persistence-after-restore")
H.save.reachReady()
SC.Lifecycle.notify("game.ready", {})
drain()
assert(events[1] == "ready")
local guidePaper = assert(P.items[1], "guide created paper in game.ready")
assert(guidePaper.name == "Under the porch")
SC.Lifecycle.notify("game.ready", {})
drain()
assert(#P.items == 1, "guide delivers one copy")

assert(owner.notes.readAt("letter") == nil)
local before = written
read[media.id] = true
read[guidePaper:getModData().printMedia.id] = true
N.pulse()
assert(visits <= 32)
drain()
assert(events[3] and events[3].name == "letter" and events[3].gameHour == hours and #foreign == 0, "only the owner hears the first reading")
assert(owner.notes.readAt("letter") == hours and other.notes.readAt("letter") == nil and written > before)
for _ = 1, 10 do N.pulse() end
drain()
assert(#events == 3)
SC.Lifecycle.notify("persistence-after-save")
assert(store.LF_AddonsV1.addons["yourname.porch-letter"].data.readHour == hours)
local saved = store.LF_AddonsV1
N.reset()
N.start()
hours = hours + 20
N.pulse()
drain()
assert(store.LF_AddonsV1 == saved and #events == 3 and owner.notes.readAt("letter") == 122.5)
read = {}
local previousPlayer = player
player = F.actor("replacement", 10620, 9800, { className = "IsoPlayer" })
player.isPrintMediaRead = previousPlayer.isPrintMediaRead
N.pulse()
drain()
assert(#events == 3 and owner.notes.readAt("letter") == 122.5)
player = previousPlayer

-- A loose, unread authored magazine cannot become tinder, loot or work cargo.
local book = assert(owner.notes.create("book"))
local plain = material("Base.Magazine")
ISCampingMenu = { isValidTinder = function() return true end, getFuelDurationForItem = function() return 12 end }
assert(SC.ChefHeat.supplyKind(plain, "tinder") and not SC.ChefHeat.supplyKind(book, "tinder"))
assert(SC.ChefHeat.duration(plain) == 12 and SC.ChefHeat.duration(book) == 0)
assert(SC.WorkTransport.foreignProtected(book, mate))
assert(SC.TrapCraftWork._usableForTests(mate, plain) and not SC.TrapCraftWork._usableForTests(mate, book),
    "authored paper cannot be selected as a craft input")
assert(SC.PersonalItems.isProtected(book, mate, "base_haul"))
assert(SC.Logistics._isProtected(mate, book))
assert(select(2, SC.Logistics.canTake(mate, book)) == "item_owner_unavailable")
assert(select(2, SC.Encounter._transferLoot(mate, { item = book }, {})) == "item_owner_unavailable")
local personal = SC.PersonalItems
SC.PersonalItems = nil
assert(SC.Trade._protected(mate, book), "trade respects note custody before other personal services are present")
SC.PersonalItems = personal
assert(SC.WorkTransport.foreignProtected(book, mate, nil, nil, "authored_note_sort"),
    "camp sorting cannot pick up unread paper")
assert(not SC.WorkTransport.foreignProtected(one, mate, nil, nil, "authored_note_sort"),
    "camp sorting may move a read note into marked storage")
local readActivity = SC.Downtime._readingForTests()
assert(readActivity(mate, { plain }) and not readActivity(mate, { book }),
    "companions do not read authored notes during downtime")
local body = { __class = "IsoDeadBody", items = F.inventory({ book }), modData = {} }
function body:getContainer() return self.items end
function body:getModData() return self.modData end
local corpse = SC.Production._voiceForTests()
local order = { id = "corpse-test", settings = { withBelongings = true } }
assert(select(2, corpse.candidate(body, order, mate, true, true)) == "protected_items",
    "a corpse holding a note cannot be collected for the pyre")
body.items = F.inventory({ plain })
assert(corpse.candidate(body, order, mate, true, true) == "ordinary",
    "the ordinary magazine does not stop corpse disposal")
assert(not SC.Custody.noteProtected(one, "authored_note_sort") and SC.Logistics._isProtected(mate, one))
F.registry["sc-note-mate"] = { id = "sc-note-mate", actor = mate, recruited = true, state = {}, runtime = {} }
local floorNote = assert(owner.notes.create("book"))
assert(square:AddWorldInventoryItem(floorNote, 0.5, 0.5, 0))
local zone = { kind = "sorting_floor", id = "fixture-floor", x1 = 10620, x2 = 10620,
    y1 = 9800, y2 = 9800, z = 0 }
local dutyIds, enqueue = SC.BaseLife.dutyResidentIds, SC.BaseLife.enqueueJob
SC.BaseLife.dutyResidentIds = function() return { "sc-note-mate" } end
SC.BaseLife.enqueueJob = function(spec) return spec.type == "sort_floor" end
assert(select(2, SC.FloorSort.audit({ jobs = {}, zones = { zone } })) == "no_floor_items",
    "the marked floor leaves unread paper where the author put it")
assert(square:AddWorldInventoryItem(assert(owner.notes.create("letter")), 0.5, 0.5, 0))
assert(SC.FloorSort.audit({ jobs = {}, zones = { zone } }),
    "the marked floor admits a note after the first player reading")
SC.BaseLife.dutyResidentIds, SC.BaseLife.enqueueJob = dutyIds, enqueue
assert(M:AddItem(book) and not SC.GameplayUtil.dropItem(M, square, book))
assert(book:getContainer() == M)

-- Resume after the verified floor pickup, while the shelf can still change.
do
    local worker = F.actor("sc-note-sorter", 10620, 9800)
    local bag = worker:getInventory()
    local active, destinations = SC.BaseLife.active, SC.BaseWork.floorDestinations
    local camp = { zones = { zone }, jobs = {} }
    SC.BaseLife.active = function() return camp end
    local function sorting(items)
        local job = { type = "sort_floor", id = "job:notes", assignedId = worker.id,
            target = { zoneId = zone.id, floorCargo = { zoneId = zone.id,
                itemId = items[1]:getID(), x = zone.x1, y = zone.y1, z = zone.z } } }
        local ids = {}
        for index, item in ipairs(items) do
            assert(bag:AddItem(item))
            item:getModData().LF_FloorSortJob = job.id
            ids[index] = item:getID()
        end
        if #ids > 1 then job.target.floorStack = { ids = ids } end
        camp.jobs[1] = job
        return job
    end
    local a, b = assert(owner.notes.create("letter")), assert(owner.notes.create("letter"))
    local ordinary = material("Base.LetterHandwritten")
    ordinary:setName(a:getName())
    local job = sorting({ a, ordinary, b })
    assert(SC.FloorSort.cancel(worker, job) and not job.target.floorCargo and not job.target.floorStack
        and not job.assignedId, "cancelling a sorted note releases the whole stack")
    for _, item in ipairs({ a, b }) do
        assert(bag:contains(item) and item:getContainer() == bag and not item:getWorldItem()
            and not item:getModData().LF_FloorSortJob and N.itemKey(item) == "note.first:letter",
            "cancelled notes stay with the worker without a sorting claim")
    end
    assert(not bag:contains(ordinary) and not ordinary:getModData().LF_FloorSortJob
        and SC.GameplayUtil.worldItemPresent(square, ordinary:getWorldItem()),
        "ordinary paper in the same stack returns to the floor")

    local held = assert(owner.notes.create("letter"))
    job = sorting({ held })
    worker.square = F.makeSquare(10624, 9800, 0)
    local navigation = SC.Navigation
    SC.Navigation = { requestAny = function() return true, "moving" end }
    SC.BaseWork.floorDestinations = function()
        return {}, "literature", "floor_storage_full"
    end
    local okay, why, terminal = SC.FloorSort.update(worker, {}, job)
    SC.Navigation = navigation
    assert(okay and terminal and why == "floor_storage_full" and not job.target.floorCargo
        and not job.assignedId and not held:getModData().LF_FloorSortJob and bag:contains(held)
        and not held:getWorldItem() and N.itemKey(held) == "note.first:letter",
        "full shelves release the sorting claim without dropping the note")

    local changed = assert(owner.notes.create("letter"))
    job = sorting({ changed })
    SC.BaseWork.floorDestinations = function(_, item)
        item:getModData().LF_FloorSortJob = "job:other"
        return {}, "literature", "floor_storage_full"
    end
    okay, why = SC.FloorSort.update(worker, {}, job)
    assert(not okay and why == "floor_marker_clear_failed" and job.target.floorCargo
        and changed:getModData().LF_FloorSortJob == "job:other" and bag:contains(changed),
        "a changed sorting marker cannot be cleared by the old job")
    changed:getModData().LF_FloorSortJob = job.id
    local elsewhere = F.inventory({})
    SC.BaseWork.floorDestinations = function(_, item)
        bag:Remove(item)
        assert(elsewhere:AddItem(item))
        return {}, "literature", "floor_storage_full"
    end
    okay, why = SC.FloorSort.update(worker, {}, job)
    assert(not okay and why == "floor_cargo_owner_unknown" and job.target.floorCargo
        and changed:getModData().LF_FloorSortJob == job.id and elsewhere:contains(changed),
        "a note that left the worker needs a fresh ownership check")
    SC.BaseLife.active, SC.BaseWork.floorDestinations = active, destinations
end

local function preparedCustody()
    local U = SC.GameplayUtil
    local spot = F.makeSquare(10621, 9800, 0)
    local sight, clear = U.canSee, U.isClearActorSpawnSquare
    local visible = false
    U.canSee = function(_, checked) return visible and checked == spot end
    U.isClearActorSpawnSquare = function(checked) return checked == spot end
    local stockBody = { __class = "IsoDeadBody", modData = {}, items = F.inventory({}) }
    function stockBody:getContainer() return self.items end
    function stockBody:getModData() return self.modData end
    function stockBody:setReanimateTime(value) self.reanimate = value end
    RandomizedWorldBase = { createRandomDeadBody = function() return stockBody end }
    SC.PreparedPlaces.bindHost(H.save.field("preparedPlaces", SC.PreparedPlaces.limits), H.placeOwnerPresent)
    SC.PreparedPlaces.start()
    local at = { x = 10621, y = 9800, z = 0 }
    assert(owner.places.prepare { name = "custody", things = {
        { item = "Base.Magazine", at = at }, { note = "letter", at = at }, { body = { gender = "male" }, at = at },
    } })
    SC.PreparedPlaces.pulse(100000)
    assert(owner.places.prepareStatus("custody") == "placed")
    local magazine, paper = spot.worldItems[1]:getItem(), spot.worldItems[2]:getItem()
    assert(select(2, SC.Encounter._transferLoot(mate, { item = magazine }, {})) == "item_owner_unavailable")
    local corpseRoot = { getParent = function() return stockBody end }
    assert(select(2, SC.Encounter._transferLoot(mate, { item = plain, root = corpseRoot }, {})) == "item_owner_unavailable")
    assert(select(2, SC.Logistics.canTake(mate, magazine)) == "item_owner_unavailable")
    assert(SC.PersonalItems.isProtected(magazine, mate, "base_haul"))
    assert(not SC.ChefHeat.supplyKind(magazine, "tinder") and SC.ChefHeat.duration(magazine) == 0)
    assert(not SC.TrapCraftWork._usableForTests(mate, magazine))
    assert(not readActivity(mate, { magazine }))
    local held, holdReason = SC.WorkTransport.foreignProtected(paper, mate, nil, nil, "authored_note_sort")
    assert(held and holdReason == "item_owner_unavailable", "work sorting honors the prepared-place claim")
    assert(select(2, corpse.candidate(stockBody, order, mate, false, true)) == "protected_items")
    assert(select(2, corpse.candidate(stockBody, order, mate, true, true)) == "protected_items")
    local placeZone = { kind = "sorting_floor", id = "prepared-floor", x1 = at.x, x2 = at.x, y1 = at.y, y2 = at.y, z = 0 }
    SC.BaseLife.dutyResidentIds = function() return { "sc-note-mate" } end
    SC.BaseLife.enqueueJob = function(spec) return spec.type == "sort_floor" end
    assert(select(2, SC.FloorSort.audit({ jobs = {}, zones = { placeZone } })) == "no_floor_items")
    local dropSource = F.inventory({ magazine })
    assert(not U.dropItem(dropSource, spot, magazine))
    local savedPersonal = SC.PersonalItems
    SC.PersonalItems = nil
    assert(SC.Trade._protected(mate, magazine))
    SC.PersonalItems = savedPersonal
    visible = true
    SC.PreparedPlaces.pulse(103000)
    assert(owner.places.prepareStatus("custody") == "found")
    assert(SC.FloorSort.audit({ jobs = {}, zones = { placeZone } }))
    assert(SC.ChefHeat.supplyKind(magazine, "tinder") and SC.ChefHeat.duration(magazine) == 12)
    assert(SC.TrapCraftWork._usableForTests(mate, magazine) and readActivity(mate, { magazine }))
    assert(corpse.candidate(stockBody, order, mate, true, true) == "ordinary")
    assert(not SC.WorkTransport.foreignProtected(paper, mate, nil, nil, "authored_note_sort"))
    assert(SC.Custody.noteProtected(paper) and not SC.Custody.noteProtected(magazine))
    assert(U.dropItem(dropSource, spot, magazine))
    SC.BaseLife.dutyResidentIds, SC.BaseLife.enqueueJob = dutyIds, enqueue
    U.canSee, U.isClearActorSpawnSquare = sight, clear
end
preparedCustody()

-- A receipt transfers the exact carried instance, even with another owner's
-- same-named note and a plain stock letter in the same inventory.
local original = M.items[2]
assert(M:AddItem(second) and M:AddItem(material("Base.LetterHandwritten")))
SC.GameplayUtil.canSee = function() return true end
SC.Senses.cached = function() return nil end
denied("exchange_invalid", "toPerson[1]", owner.inventory.exchange("sc-note-mate",
    { receipt = "wrong_side", toPerson = { { note = "letter" } } }))
denied("exchange_invalid", "toPlayer[1]", owner.inventory.exchange("sc-note-mate",
    { receipt = "unknown", toPlayer = { { note = "missing" } } }))
local request = { receipt = "pass_letter", toPlayer = { { note = "letter" } } }
local issued, problem = owner.inventory.exchange("sc-note-mate", request)
assert(issued == "pass_letter", tostring(problem))
assert(original:getContainer() == P and second:getContainer() == M)
assert(SC.CompanionExchange.restore(SC.CompanionExchange.export()))
local itemCount = #P.items
assert(owner.inventory.exchange("sc-note-mate", { receipt = "pass_letter", toPlayer = { { note = "letter" } } })
    == "pass_letter" and #P.items == itemCount)
denied("receipt_conflict", "receipt", owner.inventory.exchange("sc-note-mate",
    { receipt = "pass_letter", toPlayer = { { note = "book" } } }))

-- Stock reading only uses what is on the item after its add-on is gone.
local late = assert(owner.notes.create("late"))
local detached = late:getModData().printMedia
read[detached.id] = true
SC.Notes = nil
assert(getText(detached.text) == "Read while the definition was away.")
SC.Notes = N
N.reset()
N.start()
SC.Lifecycle.notify("game.ready", {})
for _ = 1, 10 do N.pulse() end
drain()
assert(events[4] == "ready" and events[5].name == "late" and events[5].gameHour == hours)
assert(owner.notes.readAt("late") == hours and #events == 5)

-- Another world starts unread. A reading is told once it is saved, with the
-- hour it was seen, and a damaged one is neither trusted nor told again.
local records, accepts = {}, false
N.bindHost(function(key)
    return {
        read = function() return records[key] end,
        write = function(value)
            if accepts then records[key] = value end
            return accepts
        end,
    }
end)
N.reset()
N.start()
read = { [media.id] = true }
records["note.first:late"] = "yesterday"
local seenAt = hours
assert(owner.notes.readAt("letter") == nil)
denied("api_unavailable", nil, owner.notes.readAt("late"))
for _ = 1, 10 do N.pulse() end
drain()
assert(#events == 5, "a reading that could not be saved was told")
hours, accepts = hours + 3, true
for _ = 1, 10 do N.pulse() end
drain()
assert(#events == 6 and events[6].name == "letter" and events[6].gameHour == seenAt
    and owner.notes.readAt("letter") == seenAt and records["note.first:late"] == "yesterday")

-- Stock creates a new literatureTitle for every Base.Magazine. The companion
-- inventory path constructs by type and detached recovery constructs by item.
do
    local persistence = SC.Persistence
    local original = assert(owner.notes.create("book"))
    local saved = assert(persistence.captureDetachedItem(original))
    local page = original:getModData().printMedia
    assert(saved.roots[1].modData.literatureTitle == nil, "the stock title was already present at capture")

    local function checkCopy(item)
        local data = item:getModData()
        local restored = data.printMedia
        assert(item ~= original and item:getFullType() == "Base.Magazine" and item:isCustomName()
            and item:getDisplayName() == original:getDisplayName() and N.itemKey(item) == "note.first:book"
            and restored and restored ~= page and restored ~= saved.roots[1].modData.printMedia
            and restored.id == page.id and restored.title == page.title
            and restored.text == page.text and restored.info == page.info,
            "restoring a companion's note changed the owner, name or printed page")
        assert(data.literatureTitle == nil, "a restored authored magazine reacquired a stock title")
    end

    local courier = F.actor("sc-note-restore", 10620, 9800)
    local bag = courier:getInventory()
    local add = bag.AddItem
    function bag:AddItem(kind)
        local item = material(kind)
        item:getModData().otherProvider = "kept"
        return add(self, item)
    end
    assert(persistence._applyInventoryForTests(courier, saved))
    assert(#bag.items == 1 and bag.items[1]:getModData().otherProvider == "kept",
        "restoring a note erased unrelated factory data")
    checkCopy(bag.items[1])

    local ordinary = material("Base.Magazine")
    ordinary:getModData().literatureTitle = "Saved issue"
    local stock = assert(persistence.captureDetachedItem(ordinary))
    assert(persistence._applyInventoryForTests(courier, stock))
    assert(#bag.items == 1 and bag.items[1]:getModData().literatureTitle == "Saved issue",
        "an ordinary magazine lost its saved stock title")

    local recovered = F.inventory({})
    local item, reason = persistence.restoreDetachedItemIn(recovered, saved, "note-restore")
    assert(item, "detached note recovery failed: " .. tostring(reason))
    assert(#recovered.items == 1 and recovered.items[1] == item and item:getContainer() == recovered)
    checkCopy(item)
    assert(persistence.verifyDetachedItem(item, saved))
    item:getModData().literatureTitle = "Unexpected issue"
    assert(not persistence.verifyDetachedItem(item, saved), "strict comparison ignored an unexpected stock title")

    -- A failed reconstruction must remove just its own copy, even if the
    -- caller did not request a durable recovery marker.
    for _, exact in ipairs({ false, true }) do
        local source = assert(persistence.captureDetachedItem(original, { preserveNativeIds = exact }))
        local prior = material("Base.Magazine")
        local inventory = F.inventory({ prior })
        local insert = inventory.AddItem
        function inventory:AddItem(candidate)
            if type(candidate) == "string" then candidate = instanceItem(candidate) end
            candidate:getModData().unexpectedField = true
            return insert(self, candidate)
        end
        local result, why, partial, _, cleaned = persistence.restoreDetachedItemIn(inventory, source)
        assert(not result and why == "restored detached item state does not match its snapshot"
            and not partial and cleaned, "a failed note reconstruction did not report verified cleanup")
        assert(#inventory.items == 1 and inventory.items[1] == prior and prior:getContainer() == inventory,
            "failed note recovery left a duplicate, exact=" .. tostring(exact))
    end
end

-- A stock photograph is a memento. An authored photograph in the same kit
-- must stay available for its owner's handover after keepsake selection.
do
    local id = "sc-note-photo"
    local courier = F.actor(id, 10620, 9800)
    F.registry[id] = { id = id, actor = courier, recruited = true, state = {}, runtime = {} }
    local kit = assert(SC.PeopleSetup.validate({
        identity = person.identity, kit = { { note = "photo" } },
    }, "note.first"))
    assert(SC.PeopleSetup.apply(courier, kit, true))
    local bag = courier:getInventory()
    local photo, ordinary = bag.items[1], material("Base.Photo")
    assert(photo:isMemento() and ordinary:isMemento() and bag:AddItem(ordinary))
    assert(SC.role("orders").restore(courier, F.registry[id]))
    local possessions = assert(F.registry[id].possessions)
    assert(not SC.PersonalItems.personalRecord(photo) and not photo:isFavorite(),
        "an authored photo became the companion's keepsake")
    local chosen = SC.PersonalItems.personalRecord(ordinary)
    assert(chosen and chosen.key == possessions.keepsake.key and ordinary:isFavorite() and #bag.items == 2,
        "the companion skipped the ordinary stock photo")
    local receipt, why = owner.inventory.exchange(id, { receipt = "pass_photo", toPlayer = { { note = "photo" } } })
    assert(receipt == "pass_photo", "the authored photo could not be handed over: " .. tostring(why))
    assert(photo:getContainer() == P, "the player did not receive the original photo")
    assert(N.itemKey(photo) == "note.first:photo", "the photo lost its note key: " .. tostring(N.itemKey(photo)))
    assert(ordinary:getContainer() == bag and bag:contains(ordinary), "the handover moved the keepsake")
    assert(#bag.items == 1 and bag.items[1] == ordinary, "the handover duplicated an item")
end
SC_TEST_REPORT = "API_NOTES_PASS"
