-- SPDX-License-Identifier: MIT
-- Copy into the Living Fellows client Lua directory of a disposable standalone
-- fixture. Prefix it with a local mode from the five modes below, then start
-- the normal game process to the main menu. Run each phase in a new process.
local checks = 0
local presetName = "Storage smoke test"
local function check(value, label)
    assert(value, label)
    checks = checks + 1
    print("LF_PROFILE_CHECK " .. label)
end

local function presetCatalog(SC)
    local function values(...)
        local options = {}
        for _, value in ipairs({...}) do options[#options + 1] = { value = value } end
        return options
    end
    return SC.UIExpeditionPresets.create({
        tasks = values("search", "fish", "wood", "fuel"), traps = {}, styles = values("stealth"),
        hours = values(2), travel = values("road", "drive"), categories = values("food"),
        quantities = values(4, 8), woodQuantities = values(12), fuelQuantities = values("full"),
    })
end

local function settings(SC, width)
    return { dockSide = "left", collapsed = true, width = width, height = 603,
        expandedY = 42, edgeY = 133, selectedTab = "expeditions",
        visibilityRevision = SC.UI.SETTINGS_VISIBILITY_REVISION }
end

local function catalogDraft(quantity)
    return { kind = "fish", travelMode = "drive", hours = 2, style = "stealth",
        restockBaseDuty = true, quantity = quantity }
end

local function guidanceContains(SC, id)
    for _, tip in ipairs(SC.Guidance.list()) do
        if tip.id == id and tip.done then return true end
    end
    return false
end

local function verify(SC, catalog, width, quantity)
    local layout, state = SC.UIPanelLayout.load(nil, SC.UI.SETTINGS_KEY, SC.UI.SETTINGS_VISIBILITY_REVISION)
    local expected = settings(SC, width)
    check(state == "ok", "panel layout decodes an intact generation")
    for field, value in pairs(expected) do
        assert(layout[field] == value, "incorrect restored layout field " .. field)
    end
    check(layout.width == width, "cold profile restores exact panel dimensions and state")
    local row = catalog.find(presetName)
    check(row and row.kind == "fish" and row.travel == "drive" and row.quantity == quantity
        and row.hours == 2 and row.style == "stealth" and row.restockBaseDuty,
        "cold profile restores exact portable fishing preset")
    check(SC.Guidance.load() and guidanceContains(SC, "camp"),
        "cold profile restores completed First Steps lesson")
end

local function probeScopedStore()
    local store = assert(getModStorage())
    local name = "lf-probe-profile-append.txt"
    local writer = assert(store:writer(name))
    writer:write("first\n")
    writer:close()
    writer = assert(store:appender(name))
    writer:write("second\n")
    writer:close()
    local reader = assert(store:reader(name))
    local first, second, last = reader:readLine(), reader:readLine(), reader:readLine()
    reader:close()
    check(store:exists(name) and first == "first" and second == "second" and last == nil,
        "scoped writer, appender, reader and exists agree")
end

local function run()
    local SC = assert(LivingFellows)
    local hasScoped = type(getModStorage) == "function"
    local catalog = presetCatalog(SC)
    check(SC.UIPanelLayout and SC.UIProfile and SC.Guidance, "real Living Fellows profile consumers loaded")
    if mode == "stable-seed" then
        check(not hasScoped, "stable seed uses the native legacy profile APIs")
        check(catalog.change("save", presetName, catalogDraft(4)), "write preset to a fresh profile")
        check(SC.UIPanelLayout.save(settings(SC, 731)), "write profile layout")
        SC.Guidance.resetTips()
        SC.Guidance.report("camp")
        SC.Guidance.dismiss()
        check(guidanceContains(SC, "camp"), "complete and dismiss First Steps")
    elseif mode == "stable-cold" then
        check(not hasScoped, "restart still uses stable profile APIs")
        verify(SC, catalog, 731, 4)
    elseif mode == "upgrade" then
        check(hasScoped, "upgrade runtime exposes scoped ModStorage")
        verify(SC, catalog, 731, 4)
        check(catalog.change("update", nil, catalogDraft(8), presetName), "update migrated preset")
        check(SC.UIPanelLayout.save(settings(SC, 812)), "update migrated panel layout")
        SC.Guidance.reopen()
        probeScopedStore()
    elseif mode == "scoped-cold" then
        check(hasScoped, "restart still exposes scoped ModStorage")
        verify(SC, catalog, 812, 8)
    elseif mode == "isolated" then
        local _, state = catalog.list()
        check(state == "missing" and not catalog.find(presetName), "a separate profile has no preset")
        local layout, layoutState = SC.UIPanelLayout.load(nil, SC.UI.SETTINGS_KEY, SC.UI.SETTINGS_VISIBILITY_REVISION)
        check(layoutState == "missing" and layout.width == nil and layout.dockSide == "right",
            "a separate profile uses default layout")
        check(not guidanceContains(SC, "camp"), "a separate profile has no completed lessons")
    else
        error("Unknown native ModStorage probe mode")
    end
end

local function onMenu()
    Events.OnMainMenuEnter.Remove(onMenu)
    local okay, issue = pcall(run)
    print("LF_PROFILE_RESULT " .. (okay and "PASS" or "FAIL") .. " mode=" .. tostring(mode)
        .. " checks=" .. checks .. (okay and "" or " issue=" .. tostring(issue)))
    getCore():quitToDesktop()
end
Events.OnMainMenuEnter.Add(onMenu)
