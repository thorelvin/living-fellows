-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local R = SC.RadioEndpoints

ISHotbarAttachDefinition = {
    { type = "Back", attachments = { Rifle = "Rifle On Back" } },
    { type = "SmallBeltLeft", attachments = { Walkie = "Walkie Belt Left", Knife = "Belt Left Upside" } },
    { type = "SmallBeltRight", attachments = { Walkie = "Walkie Belt Right", Knife = "Belt Right Upside" } },
}

local function list(values)
    return { size=function() return #values end, get=function(_,index) return values[index+1] end }
end

local definitions = {
    ["Base.Belt2"] = { name="Clothing", location="base:belt",
        provides={"SmallBeltLeft","SmallBeltRight"} },
    ["Base.WalkieTalkie2"] = { name="Radio", category="Walkie" },
    ["Base.KitchenKnife"] = { name="HandWeapon", category="Knife" },
}

local function newItem(itemType)
    local definition = assert(definitions[itemType])
    local item = { __class=definition.name, slot=-1, data={ on=true, channel=90000, power=.75 } }
    function item:getFullType() return itemType end
    function item:getContainer() return self.container end
    function item:getBodyLocation() return definition.location end
    function item:getAttachmentType() return definition.category end
    function item:getAttachmentsProvided() return definition.provides and list(definition.provides) end
    function item:getAttachedSlot() return self.slot end
    function item:setAttachedSlot(value) self.slot=value end
    function item:getAttachedSlotType() return self.slotType end
    function item:setAttachedSlotType(value) self.slotType=value end
    function item:getAttachedToModel() return self.model end
    function item:setAttachedToModel(value) self.model=value end
    function item:isBroken() return false end
    function item:getDeviceData()
        local data = self.data
        return {
            getIsPortable=function() return true end,
            getIsTelevision=function() return false end,
            getIsTwoWay=function() return true end,
            getTransmitRange=function() return 2000 end,
            getIsTurnedOn=function() return data.on end,
            getHasBattery=function() return true end,
            getPower=function() return data.power end,
            getChannel=function() return data.channel end,
            getDeviceVolume=function() return .5 end,
        }
    end
    return item
end

local function newActor()
    local native, worn, attached = {}, {}, {}
    local inventory = {}
    function inventory:getItems() return list(native) end
    function inventory:contains(item)
        for _, member in ipairs(native) do if member == item then return true end end
        return false
    end
    function inventory:AddItem(value)
        local item = type(value) == "string" and newItem(value) or value
        item.container = self
        native[#native+1] = item
        return item
    end
    function inventory:Remove(item)
        for index, member in ipairs(native) do
            if member == item then table.remove(native,index); item.container=nil; return end
        end
    end
    local actor = {}
    function actor:getInventory() return inventory end
    function actor:getWornItems()
        local values, items = {}, {}
        for location,item in pairs(worn) do
            items[#items+1] = item
            values[#values+1] = { getItem=function() return item end, getLocation=function() return location end }
        end
        local group = list(values)
        group.getItemByIndex=function(_,index) return items[index+1] end
        return group
    end
    function actor:setWornItem(location,item) worn[location]=item end
    function actor:getWornItem(location) return worn[location] end
    function actor:removeWornItem(item)
        for location,member in pairs(worn) do if member == item then worn[location]=nil end end
    end
    function actor:getAttachedItems()
        local values = {}
        for model,item in pairs(attached) do
            values[#values+1] = { getItem=function() return item end, getLocation=function() return model end }
        end
        return list(values)
    end
    function actor:setAttachedItem(model,item) attached[model]=item end
    function actor:getAttachedItem(model) return attached[model] end
    function actor:removeAttachedItem(item)
        for model,member in pairs(attached) do if member == item then attached[model]=nil end end
    end
    function actor:getPrimaryHandItem() return self.primary end
    function actor:setPrimaryHandItem(value) self.primary=value end
    function actor:getSecondaryHandItem() return self.secondary end
    function actor:setSecondaryHandItem(value) self.secondary=value end
    function actor:isHandItem(item) return self.primary==item or self.secondary==item end
    function actor:removeFromHands(item)
        if self.primary == item then self.primary=nil end
        if self.secondary == item then self.secondary=nil end
    end
    function actor:getClothingItem_Back() return self.back end
    function actor:getEquipedRadio() return self.nativeRadio end
    return actor
end

local actor = newActor()
local inventory = actor:getInventory()
local radio = inventory:AddItem("Base.WalkieTalkie2")
local belt = inventory:AddItem("Base.Belt2")
local knife = inventory:AddItem("Base.KitchenKnife")
local branch = { size=function() return 1 end, get=function() return radio end }
local nested = { getItems=function() return branch end }

local okay,why = R.clip(actor,radio)
assert(not okay and why=="radio_belt_required")
actor:setWornItem("base:belt",belt)
actor:setPrimaryHandItem(belt)
assert(not R.clip(actor,radio),"a belt in the hand supplies no slots")
actor:setPrimaryHandItem(radio)
actor:setAttachedItem("Belt Left Upside",knife)
assert(R.clip(actor,radio))
local receipt = assert(R.attachment(actor,radio))
assert(receipt.index==3 and receipt.type=="SmallBeltRight" and receipt.model=="Walkie Belt Right")
assert(actor:getAttachedItem("Belt Left Upside")==knife and not actor:getPrimaryHandItem(),
    "clip preserves the tool already in the opposite slot and frees the exact hand")
assert(inventory:getItems():size()==3 and radio.data.channel==90000 and radio.data.power==.75)
assert(R.carryLocation(actor,radio)=="belt" and not R.carried(actor,radio),
    "belt attachment alone does not bypass the native radio cache")
actor.nativeRadio=radio
assert(R.carried(actor,radio)==radio and R.portable(actor,radio))
radio.data.on=false
local unwired,off=R.portable(actor,radio)
assert(not unwired and off=="radio_off" and R.carryLocation(actor,radio)=="belt")
radio.data.on=true
actor:removeWornItem(belt)
assert(not R.carried(actor,radio),"stale native cache without a worn provider is refused")
assert(R.unclip(actor,radio) and radio:getAttachedSlot()==-1 and not R.carried(actor,radio))
actor:setWornItem("base:belt",belt)
actor:setSecondaryHandItem(radio)
assert(R.carryLocation(actor,radio)=="secondary" and R.carried(actor,radio)==radio)
inventory:Remove(radio)
radio.container=nested
assert(not R.carried(actor,radio) and not R.clip(actor,radio),"stale cached hand cannot authorize a bagged radio")
inventory:AddItem(radio)
actor:setSecondaryHandItem(nil)
assert(R.restoreAttachment(actor,radio,receipt))
inventory:Remove(radio)
assert(R.clearTransferredAttachment(actor,radio) and radio:getAttachedSlot()==-1 and not R.carried(actor,radio))

local restored = newActor()
local snapshot = {schema=2,complete=true,count=3,roots={
    {id="radio",type="Base.WalkieTalkie2"},
    {id="belt",type="Base.Belt2"},
    {id="knife",type="Base.KitchenKnife"},
},equipment={
    worn={{id="belt",location="base:belt"}},
    attached={
        {id="radio",location="Walkie Belt Right",radioHotbar=receipt},
        {id="knife",location="Belt Left Upside"},
    },
}}
local ready,context = SC.Persistence._applyInventoryForTests(restored,snapshot,"radio-fixture")
assert(ready,context)
local restoredRadio = context.byId.radio
assert(restored:getInventory():getItems():size()==3 and restored:getAttachedItem("Belt Left Upside")==context.byId.knife)
assert(R.carryLocation(restored,restoredRadio)=="belt" and R.attachment(restored,restoredRadio).index==receipt.index)

snapshot.equipment.worn={}
local noBelt = newActor()
ready,context=SC.Persistence._applyInventoryForTests(noBelt,snapshot,"radio-fixture")
assert(ready and noBelt:getInventory():getItems():size()==3 and not R.attachment(noBelt,context.byId.radio),
    "lost wearable retains the same restored item inventory without claiming an impossible slot")

SC_TEST_REPORT="RADIO_HOTBAR_PASS"
