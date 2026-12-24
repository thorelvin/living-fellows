-- SPDX-License-Identifier: MIT
-- The bench window: every row with its status and reason, Run all, Run
-- selected, Finish, Save report and the three opt-in ticks. Opened from the
-- world right-click menu (LF API Test Bench). The window classes are built
-- the first time it opens, so this file loads anywhere.
local Panel = {}
LFApiTestBenchPanel = Panel

local COLORS = {
    pass = { 0.45, 0.9, 0.45 }, fail = { 1, 0.4, 0.4 }, skip = { 0.7, 0.7, 0.7 },
    wait = { 1, 0.85, 0.3 }, running = { 0.5, 0.8, 1 }, queued = { 0.5, 0.8, 1 },
}
local LABELS = { pass = "PASS", fail = "FAIL", skip = "SKIP", wait = "WAIT", running = "RUN", queued = "QUEUED" }
local RISKY = {
    { key = "hurt", label = "Hurt me (a scratch and some pain)" },
    { key = "clear", label = "Clear zombies within 10 m (and 5 m at the stranger's arrival)" },
    { key = "protect", label = "Lock and strengthen a house 14 to 40 m away, then release it" },
    { key = "zombify", label = "Turn the bench companion into a zombie at Finish" },
}

local function bench() return LFApiTestBench end

local function clip(text, pixels)
    local chars = math.max(8, math.floor(pixels / 7))
    if #text > chars then return string.sub(text, 1, chars - 3) .. "..." end
    return text
end

-- Splits text into lines of at most chars characters at spaces.
local function wrap(text, chars)
    local lines, line = {}, ""
    for word in string.gmatch(text, "%S+") do
        if #line + #word + 1 > chars and line ~= "" then
            lines[#lines + 1] = line
            line = word
        else
            line = line == "" and word or (line .. " " .. word)
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

local function build()
    if Panel.Window then return Panel.Window end
    require "ISUI/ISCollapsableWindow"
    require "ISUI/ISButton"
    require "ISUI/ISTickBox"
    require "ISUI/ISScrollingListBox"
    local Window = ISCollapsableWindow:derive("LFApiTestBenchWindow")
    local font = UIFont.Small
    local fontHeight = getTextManager():getFontHeight(font)

    local function drawRow(list, y, item, alt)
        local B = bench()
        local height = list.itemheight
        if y + list:getYScroll() + height < 0 or y + list:getYScroll() >= list.height then return y + height end
        local id = item.item
        local result, case = B.results[id], B.cases[id]
        if list.selected == item.itemindex then
            list:drawRect(0, y, list:getWidth(), height, 0.35, 0.7, 0.35, 0.15)
        elseif alt then
            list:drawRect(0, y, list:getWidth(), height, 0.12, 0.3, 0.3, 0.3)
        end
        local color = COLORS[result.status] or { 0.55, 0.55, 0.55 }
        list:drawText(LABELS[result.status] or "-", 6, y + 2, color[1], color[2], color[3], 1, font)
        list:drawText(clip("[" .. (case.since or "?") .. "] " .. id, 250), 64, y + 2, 1, 1, 1, 0.95, font)
        local width = list:getWidth() - 330
        list:drawText(clip(result.detail or "", width), 320, y + 2, 0.82, 0.82, 0.82, 1, font)
        return y + height
    end

    function Window:createChildren()
        ISCollapsableWindow.createChildren(self)
        local B = bench()
        local top = self:titleBarHeight() + 8
        local x = 10
        local function button(label, onClick, width)
            local made = ISButton:new(x, top, width, fontHeight + 8, label, self, onClick)
            made:initialise()
            made:instantiate()
            self:addChild(made)
            x = x + width + 8
            return made
        end
        if B.unavailable or not B.runAll then
            self.unavailable = B.unavailable or "the bench did not load"
            button("Close", Window.onCloseButton, 90)
            return
        end
        self.runAll = button("Run all", Window.onRunAll, 90)
        self.runSelected = button("Run selected", Window.onRunSelected, 110)
        self.finishButton = button("Finish", Window.onFinish, 80)
        self.saveButton = button("Save report", Window.onSaveReport, 110)
        button("Close", Window.onCloseButton, 80)
        top = top + fontHeight + 16
        self.ticks = ISTickBox:new(10, top, self.width - 20, (fontHeight + 4) * #RISKY, "", self, Window.onTick)
        self.ticks:initialise()
        self.ticks:instantiate()
        for index, entry in ipairs(RISKY) do
            self.ticks:addOption(entry.label)
            self.ticks:setSelected(index, B.options[entry.key] == true)
        end
        self:addChild(self.ticks)
        top = top + (fontHeight + 4) * #RISKY + 8
        self.summaryY = top
        top = top + fontHeight + 6
        local detailHeight = fontHeight * 4 + 12
        self.list = ISScrollingListBox:new(10, top, self.width - 20, self.height - top - detailHeight - 14)
        self.list:initialise()
        self.list:instantiate()
        self.list.itemheight = fontHeight + 4
        self.list.font = font
        self.list.drawBorder = true
        self.list.doDrawItem = drawRow
        for _, id in ipairs(B.rows) do self.list:addItem(id, id) end
        self:addChild(self.list)
        self.detailY = self.height - detailHeight - 6
    end

    function Window:prerender()
        ISCollapsableWindow.prerender(self)
    end

    function Window:render()
        ISCollapsableWindow.render(self)
        local B = bench()
        if self.unavailable then
            local y = self:titleBarHeight() + fontHeight + 30
            for _, line in ipairs(wrap(self.unavailable, math.floor((self.width - 20) / 7))) do
                self:drawText(line, 10, y, 1, 0.5, 0.5, 1, font)
                y = y + fontHeight
            end
            return
        end
        local counts = B.summary()
        local state = B.busy() and "running" or "idle"
        self:drawText("PASS " .. counts.pass .. "   FAIL " .. counts.fail .. "   SKIP " .. counts.skip
            .. "   WAIT " .. counts.wait .. "   NOT RUN " .. counts.idle .. "      (" .. state .. ")",
            10, self.summaryY, 1, 1, 1, 1, font)
        local selected = self.list.items[self.list.selected]
        if selected then
            local id = selected.item
            local result = B.results[id]
            local text = id .. ": " .. (result.detail ~= "" and result.detail or (B.cases[id].hint or "not run"))
            local y = self.detailY
            for index, line in ipairs(wrap(text, math.floor((self.width - 20) / 7))) do
                if index > 4 then break end
                self:drawText(line, 10, y, 0.9, 0.9, 0.75, 1, font)
                y = y + fontHeight
            end
        end
        local idle = not B.busy()
        self.runAll:setEnable(idle)
        self.runSelected:setEnable(idle)
        self.finishButton:setEnable(idle)
    end

    function Window:onTick(index, selected)
        local entry = RISKY[index]
        if entry then bench().options[entry.key] = selected == true end
    end

    function Window:onRunAll() bench().runAll() end

    function Window:onRunSelected()
        local selected = self.list.items[self.list.selected]
        if selected then bench().runOne(selected.item) end
    end

    function Window:onFinish() bench().finish() end

    function Window:onSaveReport()
        local written, failure = bench().writeReport()
        local player = getSpecificPlayer(0)
        if player then
            player:setHaloNote(written and "Report saved to the bench's mod storage" or ("Report not saved: " .. tostring(failure)),
                255, 255, 255, 300)
        end
    end

    function Window:onCloseButton()
        self:setVisible(false)
        self:removeFromUIManager()
        Panel.instance = nil
    end

    function Window:close()
        Window.onCloseButton(self)
    end

    Panel.Window = Window
    return Window
end

function Panel.open()
    if Panel.instance then
        Panel.instance:bringToTop()
        return Panel.instance
    end
    local Window = build()
    local width, height = 860, 640
    local window = Window:new(80, 80, width, height)
    window.title = "LF API Test Bench"
    window.resizable = false
    window:initialise()
    window:addToUIManager()
    Panel.instance = window
    return window
end

if Events and Events.OnFillWorldObjectContextMenu then
    Events.OnFillWorldObjectContextMenu.Add(function(playerIndex, context, worldObjects, test)
        if test or playerIndex ~= 0 then return end
        context:addOption("LF API Test Bench", nil, Panel.open)
    end)
end
return Panel
