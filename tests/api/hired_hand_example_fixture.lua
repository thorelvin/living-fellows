-- SPDX-License-Identifier: MIT
HiredTest = { now = 10, id = nil, fate = nil, requests = {}, voices = {}, status = "pending", leave = {} }
local T = HiredTest
local callbacks = {}
T.events = callbacks
local inventory = { items = {} }
T.inventory = inventory
function inventory:contains(item) return self.items[item] == true end
function inventory:containsRecursive(item) return self:contains(item) end
function inventory:Remove(item)
    assert(self.items[item] and item:getContainer() == self, "removed a different item")
    self.items[item], item.container = nil, nil
end
function inventory:getFirstTypeRecurse(kind)
    for item in pairs(self.items) do if item:getFullType() == kind then return item end end
end
function T.item(kind)
    local item = { container = inventory }
    function item:getFullType() return kind end
    function item:getContainer() return self.container end
    inventory.items[item] = true
    return item
end
local player = { x = 3, y = 5, z = 0 }
T.player = player
function player:getX() return self.x end
function player:getY() return self.y end
function player:getZ() return self.z end
function player:getInventory() return inventory end
function player:isDead() return false end
function getSpecificPlayer(index) if index == 0 then return player end end
function getGameTime() return { getWorldAgeHours = function() return T.now end } end
Events = {
    OnFillInventoryObjectContextMenu = { Add = function(callback) T.menu = callback end },
}
local API = {
    supports = function(version) assert(version == "1.3"); return true end,
    addon = function(descriptor)
        T.descriptor = descriptor
        return {
            isActive = function() return true end,
            voice = {
                define = function(topic, pools) callbacks[topic] = pools.common[1]; return topic end,
                say = function(id, topic) assert(id == T.id); T.voices[#T.voices + 1] = topic; return true end,
            },
            interactions = { define = function(definition) T.interaction = definition; return true end },
            events = { on = function(topic, fn) callbacks[topic] = fn; return true end },
            tasks = { every = function(task) T.update = task.run; return true end },
            save = { section = function(section) T.save = section; return true end },
            people = {
                find = function(key) assert(key == "nora_pike"); return T.id, T.fate end,
                get = function(id)
                    if id == T.id then return T.person end
                end,
                spawn = function(request)
                    T.requests[#T.requests + 1] = request
                    return 7
                end,
                spawnStatus = function(handle) assert(handle == 7); return T.status, T.id end,
            },
            companions = { sendAway = function(id, reason)
                T.leave[#T.leave + 1] = { id = id, reason = reason }
                return T.departureAllowed
            end },
        }
    end,
}
require = function(name) assert(name == "LivingFellowsAPI"); return API end
