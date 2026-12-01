-- SPDX-License-Identifier: MIT

require "ISUI/ISPanel"
require "ISUI/ISButton"

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local UI = {}
SC.TraderTradeUI = UI

local panel
local TradePanel = ISPanel:derive("SCTraderTradePanel")
local messages = {
    trader_offer_sold = { "UI_SC_Trader_Sold", "Sold" },
    trader_payment_missing = { "UI_SC_Trader_PaymentMissing", "You do not have the required items available to trade." },
    trader_stock_unavailable = { "UI_SC_Trader_Unavailable", "These goods are no longer available." },
    trade_selection_changed = { "UI_SC_Trader_OfferChanged", "The items changed. Review the offer and try again." },
    player_inventory_full = { "UI_SC_Trader_PlayerFull", "There is no room in your inventory for these goods." },
    faction_inventory_full = { "UI_SC_Trader_VisitorFull", "The trader has no room for your payment." },
    protected_trade_item = { "UI_SC_Trader_ItemProtected", "One of the selected items cannot be traded." },
}

local qualities = {
    full = { "UI_SC_Trader_Unused", "unused" },
    tool = { "UI_SC_Trader_Usable", "at least half condition" },
    torch = { "UI_SC_Trader_Working", "working, with charge" },
    disinfectant = { "UI_SC_Trader_Full", "full" },
}

local function text(key, fallback)
    return SC.GameplayUtil.text(key, fallback)
end

local function itemName(fullType)
    if type(getItemNameFromFullType) == "function" then
        local name = getItemNameFromFullType(fullType)
        if type(name) == "string" and name ~= "" then return name end
    end
    return fullType
end

local function quantities(types)
    local order, counts, names = {}, {}, {}
    for _, fullType in ipairs(types) do
        if not counts[fullType] then order[#order + 1] = fullType end
        counts[fullType] = (counts[fullType] or 0) + 1
    end
    for _, fullType in ipairs(order) do
        names[#names + 1] = (counts[fullType] > 1 and tostring(counts[fullType]) .. " × " or "")
            .. itemName(fullType)
    end
    return table.concat(names, " + ")
end

local function payments(requirements)
    local names = {}
    for _, requirement in ipairs(requirements) do
        local name = requirement.label and text(requirement.label, "unopened food tin") or itemName(requirement.type)
        local quality = qualities[requirement.quality]
        if requirement.type == "Base.Battery" then quality = qualities.disinfectant end
        if quality then name = name .. " (" .. text(quality[1], quality[2]) .. ")" end
        names[#names + 1] = (requirement.count > 1 and tostring(requirement.count) .. " × " or "") .. name
    end
    return table.concat(names, " + ")
end

local function failure(reason)
    local line = messages[reason]
    if line then return text(line[1], line[2]) end
    return text("UI_SC_Trader_TradeFailed", "The trade could not be completed.")
end

local function wrap(value, width)
    local manager = getTextManager()
    local lines, line = {}, ""
    for word in string.gmatch(value, "%S+") do
        local candidate = line == "" and word or line .. " " .. word
        if line ~= "" and manager:MeasureStringX(UIFont.Small, candidate) > width then
            lines[#lines + 1], line = line, word
        else
            line = candidate
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

function TradePanel:new(actor, player, visit, offers)
    local core = getCore()
    local screenWidth, screenHeight = core:getScreenWidth(), core:getScreenHeight()
    local width = math.min(690, screenWidth - 32)
    local fontHeight = getTextManager():getFontHeight(UIFont.Small)
    local take, give = text("UI_SC_Trader_Take", "Get"), text("UI_SC_Trader_Give", "Give")
    local rows, rowY = {}, 38
    for index, offer in ipairs(offers) do
        for option, requirements in ipairs(offer.alternatives) do
            local goods = quantities(offer.goods)
            local goodsLines = wrap(take .. "  " .. goods, width - 154)
            local paymentLines = wrap(give .. "  " .. payments(requirements), width - 154)
            local rowHeight = math.max(48, (#goodsLines + #paymentLines) * fontHeight + 12)
            rows[#rows + 1] = { index = index, option = option, y = rowY, height = rowHeight,
                goods = goods, goodsLines = goodsLines, paymentLines = paymentLines }
            rowY = rowY + rowHeight
        end
    end
    local height = rowY + 66 + 3 * fontHeight
    local object = ISPanel.new(self, math.floor((screenWidth - width) / 2),
        math.max(0, math.floor((screenHeight - height) / 2)), width, height)
    object.actor, object.player, object.visitId = actor, player, visit.id
    object.traderName = SC.TraderCatalog.get(visit.traderId).name
    object.offers, object.rows, object.fontHeight = offers, rows, fontHeight
    object.footerY, object.take, object.give = rowY + 10, take, give
    object.moveWithMouse = true
    object.backgroundColor = { r = 0.08, g = 0.09, b = 0.09, a = 0.98 }
    object.borderColor = { r = 0.38, g = 0.44, b = 0.39, a = 1 }
    return object
end

function TradePanel:createChildren()
    ISPanel.createChildren(self)
    local function button(label, x, y, width, action)
        local child = ISButton:new(x, y, width, 26, label, self, action)
        child:initialise()
        child:instantiate()
        self:addChild(child)
        return child
    end
    for _, row in ipairs(self.rows) do
        row.button = button(text("UI_SC_Trader_Review", "Review"),
            self.width - 118, row.y + math.floor((row.height - 26) / 2), 100, TradePanel.review)
        row.button.traderRow = row
    end
    local buttonsY = self.height - 40
    self.confirmButton = button(text("UI_SC_Trader_Confirm", "Confirm trade"), 18, buttonsY, 146, TradePanel.confirm)
    self.cancelButton = button(text("UI_SC_Trader_Cancel", "Cancel review"), 174, buttonsY, 134, TradePanel.cancel)
    button(text("UI_SC_Trader_Close", "Close"), self.width - 118, buttonsY, 100, TradePanel.close)
    self:refreshButtons()
end

function TradePanel:refreshButtons()
    for _, row in ipairs(self.rows) do
        local offer = self.offers[row.index]
        row.button:setEnable(self.quote == nil and offer.available)
        local label = text("UI_SC_Trader_Review", "Review")
        if offer.unavailable == "trader_offer_sold" then label = text("UI_SC_Trader_Sold", "Sold")
        elseif not offer.available then label = text("UI_SC_Trader_OutOfStock", "Unavailable") end
        row.button:setTitle(label)
    end
    self.confirmButton:setVisible(self.quote ~= nil)
    self.cancelButton:setVisible(self.quote ~= nil)
end

function TradePanel:review(button)
    local row = button.traderRow
    local offer = self.offers[row.index]
    self.quote, self.reason = SC.TraderCatalog.quote(self.actor, self.player, offer.id, row.option)
    self.complete = false
    if self.quote then
        self.selection = row
        local names = {}
        for _, exact in ipairs(self.quote.payment) do names[#names + 1] = SC.GameplayUtil.itemType(exact.item) end
        self.paymentSummary = wrap(self.give .. "  " .. quantities(names), self.width - 36)
        self.goodsSummary = self.take .. "  " .. row.goods
    end
    self:refreshButtons()
end

function TradePanel:cancel()
    self.quote, self.reason, self.selection = nil, nil, nil
    self:refreshButtons()
end

function TradePanel:confirm()
    if not self.quote then return end
    local done, reason = SC.TraderCatalog.confirm(self.quote)
    self.quote, self.selection, self.reason, self.complete = nil, nil, reason, done == true
    local offers, _, visit = SC.TraderCatalog.offers(self.actor, self.player)
    if not offers or visit.id ~= self.visitId then return self:close() end
    self.offers = offers
    if done and SC.TraderSocial then SC.TraderSocial.bark(visit, self.actor, "sold", self.player) end
    self:refreshButtons()
end

function TradePanel:render()
    ISPanel.render(self)
    self:drawText(self.traderName, 18, 10, 0.94, 0.91, 0.79, 1, UIFont.Medium)
    for _, row in ipairs(self.rows) do
        local offer = self.offers[row.index]
        local bright = offer.available and 1 or 0.63
        local active = self.selection == row
        self:drawRect(12, row.y, self.width - 24, row.height - 2, active and 0.9 or 0.5, 0.17, 0.22, 0.19)
        local y = row.y + 5
        for _, line in ipairs(row.goodsLines) do
            self:drawText(line, 20, y, 0.88 * bright, 0.95 * bright, 0.88 * bright, 1, UIFont.Small)
            y = y + self.fontHeight
        end
        for _, line in ipairs(row.paymentLines) do
            self:drawText(line, 20, y, 0.92 * bright, 0.86 * bright, 0.74 * bright, 1, UIFont.Small)
            y = y + self.fontHeight
        end
    end
    if self.quote then
        self:drawText(self.goodsSummary, 18, self.footerY, 0.88, 0.95, 0.88, 1, UIFont.Small)
        for index, line in ipairs(self.paymentSummary) do
            self:drawText(line, 18, self.footerY + index * self.fontHeight, 0.92, 0.86, 0.74, 1, UIFont.Small)
        end
    elseif self.complete then
        self:drawText(text("UI_SC_Trader_Complete", "Trade complete."), 18, self.footerY, 0.67, 0.88, 0.68, 1, UIFont.Small)
    elseif self.reason then
        self:drawText(failure(self.reason), 18, self.footerY, 0.91, 0.76, 0.51, 1, UIFont.Small)
    end
end

function TradePanel:update()
    ISPanel.update(self)
    local now = getTimestampMs()
    if self.nextCheck and now < self.nextCheck then return end
    self.nextCheck = now + 250
    local visit = SC.TraderVisits.tradeActor(self.player, self.actor)
    if not visit or visit.id ~= self.visitId then self:close() end
end

function TradePanel:close()
    self:setVisible(false)
    self:removeFromUIManager()
    if panel == self then panel = nil end
end

local function visitId(visit)
    return type(visit) == "table" and visit.id or visit
end

function UI.isOpenFor(visit)
    return panel ~= nil and panel.visitId == visitId(visit)
end

function UI.closeFor(visit)
    if UI.isOpenFor(visit) then panel:close() end
end

function UI.open(actor, player)
    local offers, reason, visit = SC.TraderCatalog.offers(actor, player)
    if not offers then return false, reason end
    if panel then panel:close() end
    if SC.TraderSocial then SC.TraderSocial.interrupt(visit) end
    panel = TradePanel:new(actor, player, visit, offers)
    panel:initialise()
    panel:instantiate()
    panel:addToUIManager()
    panel:setVisible(true)
    if SC.TraderSocial then SC.TraderSocial.bark(visit, actor, "offer", player) end
    return true
end
