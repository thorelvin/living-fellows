-- SPDX-License-Identifier: MIT
-- The opener of a managed camp trap earns the stock Trapping award.
local SC = LivingFellows
local XP = {}
SC.TrappingXP = XP

local enabled = false
local binding
local unpackValues = table.unpack or unpack

local function singlePlayer()
    return not (type(isClient) == "function" and isClient())
        and not (type(isServer) == "function" and isServer())
end

local function genuineOpener(actor)
    local utility = SC.GameplayUtil
    if not utility or not utility.instanceOf(actor, "IsoPlayer") then return false end
    if utility.call(actor, "isNpc") == true then
        local registry = SC.Registry
        local id = registry and registry.idOf(actor)
        return id ~= nil and registry.isActive(actor, id)
    end
    if type(getSpecificPlayer) ~= "function" then return false end
    for index = 0, 3 do
        if getSpecificPlayer(index) == actor then return true end
    end
    return false
end

local function managedTrapData(trap)
    local system = type(STrapSystem) == "table" and STrapSystem.instance or nil
    if not system or system:getLuaObjectAt(trap.x, trap.y, trap.z) ~= trap then return nil end
    local object = trap:getIsoObject()
    local data = object and object:getModData()
    if type(data) == "table" and type(data.LF_TrapperSite) == "string"
        and data.LF_TrapperSite ~= "" then return data end
end

local function collect(native, trap, actor, ...)
    if not actor or not singlePlayer() or not genuineOpener(actor)
        or type(trap.animal) ~= "table" or not trap.animal.type or trap.destroyed
        or type(trap.player) ~= "string" then return native(trap, actor, ...) end
    local username = SC.GameplayUtil.call(actor, "getUsername")
    local owner, clear = trap.player, trap.clearAnimalAndChangeSprite
    if type(username) ~= "string" or username == owner or type(clear) ~= "function" then
        return native(trap, actor, ...)
    end
    local found, data = pcall(managedTrapData, trap)
    if not found or not data then return native(trap, actor, ...) end

    -- Vanilla uses the row owner only to gate its XP during collection. Use
    -- its own award and restore the real owner before it serializes the trap.
    local priorOverride = rawget(trap, "clearAnimalAndChangeSprite")
    trap.clearAnimalAndChangeSprite = function(row, ...)
        row.player = owner
        return clear(row, ...)
    end
    trap.player = username
    local result = SC.Call.pack(pcall(native, trap, actor, ...))
    trap.player = owner
    trap.clearAnimalAndChangeSprite = priorOverride
    data.player = owner
    if not result[1] then error(result[2], 0) end
    return unpackValues(result, 2, result.n)
end

function XP.install()
    enabled = true
    if binding or not singlePlayer() then return true end
    local class = type(STrapGlobalObject) == "table" and STrapGlobalObject or nil
    if not class or type(class.removeAnimal) ~= "function" then return true end
    local hook = { class = class, native = class.removeAnimal, active = true }
    hook.callback = function(trap, actor, ...)
        if hook.active then return collect(hook.native, trap, actor, ...) end
        return hook.native(trap, actor, ...)
    end
    class.removeAnimal = hook.callback
    binding = hook
    return true
end

function XP.remove()
    enabled = false
    if binding then
        binding.active = false
        if binding.class.removeAnimal == binding.callback then
            binding.class.removeAnimal = binding.native
        end
        binding = nil
    end
    return true
end

function XP.isInstalled() return enabled end
