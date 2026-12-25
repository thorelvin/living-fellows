-- SPDX-License-Identifier: MIT

-- Other mods' NPCs on zombie bodies (API 1.4 lf.npcs.define). An add-on names
-- the mod data key that marks its bodies and, if it likes, a second key whose
-- value true makes a body hostile to the player's party. LF reads mod data
-- only, on bodies its own scans already found; it never writes to them and
-- never moves them. Stay With Me, A-Life and Bandits keep their own bodies.
-- A neutral body that strikes the player or a companion is hostile to the
-- party until no one in the party has seen it for 30 s.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.ExternalNpcs = SC.ExternalNpcs or {}
local Npcs = SC.ExternalNpcs

local PER_OWNER, TOTAL = 2, 8
local RECENT_MS = 5000
local SEEN_LIMIT = 64
local GRUDGE_MS = 30000
local GRUDGE_LIMIT = 16
local HIT_RADIUS = 2.5

local entries, byId, byOwner = {}, {}, {}
-- body -> { entry, at }: bodies recognised lately, for status counts.
local seen = setmetatable({}, { __mode = "k" })
local seenCount = {}
-- body -> { victim, seenAt }: a neutral body that struck the party.
local grudges = setmetatable({}, { __mode = "k" })
-- party member -> { attacker, health }: the engine's last attacker mark.
local marks = setmetatable({}, { __mode = "k" })

local function U() return SC.GameplayUtil end

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    return okay and player or nil
end

local function modData(body)
    local utility = U()
    if utility.call(body, "hasModData") ~= true then return nil end
    local data = utility.call(body, "getModData")
    return type(data) == "table" and data or nil
end

local function zombieBody(body)
    local utility = U()
    if utility.instanceOf(body, "IsoZombie") then return true end
    local reported, okay = utility.call(body, "isZombie")
    return okay and reported == true
end

-- Every zombie LF looks at is asked, so a frame keeps its answers; a key an
-- add-on flips is read again next frame.
local cache, cacheFrame = setmetatable({}, { __mode = "k" }), nil

-- The first definition whose key the body carries, and the body's mod data.
local function match(body)
    if #entries == 0 or body == nil then return nil end
    local kind = type(body)
    if kind ~= "userdata" and kind ~= "table" then return nil end
    local runtime = SC.Runtime
    local frame = runtime and type(runtime.frameSerial) == "function" and runtime.frameSerial() or nil
    if frame ~= nil then
        if frame ~= cacheFrame then cache, cacheFrame = setmetatable({}, { __mode = "k" }), frame end
        local known = cache[body]
        if known ~= nil then
            if known == false then return nil end
            return known.index, known.data
        end
    end
    local index, data
    if zombieBody(body) then
        data = modData(body)
        if data then
            for candidate = 1, #entries do
                if data[entries[candidate].key] ~= nil then
                    index = candidate
                    break
                end
            end
        end
    end
    if frame ~= nil then cache[body] = index and { index = index, data = data } or false end
    if not index then return nil end
    return index, data
end

local function builtInOwner(body)
    local utility = U()
    return utility.isStayWithMeNpc(body) or utility.isALifeNpc(body) or utility.isBanditsNpc(body)
end

local function remember(body, index)
    local row = seen[body]
    local now = U().nowMs()
    if row and row.entry == index then
        row.at = now
        return
    end
    if (seenCount[index] or 0) >= SEEN_LIMIT then return end
    if row then seenCount[row.entry] = math.max(0, (seenCount[row.entry] or 1) - 1) end
    seen[body] = { entry = index, at = now }
    seenCount[index] = (seenCount[index] or 0) + 1
end

local function grudgeHolds(body, now)
    local grudge = grudges[body]
    return grudge ~= nil and now - grudge.seenAt <= GRUDGE_MS
end

local function hostileNow(body, index, data, now)
    local key = entries[index].hostileKey
    if key ~= nil and data[key] == true then return true end
    return grudgeHolds(body, now)
end

-- The player, or a recruited companion outside any camp.
local function partyMember(subject, player)
    if subject == nil then return false end
    if subject == (player or localPlayer()) then return true end
    local registry = SC.Registry
    if not registry or type(registry.byId) ~= "function" then return false end
    local record = registry.byId(U().idOf(subject))
    return record ~= nil and record.actor == subject and record.recruited == true
        and record.factionId == nil
end

function Npcs.define(spec)
    if type(spec) ~= "table" or getmetatable(spec) ~= nil then return false, "npc_invalid", "spec" end
    local owner, name = spec.owner, spec.name
    local stable = SC.StableValue
    if type(owner) ~= "string" or not stable.isAddonKind(owner .. ":npc") then
        return false, "npc_invalid", "owner"
    end
    if not stable.isAddonName(name) then return false, "npc_invalid", "name" end
    if not stable.isAddonText(spec.modDataKey, math.huge) then return false, "npc_invalid", "modDataKey" end
    if spec.hostileKey ~= nil and not stable.isAddonText(spec.hostileKey, math.huge) then
        return false, "npc_invalid", "hostileKey"
    end
    for field in pairs(spec) do
        if field ~= "owner" and field ~= "name" and field ~= "modDataKey" and field ~= "hostileKey" then
            return false, "npc_invalid", type(field) == "string" and field or "spec"
        end
    end
    local id = owner .. ":" .. name
    if byId[id] then return false, "npc_name_taken", "name" end
    local count = byOwner[owner] or 0
    if #entries >= TOTAL or count >= PER_OWNER then return false, "npc_limit_reached", "name" end
    entries[#entries + 1] = { id = id, owner = owner, name = name,
        key = spec.modDataKey, hostileKey = spec.hostileKey }
    byId[id], byOwner[owner] = #entries, count + 1
    cache, cacheFrame = setmetatable({}, { __mode = "k" }), nil
    if SC.ZombieFacts and type(SC.ZombieFacts.reset) == "function" then SC.ZombieFacts.reset() end
    return true
end

function Npcs.active()
    return #entries > 0
end

-- Whether an add-on's definition claims this body.
function Npcs.owns(body)
    local index = match(body)
    if not index or builtInOwner(body) then return false end
    remember(body, index)
    return true
end

-- hostile to the party when its hostile key is true or it struck the party
-- lately; neutral to everyone else, and to the party otherwise.
function Npcs.relationship(body, observer, player)
    local index, data = match(body)
    if not index or builtInOwner(body) then return "unknown" end
    if observer ~= nil and not partyMember(observer, player) then return "neutral" end
    return hostileNow(body, index, data, U().nowMs()) and "hostile" or "neutral"
end

function Npcs.isAttacking(body, victim)
    if victim == nil or not match(body) then return false end
    if select(1, U().call(body, "getTarget")) == victim then return true end
    local grudge = grudges[body]
    return grudge ~= nil and grudge.victim == victim and grudgeHolds(body, U().nowMs())
end

-- A strike on the player or a companion by a body an add-on defined.
function Npcs.noteHit(attacker, victim, player)
    if attacker == nil or attacker == victim or not partyMember(victim, player) then return false end
    local index = match(attacker)
    if not index or builtInOwner(attacker) then return false end
    local now = U().nowMs()
    local grudge = grudges[attacker]
    if grudge then
        grudge.victim, grudge.seenAt = victim, now
        return true
    end
    local count = 0
    for _ in pairs(grudges) do count = count + 1 end
    if count >= GRUDGE_LIMIT then return false end
    grudges[attacker] = { victim = victim, seenAt = now }
    return true
end

local function partyMembers(player)
    local members = {}
    if player then members[1] = player end
    local registry = SC.Registry
    if registry and type(registry.snapshot) == "function" then
        for _, record in ipairs(registry.snapshot() or {}) do
            if record.recruited == true and record.factionId == nil
                and U().isValidActor(record.actor) then
                members[#members + 1] = record.actor
            end
        end
    end
    return members
end

-- The wounds a zombie-shaped attacker leaves: 42.23 AttackState adds a
-- scratch, a laceration or a bite. Bleeding, hunger and illness lower health
-- with no new wound, so health alone is not a strike.
local WOUNDS = { "scratched", "isCut", "bitten", "deepWounded" }
local function woundCount(member)
    local utility = U()
    local damage = select(1, utility.call(member, "getBodyDamage"))
    local parts = damage and select(1, utility.call(damage, "getBodyParts")) or nil
    if parts == nil then return nil end
    local count = 0
    utility.each(parts, 32, function(part)
        for _, method in ipairs(WOUNDS) do
            if select(1, utility.call(part, method)) == true then count = count + 1 end
        end
    end)
    return count
end

-- A zombie's bite fires no Lua event (42.23 AttackState only sets the
-- victim's attacker), so read each member's mark: a body an add-on defined,
-- within reach, that is new since the last pulse or came with a new wound.
-- The mark stays after the attack, and the engine reuses zombie bodies, so an
-- old mark is never a strike by itself.
local function readMarks(members, player)
    local utility = U()
    for _, member in ipairs(members) do
        local attacker = select(1, utility.call(member, "getAttackedBy"))
        local near = attacker ~= nil and match(attacker) ~= nil and not utility.isDead(attacker)
            and utility.sameFloor(member, attacker)
            and utility.distanceSq(member, attacker) <= HIT_RADIUS * HIT_RADIUS
        local wounds = near and woundCount(member) or nil
        local last = marks[member]
        if last and near and (last.attacker ~= attacker
                or type(wounds) == "number" and type(last.wounds) == "number" and wounds > last.wounds) then
            Npcs.noteHit(attacker, member, player)
        end
        marks[member] = { attacker = attacker, wounds = wounds }
    end
end

local function sweep(now)
    for body, row in pairs(seen) do
        if now - row.at > RECENT_MS then seen[body] = nil end
    end
    seenCount = {}
    for _, row in pairs(seen) do seenCount[row.entry] = (seenCount[row.entry] or 0) + 1 end
end

local function settleGrudges(members, now)
    local utility = U()
    for body, grudge in pairs(grudges) do
        if utility.isDead(body) or not match(body) then
            grudges[body] = nil
        else
            for _, member in ipairs(members) do
                if utility.canSee(member, body) then
                    grudge.seenAt = now
                    break
                end
            end
            if now - grudge.seenAt > GRUDGE_MS then grudges[body] = nil end
        end
    end
end

function Npcs.pulse(current)
    if #entries == 0 then return false end
    local now = tonumber(current) or U().nowMs()
    local player = localPlayer()
    local members = partyMembers(player)
    readMarks(members, player)
    settleGrudges(members, now)
    sweep(now)
    return true
end

-- What LF recognises now for one of an add-on's definitions.
function Npcs.status(owner, name)
    local index = byId[tostring(owner) .. ":" .. tostring(name)]
    if not index then return nil, "npc_not_found" end
    local utility = U()
    local now = utility.nowMs()
    local neutral, hostile = 0, 0
    for body, row in pairs(seen) do
        if row.entry == index and now - row.at <= RECENT_MS and not utility.isDead(body) then
            local current, data = match(body)
            if current == index then
                if hostileNow(body, index, data, now) then hostile = hostile + 1
                else neutral = neutral + 1 end
            end
        end
    end
    return { neutral = neutral, hostile = hostile }
end

-- A world reset forgets what was seen and every grudge. Definitions stay:
-- add-ons register them once per game session, before the seal.
function Npcs.reset()
    seen, seenCount = setmetatable({}, { __mode = "k" }), {}
    grudges = setmetatable({}, { __mode = "k" })
    marks = setmetatable({}, { __mode = "k" })
    cache, cacheFrame = setmetatable({}, { __mode = "k" }), nil
end

function Npcs._clearForTests()
    Npcs.reset()
    entries, byId, byOwner = {}, {}, {}
end

SC.provideRole("addonNpcRecognition", "ExternalNpcs")

return Npcs
