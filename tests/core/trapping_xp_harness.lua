-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local XP = SC.TrappingXP
local function actor(username, npc)
    return { username = username, xp = 0,
        getUsername = function(self) return self.username end,
        isNpc = function() return npc end }
end
local player, trapper, other, stranger = actor("", false), actor("lf:trapper", true),
    actor("lf:other", true), actor("npc", true)
local loaded
function getSpecificPlayer(index) if index == 0 then return player end end
SC.GameplayUtil = { call = SC.Call.value, instanceOf = function(value, name)
    return type(value) == "table" and name == "IsoPlayer"
end }
SC.Registry = {
    idOf = function(value) if value == trapper or value == other then return value.username end end,
    isActive = function(value, id) return value.username == id end,
}
STrapSystem = { instance = { getLuaObjectAt = function() return loaded end } }
assert(XP.install() and XP.isInstalled(), "missing stock trap class allows bootstrap")
STrapGlobalObject = {}
function STrapGlobalObject:clearAnimalAndChangeSprite()
    self.animal = {}
    self.serializedOwner = self.player
    self.data.player = self.player
end
function STrapGlobalObject:removeAnimal(opener)
    self.nativeCalls = self.nativeCalls + 1
    if self.errorOnRemove then
        self.data.player = self.player
        error("fixture interrupted native removal")
    end
    if self.animal.type and opener and self.player == opener:getUsername() then
        opener.xp = opener.xp + self.animal.xp
    end
    self:clearAnimalAndChangeSprite()
    return "stock", nil, 6
end
local native = STrapGlobalObject.removeAnimal
assert(XP.install() and STrapGlobalObject.removeAnimal ~= native, "delayed stock discovery installs hook")
local hook = STrapGlobalObject.removeAnimal
assert(XP.install() and STrapGlobalObject.removeAnimal == hook, "install is idempotent")

local function catch(owner, amount, managed)
    local row = setmetatable({ x = 7, y = 20, z = 0, player = owner.username,
        data = { player = owner.username, LF_TrapperSite = managed and "base:1" or nil },
        animal = { type = "rabbit", xp = amount }, nativeCalls = 0 }, { __index = STrapGlobalObject })
    function row:getIsoObject() return { getModData = function() return self.data end } end
    loaded = row
    return row
end
local row = catch(trapper, 14, true)
local value, hole, tail = row:removeAnimal(player)
assert(value == "stock" and hole == nil and tail == 6)
assert(player.xp == 14 and trapper.xp == 0 and player.username == "" and row.nativeCalls == 1,
    "a local opener earns stock XP, including an empty native SP username")
assert(row.player == trapper.username and row.data.player == trapper.username
    and row.serializedOwner == trapper.username, "serialization observes the true bait owner")
row:removeAnimal(player)
assert(player.xp == 14, "an emptied trap cannot award more XP")

row = catch(player, 8, true)
row:removeAnimal(trapper)
assert(trapper.xp == 8 and player.xp == 14 and row.data.player == player.username,
    "a companion opening a player's managed trap earns that catch's XP")
row = catch(trapper, 7, true)
row:removeAnimal(other)
assert(other.xp == 7 and trapper.xp == 8, "another companion is a valid opener")
row = catch(trapper, 11, true)
row:removeAnimal(trapper)
assert(trapper.xp == 19 and row.nativeCalls == 1, "normal owner collection is not duplicated")

row = catch(trapper, 7, false)
row:removeAnimal(player)
assert(player.xp == 14 and row.data.player == trapper.username, "unmanaged traps keep stock credit")
row = catch(trapper, 7, true)
loaded = {}
row:removeAnimal(other)
assert(other.xp == 7, "stale rows cannot receive managed XP")
row = catch(trapper, 7, true)
row:removeAnimal(stranger)
assert(stranger.xp == 0, "unregistered NPC collect stays vanilla")
row = catch(trapper, 7, true)
row:removeAnimal(nil)
assert(trapper.xp == 19, "non-collector removal stays vanilla")

row = catch(trapper, 7, true)
row.errorOnRemove = true
local clear = row.clearAnimalAndChangeSprite
row.clearAnimalAndChangeSprite = function(self) return clear(self) end
local priorClear = row.clearAnimalAndChangeSprite
assert(not pcall(row.removeAnimal, row, other), "native error propagates")
assert(row.player == trapper.username and row.data.player == trapper.username
    and row.clearAnimalAndChangeSprite == priorClear, "native error restores both owners and the original method")

local foreign = function(...) return hook(...) end
STrapGlobalObject.removeAnimal = foreign
assert(XP.remove() and not XP.isInstalled() and STrapGlobalObject.removeAnimal == foreign,
    "teardown does not displace a later hook")
row = catch(trapper, 6, true)
row:removeAnimal(player)
assert(player.xp == 14, "a retained but removed hook is inactive")
assert(XP.install())
row = catch(trapper, 6, true)
row:removeAnimal(player)
assert(player.xp == 20 and row.nativeCalls == 1 and XP.remove(), "reinstall does not stack awards")

function isClient() return true end
STrapGlobalObject.removeAnimal = native
assert(XP.install() and XP.isInstalled() and STrapGlobalObject.removeAnimal == native and XP.remove(),
    "unsupported multiplayer leaves the callback untouched")
SC_TEST_REPORT = "TRAPPING_XP_PASS stock award, exact opener, authoritative owner restore, and lifecycle controls"
