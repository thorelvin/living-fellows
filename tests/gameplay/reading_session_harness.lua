-- SPDX-License-Identifier: MIT
local SC, checks = LivingFellows, 0
local D, S = SC.Downtime, SC.ActionSupervisor
local function check(value, message)
    checks = checks + 1
    assert(value, "reading session " .. checks .. ": " .. message)
end
local candidate = D._readingForTests()
local _, _, _, begin, _, _, _, _, _, _, _, stateFor = D._furnitureForTests()
local quiet = { snapshot = { threatCount = 0, immediateCount = 0 } }
local function start(actor, activity)
    local accepted, why = begin(actor, stateFor(actor), activity,
        actor.commands, SC_READING_CLOCK)
    check(accepted, "reading starts: " .. tostring(why))
    return S.current(actor)
end
local function at(actor, elapsed)
    SC_READING_CLOCK = actor.visual.at + elapsed
    S.update(actor)
    return D.update(actor, nil, quiet, "read")
end
local function pages(actor, book)
    return (actor.data.SC_ReadingPages or {})[book:getFullType()] or 0
end
do
    local book = SC_READING_BOOK("Duration")
    local actor = SC_READING_ACTOR("reader:duration", { book })
    local activity = candidate(actor, { book })
    SC_READING_RANDOM.values = { 60000 }
    local callsBefore = SC_READING_RANDOM.calls
    local token = start(actor, activity)
    check(activity.durationMs == 60000
            and actor.lastIntent.durationMs == activity.durationMs,
        "the inclusive one-minute endpoint reaches the native Read request")
    check(SC_READING_RANDOM.calls == callsBefore + 1
            and SC_READING_RANDOM.low == 60000 and SC_READING_RANDOM.high == 180001,
        "a new session samples one inclusive 60000-through-180000ms duration")
    check(token.deadlines.animating > activity.durationMs,
        "the supervisor deadline outlasts the longer reading animation")
    at(actor, 6000)
    check(D.peek(actor).active == activity and pages(actor, book) == 0,
        "the former six-second endpoint gives no early page reward")
    at(actor, 13000)
    check(S.isCurrent(token) and D.peek(actor).active == activity,
        "reading survives the former twelve-second animation deadline")
    at(actor, 24000)
    check(D.peek(actor).active == activity and pages(actor, book) == 0,
        "the former twenty-four-second chapter no longer finishes reading early")
    at(actor, activity.durationMs - 1)
    check(D.peek(actor).active == activity and pages(actor, book) == 0
            and activity.durationMs == 60000 and SC_READING_RANDOM.calls == callsBefore + 1,
        "polling keeps the same session duration and never samples it again")
    at(actor, activity.durationMs)
    check(D.peek(actor).active == nil and pages(actor, book) == 5
            and S.current(actor) == nil,
        "one longer completed chapter grants the existing five-percent page increment")
    SC_READING_RANDOM.values = { 180000, 90000 }
    activity = candidate(actor, { book })
    start(actor, activity)
    check(activity.durationMs == 180000 and actor.lastIntent.durationMs == 180000
            and SC_READING_RANDOM.calls == callsBefore + 2,
        "the same reader can independently choose the inclusive three-minute endpoint next")
    at(actor, activity.durationMs - 1)
    check(D.peek(actor).active == activity and pages(actor, book) == 5,
        "the longest chapter remains active until its full three minutes end")
    at(actor, activity.durationMs)
    check(D.peek(actor).active == nil and pages(actor, book) == 10,
        "a three-minute chapter still grants one chapter of page progress")
    activity = candidate(actor, { book })
    start(actor, activity)
    check(activity.durationMs == 90000 and SC_READING_RANDOM.calls == callsBefore + 3,
        "each subsequent session samples a fresh independent duration")
    D.cancel(actor, "fixture_done")
end
do
    local configuredDuration = SC.Config.get("downtimeActivityMs")
    local previous = SC.Config._setForTests("downtimeActivityMs", 9000)
    local book = SC_READING_BOOK("Configured")
    local actor = SC_READING_ACTOR("reader:configured", { book })
    local activity = candidate(actor, { book })
    SC_READING_RANDOM.values = { 120000 }
    start(actor, activity)
    check(activity.durationMs == 120000 and actor.lastIntent.durationMs == 120000,
        "ordinary action timing does not rescale the chosen one-to-three-minute chapter")
    D.cancel(actor, "fixture_done")
    SC.Config._setForTests("downtimeActivityMs", previous)
    local writer = SC_READING_ACTOR("reader:diary")
    local callsBefore = SC_READING_RANDOM.calls
    start(writer, { kind = "write_diary", fact = {} })
    check(writer.lastIntent.durationMs == configuredDuration and SC_READING_RANDOM.calls == callsBefore,
        "the shared Read pose does not lengthen or randomize diary writing")
    D.cancel(writer, "fixture_done")
end
do
    local book = SC_READING_BOOK("Borrowed")
    local source = SC_READING_INVENTORY({ book })
    local shelf = { x = 10.5, y = 11.5, z = 0 }
    local actor = SC_READING_ACTOR("reader:borrowed")
    actor.data.SC_ReadingPages = { [book:getFullType()] = 95 }
    local activity = { kind = "read", item = book, fact = { activity = "read" },
        borrowedFrom = source, borrowedOwner = shelf }
    SC_READING_RANDOM.values = { 180000 }
    start(actor, activity)
    check(book.container == actor.inventory and actor.lastIntent.durationMs == 180000,
        "library checkout keeps the exact book for the full selected three-minute chapter")
    at(actor, 6000)
    check(book.container == actor.inventory and pages(actor, book) == 95,
        "an unfinished native chapter cannot return or credit the borrowed book early")
    at(actor, activity.durationMs)
    check(pages(actor, book) == 100 and book.container == source
            and book.data.SC_BookLoan == nil and actor.finishedTitle == book,
        "the last verified chapter returns the exact finished loan to its shelf")
end
do
    local book = SC_READING_BOOK("Danger")
    local actor = SC_READING_ACTOR("reader:danger", { book })
    start(actor, candidate(actor, { book }))
    SC_READING_CLOCK = SC_READING_CLOCK + 7000
    D.update(actor, nil, { snapshot = { immediateCount = 1 } }, "read")
    check(D.peek(actor).active == nil and S.current(actor) == nil
            and actor.visual == nil and pages(actor, book) == 0
            and book.container == actor.inventory,
        "danger immediately interrupts a long chapter without pages or lost gear")
    local nextBook = SC_READING_BOOK("Order")
    local ordered = SC_READING_ACTOR("reader:ordered", { nextBook })
    start(ordered, candidate(ordered, { nextBook }))
    ordered.commands.commandSerial = ordered.commands.commandSerial + 1
    D.update(ordered, nil, quiet, "read")
    check(D.peek(ordered).active == nil and S.current(ordered) == nil
            and ordered.visual == nil and pages(ordered, nextBook) == 0,
        "a newer player order interrupts the long chapter immediately")
end
do
    local book = SC_READING_BOOK("Illiterate")
    local picture = SC_READING_BOOK("Picture")
    picture.tags = { PICTUREBOOK = true }
    local actor = SC_READING_ACTOR("reader:illiterate", { book, picture })
    actor.traits = { [CharacterTrait.ILLITERATE] = true }
    check(candidate(actor, { book }) == nil
            and candidate(actor, { picture }).item == picture,
        "the longer session preserves existing Illiterate and picture-book eligibility")
end
do
    local book = SC_READING_BOOK("BorrowedInterrupted")
    local source = SC_READING_INVENTORY({ book })
    local shelf = { x = 10.5, y = 11.5, z = 0 }
    local actor = SC_READING_ACTOR("reader:borrowed_interrupted")
    start(actor, { kind = "read", item = book, fact = { activity = "read" },
        borrowedFrom = source, borrowedOwner = shelf })
    SC_READING_CLOCK = SC_READING_CLOCK + 6000
    D.cancel(actor, "new_player_order")
    check(book.container == actor.inventory and #source.items == 0
            and book.data.SC_BookLoan.finished == false and pages(actor, book) == 0,
        "an interrupted unfinished loan stays the exact carried book with no page credit")
end
do
    SkillBook = { Carpentry = { perk = "Carpentry", maxMultiplier1 = 3 } }
    local book = SC_READING_BOOK("Skill")
    function book:getSkillTrained() return "Carpentry" end
    function book:getLvlSkillTrained() return 1 end
    function book:getMaxLevelTrained() return 2 end
    local actor = SC_READING_ACTOR("reader:skill", { book })
    local light = 0.8
    actor.square = { x = actor.x, y = actor.y, z = actor.z }
    function actor:isLocalPlayer() return false end
    function actor.square:getLightLevel(slot)
        assert(slot == 0)
        return light
    end
    function actor:getPerkLevel() return 0 end
    function addXpMultiplier() error("downtime must not apply stock skill multipliers") end
    actor.data.SC_ReadingPages = { [book:getFullType()] = 9 }
    book:setAlreadyReadPages(60)
    local activity = candidate(actor, { book })
    SC_READING_RANDOM.values = { 60000 }
    start(actor, activity)
    local read = actor.stockRead
    check(read and read.intent.item == book and read.startPage == 9 and not actor.visual,
        "stock skill reading seeds the exact reader ledger instead of using another owner's book pages")
    SC_READING_CLOCK = read.startedAt + 9000
    check(SC_READING_SKILL_PAGES(actor, 12) and pages(actor, book) == 12,
        "verified stock pages reach the ledger before the chapter ends")
    D.update(actor, nil, quiet, "read")
    check(actor.stockRead == read and D.peek(actor).active == activity,
        "ordinary downtime polls leave the stock action in progress")
    SC_READING_CLOCK = read.startedAt + activity.durationMs
    actor.deferChapterStop = true
    D.update(actor, nil, quiet, "read")
    check(actor.stockRead == read and read.stopReason == "skill_reading_chapter_complete"
        and D.peek(actor).active == activity, "the chapter waits for the game's deferred stop")
    read.active, read.phase, read.reason = false, "failed", read.stopReason
    read.intent.observe(actor, book, "interrupted")
    actor.deferChapterStop = false
    D.update(actor, nil, quiet, "read")
    check(not actor.stockRead and D.peek(actor).active == nil and pages(actor, book) == 12
        and actor.commands.lastDowntime and actor.commands.lastDowntime.pagesBefore == 9
        and actor.commands.lastDowntime.pagesAfter == 12,
        "the chapter deadline stops the exact stock action and awards no synthetic pages")
    SC_READING_CLOCK = SC_READING_CLOCK + 1
    activity = candidate(actor, { book })
    start(actor, activity)
    check(actor.stockRead.startPage == 12 and SC_READING_SKILL_PAGES(actor, 17),
        "the following stock action restarts from the actual interrupted page")
    light = 0.1
    check(not actor:tooDarkToRead() and SC_READING_SKILL_PAGES(actor, 25),
        "detached light interruption captures the prior native page despite stock reporting clear")
    D.update(actor, nil, quiet, "read")
    check(not actor.stockRead and D.peek(actor).active == nil and pages(actor, book) == 17
        and book.container == actor.inventory and candidate(actor, { book }) == nil,
        "darkness stops reading and leaves the exact book and already-read progress intact")
    light = 0.8
    SC_READING_CLOCK = SC_READING_CLOCK + 120000
    local source = SC_READING_INVENTORY({})
    check(SC.GameplayUtil.transferItemVerified(actor.inventory, source, book), "move exact copy to shelf")
    local shelf = { x = 10.5, y = 11.5, z = 0 }
    activity = { kind = "read", item = book, fact = { activity = "read" },
        borrowedFrom = source, borrowedOwner = shelf }
    start(actor, activity)
    check(actor.stockRead.startPage == 17 and book.container == actor.inventory
        and SC_READING_SKILL_PAGES(actor, 100, "completed"),
        "early stock completion is verified for the exact borrowed book")
    D.update(actor, nil, quiet, "read")
    check(not actor.stockRead and D.peek(actor).active == nil and pages(actor, book) == 100
        and actor.commands.lastDowntime.finishedBook and book.container == source
        and book.data.SC_BookLoan == nil and actor.finishedTitle == nil,
        "natural completion ends the sitting early and returns the exact finished skill book")
    light = 0.1
    local lampLit, charge = false, 0
    local lamp = { isEmittingLight = function() return lampLit end }
    function actor:getSecondaryHandItem() return lamp end
    check(not SC.Lighting.canRead(actor), "an unpowered carried lamp does not light the page")
    lampLit = true
    check(SC.Lighting.canRead(actor), "the exact emitting held lamp permits reading a dark square")
    lampLit = false
    actor.vehicle = { getBatteryCharge = function() return charge end }
    check(not SC.Lighting.canRead(actor), "an unpowered vehicle leaves a dark page unreadable")
    charge = 0.5
    check(SC.Lighting.canRead(actor), "a passenger can read by stock vehicle power in the dark")
    local savedClimate = getClimateManager
    local daylight, outside = 0.8, true
    function getClimateManager() return { getDayLightStrength = function() return daylight end } end
    function actor.square:isOutside() return outside end
    actor.vehicle, light = nil, 0
    check(SC.Lighting.canRead(actor), "trusted outdoor daylight replaces an uncomputed zero sample")
    daylight = 0
    check(not SC.Lighting.canRead(actor), "a zero sample stays unreadable on a dark night outdoors")
    daylight, outside = 0.8, false
    check(not SC.Lighting.canRead(actor), "daylight cannot brighten a windowless interior for reading")
    outside, light = true, 0.1
    check(not SC.Lighting.canRead(actor), "a measured low outdoor value remains authoritative")
    getClimateManager = savedClimate
    SkillBook, addXpMultiplier = nil, nil
end
do
    local book = SC_READING_BOOK("Stalled")
    local actor = SC_READING_ACTOR("reader:stalled", { book })
    local activity = candidate(actor, { book })
    local token = start(actor, activity)
    actor.visual.stalled = true
    SC_READING_CLOCK = SC_READING_CLOCK + token.deadlines.animating + 1
    S.update(actor)
    check(S.current(actor) == nil and D.peek(actor).active == nil
            and actor.visual == nil and pages(actor, book) == 0,
        "a stalled long chapter still has a finite watchdog and releases ownership")
end
do
    local oldBase, oldWork = SC.BaseLife, SC.BaseWork
    local actor = SC_READING_ACTOR("reader:camp_parking", { SC_READING_BOOK("Parking") })
    local book = actor.inventory.items[1]
    actor.commands.order, actor.outside, actor.parked = "base_duty", true, true
    local camp = { id = "base:reading" }
    local calls, departure, arrived = 0, nil, false
    SC.BaseLife = {
        active = function() return camp end,
        isOutdoorSquare = function(owner) return owner.outside end,
        isInside = function(owner, zone) return zone ~= "parking" or owner.parked end,
    }
    SC.BaseWork = { approachCampShelter = function(owner, route, leavingParking)
        check(owner == actor and leavingParking and (departure == nil or departure == route),
            "parking departure uses one retained shelter route")
        calls, departure = calls + 1, route
        return not arrived, arrived and "camp_rally_reached" or "moving"
    end }
    local handled, reason = D.update(actor, nil, quiet, "read")
    check(handled and reason == "moving" and calls == 1 and actor.visual == nil,
        "being inside the camp area does not let a base-duty companion start reading in parking")

    start(actor, candidate(actor, { book }))
    D.update(actor, nil, quiet, "read")
    check(S.current(actor) == nil and D.peek(actor).active == nil and calls == 2
            and actor.visual == nil and book.container == actor.inventory and pages(actor, book) == 0,
        "an outdoor reading lease releases its pose and keeps the exact book before walking")

    actor.parked = false
    D.update(actor, nil, quiet, "read")
    check(calls == 3 and actor.visual == nil,
        "leaving the marked lot retains the route across the open forecourt")
    D.update(actor, nil, { snapshot = { immediateCount = 1 } }, "read")
    check(calls == 3, "immediate danger preempts the return to shelter")
    arrived = true
    D.update(actor, nil, quiet, "read")
    check(calls == 4 and D.peek(actor).parkingDeparture == nil,
        "a camp rally outside the lot releases outdoor-only camps to normal downtime")

    actor.parked, arrived, departure = true, false, nil
    D.update(actor, nil, quiet, "read")
    actor.parked, actor.outside = false, false
    D.update(actor, nil, quiet, "read")
    check(calls == 5 and D.peek(actor).parkingDeparture == nil,
        "entry to an indoor camp square ends the parking departure")
    SC.BaseLife, SC.BaseWork = oldBase, oldWork
end
do
    local _, _, _, _, available = D._readingForTests()
    local native, utility, oldBase = SC.NativeActions, SC.GameplayUtil, SC.BaseLife
    local originalNative = utility.copyShallow(native)
    local originalRecipeWork = SC.TrapCraftWork
    local recipes = { noteRecipeLearned = function() end }
    SC.TrapCraftWork = recipes
    local magazine = SC_READING_BOOK("Hunting", -1)
    local fishing = SC_READING_BOOK("Fishing", -1)
    local titles = { [magazine] = "MakeSnareTrap", [fishing] = "MakeFishingRod" }
    local shelf = { x = 10.5, y = 11.5, z = 0 }
    local books = {}
    for index = 1, 8 do books[index] = SC_READING_BOOK("Known" .. tostring(index), -1) end
    books[9] = magazine
    local source, storage = SC_READING_INVENTORY(books), { id = "camp:recipes" }
    local actor = SC_READING_ACTOR("reader:trapper", { fishing })
    local hours, inspections, dark = 12, 0, false
    function getGameTime() return { getWorldAgeHours = function() return hours end } end
    function actor:tooDarkToRead() return dark end
    utility.stableHash = function() return 30 end
    utility.sameFloor = function() return true end
    utility.distance = function() return 1 end
    utility.listSize = function(values) return #values end
    utility.each = function(values, limit, callback, offset)
        for i = offset + 1, math.min(offset + limit, #values) do callback(values[i], i - 1) end
    end
    SC.BaseLife = {
        isInside = function() return true end,
        resident = function(id) return id == actor.id and { role = "trapper" } or nil end,
        storageRows = function() return { storage } end,
        resolveContainer = function() return source, shelf end,
        storage = function() return storage end,
        withdrawable = function() return true end,
        availableCountExact = function() return 1 end,
    }
    recipes.recipeLiterature = function(reader, exact)
        inspections = inspections + 1
        local name = titles[exact]
        if name and reader.learned ~= name then return { name } end
    end
    recipes.isTrapRecipe = function(name) return name == "MakeSnareTrap" end
    check(available(actor, actor.inventory.items, true) == nil and inspections == 0,
        "recipe reading honors the initial per-companion stagger")
    hours, dark = 13, true
    check(available(actor, actor.inventory.items, true) == nil and inspections == 0,
        "a due pass in darkness spends no title inspections")
    hours, dark = 13.5, false
    local first = available(actor, actor.inventory.items, true)
    check(first and first.item == fishing and inspections == 8,
        "the first day checks at most eight exact candidate titles across carried and camp inventories")
    check(available(actor, actor.inventory.items, true) == nil and inspections == 8,
        "an ordinary idle poll cannot rescan recipes that in-game day")
    hours = 37.5
    local nextDay = available(actor, actor.inventory.items, true)
    check(nextDay and nextDay.item == magazine and nextDay.trapRecipeReading
        and nextDay.borrowedFrom == source, "the next bounded shelf slice favors an unknown trap recipe")

    local active
    SC_TEST_NATIVE_STARTERS.startRecipeReading = function(reader, intent)
        check(reader == actor and intent.item == magazine and intent.validate()
            and magazine.container == actor.inventory, "the native action sees the exact checked-out shelf copy")
        active = intent
        return true
    end
    native.ownsDowntimeAction = function(_, activity) return active and active.activity == activity end
    native.isWorkActive = function() return false end
    native.finishWork = function() active = nil return true end
    start(actor, nextDay)
    check(active and not actor.visual and pages(actor, magazine) == 0,
        "recipe reading uses stock work rather than a simulated chapter")
    actor.learned = titles[magazine]
    active.observe({ actor.learned })
    D.update(actor, nil, quiet, "read")
    check(not active and D.peek(actor).active == nil and magazine.container == source
        and not magazine.data.SC_BookLoan and actor.commands.lastDowntime.learnedRecipes[1] == actor.learned,
        "native proof reports knowledge and returns that same copy to the shelf")

    local lateMagazine, otherMagazine = SC_READING_BOOK("LateRecipe", -1), SC_READING_BOOK("OtherRecipe", -1)
    titles[lateMagazine], titles[otherMagazine] = "MakeSnareTrap", "MakeFishingRod"
    local largeShelfItems = {}
    for index = 1, 36 do largeShelfItems[index] = SC_READING_BOOK("Earlier" .. tostring(index), -1) end
    largeShelfItems[28] = lateMagazine
    local largeShelf = SC_READING_INVENTORY(largeShelfItems)
    local portable = SC_READING_BOOK("Ordinary")
    local reader = SC_READING_ACTOR("reader:shelf_cursor", { portable })
    SC.BaseLife.resolveContainer = function() return largeShelf, shelf end
    -- Day 9 starts a fresh search at the top of the 36-title shelf (9 * 8 % 36 == 0).
    hours, inspections = 215, 0
    available(reader, reader.inventory.items, true)
    for day = 1, 3 do
        hours = 216 + (day - 1) * 24
        local fallback = available(reader, reader.inventory.items, true)
        check(fallback and fallback.item == portable and inspections == day * 8,
            "a large shelf advances through a bounded native title budget")
    end
    hours = 288
    local afterPrefix = available(reader, reader.inventory.items, true)
    check(afterPrefix and afterPrefix.item == lateMagazine and inspections == 4 * 8,
        "a recipe beyond the 24-item collection prefix is eventually inspected")

    -- The search state is not saved. A companion that lost it on reload (here a
    -- fresh reader on day 12) starts at that day's slice, not at the top again.
    local reloaded = SC_READING_ACTOR("reader:shelf_reload", { SC_READING_BOOK("ReloadOrdinary") })
    available(reloaded, reloaded.inventory.items, true)
    hours = 289
    local resumed = available(reloaded, reloaded.inventory.items, true)
    check(resumed and resumed.item == lateMagazine,
        "a reload continues the daily shelf rotation instead of starting at the top")

    local empty = SC_READING_INVENTORY({})
    local thirdShelf = SC_READING_INVENTORY({ otherMagazine })
    local rows = { { id = "empty:1" }, { id = "empty:2" }, { id = "library:3" } }
    SC.BaseLife.storageRows = function() return rows end
    SC.BaseLife.resolveContainer = function(row) return row == rows[3] and thirdShelf or empty, shelf end
    portable = SC_READING_BOOK("OtherOrdinary")
    reader = SC_READING_ACTOR("reader:storage_cursor", { portable })
    -- Day 15 starts at the first of the three marked shelves (15 % 3 == 0).
    hours = 359
    available(reader, reader.inventory.items, true)
    hours = 360
    local firstStorages = available(reader, reader.inventory.items, true)
    check(firstStorages and firstStorages.item == portable,
        "only two shelves are searched when there is already an ordinary carried book")
    hours = 384
    local laterStorage = available(reader, reader.inventory.items, true)
    check(laterStorage and laterStorage.item == otherMagazine,
        "the next daily pass rotates through the remaining marked shelf")
    SC.BaseLife, getGameTime = oldBase, nil
    SC_TEST_NATIVE_STARTERS.replace(originalNative)
    SC.TrapCraftWork = originalRecipeWork
end
SC_TEST_REPORT = "READING_SESSION_PASS checks=" .. tostring(checks)
