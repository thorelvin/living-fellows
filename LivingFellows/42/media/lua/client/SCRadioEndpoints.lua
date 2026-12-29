-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local SC=LivingFellows
SC.RadioEndpoints=SC.RadioEndpoints or {}
local R=SC.RadioEndpoints
local issued=setmetatable({}, {__mode="k"})

local function call(object, method, ...)
    return SC.ControlUtil.call(object, method, ...)
end

local function rootOwns(actor, item)
    local inventory = call(actor, "getInventory")
    return inventory ~= nil and call(item, "getContainer") == inventory
        and SC.GameplayUtil.containerContainsIdentity(inventory, item) == true
end

function R.isHandset(item)
    if not item or not SC.GameplayUtil.instanceOf(item, "Radio") then return false end
    local data = call(item, "getDeviceData")
    return data ~= nil and call(data, "getIsPortable") == true
        and call(data, "getIsTelevision") ~= true and call(data, "getIsTwoWay") == true
end

local function slotDefinitions()
    if type(ISHotbarAttachDefinition) ~= "table" and type(require) == "function" then
        pcall(require, "Hotbar/ISHotbarAttachDefinition")
    end
    return ISHotbarAttachDefinition or {}
end

-- Match the game's slot providers without creating an ISHotbar for a
-- companion. The stock back slot is first; worn clothes provision the rest.
local function slotsFor(actor)
    local slots, byType, definitions = {}, {}, {}
    local stock = slotDefinitions()
    for _, def in ipairs(stock) do definitions[def.type] = def end
    local function add(kind)
        local def = definitions[kind]
        if def and not byType[kind] then
            local slot = { index=#slots+1, type=kind, def=def }
            slots[#slots+1],byType[kind] = slot,slot
        end
    end
    add("Back")
    local worn = call(actor, "getWornItems")
    local count = tonumber(call(worn, "size")) or 0
    for index = 0, math.min(count,128)-1 do
        local clothing = call(worn, "getItemByIndex", index)
        if clothing and call(actor, "isHandItem", clothing) ~= true and rootOwns(actor,clothing) then
            for _, kind in ipairs(SC.ControlUtil.list(call(clothing, "getAttachmentsProvided"),64)) do
                add(kind)
            end
        end
    end
    return slots,byType
end

local function modelFor(slot, item)
    local category = call(item, "getAttachmentType")
    if category ~= nil and slot and type(slot.def.attachments) == "table" then
        return slot.def.attachments[category]
    end
end

local function isIndex(value)
    return type(value) == "number" and value >= 1 and value <= 128 and value == math.floor(value)
end

function R.attachment(actor, item)
    if not R.isHandset(item) or not rootOwns(actor,item) then return nil end
    local index = call(item, "getAttachedSlot")
    local kind = call(item, "getAttachedSlotType")
    local model = call(item, "getAttachedToModel")
    if not isIndex(index) or type(kind) ~= "string" or type(model) ~= "string"
        or model == "" or model == "null" or call(actor,"getAttachedItem",model) ~= item then
        return nil
    end
    local _,byType = slotsFor(actor)
    if modelFor(byType[kind],item) ~= model then return nil end
    return { index=index, type=kind, model=model }
end

function R.carryLocation(actor, item)
    if not actor or not R.isHandset(item) then return nil,"not_a_radio" end
    if not rootOwns(actor,item) then return nil,"radio_not_owned" end
    if call(actor,"getPrimaryHandItem") == item then return "primary" end
    if call(actor,"getSecondaryHandItem") == item then return "secondary" end
    if call(actor,"getClothingItem_Back") == item then return "back" end
    local attached = R.attachment(actor,item)
    if attached then
        if attached.type == "SmallBeltLeft" or attached.type == "SmallBeltRight" then
            return "belt"
        end
        return "hotbar"
    end
    return nil,"radio_not_equipped"
end

-- The engine's cached radio alone can lag a hands change or a transfer.
-- Require matching current physical evidence before granting a capability.
function R.carried(actor, expected)
    if not actor or call(actor,"isDead") == true then return nil,"radio_source_invalid" end
    local active = call(actor,"getEquipedRadio")
    local item = expected or active
    if not item then return nil,"radio_not_equipped" end
    local location,why = R.carryLocation(actor,item)
    if not location then return nil,why end
    if active ~= item then return nil,"radio_not_equipped" end
    return item,"radio_ready"
end

local function attachedItems(actor)
    local group = call(actor,"getAttachedItems")
    local count = tonumber(call(group,"size"))
    if not count or count < 0 or count > 128 then return nil end
    local result = {}
    for index = 0,count-1 do
        local row = call(group,"get",index)
        local item, location = call(row,"getItem"),call(row,"getLocation")
        if not item or not location then return nil end
        result[#result+1] = {item=item,location=location}
    end
    return result
end

local function slotFree(rows, slot, index, item)
    if not rows then return false end
    local models = slot.def.attachments or {}
    for _, row in ipairs(rows) do
        if row.item ~= item then
            if call(row.item,"getAttachedSlotType") == slot.type
                or call(row.item,"getAttachedSlot") == index then return false end
            for _, model in pairs(models) do
                if row.location == model then return false end
            end
        end
    end
    return true
end

local function hasAttachment(rows, item)
    for _, row in ipairs(rows or {}) do
        if row.item == item then return true end
    end
    return false
end

function R.clipChoice(actor,item)
    if not R.isHandset(item) then return nil,"not_a_radio" end
    if not rootOwns(actor,item) then return nil,"radio_not_owned" end
    local rows = attachedItems(actor)
    if not rows then return nil,"radio_attachment_unavailable" end
    if hasAttachment(rows,item) then return "unclip" end
    if call(item,"isBroken") == true then return nil,"radio_broken" end
    local slots = slotsFor(actor)
    local compatible
    for _, slot in ipairs(slots) do
        local model = modelFor(slot,item)
        if model and model ~= "null" then
            compatible = true
            if slotFree(rows,slot,slot.index,item) then return "clip",slot,model end
        end
    end
    return nil,compatible and "radio_slots_full" or "radio_belt_required"
end

local function clearAttachment(actor,item)
    call(actor,"removeAttachedItem",item)
    local rows = attachedItems(actor)
    if not rows or hasAttachment(rows,item) then return false end
    call(item,"setAttachedSlot",-1)
    call(item,"setAttachedSlotType",nil)
    call(item,"setAttachedToModel",nil)
    call(actor,"resetModelNextFrame")
    return call(item,"getAttachedSlot") == -1
        and call(item,"getAttachedSlotType") == nil and call(item,"getAttachedToModel") == nil
end

local function attach(actor,item,slot,index,model)
    call(actor,"setAttachedItem",model,item)
    call(item,"setAttachedSlot",index)
    call(item,"setAttachedSlotType",slot.type)
    call(item,"setAttachedToModel",model)
    local confirmed = R.attachment(actor,item)
    if not confirmed or confirmed.index ~= index then
        clearAttachment(actor,item)
        return false,"radio_attachment_unverified"
    end
    local primary = call(actor,"getPrimaryHandItem") == item
    local secondary = call(actor,"getSecondaryHandItem") == item
    if primary or secondary then
        call(actor,"removeFromHands",item)
        if call(actor,"getPrimaryHandItem") == item or call(actor,"getSecondaryHandItem") == item then
            clearAttachment(actor,item)
            if primary then call(actor,"setPrimaryHandItem",item) end
            if secondary then call(actor,"setSecondaryHandItem",item) end
            return false,"radio_hand_release_unverified"
        end
    end
    call(actor,"resetModelNextFrame")
    return true
end

function R.clip(actor,item)
    local action,slot,model = R.clipChoice(actor,item)
    if action ~= "clip" then return false,action and "radio_already_clipped" or slot end
    return attach(actor,item,slot,slot.index,model)
end

function R.unclip(actor,item)
    if not R.isHandset(item) or not rootOwns(actor,item) then return false,"radio_not_owned" end
    if not hasAttachment(attachedItems(actor),item) then return false,"radio_not_clipped" end
    if not clearAttachment(actor,item) then return false,"radio_attachment_unverified" end
    return true
end

function R.clearTransferredAttachment(actor,item)
    if not R.isHandset(item) or rootOwns(actor,item) then return false end
    local rows = attachedItems(actor)
    if not rows or not hasAttachment(rows,item) and not isIndex(call(item,"getAttachedSlot")) then
        return false
    end
    return clearAttachment(actor,item)
end

function R.restoreAttachment(actor,item,saved)
    if not R.isHandset(item) or not rootOwns(actor,item) then return false,"radio_not_owned" end
    local _,byType = slotsFor(actor)
    local slot = byType[saved.type]
    local model = modelFor(slot,item)
    if not slot or not isIndex(saved.index) or not model or model ~= saved.model then
        return false,"radio_belt_required"
    end
    local rows = attachedItems(actor)
    if not slotFree(rows,slot,saved.index,item) then return false,"radio_slots_full" end
    return attach(actor,item,slot,saved.index,model)
end

function R.station(player,computer)
    if SC.EmmaAccess and not SC.EmmaAccess.enabled() then return nil,"Station unavailable." end
    if SC.EmmaJump and SC.EmmaJump.active(player,computer) then return nil,"Borrowed power cannot run the station radio." end
    if not SC.Terminal.near(player,computer) or not (SC.Terminal.normalPowered or SC.Terminal.powered)(computer) then return nil,"Station unavailable." end
    local state=SC.TerminalHardware.state(computer,false)
    local receiver,data,item=SC.TerminalHardware.receiver(computer)
    if not state or not receiver then return nil,"Mount a usable two-way radio first." end
    local source={kind="station",owner=player,computer=computer,receiver=receiver,data=data,item=item,generation=state.generation}
    issued[source]=true
    return source
end
function R.isEndpoint(source) return type(source)=="table" and issued[source]==true end
-- Kahlua does not collect weak-key entries. Automatic reports release their
-- short-lived capabilities explicitly after the native receipt finishes.
function R.release(source) if type(source)=='table' then issued[source]=nil end end
function R.validate(player,source)
    if not R.isEndpoint(source) or source.owner~=player or SC.ControlUtil.call(player,"isDead")==true then return false,"radio_source_invalid" end
    if source.kind=="handheld" then
        local okay,reason=SC.TaxiBooking.checkRadio(player,source.item)
        if not okay then return false,reason end
        if R.carried(player,source.item)~=source.item
            or SC.ControlUtil.call(source.item,"getDeviceData")~=source.data then return false,"radio_not_equipped" end
        return true,"radio_ready"
    end
    if source.kind=="station" and SC.EmmaAccess and not SC.EmmaAccess.enabled() then
        return false,"station_unavailable"
    end
    if source.kind=="camp_station" then
        local base=SC.BaseLife and SC.BaseLife.active()
        local os=SC.Terminal.peekState(source.computer)
        if not base or base.id~=source.baseId or not SC.BaseLife.isInside(source.computer)
            or not os or os.locked
            or SC.BaseLife.resolveObject(source.reference)~=source.computer then return false,"station_changed_or_unpowered" end
        if not (SC.Terminal.normalPowered or SC.Terminal.powered)(source.computer)
            then return false,"station_changed_or_unpowered" end
    end
    local state=SC.TerminalHardware.state(source.computer,false)
    if not SC.ControlUtil.present(source.computer) or not state or state.generation~=source.generation
        or not SC.TerminalHardware.powered(source.computer) then return false,"station_changed_or_unpowered" end
    local receiver,data,item=SC.TerminalHardware.receiver(source.computer)
    if receiver~=source.receiver or data~=source.data or item~=source.item then return false,"station_receiver_changed" end
    if SC.ControlUtil.call(data,"getIsTelevision")==true or SC.ControlUtil.call(data,"getIsTwoWay")~=true or SC.ControlUtil.call(data,"getIsTurnedOn")~=true
        or SC.ControlUtil.call(data,"getMicIsMuted")==true or SC.ControlUtil.call(data,"isNoTransmit")==true
        or (SC.ControlUtil.call(data,"getTransmitRange") or 0)<=0 then return false,"station_radio_unavailable" end
    return true,"radio_ready"
end
function R.origin(source)
    if R.isEndpoint(source) then return SC.ControlUtil.position(source.kind=="handheld" and source.owner or source.computer) end
end
function R.portable(player,item)
    if R.isEndpoint(item) then
        local okay,reason=R.validate(player,item)
        return okay and item or nil,reason
    end
    item=item or call(player,"getEquipedRadio")
    local carried,reason=R.carried(player,item)
    if not carried then return nil,reason end
    local okay
    okay,reason=SC.TaxiBooking.checkRadio(player,item)
    if not okay then return nil,reason end
    local source={kind="handheld",owner=player,item=item,receiver=item,
        data=SC.ControlUtil.call(item,"getDeviceData")}
    issued[source]=true
    return source
end
function R.campStation(player,computer,baseId)
    local base=SC.BaseLife and SC.BaseLife.active()
    if not base or base.id~=baseId or not SC.BaseLife.isInside(computer)
        or not SC.Terminal.isComputer(computer) then return nil,"station_unavailable" end
    local os=SC.Terminal.peekState(computer)
    if not os or os.locked then return nil,"station_unavailable" end
    local state=SC.TerminalHardware.state(computer,false)
    local receiver,data,item=SC.TerminalHardware.receiver(computer)
    local reference=SC.BaseLife.describeObject(computer,true)
    if not state or not receiver or not reference then return nil,"station_unavailable" end
    local source={kind="camp_station",owner=player,computer=computer,receiver=receiver,
        data=data,item=item,generation=state.generation,reference=reference,baseId=baseId}
    issued[source]=true
    local called,okay,reason=pcall(R.validate,player,source)
    if called and okay then return source,reason end
    R.release(source)
    if not called then error(okay,0) end
    return nil,reason
end
function R.ready(source)
    if not R.isEndpoint(source) then return false,"radio_source_invalid" end
    local okay,reason=R.validate(source.owner,source)
    if not okay then return false,reason end
    if source.kind=="station" and not SC.Terminal.near(source.owner,source.computer)
        then return false,"station_unavailable" end
    local data=source.data
    local channel=tonumber(SC.ControlUtil.call(data,"getChannel"))
    if not channel or channel<1 or channel~=math.floor(channel)
        or (tonumber(SC.ControlUtil.call(data,"getDeviceVolume")) or 0)<=0
        or SC.ControlUtil.call(data,"isPlayingMedia")==true then return false,"radio_unavailable" end
    return true
end
function R.link(a,b)
    if not R.ready(a) or not R.ready(b) then return false end
    if SC.ControlUtil.call(a.data,"getChannel")~=SC.ControlUtil.call(b.data,"getChannel") then return false end
    local ax,ay=R.origin(a)
    local bx,by=R.origin(b)
    local first=tonumber(SC.ControlUtil.call(a.data,"getTransmitRange")) or 0
    local last=tonumber(SC.ControlUtil.call(b.data,"getTransmitRange")) or 0
    return ax~=nil and bx~=nil and (ax-bx)^2+(ay-by)^2<=(math.min(first,last)*.9)^2
end
function R.activeReceiver(player)
    if SC.EmmaAccess and not SC.EmmaAccess.enabled() then return nil end
    local window=SC.Terminal and SC.Terminal.window
    if window and not window.closed and window.player==player and not window.system.locked
        and SC.Terminal.near(player,window.object) then return SC.TerminalHardware.receiver(window.object) end
end
function R.reset() issued=setmetatable({}, {__mode="k"}) end
return R
