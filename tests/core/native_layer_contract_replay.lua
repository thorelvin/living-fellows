-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local firstOwner = SC.SpeechColors
SC.RoleContractChallenger = {}

local expected = "[LivingFellows/roles] speechIdentity role already has an owner"
local accepted, reason = pcall(SC.provideRole, "speechIdentity", "RoleContractChallenger")
assert(not accepted and string.find(tostring(reason), expected, 1, true),
    "test mode must reject the second speech identity owner")
assert(SC.role("speechIdentity") == firstOwner, "test rejection must preserve the original owner")

local priorTest, priorPrint = SC_TEST, print
local messages = {}
SC_TEST = false
print = function(message) messages[#messages + 1] = message end
local first = SC.provideRole("speechIdentity", "RoleContractChallenger")
local second = SC.provideRole("speechIdentity", "RoleContractChallenger")
local third = SC.provideRole("speechIdentity", "RoleContractChallenger")
print, SC_TEST = priorPrint, priorTest
assert(first == false and second == false and third == false, "game mode must refuse each duplicate")
assert(SC.role("speechIdentity") == firstOwner, "game refusal must preserve the original owner")
assert(#messages == 1 and messages[1] == expected, "duplicate owners log one diagnostic per role")

SC.Actor = { _isRegistryActor = function(actor) return actor.testOwned == true end }
local function register(id)
    local actor = { testOwned = true, data = {} }
    function actor:getModData() return self.data end
    function actor:isDead() return false end
    return assert(SC.Registry.register(actor, { id = id, recruited = true }))
end

local earlier = register("sc-native-contract-earlier")
local later = register("sc-native-contract-later")
assert(firstOwner.valid(earlier.speechColorKey), "the first silent recruit gets a color at registration")
assert(firstOwner.valid(later.speechColorKey), "the second silent recruit gets a color at registration")
assert(earlier.speechColorKey ~= later.speechColorKey, "silent recruits reserve different speech colors")

local pen = { __class = "HandWeapon", data = {} }
function pen:getFullType() return "Base.Pen" end
function pen:hasModData() return next(self.data) ~= nil end
function pen:getModData() return self.data end
local carrier = {}
function carrier:getInventory() return { items = { pen } } end

local personal = { ownerId = earlier.id, key = "test.pen", kind = "writing_implement" }
assert(SC.PersonalItems.restoreMarker(pen, personal))
assert(SC.PersonalItems.personalRecord(pen).kind == "writing_implement")
assert(#SC.InventoryIndex.get(carrier).weapons == 0,
    "a marked personal writing implement must stay out of weapon candidates")

pen.data = {}
SC.InventoryIndex.touch(carrier)
local ordinary = SC.InventoryIndex.get(carrier).weapons
assert(#ordinary == 1 and ordinary[1] == pen, "the same unmarked pen remains a weapon candidate")
SC_TEST_REPORT = "NATIVE_LAYER_CONTRACT_REPLAY_PASS"
