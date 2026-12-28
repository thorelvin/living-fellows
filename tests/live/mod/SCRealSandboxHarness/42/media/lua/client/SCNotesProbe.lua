-- SPDX-License-Identifier: MIT
-- Disposable clone only. Letters for add-ons (API 1.0, 0.27.490) in the real
-- game. stage: the player opens three notes through the inventory's own Inspect
-- row, each page is photographed and the first reading is told once; a companion
-- arrives with a note in the kit and hands it over; the world is saved. resume
-- loads that clone (-SeedSave) with the add-on, removed without it: the same
-- papers must still open, and nothing is told twice.
require "SCApiBenchProbe"
require "ISUI/ISInventoryPaneContextMenu"

local Probe = {}
local Bench = SCRealSandboxHarnessProbes.SCApiBenchProbe
local MARK = "SC_NotesProbe"
local LETTER = "Maggie,\n\nI waited two days. The truck still runs, so I'm going north. It's 100% my own idea.\n\n"
    .. "Don't come after me.\n\nTom"
local ORDER = "TO: all drivers\nRE: fuel\n\n1. Nobody fills up without a slip.\n2. The slip stays with the truck <always>."
local LONG = string.rep("We counted the cans again today and it came out one short, so we counted once more. ", 34)
local NAMES = { "toms_letter", "fuel_order", "long_letter" }
local TITLES = { toms_letter = "Letter from Tom", fuel_order = "Fuel order", long_letter = "Inventory, third week" }

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader("LivingFellowsHarness/config.ini")
        or type(getFileReader) == "function" and getFileReader("LivingFellowsHarness/config.ini", true) or nil
    local found
    while reader do
        local line = reader:readLine()
        if line == nil then reader:close(); break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    return found
end

local mode = configured("notes_mode") or ""
local lf, events = nil, {}
if mode == "stage" or mode == "resume" then
    lf = assert(LivingFellows.API.addon({ id = "live.notes", name = "Letters probe", version = "1", api = "1.0" }))
    assert(lf.notes.define({ name = "toms_letter", title = TITLES.toms_letter, text = LETTER, item = "Base.LetterHandwritten" }))
    assert(lf.notes.define({ name = "fuel_order", title = TITLES.fuel_order, text = ORDER, look = "typed" }))
    assert(lf.notes.define({ name = "long_letter", title = TITLES.long_letter, text = LONG, item = "Base.Magazine" }))
    assert(lf.events.on("note.read", function(event) events[#events + 1] = event end))
end

local function paper(player, name)
    local found, count = nil, 0
    local items = player:getInventory():getItems()
    for index = 0, items:size() - 1 do
        local data = items:get(index):getModData()
        if data.LF_AuthoredNote and data.LF_AuthoredNote.name == name then found, count = items:get(index), count + 1 end
    end
    return found, count
end

local function build(SC, s, player)
    local steps = {}
    local function add(name, action, patience) steps[#steps + 1] = { name = name, action = action, patience = patience } end
    -- The inventory's own right-click row, then the game's own reading action and window.
    local function read(name, suffix)
        add("inspect_" .. name .. suffix, function()
            local item = paper(player, name)
            if not item then return false, "the player doesn't have it" end
            s.window, s.item = nil, item
            local panel = SC.UI and SC.UI.instance
            if panel and not panel.collapsed then panel:setCollapsed(true, false, true, true) end
            local menu = ISInventoryPaneContextMenu.createMenu(0, true, { item }, 200, 200)
            local row
            for _, option in ipairs(menu and menu.options or {}) do
                if option.name == getText("ContextMenu_Inspect") then row = option end
            end
            if menu then menu:setVisible(false) end
            if not row or row.notAvailable or not row.onSelect then return false, "no Inspect row on " .. tostring(item:getName()) end
            local stock = row.onSelect == ISInventoryPaneContextMenu.onLiteratureItems
            if stock == item:hasTag(ItemTag.UNINTERESTING) then
                return false, "wrong Inspect route for " .. item:getFullType() .. ", stock=" .. tostring(stock)
                    .. ", menu installed=" .. tostring(SC.UIBridge.inventoryMenuInstalled())
            end
            row.onSelect(row.target, row.param1, row.param2, row.param3)
            return item:getName() == TITLES[name], "named " .. tostring(item:getName()) .. ", stock=" .. tostring(stock)
        end)
        add("page_" .. name .. suffix, function(age)
            if not s.window then
                if age < 700 then return end
                local action = ISTimedActionQueue.getTimedActionQueue(player).current
                local reading = action and action.item == s.item
                if not s.nextTrace or age >= s.nextTrace then
                    s.nextTrace = age + 10000
                    s.waitDetail = "action=" .. tostring(action and action.Type) .. " exact=" .. tostring(reading)
                        .. " time=" .. tostring(action and action.maxTime) .. " progress="
                        .. tostring(action and action.isStarted and action:isStarted() and action.getJobDelta and action:getJobDelta())
                        .. " read=" .. tostring(player:isPrintMediaRead(s.item:getModData().printMedia.id))
                    print("SC_NOTES|reading|" .. name .. "|" .. s.waitDetail)
                end
                -- Use the normal fast-forward control only while reading the
                -- selected item. The stock action must still run to completion.
                if reading and action.isStarted and action:isStarted() and not s.readSpeed then
                    s.readSpeed = UIManager.getSpeedControls():getCurrentGameSpeed()
                    UIManager.getSpeedControls():SetCurrentGameSpeed(3)
                end
                return nil, s.waitDetail
            end
            if s.readSpeed then UIManager.getSpeedControls():SetCurrentGameSpeed(s.readSpeed) end
            s.readSpeed, s.nextTrace = nil, nil
            s.openedAt = s.openedAt or s.current
            if s.current - s.openedAt < 1500 then return end
            local window = s.window
            local bottom, right, texts = 0, 0, 0
            local page = window.children.body.children.printMedia
            for key, child in pairs(page.children) do
                if string.find(tostring(key), "element_", 1, true) and child.text then
                    texts = texts + 1
                    local _, breaks = string.gsub(child.text, "\n", "")
                    bottom = math.max(bottom, child.y + (breaks + 1) * getTextManager():getFontHeight(child.font) * child.scaleY)
                    for line in string.gmatch(child.text .. "\n", "([^\n]*)\n") do
                        right = math.max(right, child.x + getTextManager():MeasureStringX(child.font, line) * child.scaleX)
                    end
                end
            end
            getCore():TakeFullScreenshot("LivingFellowsHarness_note_" .. name .. suffix .. ".png")
            local expected = name == "toms_letter" and LETTER or name == "fuel_order" and ORDER or LONG
            local okay = texts == 2 and window.textData == expected and window.textTitle == TITLES[name]
                and bottom <= page.height + 1 and right <= page.width + 1
            return okay, string.format("%d texts, words end at %.0f of %.0f and %.0f of %.0f, plain page %s", texts, right,
                page.width, bottom, page.height, tostring(window.textData == expected))
        end, 180000)
        add("closed_" .. name .. suffix, function(age)
            if age < 700 then return end
            s.window.children.bar.children.closeButton:onLeftClick()
            s.window, s.openedAt = nil, nil
            return true, "window closed"
        end)
    end

    if mode == "stage" then
        add("papers", function()
            if not SC.Notes.hasDefinitions() then return end
            for _, name in ipairs(NAMES) do
                local item, reason = lf.notes.create(name)
                if not item then return nil, name .. ": " .. tostring(reason) end
                if lf.notes.readAt(name) ~= nil then return false, "read before it was opened" end
                player:getInventory():AddItem(item)
            end
            return true, "three papers in the player's hands"
        end)
        for index, name in ipairs(NAMES) do
            read(name, "")
            add("told_" .. name, function(age)
                local hour = lf.notes.readAt(name)
                if not hour or #events < index or age < 3000 then return end
                return #events == index and events[index].name == name and events[index].gameHour == hour,
                    "hour " .. tostring(hour) .. ", " .. #events .. " event(s)"
            end)
        end
        add("courier_arrives", function()
            if not s.request then
                local x, y, z = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
                local spot = Bench.besideOnClearLine(x, y, z)
                if not spot then return nil, "no free square beside the player" end
                local why
                s.request, why = lf.people.spawn({ how = "appear", recruited = true, at = spot, key = "ruth",
                    identity = { forename = "Ruth", surname = "Hale", gender = "female" },
                    kit = { "Base.Pen", { note = "toms_letter" } } })
                return nil, "spawn: " .. tostring(why)
            end
            local status, id = lf.people.spawnStatus(s.request)
            if status == "failed" or not status then return false, tostring(id) end
            if status ~= "spawned" then return nil, status end
            if id ~= lf.people.find("ruth") then return false, "courier identity mismatch" end
            local record = id and SC.Registry.byId(id)
            if not record or not record.actor then return nil, "waiting for courier" end
            s.ruth = id
            local held = 0
            local items = record.actor:getInventory():getItems()
            for index = 0, items:size() - 1 do
                if SC.Notes.itemKey(items:get(index)) == "live.notes:toms_letter" then
                    held, s.carried = held + 1, items:get(index)
                end
            end
            return held == 1, "carries " .. held .. " letter(s)"
        end)
        add("hands_it_over", function()
            local receipt, why = lf.inventory.exchange(s.ruth, { receipt = "letter", toPlayer = { { note = "toms_letter" } } })
            if not receipt then return nil, tostring(why) end
            local _, count = paper(player, "toms_letter")
            local moved = s.carried:getContainer() == player:getInventory()
            return count == 2 and moved, "the player has " .. count .. " copies, courier's copy moved=" .. tostring(moved)
        end)
        add("saved", function()
            ModData.add(MARK, { hours = { lf.notes.readAt(NAMES[1]), lf.notes.readAt(NAMES[2]), lf.notes.readAt(NAMES[3]) } })
            local okay, why = SC.Runtime.save()
            return okay == true, tostring(why or "saved")
        end)
        return steps
    end

    add("papers_kept", function(age)
        if age < 5000 then return end
        local _, one = paper(player, "toms_letter")
        local _, two = paper(player, "fuel_order")
        local _, three = paper(player, "long_letter")
        return one == 2 and two == 1 and three == 1, one .. ", " .. two .. " and " .. three .. " copies"
    end)
    for _, name in ipairs(NAMES) do read(name, "_" .. mode) end
    if mode == "resume" then
        add("told_once", function(age)
            if age < 4000 then return end
            local before = ModData.get(MARK).hours
            return #events == 0 and lf.notes.readAt(NAMES[1]) == before[1] and lf.notes.readAt(NAMES[2]) == before[2]
                and lf.notes.readAt(NAMES[3]) == before[3], #events .. " event(s) after the load, the hours are the same"
        end)
    end
    return steps
end

function Probe.step(H, current, check, result, setPhase)
    local SC, player = LivingFellows, H.player
    if not H.notesProbe then
        local removed = 0
        if mode == "stage" then removed = Bench.makeRoom(player) end
        local s = { index = 1, current = current, ghost = player:isGhostMode(), god = player:isGodMod() }
        -- Pass-through: the window the game's own reading action opens.
        local display, shared = ISReadABook.displayPrintMedia, PZAPI.UI._mt
        ISReadABook.displayPrintMedia = function(action)
            local previous = shared.instantiate
            shared.instantiate = function(window)
                if window.media_id then s.window = window end
                return previous(window)
            end
            local okay, why = pcall(display, action)
            shared.instantiate = previous
            if not okay then error(why) end
        end
        player:setGhostMode(true)
        player:setGodMod(true)
        getGameTime():setTimeOfDay(12)
        s.steps = build(SC, s, player)
        H.notesProbe = s
        print("SC_NOTES|setup|" .. mode .. "|emptied " .. removed)
        return setPhase("notes_" .. s.steps[1].name, current)
    end
    local s = H.notesProbe
    s.current = current
    local function finish()
        if s.readSpeed then UIManager.getSpeedControls():SetCurrentGameSpeed(s.readSpeed) end
        player:setGhostMode(s.ghost)
        player:setGodMod(s.god)
        setPhase("finish", current)
    end
    local step, age = s.steps[s.index], current - H.phaseStartedAt
    local called, passed, detail = pcall(step.action, age)
    if not called then
        result("FAIL", "notes_" .. step.name, tostring(passed))
        return finish()
    end
    if passed == nil then
        s.waitDetail = detail or s.waitDetail
        if age >= (step.patience or 60000) then
            result("FAIL", "notes_" .. step.name, "waited " .. math.floor(age / 1000) .. " s (" .. tostring(s.waitDetail) .. ")")
            return finish()
        end
        return
    end
    check("notes_" .. step.name, passed, detail or step.name)
    if not passed then return finish() end
    s.index, s.waitDetail = s.index + 1, nil
    if s.steps[s.index] then setPhase("notes_" .. s.steps[s.index].name, current) else finish() end
end

SCRealSandboxHarnessProbes.SCNotesProbe = Probe
return Probe
