-- SPDX-License-Identifier: MIT
require "ISUI/ISPanelJoypad"
require "ISUI/ISButton"
require "ISUI/ISComboBox"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local UI = {}
SC.RadioOrdersUI = UI
local Panel = ISPanelJoypad:derive("SCRadioOrdersPanel")
local window

local labels = {
    expedition = "UI_SC_RadioOrders_Expedition",
    home = "UI_SC_RadioOrders_Home",
    watch = "UI_SC_RadioOrders_Watch",
    pickup = "UI_SC_RadioOrders_Pickup",
    taxi = "UI_SC_RadioOrders_Taxi",
}
local locations = {
    primary = "UI_SC_RadioOrders_Primary",
    secondary = "UI_SC_RadioOrders_Secondary",
    back = "UI_SC_RadioOrders_Back",
    belt = "UI_SC_RadioOrders_Belt",
    hotbar = "UI_SC_RadioOrders_Hotbar",
}
local slots = {
    SmallBeltLeft = "UI_SC_RadioOrders_BeltLeft",
    SmallBeltRight = "UI_SC_RadioOrders_BeltRight",
}
local states = {
    calling = "UI_SC_RadioOrders_Calling",
    delivered = "UI_SC_RadioOrders_Delivered",
    reply = "UI_SC_RadioOrders_Reply",
    failed = "UI_SC_RadioOrders_NoReply",
    accepted = "UI_SC_RadioOrders_Accepted",
}
local reasons = {
    radio_none = "UI_SC_RadioOrders_NeedRadio",
    not_a_radio = "UI_SC_RadioOrders_NeedRadio",
    radio_not_equipped = "UI_SC_RadioOrders_CarryRadio",
    local_radio_not_equipped = "UI_SC_RadioOrders_CarryRadio",
    radio_inactive = "UI_SC_RadioOrders_UseActiveHint",
    radio_changed = "UI_SC_RadioOrders_Changed",
    radio_source_invalid = "UI_SC_RadioOrders_Changed",
    radio_order_changed = "UI_SC_RadioOrders_ContactChanged",
    radio_not_owned = "UI_SC_RadioOrders_Changed",
    radio_off = "UI_SC_RadioOrders_PowerOn",
    radio_flat = "UI_SC_RadioOrders_Charge",
    radio_muted = "UI_SC_RadioOrders_Unmute",
    radio_receive_only = "UI_SC_RadioOrders_NeedRadio",
    radio_busy = "UI_SC_RadioOrders_Calling",
    home_radio_busy = "UI_SC_RadioOrders_Calling",
    pickup_radio_busy = "UI_SC_RadioOrders_Calling",
    home_radio_stale = "UI_SC_RadioOrders_ContactChanged",
    radio_session_changed = "UI_SC_RadioOrders_ContactChanged",
    expedition_already_returning = "UI_SC_Expedition_CancelAlreadyReturning",
    radio_no_ack = "UI_SC_RadioOrders_CheckLink",
    radio_no_return_ack = "UI_SC_RadioOrders_CheckLink",
    home_radio_no_ack = "UI_SC_RadioOrders_CheckLink",
    home_radio_needed = "UI_SC_RadioOrders_CheckLink",
    base_watch_radio_no_ack = "UI_SC_RadioOrders_CheckLink",
    base_watch_report_not_received = "UI_SC_RadioOrders_CheckLink",
    base_watch_radio_unavailable = "UI_SC_RadioOrders_CheckLink",
    pickup_no_radio_contact = "UI_SC_RadioOrders_CheckLink",
    pickup_finding_road = "UI_SC_RadioOrders_FindingRoad",
    pickup_waiting_for_reply = "UI_SC_RadioOrders_Calling",
    radio_no_contact = "UI_SC_RadioOrders_NoContacts",
    pickup_locked = "UI_SC_Taxi_pickup_locked",
    booking_received = "UI_SC_Taxi_booking_received",
    taxi_dispatched = "UI_SC_Taxi_pickup_drive",
    pickup_updated = "UI_SC_Taxi_pickup_updated",
    booking_cancelled = "UI_SC_Taxi_booking_cancelled",
}

local noResponse = {
    radio_no_ack = true, radio_no_return_ack = true, home_radio_no_ack = true,
    base_watch_radio_no_ack = true, base_watch_report_not_received = true, pickup_no_radio_contact = true,
}

local function tr(key, ...)
    return getText(key, ...)
end

local function call(object, method, ...)
    if not object then return nil end
    if SC.GameplayUtil then return (SC.GameplayUtil.call(object, method, ...)) end
end

local function reasonText(reason)
    local key = reasons[reason]
    return key and tr(key) or tr("UI_SC_RadioOrders_Unavailable")
end

local function contactName(row)
    local label = row and labels[row.id] and tr(labels[row.id]) or tr("UI_SC_RadioOrders_Contacts")
    if row and row.id ~= "taxi" and type(row.name) == "string" and row.name ~= "" then
        return tr("UI_SC_RadioOrders_ContactName", label, row.name)
    end
    return label
end

local function channelText(data)
    local channel = tonumber(call(data, "getChannel"))
    if not channel or channel <= 0 or channel == math.huge then return tr("UI_SC_RadioOrders_NoChannel") end
    local number = string.format("%.3f", channel / 1000):gsub("0+$", ""):gsub("%.$", ".0")
    return tr("UI_SC_RadioOrders_Frequency", number)
end

local function clockText(at)
    if type(at) ~= "number" or at < 0 or at ~= at or at == math.huge then return nil end
    return SC.UIHomeTrip and SC.UIHomeTrip.formatWorldClock(at)
end

local function viewport()
    local core = getCore()
    local width = type(getPlayerScreenWidth) == "function" and getPlayerScreenWidth(0) or core:getScreenWidth()
    local height = type(getPlayerScreenHeight) == "function" and getPlayerScreenHeight(0) or core:getScreenHeight()
    return type(getPlayerScreenLeft) == "function" and getPlayerScreenLeft(0) or 0,
        type(getPlayerScreenTop) == "function" and getPlayerScreenTop(0) or 0,
        width > 0 and width or core:getScreenWidth(), height > 0 and height or core:getScreenHeight()
end

local function fit(value, width)
    local manager = getTextManager()
    if manager:MeasureStringX(UIFont.Small, value) <= width then return value end
    local prefix = ""
    for char in value:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local nextPrefix = prefix .. char
        if manager:MeasureStringX(UIFont.Small, nextPrefix .. "…") > width then break end
        prefix = nextPrefix
    end
    return prefix .. "…"
end

local function place(child, x, y, width)
    child:setX(x)
    child:setY(y)
    child:setWidth(width)
end

local function wrapped(text, width)
    local manager = getTextManager()
    local rows, line = {}, ""
    for word in tostring(text or ""):gmatch("%S+") do
        local nextLine = line == "" and word or line .. " " .. word
        if line ~= "" and manager:MeasureStringX(UIFont.Small, nextLine) > width then
            rows[#rows + 1], line = line, word
        else
            line = nextLine
        end
    end
    if line ~= "" then rows[#rows + 1] = line end
    return rows
end

local function addLines(lines, value, width, style)
    for _, line in ipairs(wrapped(value, width)) do
        lines[#lines + 1] = { text = line, style = style }
    end
end

local function activeRadio(actor)
    return SC.RadioEndpoints and SC.RadioEndpoints.carried(actor)
end

local function sameContacts(a, b)
    if #a ~= #b then return false end
    for i, row in ipairs(a) do
        if row.id ~= b[i].id or row.title ~= b[i].title then return false end
    end
    return true
end

function Panel:addRadioButton(label, callback)
    local button = ISButton:new(0, 0, 10, self.buttonHeight, label, self, callback)
    button:initialise()
    self:addChild(button)
    return button
end

function Panel:createChildren()
    ISPanelJoypad.createChildren(self)
    self.lineHeight = getTextManager():getFontHeight(UIFont.Small) + 3
    self.titleHeight = getTextManager():getFontHeight(UIFont.Medium) + 7
    self.buttonHeight = math.max(27, self.lineHeight + 9)
    self.contactChooser = ISComboBox:new(0, 0, self.width - 24, self.buttonHeight, self, Panel.onContact)
    self.contactChooser:initialise()
    self:addChild(self.contactChooser)
    self.useActive = self:addRadioButton(tr("UI_SC_RadioOrders_UseActive"), Panel.onUseActive)
    self.deviceOptions = self:addRadioButton(tr("IGUI_DeviceOptions"), Panel.onDeviceOptions)
    self.closeButton = self:addRadioButton(tr("UI_SC_RadioOrders_Close"), function() UI.close() end)
    self.actionButtons = {}
    self.entries = {}
end

function Panel:onContact(combo)
    local id = combo:getOptionData(combo.selected)
    if id and id ~= self.serviceId then
        self.serviceId, self.feedback, self.nextRefresh = id, nil, nil
        self:refresh()
    end
end

function Panel:onUseActive()
    local radio = activeRadio(self.player)
    if radio then
        self.radio, self.feedback = radio, nil
        self:refresh()
    end
end

function Panel:onDeviceOptions()
    if self.radio and ISRadioAndTvMenu and ISRadioAndTvMenu.openRadioPanel
        and call(self.radio, "getEquipWornOrHotbarParent") == self.player then
        UI.close()
        ISRadioAndTvMenu.openRadioPanel(self.player, self.radio)
    end
end

function Panel:onOrder(button)
    local model = SC.RadioOrders
    if not model or not self.view or not button.enable or not button.actionId then return end
    local accepted, reason = model.issue(self.player, self.serviceId, self.view.session, self.radio, button.actionId)
    self.feedback = not accepted and reason and { service = self.serviceId, reason = reason } or nil
    if accepted and (button.actionId == "pickup_open" or button.actionId == "taxi_map") then
        UI.close()
        return
    end
    self:refresh()
end

function Panel:collectContacts()
    local rows, entries, selected = SC.RadioOrders.contacts(self.player), {}, nil
    for index, row in ipairs(rows) do
        entries[index] = { id = row.id, title = contactName(row) }
        if row.id == self.serviceId then selected = index end
    end
    if not selected and rows[1] then
        self.serviceId, self.feedback, selected = rows[1].id, nil, 1
    end
    if not sameContacts(self.entries, entries) then
        self.contactChooser:clear()
        for _, entry in ipairs(entries) do self.contactChooser:addOptionWithData(entry.title, entry.id) end
        self.entries = entries
    end
    self.contactChooser.selected = selected or 0
    self.contactChooser:setVisible(selected ~= nil)
end

function Panel:handsetLines(width)
    local lines, item = {}, self.radio
    if not item then
        addLines(lines, tr("UI_SC_RadioOrders_NeedRadio"), width, "warning")
        return lines
    end
    local endpoints = SC.RadioEndpoints
    local where = endpoints and endpoints.carryLocation(self.player, item)
    local slot = (where == "belt" or where == "hotbar") and slots[call(item, "getAttachedSlotType")]
    local location = tr(slot or locations[where] or "UI_SC_RadioOrders_Inactive")
    addLines(lines, tr("UI_SC_RadioOrders_Handset", tostring(call(item, "getDisplayName") or
        tr("UI_SC_RadioOrders_Walkie")), location, channelText(call(item, "getDeviceData"))), width)
    return lines
end

function Panel:resultLines(width)
    local lines, view = {}, self.view
    if not view then
        addLines(lines, tr("UI_SC_RadioOrders_NoContacts"), width)
        return lines
    end
    local notice, report = view.notice, view.report
    local problem = view.reason or (self.feedback and self.feedback.service == self.serviceId and self.feedback.reason)
    if not problem and notice and notice.state == "failed" then problem = notice.reason end
    if not problem then
        local rejected
        for _, action in ipairs(view.actions or {}) do
            if action.enabled then rejected = nil break end
            rejected = rejected or action.reason
        end
        problem = rejected
    end
    if problem == "radio_busy" and notice and notice.state == "calling" then problem = nil end
    if problem then
        local message = reasonText(problem)
        if notice and notice.state == "failed" and noResponse[problem] then
            message = tr("UI_SC_RadioOrders_Result", tr(states.failed), message)
        end
        addLines(lines, message, width, "warning")
    end
    for _, action in ipairs(view.actions or {}) do
        if action.id == "taxi_map" then
            addLines(lines, tr("UI_SC_RadioOrders_TaxiFareHint"), width)
            break
        end
    end
    if notice and states[notice.state] and (not problem or notice.state == "calling") then
        local state = tr(states[notice.state])
        local detail = notice.text or (reasons[notice.reason] and reasonText(notice.reason))
        if report and detail == report.text then detail = nil end
        local line = detail and detail ~= state and tr("UI_SC_RadioOrders_Result", state, detail) or state
        addLines(lines, line, width, notice.state == "failed" and "warning" or "status")
    end
    if report and type(report.text) == "string" and report.text ~= "" then
        local time = self.serviceId ~= "home" and clockText(report.at)
        addLines(lines, time and tr("UI_SC_RadioOrders_LastReportAt", time, report.text)
            or tr("UI_SC_RadioOrders_LastReport", report.text), width, "report")
    end
    return lines
end

function Panel:syncFocus(rows, order)
    local same = #self.focusOrder == #order
    if same then
        for index, id in ipairs(order) do
            if self.focusOrder[index] ~= id then same = false break end
        end
    end
    if same then return end
    local selected = self.joypadButtons and self.joypadButtons[self.joypadIndex]
    local focused = self.joyfocus
    if focused and selected and selected.setJoypadFocused then selected:setJoypadFocused(false, focused) end
    self:clearJoypadButtonsList()
    local x, y = 1, 1
    for _, row in ipairs(rows) do
        if #row > 0 then
            self:insertNewListOfButtons(row)
            for index, widget in ipairs(row) do
                if widget == selected then x, y = index, #self.joypadButtonsY end
            end
        end
    end
    self.joypadIndex, self.joypadIndexY = x, y
    self.joypadButtons = self.joypadButtonsY[y]
    local restored = self.joypadButtons and self.joypadButtons[x]
    if focused and restored and restored.setJoypadFocused then restored:setJoypadFocused(true, focused) end
    if focused then
        self:setISButtonForB(self.closeButton)
        self:ensureVisible()
    end
    self.focusOrder = order
end

function Panel:layout()
    local left, top, availableWidth, availableHeight = viewport()
    local width = math.max(160, math.min(525, availableWidth - 22))
    local inner, half = width - 36, math.floor((width - 42) / 2)
    self:setWidth(width)

    local focusRows, order = {}, {}
    local function focusRow()
        local row = {}
        focusRows[#focusRows + 1] = row
        return row
    end
    local function focus(row, widget, name)
        row[#row + 1] = widget
        order[#order + 1] = name
    end

    local y = 10 + self.titleHeight
    if #self.entries > 0 then
        place(self.contactChooser, 12, y, inner)
        focus(focusRow(), self.contactChooser, "contacts")
        y = y + self.buttonHeight + 7
    end
    self.handsetY = y
    self.handset = self:handsetLines(inner)
    y = y + #self.handset * self.lineHeight + 5

    local active = activeRadio(self.player)
    local canSwitch = active and active ~= self.radio
    local canOptions = self.radio and call(self.radio, "getEquipWornOrHotbarParent") == self.player
        and ISRadioAndTvMenu and ISRadioAndTvMenu.openRadioPanel
    self.useActive:setVisible(canSwitch == true)
    self.deviceOptions:setVisible(canOptions ~= nil and canOptions ~= false)
    if canSwitch or canOptions then
        self.useActive:setTitle(fit(tr("UI_SC_RadioOrders_UseActive"), (canOptions and half or inner) - 14))
        self.deviceOptions:setTitle(fit(tr("IGUI_DeviceOptions"), (canSwitch and half or inner) - 14))
        local row = focusRow()
        if canSwitch then
            place(self.useActive, 12, y, canOptions and half or inner)
            self.useActive:setEnable(true)
            focus(row, self.useActive, "active")
        end
        if canOptions then
            place(self.deviceOptions, canSwitch and 18 + half or 12, y, canSwitch and half or inner)
            self.deviceOptions:setEnable(true)
            focus(row, self.deviceOptions, "device")
        end
        y = y + self.buttonHeight + 7
    end

    local visible, row, column = {}, nil, 0
    local manager = getTextManager()
    local actions = self.view and self.view.actions or {}
    for _, action in ipairs(actions) do
        local button, label = self.actionButtons[action.id], tr(action.labelKey)
        if not button then
            button = self:addRadioButton(label, Panel.onOrder)
            button.actionId = action.id
            self.actionButtons[action.id] = button
        end
        local full = #actions == 1 or manager:MeasureStringX(UIFont.Small, label) + 18 > half
        if full and column > 0 then y, column = y + self.buttonHeight + 5, 0 end
        if column == 0 then row = focusRow() end
        local size = full and inner or half
        place(button, 12 + column * (half + 6), y, size)
        button:setTitle(fit(label, size - 14))
        button:setEnable(action.enabled == true)
        button:setVisible(true)
        button.tooltip = action.enabled and (action.hintKey and tr(action.hintKey) or label) or reasonText(action.reason)
        if action.enabled then focus(row, button, action.id) end
        visible[action.id] = true
        if full or column == 1 then
            y, column = y + self.buttonHeight + 5, 0
        else
            column = 1
        end
    end
    if column > 0 then y = y + self.buttonHeight + 5 end
    for id, button in pairs(self.actionButtons) do
        if not visible[id] then button:setVisible(false) end
    end

    self.resultY, self.result = y + 3, self:resultLines(inner)
    y = self.resultY + #self.result * self.lineHeight + 6
    place(self.closeButton, 12, y, inner)
    focus(focusRow(), self.closeButton, "close")
    local contentHeight = y + self.buttonHeight + 10
    local height = math.min(contentHeight, math.max(80, availableHeight - 22))
    self:setHeight(height)
    self:setScrollHeight(contentHeight)
    self.vscroll:setHeight(height)
    self.vscroll:setVisible(contentHeight > height)
    self:updateScrollbars()
    self:setX(math.max(left + 8, math.min(self:getX(), left + availableWidth - width - 8)))
    self:setY(math.max(top + 8, math.min(self:getY(), top + availableHeight - height - 8)))
    self:syncFocus(focusRows, order)
end

function Panel:refresh()
    self.nextRefresh = getTimestampMs() + 350
    if not SC.RadioOrders then return end
    if not self.radio and not self.pinned then self.radio = activeRadio(self.player) end
    self:collectContacts()
    local previous = self.view and self.view.session
    self.view = self.serviceId and SC.RadioOrders.describe(self.player, self.serviceId, self.radio)
    if previous and self.view and previous ~= self.view.session then self.feedback = nil end
    self:layout()
end

function Panel:update()
    ISPanelJoypad.update(self)
    if getSpecificPlayer(0) ~= self.player or call(self.player, "isDead") == true then
        UI.close(false)
    elseif not self.nextRefresh or getTimestampMs() >= self.nextRefresh then
        self:refresh()
    end
end

function Panel:onMouseWheel(delta)
    if self:getScrollHeight() <= self:getHeight() then return false end
    self:setYScroll(self:getYScroll() - delta * self.lineHeight * 3)
    return true
end

function Panel:onGainJoypadFocus(joypad)
    ISPanelJoypad.onGainJoypadFocus(self, joypad)
    self:setISButtonForB(self.closeButton)
    local button = self.joypadButtons and self.joypadButtons[self.joypadIndex]
    if button and button.setJoypadFocused then button:setJoypadFocused(true, joypad) end
end

function Panel:render()
    ISPanelJoypad.render(self)
    local offset = self:getYScroll()
    if 8 + offset >= 0 then
        self:drawText(tr("UI_SC_RadioOrders_Title"), 12, 8, .94, .91, .79, 1, UIFont.Medium)
    end
    for _, block in ipairs({ { self.handsetY, self.handset }, { self.resultY, self.result } }) do
        for i, row in ipairs(block[2] or {}) do
            local y = block[1] + (i - 1) * self.lineHeight
            if y + offset >= 0 and y + offset + self.lineHeight <= self.height then
                local red, green, blue = .88, .89, .85
                if row.style == "warning" then red, green, blue = .98, .80, .57 end
                if row.style == "status" then red, green, blue = .74, .90, .78 end
                self:drawText(row.text, 12, y, red, green, blue, 1, UIFont.Small)
            end
        end
    end
end

function UI.current() return window end

function UI.open(player, serviceId, item)
    if not SC.RadioOrders or not player or getSpecificPlayer(0) ~= player then return false end
    if not window then
        local left, top, width, height = viewport()
        local size = math.max(160, math.min(525, width - 22))
        local x = left + math.floor((width - size) / 2)
        local dock = SC.UI and SC.UI.instance
        if dock and dock:isVisible() and not dock.collapsed then
            local before, after = dock:getX() - size - 12, dock:getX() + dock:getWidth() + 12
            if before >= left + 10 and x + size > dock:getX() then
                x = before
            elseif after + size <= left + width - 10 and x < after then
                x = after
            end
        end
        window = Panel:new(x, top + math.floor(height / 8), size, 100)
        window.player, window.focusOrder = player, {}
        window.moveWithMouse = true
        window.backgroundColor = { r = .067, g = .084, b = .077, a = .97 }
        window.borderColor = { r = .42, g = .47, b = .40, a = 1 }
        local joy = JoypadState and JoypadState.players[1]
        window.previousFocus = joy and joy.focus or nil
        window:initialise()
        window:instantiate()
        window:setScrollChildren(true)
        window:addScrollBars()
        window:addToUIManager()
        window:setAlwaysOnTop(true)
    end
    window.radio = item or activeRadio(player)
    window.pinned, window.feedback = item ~= nil, nil
    window.serviceId = serviceId or window.serviceId
    window:refresh()
    window:bringToTop()
    if JoypadState and JoypadState.players[1] then setJoypadFocus(0, window) end
    return true
end

function UI.close(restoreFocus)
    if not window then return true end
    local panel = window
    window = nil
    local joy = JoypadState and JoypadState.players[1]
    if restoreFocus ~= false and joy and joy.focus == panel then
        local previous = panel.previousFocus
        setJoypadFocus(0, previous and previous.isVisible and previous:isVisible() and previous or nil)
    end
    panel:setVisible(false)
    panel:removeFromUIManager()
    return true
end

function UI.reset() return UI.close(false) end

function UI.addUrgentOptions(context, player, radio)
    local model, menus = SC.RadioOrders, SC.ContextMenu
    if not model or not menus then return end
    local view = model.describe(player, "expedition", radio)
    for _, action in ipairs(view and view.actions or {}) do
        if action.urgent and action.enabled then
            local id, session = action.id, view.session
            local option = menus.action(context, "radio.quick." .. id, tr(action.labelKey), nil, function()
                local sent, reason = model.issue(player, "expedition", session, radio, id)
                local latest = model.describe(player, "expedition", radio)
                local notice = latest and latest.notice
                local label = notice and states[notice.state]
                local message = sent and (notice and notice.text or label and tr(label))
                    or reasonText(reason)
                call(player, "setHaloNote", message)
                return sent, reason
            end)
            if option then option.scLFRadio = true end
        end
    end
end

function UI.addCardButton(panel, y, serviceId)
    local font = getTextManager():getFontHeight(UIFont.Small)
    local height = math.max(26, font + 11)
    local button = ISButton:new(8, y, math.max(72, panel:getWidth() - 28), height,
        tr("UI_SC_RadioOrders_Open"), nil, function() return UI.open(getSpecificPlayer(0), serviceId) end)
    button:initialise()
    panel:addChild(button)
    return y + height + 5
end

return UI
