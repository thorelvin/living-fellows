-- SPDX-License-Identifier: MIT
local fixture = PickupUILayoutFixture
local UI = LivingFellows.PickupUI

local function open()
    assert(UI.open({}, nil), "pickup dialog opens through its public entry point")
    local panel = assert(fixture.window)
    panel:update()
    panel:render()
    return panel
end

local function checkTextAndButtons(panel, actionButton, warningPrefix)
    local lastBottom, warningLines, warningStarted = 0, 0, false
    for _, row in ipairs(panel.textLines) do
        assert(row.y >= lastBottom, "pickup text overlaps the preceding line: " .. row.text)
        lastBottom = row.bottom
        if row.text:find(warningPrefix, 1, true) == 1 then warningStarted = true end
        if warningStarted then warningLines = warningLines + 1 end
    end
    assert(warningLines >= 2, "fixture must exercise a warning that wraps")
    assert(actionButton:isVisible() and actionButton:getY() > lastBottom,
        "visible pickup action overlaps the last warning line")

    local close
    for _, child in ipairs(panel.children) do
        if child.title == "Close" then close = child end
    end
    assert(close and close:isVisible() and close:getY() > lastBottom,
        "Close remains visible below the warning")
    assert(close:getX() + close:getWidth() <= panel:getWidth()
        and close:getBottom() <= panel:getHeight()
        and panel:getY() + close:getBottom() <= fixture.screenHeight,
        "Close fits within the dialog and viewport")
end

fixture.preview = { phase = "preview", party = {}, drivers = {}, cars = {},
    reason = "pickup_no_available_driver_or_car" }
local preview = open()
assert(preview.request.title == "Come pick me up" and not preview.request.enabled,
    "the wrapped warning keeps the solo request disabled")
checkTextAndButtons(preview, preview.request, "No available camp driver")
UI.reset()

fixture.screenWidth, fixture.fontHeight = 540, 32
fixture.preview = nil
fixture.trip = { phase = "held", pickup = { x = 10850, y = 9920 },
    reason = "pickup_restore_retry" }
local held = open()
assert(not held.request:isVisible() and held.retry:isVisible(),
    "the held trip shows retry instead of a new request")
checkTextAndButtons(held, held.retry, "The journey could not finish")
UI.reset()

print("PICKUP_LAYOUT_PASS wrapped preview, narrow large-font held trip, disabled request and close bounds")
