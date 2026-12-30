-- SPDX-License-Identifier: MIT
-- Built-in story encounters and add-ons share a single visible choice.
-- The player decides once. A story never registers an add-on to ask for help.

local SC = LivingFellows
local Offers = {}
SC.RescueOffers = Offers
local addon
local current, responding
local Card

local function close(o)
    if o ~= current then return end
    current = nil
    if o.card then
        pcall(o.card.setVisible, o.card, false)
        pcall(o.card.removeFromUIManager, o.card)
    end
end

function Offers.clear(actor)
    if current and (not actor or actor == current.actor) then close(current) end
end

function Offers.cancel(record)
    if current and current.record == record then close(current) end
end

function Offers.bind(api)
    if current and not current.folk then close(current) end
    addon = api
end

local function authorized(o)
    if SC.State ~= o.state then return false end
    if o.folk then return o.folk.ready(o.folk) == true end
    return addon and o.record.id == o.owner and addon.authorized(o.record) == true
end

local function changed(o)
    if getCell() ~= o.cell or getSpecificPlayer(0) ~= o.player or o.player:isDead()
        or SC.Registry.byId(o.id) ~= o.entry or o.entry.actor ~= o.actor or o.entry.recruited ~= o.recruited
        or o.entry.rescueLeg ~= o.leg or not SC.Registry.isActive(o.actor, o.id) or o.actor:isDead()
        or o.player:getCurrentSquare() ~= o.from or o.actor:getCurrentSquare() ~= o.at
        or SC.Commands.peekExisting(o.actor) ~= o.command or o.command.commandSerial ~= o.serial
        or SC.Rescue.revision() ~= o.revision or o.card.removed or not o.card:getIsVisible() then return true end
    return o.square and o.cell:getGridSquare(o.x, o.y, o.z) ~= o.square
end

local function invalid(o)
    if not authorized(o) then return "disabled" end
    local now = getTimestampMs()
    if now < o.start or now >= o.start + 15000 then return "expired" end
    if changed(o) then return "changed" end
end

local function decline(o, reason)
    if not o.folk and reason ~= "disabled" and authorized(o) then
        addon.declined(o.record, o.id, o.action, reason)
    end
end

local function dismiss(o, reason)
    close(o)
    pcall(decline, o, reason)
end

function Offers.update()
    local o = current
    if not o then return end
    local ok, reason = pcall(invalid, o)
    if not ok or reason then dismiss(o, ok and reason or "changed") end
end

local function confirm(o)
    local reason = invalid(o)
    if reason then dismiss(o, reason) return end
    -- Consume before dispatch, even if a callback rejects the request.
    close(o)
    local eligible, _, side = SC.Rescue.offerCandidate(o.actor, o.player, o.action, o.square)
    if not eligible or side ~= o.side or SC.Names.displayName(o.entry, false) ~= o.name
        or not SC.Rescue.approve(o.actor, o.player, o.action, o.square, o.folk or o.record) then
        decline(o, "changed")
    end
end

local function inside(button, x, y)
    return button.enable and button:getIsVisible() and button:isMouseOver()
        and x >= 0 and x < button.width and y >= 0 and y < button.height
end

-- A matching press and release must start on this visible, armed button.
-- ISButton.forceClick and a release from a menu that just closed cannot consent.
local function press(button, x, y)
    button.pressed = inside(button, x, y)
    return true
end

local function release(button, x, y)
    local pressed, o = button.pressed, current
    button.pressed = false
    if pressed and o and o.card.accept == button and inside(button, x, y) then
        responding = true
        local ok = pcall(confirm, o)
        if not ok then dismiss(o, "changed") end
        responding = nil
    end
    return true
end

local function refuse(card)
    if current and current.card == card then dismiss(current, "declined") end
end

local function paint(self)
    ISPanel.prerender(self)
    local now = getTimestampMs()
    self.armAt = self.armAt or now + 650
    if now >= self.armAt and not self.accept.enable then self.accept:setEnable(true) end
    self:drawText(self.author, 12, 8, .77, .83, .83, 1, UIFont.Small)
    self:drawText(self.patient, 12, 8 + self.line, 1, 1, 1, 1, UIFont.Small)
    if self.detail then self:drawText(self.detail, 12, 8 + self.line * 2, 1, 1, 1, 1, UIFont.Small) end
end

local function label(o, text)
    if o.action == "carry" then return text("UI_SC_Rescue_Carry", "Carry") end
    if o.action == "help_walk" then return text("UI_SC_Rescue_HelpWalk", "Help walk") end
    if o.action == "walk_with" then return text("UI_SC_Rescue_WalkHere", "Walk here together") end
    if SC.Rescue.status(o.actor, o.player) == "help_walk" then
        return text("UI_SC_Rescue_StopHelping", "Stop helping")
    end
    return text("UI_SC_Rescue_SetDown", "Set down")
end

local function show(o)
    if not Card then
        require "ISUI/ISPanel"
        require "ISUI/ISButton"
        Card = ISPanel:derive("SCRescueOfferCard")
        Card.prerender = paint
    end
    local text = SC.GameplayUtil.text
    local author = not o.folk and addon.name(o.record) or o.owner
    if type(author) ~= "string" or author == "" or author:find("%c") then author = o.owner end
    local title = o.folk and text("UI_SC_Rescue_OfferFolk", "Strange Folk")
        or text("UI_SC_Rescue_OfferBy", "Suggested by " .. author, author)
    local name = text("UI_SC_Rescue_OfferFor", "Will you help " .. o.name .. "?", o.name)
    local note
    if o.square then
        note = text("UI_SC_Rescue_OfferGoal", "Walk together to " .. o.x .. ", " .. o.y
            .. " on level " .. o.z .. ".", tostring(o.x), tostring(o.y), tostring(o.z))
    elseif o.action ~= "set_down" then
        note = text("UI_SC_Rescue_OfferRest", "They will need help moving until their leg heals.")
    end
    local yes, no = label(o, text), text("UI_SC_Request_NotNow", "Not now")
    local manager = getTextManager()
    local function width(s) return manager:MeasureStringX(UIFont.Small, s) end
    local line = manager:getFontHeight(UIFont.Small) + 4
    local left, right = width(no) + 32, width(yes) + 32
    local w = math.max(left + right + 12, width(title), width(name), width(note or "")) + 24
    if not o.folk and w + 32 > getPlayerScreenWidth(0) and author ~= o.owner then
        title = text("UI_SC_Rescue_OfferBy", "Suggested by " .. o.owner, o.owner)
        w = math.max(left + right + 12, width(title), width(name), width(note or "")) + 24
    end
    local h = line * (note and 4 or 3) + 34
    if w + 32 > getPlayerScreenWidth(0) or h + 96 > getPlayerScreenHeight(0) then return false end
    local x = getPlayerScreenLeft(0) + math.floor((getPlayerScreenWidth(0) - w) / 2)
    local panel = Card:new(x, getPlayerScreenTop(0) + 72, w, h)
    o.card = panel
    panel.backgroundColor.a = .94
    panel.line, panel.author, panel.patient, panel.detail = line, title, name, note
    panel:initialise()
    local y = h - line - 18
    local later = ISButton:new(12, y, left, line + 8, no, panel, refuse)
    later:initialise()
    panel:addChild(later)
    local accept = ISButton:new(w - right - 12, y, right, line + 8, yes, panel, function() end)
    panel.accept = accept
    accept.autoAddJoypadButton = false
    accept:initialise()
    accept:setEnable(false)
    accept.onMouseDown, accept.onMouseUp = press, release
    panel:addChild(accept)
    panel:addToUIManager()
    return panel:getIsVisible()
end

local function whole(n, low, high)
    return type(n) == "number" and n >= low and n <= high and n == math.floor(n)
end

local function request(record, id, action, target, folk)
    local rescue = SC.Rescue
    if not rescue or not folk and (not addon or not addon.authorized(record)) then return false, "api_unavailable" end
    if folk and not folk.ready(folk) then return false, "rescue_unavailable" end
    if action ~= "carry" and action ~= "help_walk" and action ~= "walk_with" and action ~= "set_down" then
        return false, "rescue_unavailable"
    end
    local player, entry = getSpecificPlayer(0), SC.Registry.byId(id)
    local actor = entry and entry.actor
    if not player or not actor or actor == player or not folk and entry.recruited ~= true or not SC.Registry.isActive(actor, id)
        or actor:isDead() or player:isDead() then return false, "rescue_unavailable" end
    local o = { actor = actor, player = player, id = id, entry = entry, owner = record and record.id or "", record = record,
        folk = folk, recruited = entry.recruited,
        leg = entry.rescueLeg, state = SC.State, cell = getCell(), action = action, name = SC.Names.displayName(entry, false),
        from = player:getCurrentSquare(), at = actor:getCurrentSquare(), revision = rescue.revision() }
    o.command = SC.Commands.peekExisting(actor)
    if not o.command then return false, "rescue_unavailable" end
    o.serial = o.command.commandSerial
    if not o.cell or not o.at or not o.from or o.revision == nil or type(o.name) ~= "string" or o.name == ""
        or o.name:find("%c") then return false, "rescue_unavailable" end
    if action == "walk_with" then
        if type(target) ~= "table" or getmetatable(target) ~= nil or not whole(target.x, -1000000, 1000000)
            or not whole(target.y, -1000000, 1000000) or not whole(target.z, -32, 31) then
            return false, "rescue_target_invalid"
        end
        for k in pairs(target) do
            if k ~= "x" and k ~= "y" and k ~= "z" then return false, "rescue_target_invalid" end
        end
        o.x, o.y, o.z = target.x, target.y, target.z
        o.square = o.cell:getGridSquare(o.x, o.y, o.z)
        if not o.square or folk and o.square ~= folk.square then return false, "rescue_unavailable" end
    elseif target ~= nil then return false, "rescue_target_invalid" end
    local possible, reason, side = rescue.offerCandidate(actor, player, action, o.square)
    if not possible then return false, reason or "rescue_unavailable" end
    o.side, o.start, current = side, getTimestampMs(), o
    if not show(o) then return false, "rescue_unavailable" end
    return true
end

local function present(record, id, action, target, folk)
    if current or responding then return false, "rescue_busy" end
    local ok, accepted, reason = pcall(request, record, id, action, target, folk)
    if not ok or not accepted then
        if current then close(current) end
        return false, ok and reason or "rescue_unavailable"
    end
    return true
end

function Offers.request(record, id, action, target)
    return present(record, id, action, target)
end

function Offers.story(folk)
    local q = folk.square
    local target = q and { x = q:getX(), y = q:getY(), z = q:getZ() }
    return present(nil, folk.id, folk.action, target, folk)
end

return Offers
