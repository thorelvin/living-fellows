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
SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Attention/launcher PASS: retained alerts, no focus/scan, acknowledgement, scaling, corners and drag isolation"
