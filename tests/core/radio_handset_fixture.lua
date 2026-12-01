-- SPDX-License-Identifier: MIT
-- Native-style held radio ownership for the radio exchange fixtures.
local SC = LivingFellows
SC.ControlUtil = SC.ControlUtil or {}
if not SC.ControlUtil.call then
    SC.ControlUtil.call = function(object,name,...)
        if object and type(object[name])=="function" then return object[name](object,...) end
    end
end
function SC_TEST_INSTALL_RADIO_HANDSET(actor,item)
    local U = SC.GameplayUtil
    if not U.testRadioTypes then
        U.testRadioTypes = true
        local previous = U.instanceOf
        U.instanceOf = function(value,name)
            return (name=="Radio" and value and value.testRadio==true)
                or (previous and previous(value,name)==true) or false
        end
        if not U.containerContainsIdentity then
            U.containerContainsIdentity = function(inventory, candidate)
                for _, held in ipairs(inventory:getItems()) do
                    if held==candidate then return true end
                end
                return false
            end
        end
    end
    local inventory = actor:getInventory()
    if type(inventory.getItems)~="function" then
        function inventory:getItems() return self.items end
    end
    if not inventory.items then inventory.items={} end
    inventory.items[#inventory.items+1] = item
    item.testRadio = true
    local data = item:getDeviceData()
    function data:getIsPortable() return true end
end
