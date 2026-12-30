-- SPDX-License-Identifier: MIT
local SC, fixture = LivingFellows, BasePolicyFixture
local UI, A, B = SC.UI, SC.UIAttention, SC.UIBounds
local saved = { crisis = SC.InfectionCrisis, base = SC.BaseLife, open = UI.open,
    font = fixture.fontHeight, review = UI.reviewAttention }
local opened, scans = 0, 0
UI.open = function() opened = opened + 1 end
local crisis = { id = "crisis:1", subjectId = "alice", subjectName = "Alice", knownToViewer = true,
    stage = "route_pending", pendingReason = "quarantine_area_missing", restriction = "watch",
    unread = true, noticeRevision = 1 }
SC.InfectionCrisis = { summary = function() return { rows = { crisis } } end }
SC.BaseLife = { active = function() return { jobs = {} } end,
    summary = function() scans = scans + 1 error("notification scanned camp supplies") end }
A.reset()
A.update(true)
local signature = A.signature()
assert(A.count() == 1 and opened == 0 and scans == 0,
    "incoming alerts use retained state without opening UI, focusing or scanning supplies")
A.update(true)
assert(A.signature() == signature, "unchanged crises do not produce new notices")
crisis.unread = false
A.update(true)
assert(A.count() == 1 and A.signature() ~= signature, "acknowledgement retains the outstanding issue badge")
crisis.noticeRevision, crisis.unread = 2, true
A.update(true)
assert(A.count() == 1, "a changed decision updates one issue instead of duplicating it")
SC.InfectionCrisis.summary = function() return { rows = {} } end
A.update(true)
assert(A.count() == 0, "resolved decisions clear the badge")

-- Two editions mixed is fixed outside the game: one urgent notice that Review
-- sends to Support, acknowledged per pair of versions.
local savedActor, savedSettings, savedOpen = SC.Actor, UI.getSettings, UI.open
local settings, openedTab = {}, nil
UI.getSettings = function() return settings end
UI.open = function(tab) openedTab = tab end
local editions = { mixed = true, luaSource = "workshop", luaRelease = "0.27.59", bridgeRelease = "0.27.58" }
SC.Actor = { editionStatus = function() return editions end }
local rows = A.update(true)
assert(#rows == 1 and rows[1].id == "editions" and rows[1].urgent and rows[1].unread and A.urgent(),
    "two editions mixed raise one urgent unread notice")
assert(rows[1].body:find("Uninstall.bat", 1, true) and rows[1].body:find("restart", 1, true),
    "the notice says how to keep one edition")
UI.reviewAttention(rows[1])
assert(openedTab == "support", "Review opens Support for a setup problem")
settings.attentionAcknowledged.editions = rows[1].revision
rows = A.update(true)
assert(#rows == 1 and not rows[1].unread, "acknowledging keeps the badge but stops the banner")
editions.bridgeRelease = "0.27.60"
rows = A.update(true)
assert(rows[1].unread, "a different pair of versions asks again")
editions.mixed = false
assert(#A.update(true) == 0, "one edition raises no notice")
editions.bridgeRelease, editions.standaloneRelease = "unknown", "0.27.58"
rows = A.update(true)
assert(#rows == 1 and rows[1].revision == "workshop:0.27.59:0.27.58",
    "a legacy standalone installation also raises the edition notice")
SC.Actor, UI.getSettings, UI.open = savedActor, savedSettings, savedOpen

fixture.fontHeight = 16
local w, h = B.collapsedSize(1920, 1080)
assert(w == 60 and h == 42, "collapsed launcher fits the label and arrow in one row")
local wideW, wideH = B.collapsedSize(3840, 2160)
assert(wideW == w and wideH == h, "resolution alone does not make the launcher oversized")
fixture.fontHeight = 24
local largeW, largeH = B.collapsedSize(1920, 1080)
assert(largeW == 90 and largeH == 63, "launcher scales with the user's text size")
fixture.fontHeight = 16
assert(B.collapsedRect(1920, 1080, "left", 200).x == 6
    and B.collapsedRect(1920, 1080, "right", 200).x == 1854, "both docks retain the small inset")
local centerX, centerY = w / 2, h / 2
assert(not UI.launcherContains(0, 0, w, h) and UI.launcherContains(centerX, centerY, w, h),
    "transparent corners reject clicks while the visible tab accepts them")
local expanded = 0
local launcher = fixture.classes.SCUICollapsedLauncher:new(
    B.collapsedRect(1920, 1080, "left", 200),
    { setCollapsed = function() expanded = expanded + 1 end, saveSettings = function() end })
launcher.setCapture = function() end
assert(launcher:onMouseDown(0, 0) == false and not launcher.dragging)
launcher:onMouseDown(centerX, centerY)
launcher:onMouseUp(centerX, centerY)
assert(expanded == 1, "a deliberate click opens the existing roster")
launcher:onMouseDown(centerX, centerY)
launcher.dragDistance = 12
launcher:onMouseUp(centerX, centerY)
assert(expanded == 1, "drag release does not accidentally open the roster")

local oldPrerender, oldPresent, oldCount, oldTextures = ISPanel.prerender, A.present, A.count, UI._launcherTextures
ISPanel.prerender, A.present = function() end, function() end
UI._launcherTextures = { badge = {} }
launcher.lastScreenWidth, launcher.lastScreenHeight = fixture.screenWidth, fixture.screenHeight
launcher.getMouseX, launcher.getMouseY = function() return -1 end, function() return -1 end
for _, fontHeight in ipairs({ 16, 24 }) do
    fixture.fontHeight = fontHeight
    launcher.width, launcher.height = B.collapsedSize(fixture.screenWidth, fixture.screenHeight)
    for _, dock in ipairs({ "left", "right" }) do
        launcher.dockSide = dock
        for _, count in ipairs({ 0, 99 }) do
            local labelRight, arrowLeft, badgeBottom = 0, launcher.width, 0
            A.count = function() return count end
            function launcher:drawTextCentre(text, x, y, red, green, blue, alpha, font)
                local halfWidth = UI.textWidth(font, text) / 2
                assert(x - halfWidth >= 0 and x + halfWidth <= self.width
                    and y >= 0 and y + UI.fontHeight(font) <= self.height, "launcher text fits")
                if text == "LF" then labelRight = x + halfWidth end
            end
            function launcher:drawTextureScaled(_, x, y, width, height)
                assert(x >= 0 and x + width <= self.width and y >= 0, "alert badge fits horizontally")
                badgeBottom = y + height
            end
            function launcher:drawRect(x, y, width, height)
                assert(x >= labelRight and x + width <= self.width
                    and y >= badgeBottom and y + height <= self.height, "arrow clears label and badge")
                arrowLeft = math.min(arrowLeft, x)
            end
            launcher:prerender()
            assert(labelRight > 0 and arrowLeft < launcher.width and (badgeBottom > 0) == (count > 0),
                "launcher renders the required controls and any pending badge")
        end
    end
end
ISPanel.prerender, A.present, A.count, UI._launcherTextures = oldPrerender, oldPresent, oldCount, oldTextures
fixture.fontHeight = 16

-- Click the real irreversible-action callback: review is not authorization.
local savedModal, savedRefresh, savedEscape, savedReturn = ISModalDialog, UI.refresh,
    Keyboard.KEY_ESCAPE, Keyboard.KEY_RETURN
local modal, authorized = nil, {}
Keyboard.KEY_ESCAPE, Keyboard.KEY_RETURN = 1, 2
UI.refresh = function() end
ISModalDialog = { new = function(_, x, y, w, h, message, yesNo, target, callback)
    modal = { callback = callback, x = x, y = y, width = w, height = h,
        getWidth = function(self) return self.width end,
        getHeight = function(self) return self.height end,
        setX = function(self, value) self.x = value end,
        setY = function(self, value) self.y = value end,
        setAlwaysOnTop = function() end, bringToTop = function() end,
        initialise = function() end,
        addToUIManager = function() end, setVisible = function() end,
        removeFromUIManager = function() end }
    return modal
end }
SC.InfectionCrisis.authorize = function(id, outcome, revision)
    authorized[#authorized + 1] = { id, outcome, revision }; return true
end
local detail = fixture.classes.SCUIDetail:new(0, 0, 300, 300, {})
local panel = ISPanel:new(0, 0, 300, 300)
detail:addCrisisAction(panel, 0, "UI_SC_Base_Outcome_mercy", "crisis:1", "mercy", "authorize", 7, "Alice")
local button = panel.childrenInOrder[1]
assert(#authorized == 0)
button.onClick(button.target, button)
assert(#authorized == 0 and modal, "an explicit review opens confirmation without authorizing")
modal:onKeyRelease(Keyboard.KEY_ESCAPE)
assert(#authorized == 0, "Escape never authorizes an irreversible action")
button.onClick(button.target, button)
button.scDecisionRevision = 8
modal.callback(nil, { internal = "YES" })
assert(#authorized == 1 and authorized[1][1] == "crisis:1" and authorized[1][3] == 7,
    "confirmation preserves the reviewed decision; domain validation rejects stale revisions")
ISModalDialog, UI.refresh, Keyboard.KEY_ESCAPE, Keyboard.KEY_RETURN = savedModal, savedRefresh,
    savedEscape, savedReturn
SC.InfectionCrisis, SC.BaseLife, UI.open, UI.reviewAttention = saved.crisis, saved.base, saved.open, saved.review
fixture.fontHeight = saved.font
A.reset()
do
    local Root, Launcher = fixture.classes.SCUIRoot, fixture.classes.SCUICollapsedLauncher
    local savedNew, savedLauncherNew = Root.new, Launcher.new
    local savedPlayer, savedFallback, savedStorage = getSpecificPlayer, getPlayer, getModStorage
    local savedInstance, savedLauncher = UI.instance, UI.launcher
    local savedHeight = fixture.screenHeight
    UI.instance, UI.launcher = nil, nil

    local files, writes, failWrite = {}, 0, false
    getModStorage = function()
        return {
            exists = function(_, path) return files[path] ~= nil end,
            reader = function(_, path)
                local data, offset = files[path], 1
                if not data then return nil end
                return { close = function() end, readLine = function()
                    if offset > #data then return nil end
                    local ending = data:find("\n", offset, true)
                    local line = data:sub(offset, ending - 1)
                    offset = ending + 1
                    return line
                end }
            end,
            writer = function(_, path)
                return { close = function() end, write = function(_, data)
                    writes = writes + 1
                    if not failWrite then files[path] = data end
                end }
            end,
        }
    end

    local front
    local function stubWindow(window)
        function window:getX() return self.x end
        function window:getY() return self.y end
        function window:setX(value) self.x = value end
        function window:setY(value) self.y = value end
        function window:isVisible() return self.visible == true end
        function window:bringToTop() front = self end
        function window:addToUIManager() end
        function window:removeFromUIManager() end
        function window:setAlwaysOnTop(value) self.pinned = value end
    end

    Root.new = function(self, rect, data)
        local root = savedNew(self, rect, data)
        stubWindow(root)
        root.applyLayout, root.refreshRoster, root.updateTabButtons = function() end, function() end, function() end
        root.detail = { setTab = function(detail, tab) detail.tab = tab end, setVisible = function() end }
        return root
    end
    Launcher.new = function(self, box, root)
        local button = savedLauncherNew(self, box, root)
        stubWindow(button)
        return button
    end
    local menu = {}
    stubWindow(menu)
    local function checkStack(window, name)
        assert(window:isVisible() and front == window, name .. " opens in front")
        -- A stock world menu raises itself once, in the normal window layer.
        menu:bringToTop()
        window:applyScreenBounds()
        assert(not window.pinned and front == menu, name .. " lets the next world menu cover it")
        ISUIElement.onFocus(window)
        assert(front == window, name .. " can be focused again")
        menu:bringToTop()
    end

    local primary
    getSpecificPlayer = function(index) return index == 0 and primary or nil end
    getPlayer = function() return { getModData = function() return {
        [UI.SETTINGS_KEY] = { selectedTab = "loadout" },
    } end } end
    local root = UI.ensureControl()
    assert(root.layoutPending and root.selectedTab == "status" and writes == 0,
        "initial profile seeding waits for the actual primary player")

    local first = { [UI.SETTINGS_KEY] = {
        dockSide = "left", expandedY = 510, edgeY = 140, width = 520, height = 500,
        collapsed = true, selectedTab = "orders", showNicknames = false,
        attentionAcknowledged = { ["job:1"] = "reviewed" },
    } }
    primary = { getModData = function() return first end }
    root = UI.ensureControl()
    assert(root.selectedTab == "orders" and root.dockSide == "left"
        and not root.collapsed and writes == 1, "migration opens the old launcher once")
    assert(UI.getSettings().showNicknames == false
        and UI.getSettings().attentionAcknowledged["job:1"] == "reviewed"
        and root.settings.attentionAcknowledged == nil and root.settings.showNicknames == nil,
        "migration excludes per-world settings")

    checkStack(root, "dashboard")
    UI.open("base")
    assert(front == root, "a shortcut raises the expanded dashboard")
    assert(root.selectedTab == "base" and root.settings.selectedTab == "orders" and writes == 1,
        "a shortcut leaves the remembered tab alone")
    root:setSelectedTab("base", true)
    assert(root.settings.selectedTab == "base" and writes == 2,
        "choosing the current tab in the panel remembers it")
    root:onMouseDown(4, 4)
    root:onMouseMove(0, 20)
    assert(writes == 2, "dragging never writes files between mouse down and up")
    root:onMouseUp(4, 24)
    assert(root.settings.expandedY == 530 and writes == 3)

    fixture.screenHeight = 720
    root:applyScreenBounds()
    assert(root:getY() == 180 and root.settings.expandedY == 530 and writes == 3,
        "monitor clamping changes the drawn position without touching the profile")
    root:setCollapsed(true)
    assert(UI.launcher:getY() == 140 and root.settings.expandedY == 530 and writes == 4,
        "collapse retains the moved expanded position and independent launcher position")
    checkStack(UI.launcher, "launcher")
    UI.launcher:onMouseDown(32, 40)
    UI.launcher:onMouseMove(0, 35)
    UI.launcher:onMouseUp(32, 75)
    assert(root.settings.edgeY == 175 and writes == 5)

    UI.open("orders")
    assert(front == root and not UI.launcher:isVisible(), "a shortcut swaps the launcher for the dashboard")
    assert(not root.collapsed and root.settings.collapsed and root.selectedTab == "orders"
        and root.settings.selectedTab == "base" and writes == 5,
        "a context shortcut opens a collapsed panel temporarily")
    UI.close()
    assert(writes == 5, "teardown does not store a temporary tab or collapse state")

    local second = { [UI.SETTINGS_KEY] = { selectedTab = "more", dockSide = "right",
        visibilityRevision = UI.SETTINGS_VISIBILITY_REVISION, showNicknames = true } }
    primary = { getModData = function() return second end }
    fixture.screenHeight = savedHeight
    root = UI.ensureControl()
    assert(root.collapsed and root.selectedTab == "base" and root.dockSide == "left"
        and root:getY() == 530 and UI.launcher:getY() == 175 and writes == 5,
        "profile wins when a different save has its own panel settings")
    assert(UI.getSettings() == second[UI.SETTINGS_KEY] and UI.getSettings().showNicknames)
    UI.open()
    assert(not root.collapsed and root.selectedTab == "base" and writes == 6,
        "an ordinary panel open restores the clicked tab and remembers expansion")
    failWrite = true
    root:setSelectedTab("groups", true)
    assert(root.selectedTab == "groups" and root.layoutStorageState == "failed"
        and root.detail.feedback == "UI_SC_LayoutStorageSaveFailed",
        "a rejected readback keeps session changes and reports the problem")
    UI.close()

    Root.new, Launcher.new = savedNew, savedLauncherNew
    getSpecificPlayer, getPlayer, getModStorage = savedPlayer, savedFallback, savedStorage
    UI.instance, UI.launcher = savedInstance, savedLauncher
    fixture.screenHeight = savedHeight
end
SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Profile layout PASS: primary-player migration, cross-save geometry and tab intent, confirmed writes"

SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Attention/launcher PASS: retained alerts, no focus/scan, acknowledgement, scaling, corners and drag isolation"
