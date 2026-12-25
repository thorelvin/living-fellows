-- SPDX-License-Identifier: MIT
-- API 1.4 step Q8 through the public facade, before 1.4 is published:
-- lf.npcs.define and lf.npcs.status. The owner itself (recognition,
-- relationships, self-defence) is covered in the external-npcs groups.

local SC = LivingFellows
local API, Host, N = SC.API, SC.ApiHost, SC.ExternalNpcs
local U = SC.GameplayUtil
local checks = 0
local realPrint, logs = print, {}
print = function(line) logs[#logs + 1] = tostring(line) end
-- The group loads every module up front; registration's requires are no-ops.
function require() return true end

local function check(value, message)
    checks = checks + 1
    assert(value, "api npcs check " .. tostring(checks) .. ": " .. message)
end

local clock = 100000
U.nowMs = function() return clock end
function getGameTime() return { getWorldAgeHours = function() return 500 end } end

local function body()
    local value = { __class = "IsoZombie", modData = {}, dead = false }
    function value:isZombie() return true end
    function value:isDead() return self.dead end
    function value:hasModData()
        for _ in pairs(self.modData) do return true end
        return false
    end
    function value:getModData() return self.modData end
    return value
end
local oldInstanceOf = U.instanceOf
U.instanceOf = function(value, class)
    if type(value) == "table" and value.__class ~= nil then return value.__class == class end
    return oldInstanceOf(value, class)
end

N._clearForTests()
check(Host.preview("1.4"), "the preview hook opens 1.4 before any add-on")
local one = assert(API.addon({ id = "np.one", name = "NPCs one", version = "1", api = "1.4" }))
local old = assert(API.addon({ id = "np.old", name = "NPCs old", version = "1", api = "1.3" }))
check(type(one.npcs) == "table" and type(one.npcs.define) == "function" and type(one.npcs.status) == "function",
    "a 1.4 add-on has lf.npcs.define and lf.npcs.status")
check(old.npcs == nil, "a 1.3 add-on has no lf.npcs")

local function refused(handle, definition, code)
    local okay, reason = handle.npcs.define(definition)
    return okay == false and reason == code
end
check(refused(one, "guards", "npc_invalid"), "a definition must be a table")
check(refused(one, { name = "Bad Name", modDataKey = "K" }, "npc_invalid"), "the name uses the add-on Name format")
check(refused(one, { name = "guards" }, "npc_invalid"), "a mod data key is required")
check(refused(one, { name = "guards", modDataKey = "" }, "npc_invalid"), "and must not be blank")
check(refused(one, { name = "guards", modDataKey = "OneGuard", hostileKey = true }, "npc_invalid"),
    "a hostile key must be text")
check(refused(one, { name = "guards", modDataKey = "OneGuard", rule = "ignore" }, "npc_invalid"),
    "a target rule field is not an NPC field")
check(one.npcs.define({ name = "guards", modDataKey = "OneGuard", hostileKey = "OneHostile" }) == true,
    "a valid definition queues")
check(refused(one, { name = "guards", modDataKey = "Other" }, "npc_name_taken"), "a name queues once")
check(one.npcs.define({ name = "traders", modDataKey = "OneTrader" }) == true, "a second definition queues")
check(refused(one, { name = "third", modDataKey = "OneThird" }, "npc_limit_reached"), "two per add-on")
local early, earlyWhy = one.npcs.status("guards")
check(early == nil and earlyWhy == "api_unavailable", "status waits for the seal")

-- Eight in all, bound in the seal's order (add-on ids sorted): np.x5 comes last.
local others = {}
for index = 2, 5 do
    local handle = assert(API.addon({ id = "np.x" .. index, name = "NPCs " .. index, version = "1", api = "1.4" }))
    check(handle.npcs.define({ name = "one", modDataKey = "A" .. index .. "a" }) == true
        and handle.npcs.define({ name = "two", modDataKey = "A" .. index .. "b" }) == true,
        "add-on " .. index .. " queues two")
    others[index] = handle
end
check(not N.active(), "nothing binds before the seal")

SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
SC.State.active = true
check(refused(one, { name = "late", modDataKey = "Late" }, "api_sealed"), "no definitions after the seal")

local guard = body()
guard.modData.OneGuard = true
check(U.isAddonNpc(guard) and not U.isZombie(guard), "a body carrying the add-on's key is its NPC")
local counts = one.npcs.status("guards")
check(type(counts) == "table" and counts.neutral == 1 and counts.hostile == 0, "status counts it as neutral")
guard.modData.OneHostile = true
counts = one.npcs.status("guards")
check(counts.neutral == 0 and counts.hostile == 1, "and as hostile once its key is true")
check(one.npcs.status("traders").neutral == 0, "the other definition counts its own bodies")
local missing, why = one.npcs.status("nobody")
check(missing == nil and why == "npc_not_found", "an unknown name is not found")
missing, why = one.npcs.status(5)
check(missing == nil and why == "npc_not_found", "a non-name is not found")
missing, why = one.npcs.status("one")
check(missing == nil and why == "npc_not_found", "another add-on's definition is not readable")

local fourth = others[4].npcs.status("two")
check(type(fourth) == "table", "the eighth definition (add-on 4) bound")
missing, why = others[5].npcs.status("one")
check(missing == nil and why == "npc_not_found", "the ninth (add-on 5) was refused at the seal")
local console = table.concat(logs, "\n")
check(console:find("np.x4 1: 0 lines, 0 listeners, 2/2 NPC kinds bound", 1, true),
    "the seal summary counts an add-on's bound NPC kinds")
check(console:find("np.x5 1: 0 lines, 0 listeners, 0/2 NPC kinds bound, refused: np.x5:one (npc_limit_reached), "
    .. "np.x5:two (npc_limit_reached)", 1, true), "and lists the refused ones")
check(console:find("np.x5:one: name allows up to eight NPC definitions across add-ons (npc_limit_reached)", 1, true),
    "each refusal at the seal is logged with its rule")
local support = {}
Host.appendSupportSummary(support)
local report = table.concat(support, "\n")
check(report:find("API NPC kinds np.one: 2 bound of 2", 1, true) and report:find("API NPC kinds np.x5: 0 bound of 2", 1, true),
    "the support summary counts them: " .. report)
check(report:find("API NPC kind refused: np.x5:two (npc_limit_reached)", 1, true), "and lists each refused kind")
local late = body()
late.modData.A5a = true
check(U.isZombie(late) and not U.isAddonNpc(late), "so its bodies stay ordinary zombies")

local function recordOf(id)
    for _, candidate in ipairs(Host.ordered()) do
        if candidate.id == id then return candidate end
    end
end
Host.disable(recordOf("np.one"), "all", "test")
missing, why = one.npcs.status("guards")
check(missing == nil and why == "api_unavailable", "a disabled add-on cannot read status")
check(U.isAddonNpc(guard), "but its people stay people: recognition is data only")

U.instanceOf = oldInstanceOf
N._clearForTests()
print = realPrint
print("API_NPCS_PASS checks=" .. checks)
